import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';

class _Source extends Fake implements CacheManager {
  final reads = <StreamController<FileResponse>>[];
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress = false,
  }) {
    final read = StreamController<FileResponse>();
    reads.add(read);
    return read.stream;
  }
}

class _Shared extends _Source with SharedImageReads {}

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  @override
  Future<File> createFile(String name) async => fs.file(name);
}

class _Cache extends CacheManager with SharedImageReads {
  _Cache(Dio dio)
    : super(
        Config(
          'synthetic-shared',
          repo: NonStoringObjectProvider(),
          fileSystem: _Files(),
          fileService: ImageFileService(dio),
        ),
      );
}

void main() {
  const url = 'https://images.invalid/original';
  test('a save joins only the exact reader, follows refresh and releases on failure', () async {
    final cache = _Shared();
    final fs = MemoryFileSystem();
    FileInfo frame(int value) => FileInfo(
      fs.file('$value')..writeAsBytesSync([value]),
      FileSource.Cache,
      DateTime(2040),
      url,
    );
    final progress = <int>[];
    Future<Uint8List>? join(String key, String uri) =>
        cache.joinOriginal(key, uri, (n, _) => progress.add(n));
    expect(join('A', url), isNull);
    expect(cache.reads, isEmpty);
    final reader = cache
        .getFileStream(url, key: 'A', withProgress: true)
        .toList();
    await Future<void>.delayed(Duration.zero);
    expect(join('B', url), isNull);
    expect(join('A', '$url?q=2'), isNull);
    expect(join('A', 'https://mirror.invalid/original'), isNull);
    final save = join('A', url)!;
    expect(cache.joinTranslationFile('B', url), isNull);
    expect(cache.joinTranslationFile('A', '$url?q=2'), isNull);
    final translation = cache.joinTranslationFile('A', url)!;
    final transfer = cache.reads.single;
    transfer.add(DownloadProgress(url, 10, 3));
    transfer.add(frame(1));
    await Future<void>.delayed(Duration.zero);
    expect(join('A', url), isNull);
    transfer.add(frame(2));
    await transfer.close();
    expect(await save, [2]);
    expect(await (await translation).file.readAsBytes(), [2]);
    expect(await reader, hasLength(3));
    expect(progress, [3]);
    final error = throwsA(isA<TimeoutException>());
    final waiting = expectLater(
      cache.getFileStream(url, key: 'A', withProgress: true).toList(),
      error,
    );
    await Future<void>.delayed(Duration.zero);
    final failed = expectLater(join('A', url)!, error);
    expect(cache.reads, hasLength(2));
    cache.reads.last.addError(TimeoutException('offline'));
    await cache.reads.last.close();
    await Future.wait([waiting, failed]);
    expect(join('A', url), isNull);
    expect(cache.reads, hasLength(2));
  });

  test('a failed refresh must not save the expired display fallback as a successful retry', () async {
    final cache = _Shared();
    final view = cache
        .getFileStream(url, key: 'A', withProgress: true)
        .toList();
    await Future<void>.delayed(Duration.zero);
    final rejected = expectLater(
      cache.joinOriginal('A', url, (_, _) {})!,
      throwsStateError,
    );
    final stale = FileInfo(
      MemoryFileSystem().file('old')..writeAsBytesSync([1]),
      FileSource.Cache,
      DateTime(2000),
      url,
    );
    cache.reads.single.add(stale);
    await cache.reads.single.close();
    expect(await view, [stale]);
    await rejected;
  });

  test('unknown length is not one byte of total progress', () async {
    final file = MemoryFileSystem().file('ok')..writeAsBytesSync([2, 3]);
    final totals = <int>[];
    final bytes = await originalBytes(
      Stream.fromIterable([
        DownloadProgress(url, null, 2),
        FileInfo(file, FileSource.Online, DateTime(2040), url),
      ]),
      (_, total) => totals.add(total),
    );
    expect(bytes, [2, 3]);
    expect(totals, [0]);
  });

  test('stale display fallback is never uploaded for translation', () async {
    final cache = _Shared();
    final view = cache
        .getFileStream(url, key: 'A', withProgress: true)
        .toList();
    await Future<void>.delayed(Duration.zero);
    final rejected = expectLater(
      cache.joinTranslationFile('A', url)!,
      throwsStateError,
    );
    final stale = FileInfo(
      MemoryFileSystem().file('old'),
      FileSource.Cache,
      DateTime(2000),
      url,
    );
    cache.reads.single.add(stale);
    await cache.reads.single.close();
    expect(await view, [stale]);
    await rejected;
    expect(cache.joinTranslationFile('A', url), isNull);
    expect(cache.reads, hasLength(1));
  });

  test(
    'cache publishes no short file, retry fills cache for reader and save',
    () async {
      var calls = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              calls++;
              handler.resolve(
                Response<ResponseBody>(
                  requestOptions: options,
                  statusCode: 200,
                  headers: Headers.fromMap({
                    'content-length': ['2'],
                  }),
                  data: ResponseBody.fromBytes(calls == 1 ? [1] : [2, 3], 200),
                ),
              );
            },
          ),
        );
      final cache = _Cache(dio);
      addTearDown(() async {
        await cache.dispose();
        dio.close();
      });
      Future<Uint8List> read() => originalBytes(
        cache.getFileStream(url, key: 'A', withProgress: true),
        (_, _) {},
      );
      await expectLater(
        read(),
        throwsA(predicate<Object>(ImageFileService.transient)),
      );
      expect(await cache.getFileFromCache('A'), isNull);
      expect(calls, 1);
      final a = read();
      final b = read();
      expect(await a, [2, 3]);
      expect(await b, [2, 3]);
      expect(await read(), [2, 3]);
      expect(calls, 2);
    },
  );
  for (final scenario in ['short', 'empty', 'extra', 'interrupted']) {
    test(
      '$scenario body cannot become a cache hit; explicit retry starts clean',
      () async {
        var calls = 0;
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                final attempt = ++calls;
                Stream<Uint8List> data() async* {
                  if (attempt == 1) {
                    if (scenario == 'empty') return;
                    yield Uint8List.fromList([1]);
                    if (scenario == 'interrupted')
                      throw TimeoutException('synthetic');
                    if (scenario == 'extra') yield Uint8List.fromList([2, 3]);
                    return;
                  }
                  yield Uint8List.fromList([4]);
                  yield Uint8List.fromList([5]);
                }

                handler.resolve(
                  Response<ResponseBody>(
                    requestOptions: options,
                    statusCode: 200,
                    headers: Headers.fromMap({
                      if (scenario != 'empty') 'content-length': ['2'],
                    }),
                    data: ResponseBody(data(), 200),
                  ),
                );
              },
            ),
          );
        final service = ImageFileService(dio, retryDelay: Duration.zero);
        Future<List<int>> read() async =>
            (await service.get(url)).content.expand((e) => e).toList();
        await expectLater(
          read(),
          throwsA(
            scenario == 'interrupted'
                ? isA<TimeoutException>()
                : predicate<Object>(
                    ImageFileService.transient,
                    'recoverable incomplete image',
                  ),
          ),
        );
        expect(calls, 1);
        expect(await read(), [4, 5]);
        expect(calls, 2);
        dio.close();
      },
    );
  }

  for (final encoding in ['gzip', 'unknown', 'identity']) {
    test(
      'accept complete $encoding stream without comparing decoded and wire sizes',
      () async {
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                handler.resolve(
                  Response<ResponseBody>(
                    requestOptions: options,
                    statusCode: 200,
                    headers: Headers.fromMap({
                      if (encoding != 'unknown') 'content-encoding': [encoding],
                      if (encoding == 'gzip') 'content-length': ['1'],
                      if (encoding == 'identity') 'content-length': ['3'],
                    }),
                    data: ResponseBody.fromBytes([1, 2, 3], 200),
                  ),
                );
              },
            ),
          );
        final response = await ImageFileService(dio).get(url);
        expect(response.contentLength, encoding == 'identity' ? 3 : null);
        expect(await response.content.expand((e) => e).toList(), [1, 2, 3]);
        dio.close();
      },
    );
  }
}
