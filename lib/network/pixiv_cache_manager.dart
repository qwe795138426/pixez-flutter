import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_cache_manager_dio/flutter_cache_manager_dio.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:rhttp/rhttp.dart' as r;

part 'original_recovery.dart';

/// Different decode widths use different Flutter image keys but the same
/// file. Share only the wait for a keyed image, never a completed response.
mixin SharedImageReads on CacheManager {
  final _pendingImages = <(String, String), Stream<FileResponse>>{};

  /// Join an existing reader only. A miss must use the download worker's
  /// captured transport, never the current UI adapter. Subscribe immediately.
  Future<Uint8List>? joinOriginal(
    String key,
    String url,
    void Function(int, int) onProgress,
  ) {
    final pending = _pendingImages[(key, url)];
    return pending == null ? null : originalBytes(pending, onProgress);
  }

  /// Only join before the first file. A display stream can finish with an
  /// expired preview on refresh failure; that is not valid input for billing.
  Future<FileInfo>? joinTranslationFile(String key, String url) {
    final pending = _pendingImages[(key, url)];
    if (pending == null) return null;
    return pending.lastWhere((event) => event is FileInfo).then((event) {
      final file = event as FileInfo;
      if (file.source == FileSource.Cache &&
          !file.validTill.isAfter(DateTime.now())) {
        throw StateError('Image refresh did not complete');
      }
      return file;
    });
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress = false,
  }) async* {
    if (key == null || withProgress != true) {
      yield* super.getFileStream(
        url,
        key: key,
        headers: headers,
        withProgress: withProgress == true,
      );
      return;
    }
    final id = (key, url);
    yield* _pendingImages.putIfAbsent(id, () {
      late final Stream<FileResponse> shared;
      void detach() {
        if (identical(_pendingImages[id], shared)) _pendingImages.remove(id);
      }

      Stream<FileResponse> read() async* {
        try {
          await for (final event in super.getFileStream(
            url,
            key: key,
            headers: headers,
            withProgress: true,
          )) {
            // A stale file can be followed by a refresh. Late listeners must
            // not join after the first file and miss the cached frame.
            if (event is FileInfo) detach();
            yield event;
          }
        } finally {
          detach();
        }
      }

      return shared = read().asBroadcastStream();
    });
  }
}

/// Both the queue and the worker must wait for the final file: the first
/// frame may be stale, or the refresh may invalidate it with a 404.
Future<Uint8List> originalBytes(
  Stream<FileResponse> stream,
  void Function(int, int) onProgress,
) async {
  FileInfo? latest;
  await for (final result in stream) {
    if (result is DownloadProgress) {
      // A missing total must render as indeterminate, not 100% after byte 1.
      onProgress(result.downloaded, result.totalSize ?? 0);
    } else if (result is FileInfo) {
      latest = result;
    }
  }
  if (latest == null) throw StateError('Missing original image');
  // CacheManager may swallow a refresh failure after yielding a stale preview.
  if (latest.source == FileSource.Cache &&
      !latest.validTill.isAfter(DateTime.now())) {
    throw StateError('Image refresh did not complete');
  }
  return latest.file.readAsBytes();
}

/// Keep the existing disk cache, but normalize unknown transfer sizes to null.
/// The Dio adapter uses -1, which is invalid for Flutter's ImageChunkEvent.
class PixivCacheManager extends CacheManager with SharedImageReads {
  static PixivCacheManager? _instance;

  static PixivCacheManager get instance {
    final instance = _instance;
    if (instance == null) {
      throw StateError('PixivCacheManager.initialize() has not been called');
    }
    return instance;
  }

  /// Only the first call creates the manager; replace the Dio adapter to
  /// change network settings afterwards.
  static void initialize(Dio dio, {ImageFileService? worker}) {
    _instance ??= PixivCacheManager._(worker ?? ImageFileService(dio));
  }

  PixivCacheManager._(ImageFileService service)
    : super(Config(DioCacheManager.key, fileService: service));
}

class ImageFileService extends FileService {
  ImageFileService(
    this.dio, {
    this.retryDelay = const Duration(milliseconds: 650),
  }) {
    dio.options.connectTimeout ??= const Duration(seconds: 12);
    dio.options.receiveTimeout ??= const Duration(seconds: 25);
  }
  final Dio dio;
  final Duration retryDelay;

  static bool transient(Object error) {
    final cause = error is DioException ? error.error : error;
    if (cause is r.RhttpWrappedClientException) {
      final underlying = cause.rhttpException;
      return underlying is r.RhttpConnectionException ||
          underlying is r.RhttpTimeoutException;
    }
    if (cause is SocketException ||
        cause is TimeoutException ||
        cause is _IncompleteImage)
      return true;
    if (error is! DioException) return false;
    final status = error.response?.statusCode;
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        status == 408 ||
        (status != null && status >= 500 && status < 600);
  }

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) =>
      _fetch(url, headers);

  Future<_ImageResponse> _fetch(
    String url,
    Map<String, String>? headers, {
    _OriginalRead? read,
    bool retryHeaders = true,
  }) async {
    // Retry once inside the cache manager's coalesced request, never per tile.
    // Some adapters don't implement Dio's connectTimeout. Bound the time to
    // response headers independently of the timeout between body chunks.
    Future<_ImageResponse> attempt() async {
      final token = CancelToken();
      read?.check();
      final response = await dio
          .get<ResponseBody>(
            url,
            options: Options(
              headers: headers,
              responseType: ResponseType.stream,
            ),
            cancelToken: token,
          )
          .timeout(
            const Duration(seconds: 25),
            onTimeout: () {
              token.cancel('Image headers timed out');
              throw TimeoutException('Image headers timed out');
            },
          );
      // An adapter may already have decompressed the body. Its byte count
      // cannot be compared with the encoded wire length.
      final encodings = response.headers[HttpHeaders.contentEncodingHeader];
      final encoded =
          encodings?.any((v) => v.trim().toLowerCase() != 'identity') ?? false;
      return _ImageResponse(response, token, encoded);
    }

    try {
      return await attempt();
    } catch (error) {
      if (!retryHeaders || !transient(error)) rethrow;
      await Future<void>.delayed(retryDelay);
      return await attempt();
    }
  }
}

class _IncompleteImage implements Exception {
  const _IncompleteImage();
  @override
  String toString() => 'Incomplete image transfer';
}

class _ExcessImage extends _IncompleteImage {
  const _ExcessImage();
}

class _ImageResponse implements FileServiceResponse {
  _ImageResponse(Response<ResponseBody> raw, this.token, this.encoded)
    : response = DioGetResponse(raw),
      headers = raw.headers;
  final Headers headers;
  final bool encoded;
  final CancelToken token;
  final FileServiceResponse response;

  @override
  int? get contentLength {
    if (encoded) return null;
    final length = response.contentLength;
    return length == null || length < 0 ? null : length;
  }

  @override
  String get fileExtension {
    try {
      return response.fileExtension;
    } catch (_) {
      // Cache an unlisted image MIME type without guessing its extension.
      // Flutter's decoder still validates the actual image bytes.
      return '';
    }
  }

  @override
  Stream<List<int>> get content async* {
    final expected = contentLength;
    var received = 0;
    // Only byte progress resets the idle deadline. A slow but moving body
    // keeps its connection; empty stream events cannot hold a slot forever.
    final body = response.content.where((chunk) => chunk.isNotEmpty);
    await for (final chunk in body.timeout(
      const Duration(seconds: 25),
      onTimeout: (sink) {
        // End this response. Only the worker can recover a staged prefix,
        // before a single byte has been handed to the cache writer.
        token.cancel('Image body timed out');
        sink.addError(TimeoutException('Image body timed out'));
        sink.close();
      },
    )) {
      received += chunk.length;
      if (expected != null && received > expected) {
        token.cancel('Invalid image length');
        throw const _ExcessImage();
      }
      yield chunk;
    }
    // A clean EOF is not proof of a complete image. Fail the stream before
    // the cache publishes a truncated file. Do not restart a partial body.
    if ((statusCode == HttpStatus.ok || statusCode == HttpStatus.accepted) &&
        (received == 0 || (expected != null && received != expected))) {
      throw const _IncompleteImage();
    }
  }

  @override
  String? get eTag => response.eTag;
  @override
  int get statusCode => response.statusCode;
  @override
  DateTime get validTill => response.validTill;
}
