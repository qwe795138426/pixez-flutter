import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:dio_compatibility_layer/dio_compatibility_layer.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:image/image.dart' as img;
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez_document/pixez_document.dart';
import 'package:rhttp/rhttp.dart' as r;
import 'package:rhttp/src/rust/frb_generated.dart' show RustLib;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'task_retry_test.dart' show sample;

const _native = bool.fromEnvironment('LOCAL_RHTTP');
const _wait = Duration(seconds: 5);

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  @override
  Future<File> createFile(String name) async => fs.file(name);
}

// Use a real IO client just for this fixture, not the widget binding's mock.
class _LocalIO extends HttpOverrides {}

// Substitute only the platform isolate bootstrap (DNS, transport setup).
// The two ports, queue, persistence, read, cache and save paths are real.
class _Queue extends Fetcher {
  _Queue(this.cache, this.service);
  final CacheManager cache;
  final OriginalFileService service;
  final port = ReceivePort();
  final cancelled = Completer<String>();
  final drained = Completer<void>();
  @override
  Future<void> startWorker(SendPort parent) async {
    port.listen((message) async {
      if (message case (cancel: String key)) {
        service.cancel(key);
        cancelled.complete(key);
        return;
      }
      final request = message as PixivImageRequest;
      TransferableTypedData? bytes;
      try {
        final data = await downloadOriginal(request, cache, (min, total) {
          parent.send((url: request.url, min: min, total: total));
        });
        bytes = TransferableTypedData.fromList([data]);
      } catch (_) {
        // The production worker signals a failed read with a null payload.
      }
      parent.send((key: request.key, bytes: bytes));
      if (cancelled.isCompleted && !drained.isCompleted) drained.complete();
    });
    parent.send(port.sendPort);
  }

  Future<void> idle() async {
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return queue.isNotEmpty;
    }).timeout(_wait);
  }

  @override
  void stop() {
    port.close();
    super.stop();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final data = img.encodePng(img.Image(width: 384, height: 256), level: 0);
  final half = data.length ~/ 2;
  final tail = 'bytes=${half - 1024}-';
  final calls = <List<Object?>>[];
  late Directory temp;
  late HttpServer server;
  late Dio dio;
  late _Queue queue;
  late TaskPersistProvider db;
  late Completer<void> paused, release;
  late Map<String, List<String?>> requests;
  var allow = true;
  var extra = 0;
  PixivImageRequest image(String path) => PixivImageScope.current().request(
    'http://127.0.0.1:${server.port}/$path',
  );
  Future<TaskPersist> row(String path) =>
      db.insert(sample(3)..url = image(path).url);
  Future<void> serve(HttpRequest req) async {
    final path = req.uri.pathSegments.single;
    final range = req.headers.value('range');
    (requests[path] ??= []).add(range);
    final ranged = range != null;
    if (ranged) {
      expect(range, tail);
      expect(req.headers.value('if-range'), '"v1"');
      if (path == 'cancel' && !paused.isCompleted) {
        paused.complete();
        await release.future;
      }
    }
    final start = ranged ? half - 1024 : 0;
    final body = data.sublist(start, ranged ? null : half);
    final length = path == 'hold'
        ? 16 * 1024 * 1024 - data.length + extra
        : data.length - start;
    final tag = ranged && path == 'invalid' && requests[path]!.length == 2
        ? 'v2'
        : 'v1';
    final socket = await req.response.detachSocket(writeHeaders: false);
    try {
      socket.write(
        'HTTP/1.1 ${ranged ? '206 Partial Content' : '200 OK'}\r\n'
        'Content-Type: image/png\r\nETag: "$tag"\r\nAccept-Ranges: bytes\r\n'
        '${ranged ? 'Content-Range: bytes $start-${data.length - 1}/${data.length}\r\n' : ''}'
        'Content-Length: $length\r\nConnection: close\r\n\r\n',
      );
      socket.add(body);
      await socket.flush();
      if (path == 'hold') await release.future;
      await socket.close();
    } finally {
      socket.destroy();
    }
  }

  setUpAll(() async {
    if (_native) await r.Rhttp.init();
    SharedPreferences.setMockInitialValues({});
    final settings = appContainer.read(userSettingProvider.notifier)
      ..prefs = await SharedPreferences.getInstance();
    await settings.setSaveMode(1);
    await settings.setIsClearnOldFormatFile(true);
    sqfliteFfiInit();
    databaseFactory = createDatabaseFactoryFfi(noIsolate: true);
    temp = await Directory.systemTemp.createTemp('download-save-');
    await databaseFactory.setDatabasesPath(temp.path);
  });
  setUp(() async {
    paused = Completer();
    release = Completer();
    requests = {};
    calls.clear();
    allow = true;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(serve);
    dio = Dio()
      ..httpClientAdapter = ConversionLayerAdapter(
        _native
            ? await r.RhttpCompatibleClient.create(
                settings: const r.ClientSettings(
                  proxySettings: r.ProxySettings.noProxy(),
                  redirectSettings: r.RedirectSettings.none(),
                ),
              )
            : IOClient(
                _LocalIO().createHttpClient(null)..findProxy = (_) => 'DIRECT',
              ),
      );
    final service = OriginalFileService(dio);
    final cache = CacheManager(
      Config(
        'joint',
        repo: NonStoringObjectProvider(),
        fileSystem: _Files(),
        fileService: service,
      ),
    );
    pixivCacheManager = cache;
    queue = _Queue(cache, service);
    await queue.start();
    db = queue.taskPersistProvider;
    await db.deleteAll();
    binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      BasicMessageChannel(
        'dev.flutter.pigeon.pixez_document.DocumentApi.save',
        DocumentApi.pigeonChannelCodec,
      ),
      (message) async {
        calls.add(message as List<Object?>);
        return [allow];
      },
    );
  });
  tearDown(() async {
    if (!release.isCompleted) release.complete();
    queue.stop();
    dio.close(force: true);
    await server.close(force: true);
    await queue.cache.dispose();
    pixivCacheManager = null;
  });
  tearDownAll(() async {
    await db.db.close();
    await temp.delete(recursive: true);
    final settings = appContainer.read(userSettingProvider.notifier);
    await settings.setSaveMode(0);
    await settings.setIsClearnOldFormatFile(false);
    if (_native) RustLib.dispose();
  });

  test('resumed original: SAF refusal fails the row, double retry saves cached bytes once', () async {
    final task = await row('resume');
    allow = false;
    expect(await queue.retry(task), RetryResult.queued);
    await queue.idle();
    expect(queue.jobMaps[task.id]!.status, 3);
    expect((await db.getTask(task.id!))!.status, 3);
    expect(calls.single, [data, task.fileName, 1, false]);
    allow = true;
    expect(await Future.wait([queue.retry(task), queue.retry(task)]), [
      RetryResult.queued,
      RetryResult.busy,
    ]);
    await queue.idle();
    expect((await db.getAllAccount()).single.status, 2);
    expect(queue.jobMaps[task.id]!.status, 2);
    expect(calls, hasLength(2));
    expect(calls.last, calls.first);
    expect(requests['resume'], [null, tail]);
  });
  test(
    'changed 206 cannot reach save; same row retries from byte zero',
    () async {
      final task = await row('invalid');
      await queue.retry(task);
      await queue.idle();
      expect(calls, isEmpty);
      expect((await db.getTask(task.id!))!.status, 3);
      expect(await queue.cache.getFileFromCache(image('invalid').key), isNull);
      await queue.retry(task);
      await queue.idle();
      expect(requests['invalid'], [null, tail, null, tail]);
      expect((await db.getTask(task.id!))!.status, 2);
      expect(calls.single, [data, task.fileName, 1, false]);
    },
  );
  test('cancel while Range pending: no stale save or cache on same URL replacement', () async {
    final old = await row('cancel');
    await queue.retry(old);
    await paused.future.timeout(_wait);
    queue.cancelRow(old.id!);
    expect(await queue.cancelled.future.timeout(_wait), image('cancel').key);
    await db.remove(old.id!);
    final replacement = await row('cancel');
    await queue.retry(replacement);
    expect(queue.jobMaps[replacement.id]!.status, 0);
    release.complete();
    await queue.drained.future.timeout(_wait);
    await queue.idle();
    expect(requests['cancel'], [null, tail, null, tail]);
    expect(queue.jobMaps[old.id], isNull);
    expect((await db.getAllAccount()).single.status, 2);
    expect(calls.single, [data, replacement.fileName, 1, false]);
  });
  for (final excess in [0, 1]) {
    test(
      'shared 16 MiB staging limit + $excess byte: cancel releases reservation for retry',
      () async {
        extra = excess;
        final holder = image('hold');
        final pending = expectLater(
          downloadOriginal(holder, queue.cache, (n, _) {
            if (n > 0 && !paused.isCompleted) paused.complete();
          }),
          throwsA(anything),
        );
        await paused.future.timeout(_wait);
        final probe = await row('probe');
        await queue.retry(probe);
        await queue.idle();
        expect(requests['probe'], excess == 0 ? [null, tail] : [null]);
        expect(calls.length, excess == 0 ? 1 : 0);
        expect((await db.getTask(probe.id!))!.status, excess == 0 ? 2 : 3);
        queue.service.cancel(holder.key);
        release.complete();
        await pending.timeout(_wait);
        expect(requests['hold'], [null]);
        expect(await queue.cache.getFileFromCache(holder.key), isNull);
        if (excess != 0) {
          await queue.retry(probe);
          await queue.idle();
          expect(requests['probe'], [null, null, tail]);
        }
        expect(calls.single, [data, probe.fileName, 1, false]);
        expect((await db.getTask(probe.id!))!.status, 2);
      },
    );
  }
}
