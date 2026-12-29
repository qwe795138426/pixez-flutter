import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/translation/niutrans_client.dart' show NiuTransClient;
import 'package:pixez/translation/novel_progress.dart';
import 'package:pixez/translation/translation_service.dart';

class _Lane extends Fake implements CacheManager {
  final writing = Completer<void>();
  final release = Completer<void>();
  final clearing = Completer<void>();
  final cleared = Completer<void>();
  int reads = 0;
  bool hit = false;
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    reads++;
    if (!hit) return null;
    final file = MemoryFileSystem().file('fixture')
      ..writeAsStringSync('cached');
    return FileInfo(file, FileSource.Cache, DateTime(2040), key);
  }

  @override
  Future<Never> putFile(
    String url,
    Uint8List fileBytes, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) async {
    writing.complete();
    await release.future;
    throw StateError('simulated disk full');
  }

  @override
  Future<void> emptyCache() async {
    clearing.complete();
    await cleared.future;
  }
}

class _ImagesOnly extends Fake implements NiuTransClient {
  int requests = 0;
  @override
  Future<Uint8List> translateImage(
    Uint8List input,
    String id,
    String key,
    CancelToken token,
  ) async {
    requests++;
    return Uint8List.fromList([1]);
  }
}

void main() {
  const config = TranslationSettings(
    textKey: 'fake',
    imageAppId: 'fake',
    imageKey: 'fake',
  );
  test('one physical manager stays serialized and clears only once', () async {
    final shared = _Lane();
    final client = _ImagesOnly();
    final service = TranslationService(
      owner: () => 'fixture',
      textCache: shared,
      imageCache: shared,
      client: client,
      prepareImage: (_) async => Uint8List(1),
    );
    final manga = service.manga(
      'page',
      () async => MemoryFileSystem().file('page'),
      config,
      MangaRequestToken(),
    );
    await shared.writing.future;
    shared.hit = true;
    final text = service.text('line', config, NovelRequestToken());
    await Future<void>.delayed(Duration.zero);
    expect(shared.reads, 1);
    shared.release.complete();
    expect(await manga, [1]);
    expect(await text, 'cached');
    expect(shared.reads, 2);
    shared.cleared.complete();
    await service.clearCachedTranslations();
    expect(shared.clearing.isCompleted, isTrue);
    expect(client.requests, 1);
  });

  for (final clear in [false, true]) {
    test('novel cache during an image write (global clear: $clear)', () async {
      final image = _Lane();
      final text = _Lane()..hit = true;
      final client = _ImagesOnly();
      final service = TranslationService(
        owner: () => 'fixture',
        textCache: text,
        imageCache: image,
        client: client,
        prepareImage: (_) async => Uint8List(1),
      );
      final manga = service.manga(
        'page',
        () async => MemoryFileSystem().file('page'),
        config,
        MangaRequestToken(),
      );
      await image.writing.future;
      final result = expectLater(
        manga,
        clear ? throwsA(isA<TranslationFailure>()) : completion([1]),
      );
      final purge = clear ? service.clearCachedTranslations() : null;
      final attempts = <int>[];
      final cached = service.text(
        'line',
        config,
        NovelRequestToken()..onAttempt = attempts.add,
      );
      await Future<void>.delayed(Duration.zero);
      final readsDuringWrite = text.reads;
      expect(image.clearing.isCompleted, isFalse);
      expect(text.clearing.isCompleted, isFalse);
      image.release.complete();
      await result;
      if (clear) {
        await Future.wait([image.clearing.future, text.clearing.future]);
        text.cleared.complete();
        await Future<void>.delayed(Duration.zero);
        expect(text.reads, 0);
        image.cleared.complete();
        await purge;
      }
      expect(await cached, 'cached');
      expect(attempts, isEmpty);
      expect(client.requests, 1);
      expect(text.reads, 1);
      expect(readsDuringWrite, clear ? 0 : 1);
    });
  }
}
