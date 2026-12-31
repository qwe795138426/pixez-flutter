import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez_document/pixez_document.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'task_retry_test.dart' show sample;

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  @override
  Future<File> createFile(String name) async => fs.file(name);
}

class _Offline extends FileService {
  int requests = 0;
  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    requests++;
    throw StateError('unexpected network access');
  }
}

class _Cache extends CacheManager with SharedImageReads {
  _Cache(FileService service)
    : super(
        Config(
          'task-recovery',
          repo: NonStoringObjectProvider(),
          fileSystem: _Files(),
          fileService: service,
        ),
      );
}

// Same message protocol as the isolate, no DNS, native client or sockets.
class _LocalFetcher extends Fetcher {
  final port = ReceivePort();
  late final requests = StreamIterator(port);
  late SendPort results;
  @override
  Future<void> startWorker(SendPort parent) async {
    results = parent;
    parent.send(port.sendPort);
  }

  Future<PixivImageRequest> take() async {
    expect(
      await requests.moveNext().timeout(const Duration(seconds: 3)),
      isTrue,
    );
    return requests.current as PixivImageRequest;
  }

  void finish(PixivImageRequest image, Uint8List? bytes) {
    results.send((
      key: image.key,
      bytes: bytes == null ? null : TransferableTypedData.fromList([bytes]),
    ));
  }

  Future<void> idle() async {
    for (
      var n = 0;
      n < 100 && (queue.isNotEmpty || runningTasks.isNotEmpty);
      n++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(queue, isEmpty);
    expect(runningTasks, isEmpty);
  }

  @override
  void stop() {
    port.close();
    super.stop();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final bytes = img.encodePng(img.Image(width: 3, height: 2));
  final writes = <List<Object?>>[];
  var allowWrite = false;
  late _LocalFetcher fetcher;
  late TaskPersistProvider tasks;
  late Directory temp;
  late _Offline network;
  late _Cache cache;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = appContainer.read(userSettingProvider.notifier)
      ..prefs = await SharedPreferences.getInstance();
    await settings.setIsClearnOldFormatFile(true);
    sqfliteFfiInit();
    databaseFactory = createDatabaseFactoryFfi(noIsolate: true);
    temp = await Directory.systemTemp.createTemp('task-recovery-');
    await databaseFactory.setDatabasesPath(temp.path);
  });
  setUp(() async {
    writes.clear();
    allowWrite = true;
    binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      BasicMessageChannel(
        'dev.flutter.pigeon.pixez_document.DocumentApi.save',
        DocumentApi.pigeonChannelCodec,
      ),
      (message) async {
        writes.add(message as List<Object?>);
        return [allowWrite];
      },
    );
    network = _Offline();
    pixivCacheManager = cache = _Cache(network);
    fetcher = _LocalFetcher();
    await fetcher.start();
    tasks = fetcher.taskPersistProvider;
    await tasks.deleteAll();
  });
  tearDown(() async {
    fetcher.stop();
    await cache.dispose();
    pixivCacheManager = null;
    expect(network.requests, 0);
  });
  tearDownAll(() async {
    await tasks.db.close();
    await temp.delete(recursive: true);
    await appContainer
        .read(userSettingProvider.notifier)
        .setIsClearnOldFormatFile(false);
  });

  test('failed gallery write retries cached original once, even on fast successive clicks', () async {
    final row = await tasks.insert(sample(2));
    final original = PixivImageScope.current().request(row.url);
    await cache.putFile(original.resolvedUrl, bytes, key: original.key);
    allowWrite = false;
    expect(await fetcher.retry(row), RetryResult.queued);
    final first = await fetcher.take();
    expect(fetcher.runningTasks.single.id, row.id);
    expect(fetcher.jobMaps[row.id]?.progress, isNull);
    expect(await fetcher.retry(row), RetryResult.busy);
    expect(fetcher.queue.single.cancelled, isFalse);
    fetcher.finish(first, await downloadOriginal(first, cache, (_, _) {}));
    await fetcher.idle();
    expect((await tasks.getTask(row.id!))!.status, 3);
    expect(writes, hasLength(1));
    allowWrite = true;
    writes.clear();
    // The UI snapshot is still status 2. The live failure must win.
    expect(await Future.wait([fetcher.retry(row), fetcher.retry(row)]), [
      RetryResult.queued,
      RetryResult.busy,
    ]);
    final retry = await fetcher.take();
    expect(retry.key, original.key);
    fetcher.finish(retry, await downloadOriginal(retry, cache, (_, _) {}));
    await fetcher.idle();
    expect(await fetcher.retry(row), RetryResult.justSaved);
    expect((await tasks.getTask(row.id!))!.status, 2);
    expect(writes.single[0], bytes);
    expect(writes.single[1], row.fileName);
    expect(writes.single[3], isFalse);
    await Future<void>.delayed(kDoubleTapTimeout);
    expect(await fetcher.retry(row), RetryResult.queued);
    final later = await fetcher.take();
    fetcher.finish(later, null);
    await fetcher.idle();
    expect(writes, hasLength(1));
  });

  test(
    'a SQLite failure preserves the original and releases the reservation',
    () async {
      final row = await tasks.insert(sample(2));
      await tasks.db.execute(
        "CREATE TRIGGER reject_retry BEFORE UPDATE ON task BEGIN SELECT RAISE(ABORT, 'synthetic'); END",
      );
      try {
        expect(await fetcher.retry(row), RetryResult.unavailable);
        expect(fetcher.queue, isEmpty);
        expect(fetcher.jobMaps[row.id], isNull);
        expect((await tasks.getTask(row.id!))!.status, 2);
      } finally {
        await tasks.db.execute('DROP TRIGGER reject_retry');
      }
      expect(await fetcher.retry(row), RetryResult.queued);
      fetcher.finish(await fetcher.take(), bytes);
      await fetcher.idle();
      expect(writes, hasLength(1));
    },
  );

  test('duplicate image row, missing id, stale and deleted rows never schedule work', () async {
    expect(await fetcher.retry(sample(2)), RetryResult.unavailable);
    final a = await tasks.insert(sample(3));
    final b = await tasks.insert(sample(2));
    expect(await fetcher.retry(a), RetryResult.queued);
    final request = await fetcher.take();
    expect(await fetcher.retry(b), RetryResult.busy);
    expect((await tasks.getTask(b.id!))!.status, 2);
    fetcher.finish(request, null);
    await fetcher.idle();
    expect((await tasks.getTask(a.id!))!.status, 3);
    await tasks.remove(a.id!);
    expect(await fetcher.retry(a), RetryResult.unavailable);
    expect(await tasks.getTask(a.id!), isNull);
    b.url = 'https://media.invalid/different.png';
    expect(await fetcher.retry(b), RetryResult.unavailable);
    expect(fetcher.queue, isEmpty);
    expect(writes, isEmpty);
  });

  test(
    'cancel during admission cannot dispatch or revive the removed row',
    () async {
      final row = await tasks.insert(sample(3));
      final retry = fetcher.retry(row);
      fetcher.cancelRow(row.id!);
      await tasks.remove(row.id!);
      expect(await retry, RetryResult.unavailable);
      expect(fetcher.queue, isEmpty);
      expect(fetcher.jobMaps[row.id], isNull);
      expect(await tasks.getTask(row.id!), isNull);
      expect(writes, isEmpty);
    },
  );

  test('cancel active work: late progress and bytes cannot save the replacement row', () async {
    final old = await tasks.insert(sample(3));
    await fetcher.retry(old);
    final first = await fetcher.take();
    fetcher.cancelRow(old.id!);
    expect(
      await fetcher.requests.moveNext().timeout(const Duration(seconds: 3)),
      isTrue,
    );
    expect(fetcher.requests.current, (cancel: first.key));
    await tasks.remove(old.id!);
    final next = await tasks.insert(sample(0));
    expect(await fetcher.retry(next), RetryResult.queued);
    expect(fetcher.runningTasks, isEmpty);
    expect(fetcher.jobMaps[next.id]!.status, 0);
    fetcher.results.send((url: first.url, min: 10, total: 10));
    fetcher.finish(first, Uint8List.fromList([0]));
    final second = await fetcher.take();
    expect(writes, isEmpty);
    expect(fetcher.jobMaps[old.id], isNull);
    expect(fetcher.runningTasks.single.id, next.id);
    fetcher.finish(second, bytes);
    await fetcher.idle();
    expect(writes.single[0], bytes);
    expect((await tasks.getAllAccount()).single.status, 2);
  });
}
