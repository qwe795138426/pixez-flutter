import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:photo_view/photo_view.dart';
import 'package:pixez/translation/manga_reader_translation.dart';
import 'package:pixez/translation/reader_translation.dart'
    show ReaderTranslation;
import 'package:pixez/translation/niutrans_client.dart' show NiuTransClient;
import 'package:pixez/translation/translation_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'dart:io' show SocketException;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:image/image.dart' as img;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/component/image_activity.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart' show AccountPersist, AccountProvider;
import 'package:pixez/models/illust.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/page/picture/artwork_scroll_view.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:pixez/store/save_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DelayedCache extends Fake implements CacheManager {
  final gate = Completer<void>();
  int reads = 0;
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    reads++;
    await gate.future;
    return null;
  }
}

class _Saves extends Fake implements SaveStore {
  final pages = <(int, int?)>[];
  @override
  Future<void> saveImage(Illusts art, {int? index, bool redo = false}) async {
    pages.add((art.id, index));
  }
}

class _MangaClient extends Fake implements NiuTransClient {
  int billed = 0;
  Completer<void>? hold;
  CancelToken? submitted;
  @override
  Future<Uint8List> translateImage(
    Uint8List jpeg,
    String appId,
    String key,
    CancelToken token,
  ) async {
    billed++;
    submitted = token;
    await hold?.future;
    return img.encodePng(img.Image(width: 19, height: 22));
  }
}

class _Account extends Fake implements AccountPersist {
  _Account(this.userId);
  @override
  final String userId;
}

class _Accounts extends Fake implements AccountProvider {
  @override
  Future<void> open() async {}
  @override
  Future<List<AccountPersist>> getAllAccount() async => [
    _Account('a'),
    _Account('b'),
  ];
}

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  @override
  Future<File> createFile(String name) async => fs.file(name);
}

class _Images extends Fake implements Illusts {
  @override
  int get id => 94;
  @override
  String get type => 'manga';
  @override
  List<Tags> get tags => [];
  @override
  int get pageCount => 200;
  @override
  String get title => 'sample';
  @override
  ImageUrls get imageUrls =>
      ImageUrls(medium: 'preview', large: '', squareMedium: '');
  @override
  final metaPages = List.generate(
    200,
    (i) => MetaPages(
      imageUrls: MetaPagesImageUrls(
        squareMedium: '',
        medium: 'https://example.invalid/preview/$i',
        large: 'https://example.invalid/large/$i',
        original: 'https://example.invalid/hd/$i',
      ),
    ),
  );
}

class _Source {
  final calls = <String>[];
  final waiting = Completer<void>();
  bool offline = false;
  bool disconnected = false;
  int? status;
  late final service = ImageFileService(
    Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            final url = request.uri.toString();
            calls.add(url);
            if (url.contains('hd')) await waiting.future;
            if ((offline || disconnected) && !url.contains('preview')) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: disconnected
                      ? DioExceptionType.connectionError
                      : DioExceptionType.connectionTimeout,
                  error: disconnected ? const SocketException('offline') : null,
                ),
              );
              return;
            }
            if (status != null) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.badResponse,
                  response: Response(
                    requestOptions: request,
                    statusCode: status,
                  ),
                ),
              );
              return;
            }
            final bytes = img.encodePng(
              img.Image(width: url.contains('preview') ? 7 : 48, height: 30),
            );
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: request,
                statusCode: 200,
                data: ResponseBody.fromBytes(bytes, 200),
                headers: Headers.fromMap({
                  'content-type': ['image/png'],
                }),
              ),
            );
          },
        ),
      ),
    retryDelay: const Duration(milliseconds: 30),
  );
  late final cache = CacheManager(
    Config(
      'test-image',
      repo: NonStoringObjectProvider(),
      fileSystem: _Files(),
      fileService: service,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    final accounts = appContainer.read(accountStoreProvider.notifier)
      ..accountProvider = _Accounts();
    await accounts.fetch();
  });
  testWidgets(
    'different page heights, rotation, late layout, pause and reopen use the visible page',
    (tester) async {
      final art = _Images();
      final shelf = ReadingShelf('manga');
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var expanded = false;
      Future<void> open(bool landscape) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: landscape ? 580 : 300,
                height: landscape ? 240 : 550,
                child: ArtworkScrollView(
                  key: ValueKey(landscape),
                  art: art,
                  shelf: shelf,
                  controller: controller,
                  images: [
                    SliverList.builder(
                      itemCount: 200,
                      itemBuilder: (context, i) => SizedBox(
                        key: ValueKey('p$i'),
                        height:
                            (i.isEven ? 400 : 200) *
                            (landscape ? 1.6 : 1) *
                            (expanded ? 1.2 : 1),
                        child: Text('page $i'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(false);
      controller.jumpTo(1440);
      await tester.pumpAndSettle();
      expect(find.text('6/200'), findsOneWidget);
      expect(shelf.read().single.page, 5);
      expect(shelf.read().single.offset, closeTo(.575, .01));
      await open(true);
      void checkPage() {
        final rect = tester.getRect(find.byKey(const ValueKey('p5')));
        expect(rect.top + rect.height * .575, closeTo(120, 1));
        expect(find.text('6/200'), findsOneWidget);
      }

      checkPage();
      expanded = true;
      await open(true);
      checkPage();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      checkPage();
      await tester.pumpWidget(const SizedBox());
      await open(true);
      checkPage();
      final restored = shelf.read().single;
      print(
        'T2_EVIDENCE {"scenario":"manga-restore-after-reflow-and-reopen","page":${restored.page},"within":${restored.offset}}',
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(shelf.read().single.page, lessThan(5));
      await open(false);
      expect(find.text('${shelf.read().single.page + 1}/200'), findsOneWidget);
    },
  );

  test('same resource shares an in-flight download and disk hit, keys separate pages, queries, source sizes and accounts', () async {
    final source = _Source();
    pixivCacheManager = source.cache;
    addTearDown(source.cache.dispose);
    const url = 'https://example.invalid/hd/p0';
    Future<File> get(String path) =>
        source.cache.getSingleFile(path, key: PixivProvider.key(path));
    final one = get(url);
    final two = get(url);
    source.waiting.complete();
    await Future.wait([one, two]);
    await get(url);
    expect(source.calls, [url]);
    await get('$url?revision=2');
    await get('https://example.invalid/hd/p1');
    await get('https://example.invalid/preview/p0');
    expect(source.calls.length, 4);
    final a = PixivProvider.url(url);
    final store = appContainer.read(accountStoreProvider.notifier);
    await store.select(1);
    expect(PixivProvider.url(url), isNot(equals(a)));
    await get(url);
    await store.select(0);
    await get(url);
    expect(source.calls.length, 5);
    expect(ResizeImage(a, width: 20), isNot(equals(ResizeImage(a, width: 40))));
  });

  test('terminal HTTP errors are not retried, transient failures stop after one retry', () async {
    final source = _Source()..status = 403;
    const url = 'https://example.invalid/page';
    await expectLater(source.service.get(url), throwsA(isA<DioException>()));
    expect(source.calls.length, 1);
    source.status = 503;
    await expectLater(source.service.get(url), throwsA(isA<DioException>()));
    expect(source.calls.length, 3);
    expect(
      ImageFileService.transient(const SocketException('offline')),
      isTrue,
    );
  });

  testWidgets(
    'header timeouts cancel both attempts and stalled body closes after first chunk',
    (tester) async {
      final tokens = <CancelToken>[];
      // Keep the cancellation future (and thus onDone) in the fake async zone.
      var bodyCancelled = false;
      final body = StreamController<Uint8List>(
        onCancel: () async {
          bodyCancelled = true;
        },
      );
      final bodyDone = body.done;
      final service = ImageFileService(
        Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (r, h) async {
                tokens.add(r.cancelToken!);
                if (tokens.length <= 2) {
                  final cancelled = await r.cancelToken!.whenCancel;
                  h.reject(cancelled);
                  return;
                }
                h.resolve(
                  Response<ResponseBody>(
                    requestOptions: r,
                    statusCode: 200,
                    data: ResponseBody(body.stream, 200),
                  ),
                );
              },
            ),
          ),
        retryDelay: Duration.zero,
      );
      const url = 'https://example.invalid/stalled';
      final failed = expectLater(
        service.get(url),
        throwsA(isA<TimeoutException>()),
      );
      // Dio schedules interceptor work on zero-delay timers in fake time.
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(seconds: 26));
      await tester.pump(const Duration(seconds: 26));
      await failed;
      expect(tokens.length, 2);
      expect(tokens.every((t) => t.isCancelled), isTrue);
      final response = service.get(url);
      await tester.pump(Duration.zero);
      final chunks = <List<int>>[];
      final errors = <Object>[];
      var closed = false;
      (await response).content.listen(
        chunks.add,
        onError: errors.add,
        onDone: () => closed = true,
      );
      body.add(Uint8List.fromList([42]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 26));
      expect(chunks.single, [42]);
      expect(errors.single, isA<TimeoutException>());
      expect(closed, isTrue);
      expect(tokens.length, 3);
      expect(tokens.last.isCancelled, isTrue);
      expect(body.hasListener, isFalse);
      expect(bodyCancelled, isTrue);
      await bodyDone;
      await body.close();
    },
  );

  testWidgets(
    'brief loss of focus cancels unsent work but not auto on the next page',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      await const TranslationSettings(
        imageAppId: 'fake',
        imageKey: 'fake',
        autoManga: true,
      ).save();
      var foreground = true;
      var requests = 0;
      final reader = ReaderTranslation<int>(
        TranslationKind.manga,
        (_, _) async => ++requests,
        available: () => foreground,
      );
      try {
        await reader.initialize();
        expect(reader.busy, isTrue);
        foreground = false;
        reader.pausePendingImage();
        await tester.pump(const Duration(seconds: 1));
        expect(requests, 0);
        foreground = true;
        await tester.pump(const Duration(seconds: 1));
        expect(requests, 0);
        reader.reload();
        await tester.pump(const Duration(milliseconds: 1));
        expect(reader.result, 1);
        reader.toggle();
        reader.reload();
        await tester.pump(const Duration(milliseconds: 1));
        expect(requests, 1, reason: 'manual opt-out still wins');
      } finally {
        reader.dispose();
        FlutterSecureStorage.setMockInitialValues({});
      }
    },
  );

  testWidgets(
    'zoom: pause during cache and conversion prevents billing; switching clears published page',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      await const TranslationSettings(
        imageAppId: 'fake',
        imageKey: 'fake',
        autoManga: true,
      ).save();
      final source = _Source();
      pixivCacheManager = source.cache;
      final cache = _DelayedCache();
      final client = _MangaClient();
      final conversion = Completer<void>();
      var conversions = 0;
      final service = TranslationService(
        owner: () => 'a',
        textCache: cache,
        imageCache: cache,
        client: client,
        prepareImage: (_) async {
          conversions++;
          await conversion.future;
          return Uint8List(1);
        },
      );
      final accounts = AccountStore()..accountProvider = _Accounts();
      final container = ProviderContainer(
        overrides: [
          accountStoreProvider.overrideWith(() => accounts),
          mangaTranslationProvider.overrideWithValue(
            (url, settings, token) => service.manga(
              url,
              () async => MemoryFileSystem().file('original'),
              settings,
              token,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(accountStoreProvider.notifier).fetch();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: PhotoZoomPage(index: 4, illusts: _Images()),
          ),
        ),
      );
      Future<void> frames() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
        }
      }

      void pauseResume() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }

      await frames();
      expect(cache.reads, 1);
      pauseResume();
      cache.gate.complete();
      await frames();
      expect(conversions, 0);
      expect(client.billed, 0);
      await tester.tap(find.text('翻译本页'));
      await frames();
      expect(conversions, 1);
      pauseResume();
      conversion.complete();
      await frames();
      expect(client.billed, 0);
      client.hold = Completer<void>();
      await tester.tap(find.text('翻译本页'));
      await frames();
      expect(client.billed, 1);
      pauseResume();
      await frames();
      expect(client.submitted!.isCancelled, isFalse);
      expect(find.text('取消翻译'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      try {
        client.hold!.complete();
        await frames();
        expect(client.submitted!.isCancelled, isFalse);
        expect(client.billed, 1);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await frames();
      bool translated() => tester
          .widgetList<PhotoView>(find.byType(PhotoView))
          .any((w) => w.imageProvider is MemoryImage);
      expect(translated(), isTrue);
      await accounts.select(1);
      await frames();
      expect(translated(), isFalse);
      expect(find.text('翻译本页'), findsOneWidget);
      expect(client.billed, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      await source.cache.dispose();
      FlutterSecureStorage.setMockInitialValues({});
    },
  );

  testWidgets(
    'zoom HD switch, failed load and manual retry keep the selected gallery page and preview',
    (tester) async {
      final source = _Source();
      pixivCacheManager = source.cache;
      final art = _Images();
      final saves = _Saves();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [saveStoreProvider.overrideWithValue(saves)],
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: PhotoZoomPage(index: 4, illusts: art),
          ),
        ),
      );
      Future<void> frames() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 60));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
        }
      }

      await frames();
      await tester.drag(find.byType(PageView), const Offset(-640, 0));
      await frames();
      expect(find.text('6/200'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.hd_outlined));
      await frames();
      void checkPreview() {
        final gallery = tester.widget<PageView>(find.byType(PageView));
        expect(gallery.controller!.page, closeTo(5, .01));
        expect(find.text('6/200'), findsOneWidget);
        expect(
          tester
              .widgetList<RawImage>(find.byType(RawImage))
              .any((raw) => raw.image?.width == 48),
          isTrue,
        );
      }

      final tools = find.byKey(const Key('zoom-tools'));
      final oldSave = tester.getCenter(find.byIcon(Icons.save_alt));
      await tester.tapAt(oldSave);
      await frames();
      expect(saves.pages, [(94, 5)]);
      Future<void> revealFromImage() async {
        await tester.tap(find.byIcon(Icons.fullscreen));
        await frames();
        expect(tools, findsNothing);
        await tester.tapAt(oldSave);
        await frames();
        expect(tools, findsOneWidget);
        expect(saves.pages, [(94, 5)]);
        checkPreview();
      }

      // Neither the waiting nor failed PhotoView contains PhotoViewCore's
      // tap recognizer. Both must still let the reader leave immersive mode.
      checkPreview();
      await revealFromImage();
      source.offline = true;
      source.waiting.complete();
      await frames();
      checkPreview();
      expect(find.text('Retry loading'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('Retry loading')).dy,
        lessThan(tester.getTopLeft(tools).dy),
      );
      expect(find.text('Use standard quality').hitTestable(), findsOneWidget);
      await revealFromImage();
      final navigator = Navigator.of(tester.element(tools));
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await frames();
      final before = source.calls.where((url) => url.endsWith('/hd/5')).length;
      for (var i = 0; i < 3; i++) {
        ImageActivity.instance.recovered();
        await frames();
      }
      expect(
        source.calls.where((url) => url.endsWith('/hd/5')),
        hasLength(before),
      );
      navigator.pop();
      await frames();
      expect(
        source.calls.where((url) => url.endsWith('/hd/5')),
        hasLength(before + 2),
      );
      checkPreview();
      for (var i = 0; i < 5; i++) {
        ImageActivity.instance.recovered();
        await tester.pump(const Duration(milliseconds: 500));
        await frames();
        expect(find.text('Retry loading'), findsOneWidget);
        checkPreview();
      }
      expect(source.calls.where((url) => url.endsWith('/hd/5')), hasLength(6));
      source.offline = false;
      await tester.tap(find.byIcon(Icons.fullscreen));
      await frames();
      expect(tools, findsNothing);
      await tester.tap(find.text('Retry loading').hitTestable());
      await frames();
      expect(
        tools,
        findsNothing,
        reason: 'Retry owns its tap, not the page toggle',
      );
      await tester.tapAt(oldSave);
      await frames();
      expect(saves.pages, [(94, 5)]);
      checkPreview();
      expect(find.text('Retry loading'), findsNothing);
      final requests = source.calls
          .where((url) => url.endsWith('/hd/5'))
          .length;
      expect(requests, 7);
      print(
        'T2_EVIDENCE {"scenario":"pending-error-tools","page":5,"waitReveal":true,"errorReveal":true,"immersiveRetry":true,"saves":${saves.pages.length},"hdRequests":$requests}',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      await source.cache.dispose();
    },
  );

  testWidgets(
    'long manga: exact jump and HD fallback stay on the selected page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(560, 320);
      addTearDown(tester.view.reset);
      final source = _Source();
      pixivCacheManager = source.cache;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: PhotoZoomPage(index: 1, illusts: _Images()),
          ),
        ),
      );
      Future<void> frames() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 60));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
        }
      }

      await frames();
      final savePosition = tester.getCenter(find.byIcon(Icons.save_alt));
      await tester.tap(find.text('2/200'));
      await frames();
      await tester.enterText(find.byType(TextFormField), '177');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await frames();
      expect(find.text('177/200'), findsOneWidget);
      expect(tester.getCenter(find.byIcon(Icons.save_alt)), savePosition);
      await tester.tap(find.byIcon(Icons.hd_outlined));
      source.offline = true;
      source.waiting.complete();
      await frames();
      final fallback = find.text('Use standard quality').hitTestable();
      expect(fallback, findsOneWidget);
      source.offline = false;
      await tester.tap(fallback);
      await frames();
      expect(find.text('Retry loading'), findsNothing);
      expect(find.byIcon(Icons.hd_outlined), findsOneWidget);
      expect(find.text('177/200'), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        176,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      await source.cache.dispose();
    },
  );

  testWidgets(
    'socket disconnects: pace reconnects, discard obsolete retries and bound flapping',
    (tester) async {
      final source = _Source()..disconnected = true;
      pixivCacheManager = source.cache;
      const first = 'https://example.invalid/socket/1';
      const second = 'https://example.invalid/socket/2';
      Widget page(bool both) => MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: Column(
            children: [
              Expanded(child: PixivImage(first, fade: false)),
              if (both) Expanded(child: PixivImage(second, fade: false)),
            ],
          ),
        ),
      );
      Future<void> fail() async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      await tester.pumpWidget(page(true));
      await fail();
      expect(source.calls.where((url) => url == first), hasLength(2));
      expect(source.calls.where((url) => url == second), hasLength(2));
      ImageActivity.instance.recovered();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 100));
      await fail();
      expect(source.calls, hasLength(6));
      await tester.pumpWidget(page(false));
      await tester.pump(const Duration(milliseconds: 200));
      expect(source.calls.where((url) => url == second), hasLength(2));
      for (var i = 0; i < 5; i++) {
        ImageActivity.instance.recovered();
        await tester.pump(const Duration(milliseconds: 600));
        await fail();
      }
      expect(source.calls.where((url) => url == first), hasLength(6));
      source.disconnected = false;
      await tester.tap(find.byIcon(Icons.refresh));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(source.calls.where((url) => url == first), hasLength(7));
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 48);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      await source.cache.dispose();
    },
  );

  testWidgets('a late HD response cannot replace another page', (tester) async {
    final source = _Source();
    pixivCacheManager = source.cache;
    Widget page(String path) => MaterialApp(
      home: Scaffold(
        body: PixivImage('https://example.invalid/$path', fade: false),
      ),
    );
    await tester.pumpWidget(page('hd/old'));
    await tester.pump();
    await tester.pumpWidget(page('preview/new'));
    for (var round = 0; round < 2; round++) {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 7);
      if (round == 0) source.waiting.complete();
    }
    expect(source.calls, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    await source.cache.dispose();
  });

  testWidgets(
    'long image feed resumes from cached bytes after pressure without duplicate downloads',
    (tester) async {
      final source = _Source();
      pixivCacheManager = source.cache;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final oldBudget = imageCache.maximumSizeBytes;
      imageCache.maximumSizeBytes = 24 * 1024 * 1024;
      addTearDown(() => imageCache.maximumSizeBytes = oldBudget);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: ListView.builder(
              controller: scroll,
              itemCount: 1000,
              scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
              itemExtent: 200,
              itemBuilder: (context, index) => PixivImage(
                'https://example.invalid/item/$index',
                decodeWidth: 32,
                fade: false,
              ),
            ),
          ),
        ),
      );
      Future<void> decode() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
        }
      }

      await decode();
      for (int i = 1; i <= 10; i++) {
        scroll.jumpTo(i * 10000);
        await tester.pump();
        await tester.pump();
      }
      await decode();
      void checkVisible() {
        expect(scroll.offset, 100000);
        expect(
          tester
              .widgetList<RawImage>(find.byType(RawImage))
              .where((image) => image.image?.width == 32)
              .length,
          3,
        );
        expect(source.calls.where((url) => url.endsWith('/500')), hasLength(1));
      }

      checkVisible();
      final loaders = find.byType(CachedNetworkImage, skipOffstage: false);
      expect(find.byType(PixivImage, skipOffstage: false), findsNWidgets(27));
      await tester.pump(const Duration(milliseconds: 500));
      await decode();
      expect(loaders, findsNWidgets(5));
      tester.binding.handleMemoryPressure();
      await tester.pump();
      await tester.pump();
      expect(loaders, findsNWidgets(3));
      expect(imageCache.liveImageCount, lessThanOrEqualTo(3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(imageCache.currentSizeBytes, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await decode();
      checkVisible();
      expect(loaders, findsNWidgets(3));
      await tester.pumpWidget(const SizedBox());
      expect(loaders, findsNothing);
      await tester.pump(const Duration(seconds: 31));
      await source.cache.dispose();
    },
  );

  testWidgets(
    'preview stays decoded through HD timeout, reconnect bursts coalesce, recovered image replaces preview',
    (tester) async {
      final source = _Source()..offline = true;
      pixivCacheManager = source.cache;
      const hd = 'https://example.invalid/hd';
      const preview = 'https://example.invalid/preview';
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: PixivImage(hd, previewUrl: preview, fade: false),
          ),
        ),
      );
      Future<void> frames() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 3)),
          );
        }
      }

      Iterable<int?> widths() => tester
          .widgetList<RawImage>(find.byType(RawImage))
          .map((image) => image.image?.width);
      await frames();
      expect(widths(), contains(7));
      source.waiting.complete();
      await frames();
      expect(widths(), contains(7));
      expect(find.byIcon(Icons.refresh), findsOneWidget);
      expect(source.calls.where((url) => url == hd), hasLength(2));
      source.offline = false;
      for (int i = 0; i < 10; i++) {
        ImageActivity.instance.recovered();
      }
      await tester.pump(const Duration(milliseconds: 500));
      await frames();
      expect(widths(), contains(48));
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(source.calls.where((url) => url == hd), hasLength(3));
      expect(source.calls.where((url) => url == preview), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      await source.cache.dispose();
    },
  );
}
