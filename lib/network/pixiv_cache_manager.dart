import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_cache_manager_dio/flutter_cache_manager_dio.dart';
import 'package:rhttp/rhttp.dart' as r;

/// Different decode widths use different Flutter image keys but the same
/// file. Share only the wait for a keyed image, never a completed response.
mixin SharedImageReads on CacheManager {
  final _pendingImages = <(String, String), Stream<FileResponse>>{};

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
  static void initialize(Dio dio) {
    _instance ??= PixivCacheManager._(dio);
  }

  PixivCacheManager._(Dio dio)
    : super(Config(DioCacheManager.key, fileService: ImageFileService(dio)));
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
    if (cause is SocketException || cause is TimeoutException) return true;
    if (error is! DioException) return false;
    final status = error.response?.statusCode;
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        status == 408 ||
        (status != null && status >= 500 && status < 600);
  }

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    // Retry once inside the cache manager's coalesced request, never per tile.
    // Some adapters don't implement Dio's connectTimeout. Bound the time to
    // response headers independently of the timeout between body chunks.
    Future<FileServiceResponse> attempt() async {
      final token = CancelToken();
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
      return _ImageResponse(DioGetResponse(response), token);
    }

    try {
      return await attempt();
    } catch (error) {
      if (!transient(error)) rethrow;
      await Future<void>.delayed(retryDelay);
      return await attempt();
    }
  }
}

class _ImageResponse implements FileServiceResponse {
  _ImageResponse(this.response, this.token);
  final CancelToken token;
  final FileServiceResponse response;

  @override
  int? get contentLength {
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
  Stream<List<int>> get content => response.content.timeout(
    const Duration(seconds: 25),
    onTimeout: (sink) {
      // Some bytes may already have reached the cache file. Never append
      // another response; terminate and let a fresh download replace it.
      token.cancel('Image body timed out');
      sink.addError(TimeoutException('Image body timed out'));
      sink.close();
    },
  );
  @override
  String? get eTag => response.eTag;
  @override
  int get statusCode => response.statusCode;
  @override
  DateTime get validTill => response.validTill;
}
