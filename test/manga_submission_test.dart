import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/translation/niutrans_client.dart' show NiuTransClient;
import 'package:pixez/translation/reader_translation.dart';
import 'package:pixez/translation/translation_service.dart';

class _Miss extends Fake implements CacheManager {
  final lookup = Completer<void>();
  int reads = 0;
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    reads++;
    await lookup.future;
    return null;
  }
}

class _Provider extends Fake implements NiuTransClient {
  final attempts = <CancelToken>[];
  final replies = <Completer<Uint8List>>[];
  @override
  Future<Uint8List> translateImage(
    Uint8List input,
    String id,
    String key,
    CancelToken token,
  ) {
    attempts.add(token);
    replies.add(Completer<Uint8List>());
    return replies.last.future;
  }
}

void main() {
  late _Miss cache;
  late _Provider provider;
  late ReaderTranslation<Uint8List> reader;
  late int page;
  void setupReader() {
    page = 0;
    cache = _Miss();
    provider = _Provider();
    final service = TranslationService(
      owner: () => 'fixture',
      textCache: cache,
      imageCache: cache,
      client: provider,
      prepareImage: (_) async => Uint8List(1),
    );
    reader =
        ReaderTranslation<Uint8List>(
            TranslationKind.manga,
            (settings, token) => service.manga(
              'page-$page',
              () async => MemoryFileSystem().file('original'),
              settings,
              token,
            ),
          )
          ..settings = const TranslationSettings(
            imageAppId: 'fake',
            imageKey: 'fake',
          );
    addTearDown(reader.dispose);
  }

  testWidgets(
    'changing source while waiting prevents a submission and does not restart',
    (tester) async {
      setupReader();
      reader.toggle();
      await tester.pump(Duration.zero);
      expect(cache.reads, 1);
      reader.resetImageSource();
      cache.lookup.complete();
      await tester.pump(const Duration(seconds: 1));
      expect(provider.attempts, isEmpty);
      expect(reader.enabled, isFalse);
      expect(reader.busy, isFalse);
    },
  );

  testWidgets(
    'source switch detaches a submitted request without showing the old result',
    (tester) async {
      setupReader();
      cache.lookup.complete();
      reader.toggle();
      await tester.pump(Duration.zero);
      reader.resetImageSource();
      expect(provider.attempts.single.isCancelled, isFalse);
      provider.replies.single.complete(Uint8List.fromList([7]));
      await tester.pump(const Duration(seconds: 1));
      expect(reader.result, isNull);
      expect(reader.hasTranslation, isFalse);
      expect(provider.attempts, hasLength(1));
    },
  );

  for (final timeout in [false, true]) {
    testWidgets(
      'returning to an unconfirmed page requires explicit retry (timeout: $timeout)',
      (tester) async {
        setupReader();
        cache.lookup.complete();
        reader.toggle();
        await tester.pump(Duration.zero);
        expect(provider.attempts, hasLength(1));
        if (timeout) {
          provider.replies.single.completeError(TimeoutException('synthetic'));
          await tester.pump(Duration.zero);
          expect(reader.error, contains('可能已计费'));
        }
        page = 1;
        reader.changeMangaPage(0, 1);
        await tester.pump(const Duration(milliseconds: 100));
        page = 0;
        reader.changeMangaPage(1, 0);
        if (!timeout) provider.replies.first.complete(Uint8List.fromList([8]));
        await tester.pump(const Duration(seconds: 1));
        expect(reader.error, contains('手动重试'));
        expect(reader.result, isNull);
        expect(provider.attempts, hasLength(1));
        reader.reload();
        await tester.pump(Duration.zero);
        expect(provider.attempts, hasLength(2));
        provider.replies.last.complete(Uint8List.fromList([9]));
        await tester.pump(Duration.zero);
        expect(reader.result, [9]);
        expect(reader.error, isNull);
        page = 1;
        reader.changeMangaPage(0, 1);
        await tester.pump(const Duration(milliseconds: 501));
        expect(provider.attempts, hasLength(3));
        provider.replies.last.complete(Uint8List.fromList([10]));
        await tester.pump(Duration.zero);
        expect(reader.result, [10]);
      },
    );
  }
}
