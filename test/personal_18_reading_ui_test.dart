import 'dart:convert';
import 'dart:io' as io;

import 'package:file/local.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_view/photo_view.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/page/about/languages.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/novel/viewer/paragraph_view.dart';
import 'package:pixez/page/picture/artwork_scroll_view.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/picture/illust_row_page.dart';
import 'package:pixez/page/reading_shelf_page.dart';
import 'package:pixez/page/search/search_bar.dart' show SearchTrendTile;
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/user_setting.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';
import 'support/reading_ui_fixture.dart';

void evidence(String scenario, Map<String, Object?> values) =>
    // Captured by the declared expanded test command's complete log.
    print('T2_EVIDENCE ${jsonEncode({'scenario': scenario, ...values})}');

class _Saves extends Fake implements SaveStore {
  final requests = <(int, int?)>[];
  @override
  Future<void> saveImage(Illusts art, {int? index, bool redo = false}) async {
    requests.add((art.id, index));
  }
}

class _TempPath extends PathProviderPlatform {
  _TempPath(this.path);
  final String path;
  @override
  Future<String> getTemporaryPath() async => path;
}

class _ShareImages extends P18Images {
  _ShareImages(this.root);
  final io.Directory root;
  final lookups = <String>[];

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    for (final url in images.keys) {
      if (PixivProvider.key(url) != key) continue;
      lookups.add(url);
      final file = const LocalFileSystem().file(
        '${root.path}/${Uri.parse(url).pathSegments.last}',
      );
      file.writeAsBytesSync(images[url]!);
      return FileInfo(file, FileSource.Cache, DateTime(2040), url);
    }
    throw StateError('Unexpected offline cache key');
  }
}

void main() {
  setUpAll(P18Fixtures.initialize);

  for (final mode in Brightness.values) {
    p18TestWidgets('P18 $mode search: 320px 2x history and filled thumbnails', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(
        const Scaffold(body: SearchPage()),
        mode: mode,
        size: const Size(320, 600),
        scale: 2,
        amoled: mode == Brightness.dark,
      );
      render.expectTarget(
        find.byKey(const Key('search-history-filter-toggle')),
      );
      await tester.tap(find.byKey(const Key('search-history-filter-toggle')));
      await render.frames(count: 3);
      await tester.enterText(
        find.byKey(const Key('search-history-filter-field')),
        '旅',
      );
      await render.frames(count: 3);
      expect(find.text('旅途'), findsOneWidget);
      expect(find.text('水彩练习'), findsNothing);
      await tester.tap(find.byKey(const Key('search-history-filter-toggle')));
      await render.frames(count: 3);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -340));
      await render.frames(count: 10);
      final tile = find.byType(SearchTrendTile).first;
      final picture = find.descendant(
        of: tile,
        matching: find.byType(PixivImage),
      );
      expect(picture, findsOneWidget);
      final rect = tester.getRect(picture);
      expect(rect.width, greaterThan(125));
      expect(rect.height, greaterThan(125));
      expect(tester.widget<PixivImage>(picture).fit, BoxFit.cover);
      render.expectNoOverflowOrException();
      evidence('search-$mode', {
        'width': rect.width,
        'height': rect.height,
        'apiRequests': fixtures.network.calls,
        'realHttp': fixtures.noNetwork.attempts,
      });
    });

    p18TestWidgets('P18 $mode compact landscape keeps a useful artwork pane', (
      tester,
      fixtures,
      render,
    ) async {
      final saves = _Saves();
      await render.open(
        ProviderScope(
          overrides: [saveStoreProvider.overrideWithValue(saves)],
          child: const IllustLightingPage(id: 180101),
        ),
        mode: mode,
        size: const Size(568, 320),
        scale: 1.5,
      );
      final detail = find.byType(IllustLightingPage);
      final settings = ProviderScope.containerOf(tester.element(detail))
          .read(userSettingProvider.notifier);
      expect(find.byType(IllustRowPage), findsOneWidget); // V:H in landscape.
      await settings.setPadMode(1);
      await render.frames(count: 4);
      expect(
        find.byType(IllustVerticalPage),
        findsOneWidget,
      ); // V:V in landscape.
      // The settings route also paints the language credits. Prime only those
      // image keys with generated local pixels; retain the fixture's strict
      // ban on HTTP clients for every route.
      final language = ProviderScope.containerOf(tester.element(detail))
          .read(userSettingProvider)
          .languageNum;
      for (final sponsor in Languages[language].sponsors) {
        final local = (await tester.runAsync(
          () => createTestImage(width: 30, height: 30),
        ))!;
        imageCache.putIfAbsent(
          NetworkImage(sponsor.avatar),
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: local)),
          ),
        );
      }
      Navigator.of(tester.element(detail)).push(
        MaterialPageRoute(
          builder: (_) => const SettingQualityPage(target: 'layout'),
        ),
      );
      await render.frames(count: 16);
      await tester.ensureVisible(find.text('V:V'));
      await tester.tap(find.text('V:V').hitTestable());
      await render.frames(count: 8);
      await tester.tap(find.text('H:H').hitTestable());
      await render.frames(count: 8);
      await tester.binding.handlePopRoute();
      await render.frames(count: 16);
      expect(
        ProviderScope.containerOf(tester.element(detail))
            .read(userSettingProvider)
            .padMode,
        2,
      );
      expect(
        find.byType(IllustRowPage),
        findsOneWidget,
      ); // Explicit H:H, under 600dp.
      final pane = tester.getRect(find.byType(ArtworkScrollView));
      final image = tester.getRect(find.byType(NullHero).first);
      expect(pane.width, greaterThanOrEqualTo(568 * .52));
      expect(image.width / image.height, closeTo(.8, .001));
      tester.view.physicalSize = const Size(320, 568);
      await render.frames(count: 6);
      expect(
        find.byType(IllustRowPage),
        findsOneWidget,
      ); // H:H also forces portrait split.
      expect(
        tester.getRect(find.byType(ArtworkScrollView)).width,
        greaterThanOrEqualTo(320 * .52),
      );
      tester.view.physicalSize = const Size(568, 320);
      await render.frames(count: 6);
      render.expectTarget(find.byTooltip('更多'));
      await tester.tap(find.byTooltip('保存'));
      await render.frames(count: 2);
      expect(saves.requests, [(180101, null)]);
      await tester.tap(find.byTooltip('更多'));
      await render.frames(count: 10);
      render.expectNoOverflowOrException();
      evidence('landscape-$mode', {
        'selectedMode': 'H:H',
        'paneWidth': pane.width,
        'saveRequests': saves.requests.length,
        'imageRect': [image.left, image.top, image.width, image.height],
      });
    });

    p18TestWidgets(
      'P18 $mode 320px 2x zoom controls remove layout and touch targets',
      (tester, fixtures, render) async {
        final saves = _Saves();
        await render.open(
          ProviderScope(
            overrides: [saveStoreProvider.overrideWithValue(saves)],
            child: PhotoZoomPage(
              index: 0,
              illusts: Illusts.fromJson(p18Work(0)),
            ),
          ),
          mode: mode,
          size: const Size(320, 480),
          scale: 2,
        );
        final view = find.byType(PhotoView);
        final before = tester.getRect(view);
        final oldSavePoint = tester.getCenter(find.byTooltip('保存'));
        render.expectTarget(find.byTooltip('保存'));
        await tester.tap(find.byTooltip('保存'));
        await render.frames(count: 2);
        expect(saves.requests, [(180101, null)]);
        await tester.tap(find.byTooltip('更多'));
        await render.frames(count: 10);
        expect(find.byIcon(Icons.share), findsOneWidget);
        render.expectNoOverflowOrException();
        await tester.binding.handlePopRoute();
        await render.frames(count: 10);
        await tester.tap(find.byIcon(Icons.fullscreen));
        await render.frames(count: 2);
        expect(find.byKey(const Key('zoom-tools')), findsOneWidget);
        expect(find.byIcon(Icons.save_alt).hitTestable(), findsNothing);
        expect(tester.getRect(view), before);
        await render.frames(count: 5);
        expect(find.byKey(const Key('zoom-tools')), findsNothing);
        expect(find.byTooltip('保存'), findsNothing);
        expect(tester.getRect(view), before);
        // Former save coordinates are now ordinary reading space; they reveal
        // controls instead of invoking a hidden save action.
        await tester.tapAt(oldSavePoint);
        await render.frames(count: 8);
        expect(find.byKey(const Key('zoom-tools')), findsOneWidget);
        expect(tester.getRect(view), before);
        expect(
          saves.requests,
          hasLength(1),
          reason: 'Hidden save must never receive another tap',
        );
        render.expectNoOverflowOrException();
        evidence('zoom-tools-$mode', {
          'readingRect': [before.width, before.height],
          'hiddenControls': 0,
          'platformCalls': fixtures.platformCalls,
        });
      },
    );
  }

  p18TestWidgets(
    'P18 manga More: jump, direction changes and a single current-page file share',
    (tester, f, render) async {
      final cache = _ShareImages(f.databases.directory);
      pixivCacheManager = cache;
      final oldPath = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPath(f.databases.directory.path);
      addTearDown(() => PathProviderPlatform.instance = oldPath);
      const sharing = MethodChannel('dev.fluttercommunity.plus/share');
      final shareCalls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sharing, (call) async {
        shareCalls.add(call);
        return 'offline fixture';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(sharing, null));
      final art = p18Manga();
      final shelf = ReadingShelf('$p18UserId');
      shelf.manga(art, 1, within: .5);
      await render.open(
        IllustLightingPage(id: art.id, illusts: art),
        size: const Size(320, 600),
        scale: 2,
      );
      // Enter from the restored second page, not from the card/first-page Hero.
      final second = find.byWidgetPredicate(
        (w) => w is PixivImage && w.url == art.metaPages[1].imageUrls!.medium,
      );
      final pageImage = tester
          .widget<RawImage>(
            find.descendant(of: second, matching: find.byType(RawImage)),
          )
          .image!;
      await tester.tapAt(tester.getCenter(second));
      await render.frames(count: 12);
      final reader = find.byType(PhotoZoomPage);
      final zoom = tester.widget<PhotoZoomPage>(reader);
      expect(zoom.index, 1);
      expect(zoom.preview!.image.isCloneOf(pageImage), isTrue);
      expect(shelf.read().single.page, 1);
      expect(shelf.read().single.offset, closeTo(.5, .01));
      final gallery = find.descendant(
        of: reader,
        matching: find.byType(PageView),
      );
      PageController controller() =>
          tester.widget<PageView>(gallery).controller!;
      final initial = controller();
      expect(initial.page, 1);
      await tester.tap(find.byTooltip('跳转到页码'));
      await render.frames(count: 10);
      final input = find.byType(TextFormField);
      await tester.enterText(input, '4');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await render.frames(count: 8);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(initial.page, 1);
      await tester.enterText(input, '1');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await render.frames(count: 12);
      expect(find.byType(AlertDialog), findsNothing);
      expect(initial.page, 0);
      expect(ReadingShelf('$p18UserId').read().single.page, 0);
      await tester.tap(find.byTooltip('跳转到页码'));
      await render.frames(count: 10);
      await tester.enterText(input, '2');
      await tester.tap(find.text('取消').hitTestable());
      await render.frames(count: 10);
      expect(initial.page, 0);
      await tester.tap(find.byTooltip('更多'));
      await render.frames(count: 8);
      final slider = find.byType(Slider);
      await tester.ensureVisible(slider);
      final track = tester.getRect(slider);
      // Actual pointer interaction with the last tick, not the callback.
      await tester.tapAt(Offset(track.right - 12, track.center.dy));
      await render.frames(count: 10);
      expect(initial.page, 2);
      expect(
        find.descendant(of: reader, matching: find.text('3/3')),
        findsOneWidget,
      );
      expect(ReadingShelf('$p18UserId').read().single.page, 2);
      for (final (label, value) in [('从右到左', 1), ('从上到下', 2)]) {
        final previous = controller();
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label).hitTestable());
        await render.frames(count: 8);
        expect(Prefer.getInt('reader.pageDirection'), value);
        final view = tester.widget<PageView>(gallery);
        expect(view.reverse, value == 1);
        expect(
          view.scrollDirection,
          value == 2 ? Axis.vertical : Axis.horizontal,
        );
        expect(view.controller, isNot(same(previous)));
        expect(previous.hasClients, isFalse);
        expect(() => previous.addListener(() {}), throwsFlutterError);
        expect(controller().page, closeTo(2, .001));
      }
      await tester.ensureVisible(find.text('分享'));
      await tester.tap(find.text('分享').hitTestable());
      await render.frames(count: 16);
      expect(find.byType(Slider), findsNothing);
      expect(shareCalls, hasLength(1));
      expect(shareCalls.single.method, 'share');
      final current = art.metaPages[2].imageUrls!.large;
      expect(cache.lookups, [current]);
      final args = shareCalls.single.arguments as Map;
      final path = (args['paths'] as List).single as String;
      expect(path, '${f.databases.directory.path}/share_cache/art-2.png');
      expect(io.File(path).readAsBytesSync(), cache.images[current]);
      expect(args['mimeTypes'], ['image/png']);
      expect(args['originWidth'], greaterThan(0));
      expect(controller().page, 2);
      final page = find.descendant(
        of: reader,
        matching: find.byKey(const ObjectKey(2)),
      );
      final visibleImage = find.descendant(
        of: page,
        matching: find.byType(RawImage),
      );
      expect(visibleImage, findsOneWidget);
      expect(tester.widget<RawImage>(visibleImage).image!.height, 540);
      expect(tester.getCenter(visibleImage).dx, closeTo(160, 1));
      render.expectNoOverflowOrException();
      evidence('manga-more', {
        'restoredEntryPage': zoom.index,
        'shareCalls': shareCalls.length,
        'file': 'art-2.png',
        'bytes': cache.images[current]!.length,
        'page': controller().page,
        'savedPage': ReadingShelf('$p18UserId').read().single.page,
        'direction': Prefer.getInt('reader.pageDirection'),
        'retiredControllers': 2,
      });
    },
  );

  p18TestWidgets(
    'P18 novel: small 2x settings, paper, paragraph and immersive space',
    (tester, fixtures, render) async {
      await render.open(
        const NovelViewerPage(id: p18NovelId),
        size: const Size(320, 600),
        scale: 2,
      );
      await render.waitFor(find.byType(ParagraphView));
      await render.frames(count: 8);
      final reader = find.byType(ParagraphView);
      tester.state<ParagraphViewState>(reader).jump(12, within: .3);
      await render.frames(count: 8);
      final before = tester.getSize(reader);
      await tester.tap(find.byIcon(Icons.text_fields));
      await render.frames(count: 10);
      expect(find.byTooltip('跟随应用'), findsOneWidget);
      expect(find.byTooltip('暖纸'), findsOneWidget);
      expect(find.byTooltip('浅绿'), findsOneWidget);
      expect(find.byTooltip('夜间'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('暖纸'));
      await tester.tap(find.byTooltip('暖纸'));
      await render.frames(count: 5);
      // All controls remain part of the scrollable sheet, never overflowed rows.
      tester.widget<Slider>(find.byType(Slider).at(1)).onChanged!(26);
      await render.frames(count: 5);
      await tester.binding.handlePopRoute();
      await render.frames(count: 10);
      final initial = tester.widget<ParagraphView>(reader).initial;
      expect(initial.row, 12);
      expect(initial.within, closeTo(.3, .03));
      await tester.tapAt(tester.getCenter(reader));
      await render.frames(count: 8);
      expect(find.byType(AppBar), findsNothing);
      expect(tester.getSize(reader).height, greaterThan(before.height));
      await tester.binding.handlePopRoute();
      await render.frames(count: 8);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(NovelViewerPage), findsOneWidget);
      render.expectNoOverflowOrException();
      evidence('novel-layout', {
        'row': initial.row,
        'within': initial.within,
        'visibleHeight': before.height,
        'apiRequests': fixtures.network.calls,
      });
    },
  );

  p18TestWidgets('P18 shelf: 320px 2x library rows and filtering', (
    tester,
    fixtures,
    render,
  ) async {
    final shelf = ReadingShelf('$p18UserId');
    await shelf.save(
      ReadingEntry(
        id: p18NovelId,
        title: '沿着河岸慢慢走',
        cover: '$p18ImageHost/art-0.png',
        progress: .42,
        offset: 314,
      ),
    );
    await shelf.save(
      ReadingEntry(
        id: 180101,
        title: '池畔微光',
        cover: '$p18ImageHost/art-1.png',
        progress: .25,
        pages: 8,
        page: 1,
        offset: .2,
      ),
    );
    await render.open(
      const ReadingShelfPage(),
      size: const Size(320, 600),
      scale: 2,
      mode: Brightness.dark,
      amoled: true,
    );
    expect(find.text('最近阅读'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '沿着');
    await render.frames(count: 6);
    expect(find.text('沿着河岸慢慢走'), findsOneWidget);
    expect(find.text('池畔微光'), findsNothing);
    render.expectNoOverflowOrException();
    expect(shelf.read().length, 2);
    evidence('shelf-layout', {
      'entries': shelf.read().length,
      'offsets': shelf.read().map((e) => e.offset).toList(),
    });
  });
}
