part of 'pixiv_cache_manager.dart';

/// Worker only. The cache's output stream cannot rewind on a 200 response.
/// Stage only bounded, explicitly range-capable bodies in this isolate, never
/// recover an anonymous cache temp file or keep a prefix across user actions.
class OriginalFileService extends ImageFileService {
  OriginalFileService(super.dio);

  static const _budget = 16 * 1024 * 1024;
  static const _overlap = 1024;
  final _reads = <String, _OriginalRead>{};
  int _reserved = 0;

  Future<Uint8List> track(
    String key,
    String url,
    void Function(int, int) progress,
    Future<Uint8List> Function() load,
  ) async {
    // Fetcher keeps a single live owner for each scoped key.
    if (_reads.containsKey(key)) throw StateError('Duplicate worker read');
    final read = _reads[key] = _OriginalRead(url, progress);
    try {
      final bytes = await load();
      read.check();
      return bytes;
    } finally {
      _reserved -= read.reserved;
      _reads.remove(key);
    }
  }

  void cancel(String key) => _reads[key]?.cancel();

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    // FileService receives no cache key. Two source aliases resolving to the
    // same URL must never inherit each other's progress, bytes or cancellation.
    final read = _reads.values.where((r) => r.url == url).singleOrNull;
    read?.check();
    if (read == null ||
        headers?.keys.any(
              (h) =>
                  h.toLowerCase().startsWith('if-') ||
                  h.toLowerCase() == 'range',
            ) ==
            true) {
      return super.get(url, headers: headers);
    }
    final request = {...?headers, HttpHeaders.acceptEncodingHeader: 'identity'};
    final first = await _fetch(url, request, read: read);
    if (first.statusCode == HttpStatus.partialContent ||
        first.headers['content-range'] != null) {
      await first.discard();
      throw const _IncompleteImage();
    }
    final total = first.contentLength ?? 0;
    final tag = first.field('etag');
    if (!first.wholeImage ||
        total < 64 * 1024 ||
        total > _budget - _reserved ||
        first.field('accept-ranges')?.toLowerCase() != 'bytes' ||
        tag == null ||
        !RegExp(r'^"[\x21\x23-\x7e]+"$').hasMatch(tag)) {
      return first;
    }
    read.reserved = total;
    _reserved += total;
    var buffer = Uint8List(total);
    var used = 0;
    try {
      await for (final chunk in first.content) {
        if (read.cancelled) continue;
        buffer.setRange(used, used + chunk.length, chunk);
        used += chunk.length;
        read.progress(used, total);
      }
      read.check();
      return _CompleteOriginal(first, buffer, read);
    } catch (error) {
      // Only a partial response can qualify. A user cancel, invalid length,
      // disk error or a response with no useful prefix never causes a retry.
      read.check();
      if (used < 32 * 1024 || used >= total || !_interrupted(error)) rethrow;
    }

    // RFC 9110 13.1.5: If-Range requires a strong validator. Re-read a small
    // overlap as an additional check against an incorrect offset/validator.
    final start = used - _overlap;
    final next = await _fetch(
      url,
      {...request, 'range': 'bytes=$start-', 'if-range': tag},
      read: read,
      retryHeaders: false,
    );
    final length = next.contentLength;
    final full = next.wholeImage;
    if (full &&
        length != null &&
        length > 0 &&
        length <= _budget - _reserved + total) {
      // Range ignored or representation changed. Replace both bytes AND
      // response metadata; the cache has not opened a file yet.
      _reserved += length - total;
      read.reserved = length;
      if (length != total) buffer = Uint8List(length);
      used = 0;
      read.progress(0, length);
    } else if (next.statusCode != HttpStatus.partialContent ||
        next.encoded ||
        next.field('etag') != tag ||
        next.mediaType != first.mediaType ||
        next.field('content-range') != 'bytes $start-${total - 1}/$total' ||
        length != total - start ||
        !next.exactLength) {
      await next.discard();
      throw const _IncompleteImage();
    }
    var cursor = full ? 0 : start;
    var mismatch = false;
    await for (final chunk in next.content) {
      if (read.cancelled || mismatch) continue;
      final end = cursor + chunk.length;
      for (var i = cursor; i < used && i < end; i++) {
        if (chunk[i - cursor] != buffer[i]) {
          mismatch = true;
          break;
        }
      }
      if (mismatch) continue;
      if (end > used) {
        buffer.setRange(used, end, chunk, used - cursor);
        used = end;
        read.progress(used, buffer.length);
      }
      cursor = end;
    }
    read.check();
    final metadata = full ? next : first;
    if (mismatch ||
        cursor != buffer.length ||
        !_decodable(buffer, metadata.mediaType)) {
      throw const _IncompleteImage();
    }
    return _CompleteOriginal(metadata, buffer, read);
  }

  static bool _interrupted(Object error) {
    if (error is http.RequestAbortedException || error is _ExcessImage) {
      return false;
    }
    // rhttp maps a broken response stream to a wrapped ClientException.
    return error is http.ClientException ||
        error is HttpException ||
        ImageFileService.transient(error);
  }

  // Only a reconstructed or replacement body incurs a decode. Limit the
  // worker's pixel allocation and require a real end marker, not just a header.
  static bool _decodable(Uint8List bytes, String? type) {
    if (bytes.length < 12) return false;
    if (type == 'image/jpeg') {
      return bytes[bytes.length - 2] == 0xff &&
          bytes.last == 0xd9 &&
          img.JpegDecoder(maxPixels: 24000000, scale: 8).decode(bytes) != null;
    }
    const end = [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130];
    for (var i = 0; i < end.length; i++) {
      if (bytes[bytes.length - end.length + i] != end[i]) return false;
    }
    return img.PngDecoder(maxPixels: 8000000).decode(bytes, frame: 0) != null;
  }
}

extension on _ImageResponse {
  // The compatibility adapter does not forward cancelFuture to rhttp. Keep
  // listening for late native errors instead of dropping the response port.
  Future<void> discard() async {
    var n = 0;
    await for (final chunk in content) {
      n += chunk.length;
      if (n > OriginalFileService._budget) {
        token.cancel('Oversized invalid range');
        break;
      }
    }
  }

  String? field(String name) => headers[name]?.singleOrNull?.trim();
  String? get mediaType =>
      field('content-type')?.split(';').first.trim().toLowerCase();
  bool get exactLength =>
      field('content-length') == contentLength?.toString() &&
      headers['transfer-encoding'] == null;
  bool get wholeImage =>
      statusCode == HttpStatus.ok &&
      !encoded &&
      exactLength &&
      headers['content-range'] == null &&
      (mediaType == 'image/jpeg' || mediaType == 'image/png');
}

class _OriginalRead {
  _OriginalRead(this.url, this.progress);
  final String url;
  final void Function(int, int) progress;
  int reserved = 0;
  bool cancelled = false;
  void check() {
    if (cancelled) throw StateError('Original read cancelled');
  }

  void cancel() => cancelled = true;
}

class _CompleteOriginal implements FileServiceResponse {
  _CompleteOriginal(this.metadata, this.bytes, this.read);
  final _ImageResponse metadata;
  final Uint8List bytes;
  final _OriginalRead read;
  @override
  Stream<List<int>> get content async* {
    read.check();
    yield bytes;
  }

  @override
  int get contentLength => bytes.length;
  @override
  int get statusCode => HttpStatus.ok;
  @override
  String? get eTag => metadata.field('etag');
  @override
  String get fileExtension => metadata.fileExtension;
  @override
  DateTime get validTill => metadata.validTill;
}
