import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/translation/niutrans_client.dart';
import 'package:pixez/translation/novel_progress.dart';
import 'package:pixez/translation/translation_service.dart';

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  Completer<void>? writing;
  Completer<void>? release;
  @override
  Future<File> createFile(String name) async {
    if (name.endsWith('.txt') && writing != null && !writing!.isCompleted) {
      writing!.complete();
      await release!.future;
    }
    return fs.file(name);
  }

  CacheManager open(String name) => CacheManager(
    Config(
      name,
      fileSystem: this,
      repo: JsonCacheInfoRepository.withFile(fs.file('$name.json')),
    ),
  );
}

class _Client extends Fake implements NiuTransClient {
  final calls = <String>[];
  final tokens = <CancelToken>[];
  Completer<String>? pending;
  int? failAt;
  @override
  Future<String> translateText(
    String text,
    String key,
    CancelToken token, {
    NiuTextApi api = NiuTextApi.pro,
    String appId = '',
  }) async {
    calls.add(text);
    tokens.add(token);
    if (calls.length == failAt) throw const TranslationFailure('offline');
    return pending == null ? text.toUpperCase() : pending!.future;
  }

  Future<void> waitFor(int count) async {
    for (var i = 0; i < 100 && calls.length < count; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(calls.length, count);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const settings = TranslationSettings(textKey: 'fake-key');
  const novel = TranslationKind.novel, manga = TranslationKind.manga;
  late _Files files;
  late CacheManager text, image;
  late _Client client;
  late TranslationService service;
  String? owner;
  bool foreground = true;
  void open() {
    text = files.open('text');
    image = files.open('image');
    service = TranslationService(
      owner: () => owner,
      textCache: text,
      imageCache: image,
      client: client,
      canRequest: () => foreground,
    );
  }

  Future<void> close() async {
    await text.dispose();
    await image.dispose();
  }

  setUp(() {
    files = _Files();
    client = _Client();
    owner = 'test-A';
    foreground = true;
    open();
  });
  tearDown(close);
  Future<String> run(String source, [CancelToken? token]) =>
      service.text(source, settings, token ?? CancelToken());
  final failed = throwsA(isA<TranslationFailure>());
  final cancelled = throwsA(isA<DioException>());

  test(
    'attempts exclude cache hits, joined readers and rejected starts',
    () async {
      final attempts = <int>[];
      Future<String> read(String source) => service.text(
        source,
        settings,
        NovelRequestToken()..onAttempt = attempts.add,
      );
      foreground = false;
      await expectLater(read('blocked'), failed);
      foreground = true;
      expect(attempts, isEmpty);
      client.pending = Completer<String>();
      final owner = read(' 𠮷a ');
      await client.waitFor(1);
      final joined = read('𠮷a');
      client.pending!.complete('A');
      expect(await owner, ' A ');
      expect(await joined, 'A');
      expect(await read('𠮷a'), 'A');
      expect(attempts, [2]);
      client.pending = null;
      client.failAt = 2;
      await expectLater(read('late'), failed);
      expect(attempts, [2, 4]);
      expect(client.calls, ['𠮷a', 'late']);
    },
  );

  test('opaque v2 keys isolate legacy, accounts, credentials and APIs; clear only chosen kind', () async {
    String hash(String data) => sha256.convert(utf8.encode(data)).toString();
    final legacy = hash('${settings.textCacheScope}\u0000alpha');
    await text.putFile(legacy, Uint8List.fromList(utf8.encode('legacy')));
    expect(await run(' alpha '), ' ALPHA ');
    await run('alpha');
    await service.text(
      'alpha',
      const TranslationSettings(textKey: 'other'),
      CancelToken(),
    );
    await service.text(
      'alpha',
      const TranslationSettings(
        textKey: 'fake-key',
        textApi: NiuTextApi.legacy,
      ),
      CancelToken(),
    );
    expect(await service.cacheSize(novel), (count: 3, bytes: 15));
    expect(client.calls.length, 3);
    final entries = await text.config.repo.getAllObjects();
    expect(
      entries
          .where((e) => e.key != legacy)
          .every(
            (e) => RegExp(r'^v2\.[a-f0-9]{64}\.[a-f0-9]{64}$').hasMatch(e.key),
          ),
      isTrue,
    );
    const mangaSettings = TranslationSettings(
      imageAppId: 'fake-app',
      imageKey: 'fake-image',
    );
    final key =
        '${service.cacheOwner}${hash(jsonEncode(['page', mangaSettings.imageAppId, mangaSettings.imageKey]))}';
    await image.putFile(key, Uint8List.fromList([1, 2, 3]));
    expect(
      await service.manga(
        'page',
        () => throw StateError('miss'),
        mangaSettings,
        CancelToken(),
      ),
      [1, 2, 3],
    );
    expect(await service.cacheSize(manga), (count: 1, bytes: 3));
    owner = 'test-B';
    expect((await service.cacheSize(novel)).count, 0);
    expect((await service.cacheSize(manga)).count, 0);
    await run('alpha');
    expect(client.calls.length, 4);
    owner = 'test-A';
    await service.clearCache(novel);
    expect((await service.cacheSize(novel)).count, 0);
    expect((await service.cacheSize(manga)).count, 1);
    expect(await text.getFileFromCache(legacy), isNotNull);
    owner = 'test-B';
    await run('alpha');
    expect(client.calls.length, 4);
    expect((await service.cacheSize(novel)).count, 1);
    owner = null;
    await expectLater(run('alpha'), failed);
    await expectLater(service.clearCache(novel), failed);
    await service.clearCachedTranslations();
    expect(await text.getFileFromCache(legacy), isNull);
    expect(client.calls.length, 4);
    print('fake A: 3 configurations, B: 1, selective clear A: 0/B: 1; calls 4');
  });

  test(
    'failure, reopen, cancel, reopen: only explicit missing batches billed',
    () async {
      final source = '${'a' * 1600}${'b' * 1600}c';
      client.failAt = 2;
      await expectLater(run(source), failed);
      expect((await service.cacheSize(novel)).count, 1);
      await close();
      open();
      expect((await service.cacheSize(novel)).count, 1);
      expect(client.calls.length, 2);
      final token = CancelToken();
      var completed = 0;
      await expectLater(
        service.text(
          source,
          settings,
          token,
          onChunk: (_) {
            if (++completed == 2) token.cancel();
          },
        ),
        cancelled,
      );
      expect(client.calls.length, 3);
      await close();
      open();
      expect((await service.cacheSize(novel)).count, 2);
      foreground = false;
      await expectLater(run(source), failed);
      foreground = true;
      await expectLater(
        service.text(source, settings, CancelToken(), canRequest: () => false),
        failed,
      );
      expect(client.calls.length, 3);
      expect(await run(source), source.toUpperCase());
      await close();
      open();
      await run(source);
      await run('${'a' * 1600}${'b' * 1600}d');
      expect(client.calls.map((e) => e[0]), ['a', 'b', 'b', 'c', 'd']);
      print(
        'fake batches: a,b(fail) / reopen + retry b,cancel / reopen + retry c / edit d; 5 calls',
      );
    },
  );

  test(
    'concurrent readers share one request; cancellation remains local',
    () async {
      client.pending = Completer<String>();
      final token = CancelToken();
      final first = run('same', token), second = run('same');
      await client.waitFor(1);
      token.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(client.tokens.single.isCancelled, false);
      client.pending!.complete('SAME');
      await expectLater(first, cancelled);
      expect(await second, 'SAME');
      expect(await run('same'), 'SAME');
      expect(client.calls, ['same']);
    },
  );

  test('selective/global clear, cancel and switching reject late results and writes', () async {
    for (final action in ['clear', 'global', 'cancel', 'switch']) {
      final token = CancelToken();
      client.pending = Completer<String>();
      final pending = run(action, token);
      await client.waitFor(client.calls.length + 1);
      switch (action) {
        case 'clear':
          await service.clearCache(novel);
        case 'global':
          await service.clearCachedTranslations();
        case 'cancel':
          token.cancel();
          await Future<void>.delayed(Duration.zero);
          expect(client.tokens.last.isCancelled, true);
        case 'switch':
          owner = 'test-B';
      }
      client.pending!.complete('LATE');
      await expectLater(pending, action == 'cancel' ? cancelled : failed);
      expect((await service.cacheSize(novel)).count, 0);
      owner = 'test-A';
      expect((await service.cacheSize(novel)).count, 0);
    }
    expect(client.calls.length, 4);
    print(
      'fake late replies after clear/global/cancel/switch: 4 rejected, 0 entries',
    );
  });

  test(
    'clear waits for an active write; cancellation during write rolls it back',
    () async {
      for (final clear in [true, false]) {
        files.writing = Completer<void>();
        files.release = Completer<void>();
        final token = CancelToken();
        final pending = run('writing', token);
        await files.writing!.future;
        final result = expectLater(pending, clear ? failed : cancelled);
        final deletion = clear ? service.clearCache(novel) : null;
        if (!clear) token.cancel();
        files.release!.complete();
        await result;
        await deletion;
        await close();
        open();
        expect((await service.cacheSize(novel)).count, 0);
      }
      expect(client.calls, ['writing', 'writing']);
      print(
        'fake write races: clear and cancel, 0 entries after reopening both times',
      );
    },
  );
}
