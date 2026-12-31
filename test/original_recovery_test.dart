import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio_compatibility_layer/dio_compatibility_layer.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:image/image.dart' as img;
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:rhttp/rhttp.dart' as r;
import 'package:rhttp/src/rust/frb_generated.dart' show RustLib;

const _native = bool.fromEnvironment('LOCAL_RHTTP');

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  @override
  Future<File> createFile(String name) async => fs.file(name);
  List<int> get sizes => fs.currentDirectory
      .listSync()
      .whereType<File>()
      .map((f) => f.lengthSync())
      .toList();
}

Uint8List _picture({bool jpeg = false, int seed = 0}) {
  final image = img.Image(width: 384, height: 256);
  final random = Random(9);
  for (final p in image) {
    if (jpeg) {
      p.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
    } else {
      p.setRgb(p.x + seed, p.y, (p.x * p.y + seed) % 256);
    }
  }
  return jpeg
      ? img.encodeJpg(image, quality: 95)
      : img.encodePng(image, level: 0);
}

/// Raw loopback only. Close the first socket after half the advertised bytes.
class _Site {
  _Site(this.mode);
  final String mode;
  late final data = _picture(jpeg: mode == 'jpeg');
  late final changed = img.encodePng(img.Image(width: 91, height: 42));
  late final offset = data.length ~/ 2;
  late HttpServer server;
  final ranges = <String?>[];
  final validators = <String?>[];
  final revalidations = <String?>[];
  final files = _Files();
  final progress = <int>[];
  final pause = Completer<void>();
  final paused = Completer<void>();
  int sent = 0;
  late final image = PixivImageScope.current().request(
    'http://127.0.0.1:${server.port}/shapes.png',
  );
  final dio = Dio()
    ..httpClientAdapter = ConversionLayerAdapter(
      IOClient(HttpClient()..findProxy = (_) => 'DIRECT'),
    );
  late final service = OriginalFileService(dio);
  late final cache = CacheManager(
    Config(
      'local-recovery',
      repo: NonStoringObjectProvider(),
      fileSystem: files,
      fileService: service,
    ),
  );
  Future<Uint8List> read() => downloadOriginal(image, cache, (n, _) {
    progress.add(n);
    if (mode == 'cancel-prefix' && n >= offset) service.cancel(image.key);
  });
  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
    if (_native) {
      dio.httpClientAdapter.close();
      dio.httpClientAdapter = ConversionLayerAdapter(
        await r.RhttpCompatibleClient.create(
          settings: const r.ClientSettings(
            proxySettings: r.ProxySettings.noProxy(),
            redirectSettings: r.RedirectSettings.none(),
          ),
        ),
      );
    }
    addTearDown(() async {
      if (!pause.isCompleted) pause.complete();
      dio.close(force: true);
      await server.close(force: true);
      await cache.dispose();
    });
  }

  Future<void> _serve(HttpRequest req) async {
    final range = req.headers.value('range');
    ranges.add(range);
    validators.add(req.headers.value('if-range'));
    revalidations.add(req.headers.value('if-none-match'));
    final initial = ranges.length == 1;
    final start = range == null
        ? 0
        : int.parse(range.substring(6, range.length - 1));
    var code = '200 OK';
    var tag = '"v1"';
    var contentRange = '';
    var encoding = '';
    var type = mode == 'jpeg' ? 'image/jpeg' : 'image/png';
    var body = data;
    var length = data.length;
    if (initial) {
      if (mode == 'weak') tag = 'W/"v1"';
      if (mode == 'over-budget') length = 16 * 1024 * 1024 + 1;
      if (mode == 'bad-tag') tag = '"one", "two"';
      if (mode == 'unsolicited') {
        code = '206 Partial Content';
        length = offset;
        contentRange =
            'Content-Range: bytes 0-${offset - 1}/${data.length}\r\n';
      }
      if (mode == 'encoded') encoding = 'Content-Encoding: gzip\r\n';
      if (mode != 'whole')
        body = data.sublist(0, mode == 'small-prefix' ? 4096 : offset);
    } else if (range != null) {
      if (mode == 'changed' || mode == 'bad-full') {
        body = changed;
        tag = '"v2"';
        length = body.length;
        if (mode == 'bad-full') body = Uint8List(body.length);
      } else if (mode == '416') {
        code = '416 Range Not Satisfiable';
        body = Uint8List(0);
        length = 0;
        contentRange = 'Content-Range: bytes */${data.length}\r\n';
      } else if (mode != 'ignored') {
        code = '206 Partial Content';
        final from = mode == 'offset' ? start + 1 : start;
        final total = mode == 'total' ? data.length + 1 : data.length;
        if (mode != 'missing-range')
          contentRange =
              'Content-Range: bytes $from-${data.length - 1}/$total\r\n';
        if (mode == 'validator') tag = '"v2"';
        if (mode == 'weak-tail') tag = 'W/"v1"';
        if (mode == 'no-tail-tag') tag = '';
        if (mode == 'encoded-tail') encoding = 'Content-Encoding: gzip\r\n';
        if (mode == 'multipart') type = 'multipart/byteranges';
        body = data.sublist(start);
        length = body.length;
        if (mode == 'short') body = body.sublist(0, length - 2);
        if (mode == 'wrong-length') {
          body = body.sublist(0, length - 2);
          length = body.length;
        }
        if (mode == 'overlap') body[42] ^= 1;
        if (mode == 'broken-image') body[body.length - 128] ^= 1;
        if (mode == 'cancel-tail') {
          paused.complete();
          await pause.future;
        }
      }
    }
    final socket = await req.response.detachSocket(writeHeaders: false);
    try {
      socket.write(
        'HTTP/1.1 $code\r\nContent-Type: $type\r\n'
        '${mode == 'no-range' ? '' : 'Accept-Ranges: bytes\r\n'}'
        '${mode == 'no-tag' || tag.isEmpty ? '' : 'ETag: $tag\r\n'}'
        'Content-Length: $length\r\n$contentRange${encoding}Connection: close\r\n\r\n',
      );
      socket.add(body);
      sent += body.length;
      await socket.flush();
      await socket.close();
    } on SocketException {
      if (mode != 'cancel-tail') rethrow;
    } finally {
      socket.destroy();
    }
  }
}

void main() {
  if (_native) {
    setUpAll(r.Rhttp.init);
    tearDownAll(RustLib.dispose);
  }
  for (final mode in ['whole', 'resume', 'jpeg', 'ignored', 'changed']) {
    test('worker $mode publishes one correct original', () async {
      final site = _Site(mode);
      await site.start();
      final expected = mode == 'changed' ? site.changed : site.data;
      expect(await site.read(), expected);
      expect(await site.read(), expected);
      final cached = await site.cache.getFileFromCache(site.image.key);
      expect(await cached!.file.readAsBytes(), expected);
      expect(site.files.sizes, [expected.length]);
      final metadata = await site.cache.store.retrieveCacheData(site.image.key);
      expect(metadata!.eTag, mode == 'changed' ? '"v2"' : '"v1"');
      if (mode == 'whole') {
        expect(site.ranges, [null]);
        return;
      }
      expect(site.ranges, [null, 'bytes=${site.offset - 1024}-']);
      expect(site.validators, [null, '"v1"']);
      if (mode == 'resume' || mode == 'jpeg') {
        expect(site.sent, site.data.length + 1024);
        expect(site.progress, orderedEquals(site.progress.toList()..sort()));
      } else {
        expect(site.progress, contains(0));
      }
      print(
        '$mode: body bytes=${site.sent} full=${site.data.length} prefix=${site.offset} Range=${site.ranges} sizes=${site.files.sizes}',
      );
    });
  }
  test('revalidating an expired cache entry never sends If-Range', () async {
    final site = _Site('stale');
    await site.start();
    final old = _picture(seed: 9);
    await site.cache.putFile(
      site.image.resolvedUrl,
      old,
      key: site.image.key,
      eTag: '"old"',
      fileExtension: 'png',
      maxAge: const Duration(seconds: -1),
    );
    await expectLater(site.read(), throwsStateError);
    expect(site.ranges, [null]);
    expect(site.revalidations, ['"old"']);
    expect(site.validators, [null]);
    expect(
      await (await site.cache.getFileFromCache(site.image.key))!.file
          .readAsBytes(),
      old,
    );
  });
  const unresumable = [
    'no-range',
    'no-tag',
    'weak',
    'encoded',
    'over-budget',
    'bad-tag',
    'small-prefix',
    'unsolicited',
  ];
  for (final mode in [
    ...unresumable,
    '416',
    'offset',
    'total',
    'missing-range',
    'validator',
    'weak-tail',
    'no-tail-tag',
    'wrong-length',
    'encoded-tail',
    'short',
    'overlap',
    'multipart',
    'broken-image',
    'bad-full',
  ]) {
    test(
      'worker $mode never publishes mixed bytes; manual retry starts clean',
      () async {
        final site = _Site(mode);
        await site.start();
        await expectLater(site.read(), throwsA(anything));
        expect(await site.cache.getFileFromCache(site.image.key), isNull);
        final plain = unresumable.contains(mode);
        expect(
          site.ranges,
          plain ? [null] : [null, 'bytes=${site.offset - 1024}-'],
        );
        if (!plain) expect(site.files.sizes, isEmpty);
        expect(await site.read(), site.data);
        expect(site.ranges.last, isNull);
        expect(site.ranges.length, plain ? 2 : 3);
      },
    );
  }
  for (final mode in ['cancel-prefix', 'cancel-tail']) {
    test('worker $mode does not publish or issue a replacement', () async {
      final site = _Site(mode);
      await site.start();
      final rejected = expectLater(site.read(), throwsA(anything));
      if (mode == 'cancel-tail') {
        await site.paused.future.timeout(const Duration(seconds: 3));
        site.service.cancel(site.image.key);
        site.pause.complete();
      }
      await rejected.timeout(const Duration(seconds: 3));
      expect(await site.cache.getFileFromCache(site.image.key), isNull);
      expect(site.files.sizes, isEmpty);
      expect(site.ranges.length, mode == 'cancel-prefix' ? 1 : 2);
    });
  }
}
