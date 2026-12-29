import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/main.dart';
import 'package:pixez/page/hello/android_hello_page.dart';
import 'package:pixez/page/hello/recom/recom_manga_page.dart';
import 'package:pixez/page/novel/novel_rail.dart';
import 'package:pixez/page/hello/setting/setting_page.dart';
import 'package:pixez/page/hello/setting/setting_search_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/novel/viewer/paragraph_view.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';
import 'package:pixez/page/user/profile_summary.dart';
import 'package:pixez/page/user/users_page.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await P18Fixtures.initialize();
    await P18Rendering.loadFonts();
  });

  test(
    'platform seam preserves native UI mapping and default splash entry',
    () {
      expect(const MyApp(arguments: []).home, isNull);
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          Constants.isFluent,
          platform == TargetPlatform.linux ||
              platform == TargetPlatform.windows,
        );
      }
      debugDefaultTargetPlatformOverride = Platform.isLinux
          ? TargetPlatform.linux
          : Platform.isWindows
          ? TargetPlatform.windows
          : Platform.isIOS
          ? TargetPlatform.iOS
          : Platform.isMacOS
          ? TargetPlatform.macOS
          : TargetPlatform.android;
      expect(Constants.isFluent, Platform.isWindows || Platform.isLinux);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  test(
    'offline transport rejects unknown API, image and real HTTP access',
    () async {
      final network = P18OfflineNetwork();
      final dio = Dio(BaseOptions(baseUrl: 'https://p18-api.invalid'))
        ..httpClientAdapter = network;
      await expectLater(dio.get('/unregistered'), throwsA(isA<DioException>()));
      expect(network.calls, hasLength(1));
      expect(network.unmatched, hasLength(1));
      for (final path in [
        '/v1/user/detail?filter=for_android&user_id=999',
        '/v1/user/bookmarks/illust?user_id=999&restrict=public',
        '/v1/illust/detail?filter=for_android&illust_id=999',
        '/webview/v2/novel?id=$p18NovelId&unexpected=true',
        '/webview/v2/novel?id=$p18NovelId&id=$p18NovelId',
        'https://unregistered.invalid/webview/v2/novel?id=$p18NovelId',
      ]) {
        await expectLater(dio.get(path), throwsA(isA<DioException>()));
      }
      await expectLater(
        dio.post('/webview/v2/novel?id=$p18NovelId'),
        throwsA(isA<DioException>()),
      );
      expect(network.unmatched, hasLength(8));
      expect(network.calls, hasLength(8));
      final images = P18Images();
      await expectLater(
        images.getSingleFile('https://cdn.invalid/unregistered.png'),
        throwsStateError,
      );
      expect(images.unmatched, hasLength(1));
      final deny = P18NoNetwork();
      expect(
        () => HttpOverrides.runWithHttpOverrides(HttpClient.new, deny),
        throwsStateError,
      );
      expect(deny.attempts, hasLength(1));
      dio.close();
    },
  );

  for (final mode in Brightness.values) {
    final tone = mode.name;
    p18TestWidgets('P18 $tone real Android shell and recommendations', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(const AndroidHelloPage(), mode: mode);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(IllustCard), findsWidgets);
      expect(find.text('插画'), findsOneWidget);
      expect(
        fixtures.network.calls.any(
          (call) => call.contains('/v1/illust/recommended'),
        ),
        isTrue,
      );
      expect(fixtures.images.calls, isNotEmpty);
      render.expectDecodedImages();
      render.expectTarget(find.byTooltip('继续阅读'));
      await render.capture(
        '01-shell-$tone',
        state: 'Signed-in synthetic account; illustration recommendations loaded; bottom navigation Home; no personal content.',
      );
    });

    p18TestWidgets('P18 $tone real search history and trends', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(const Scaffold(body: SearchPage()), mode: mode);
      // History and trend thumbnails finish independently. Let the last
      // codec complete under suite load, but never capture a stuck spinner.
      await render.waitFor(find.text('旅途'));
      final loading = find.byType(CircularProgressIndicator);
      for (var i = 0; i < 120 && loading.evaluate().isNotEmpty; i++) {
        await render.frames(count: 1);
      }
      expect(find.text('旅途'), findsOneWidget);
      expect(
        fixtures.network.calls.any(
          (call) => call.contains('/trending-tags/illust'),
        ),
        isTrue,
      );
      render.expectTarget(
        find.byKey(const Key('search-history-filter-toggle')),
      );
      render.expectDecodedImages();
      await render.capture(
        '02-search-$tone',
        state: 'Artwork scope; five synthetic history entries; six synthetic trending tags.',
      );
      await tester.tap(find.text('小说').hitTestable());
      await render.frames(count: 8);
      expect(SearchScope.current.value, SearchScope.novel);
      expect(find.text('旅途'), findsNothing);
    });

    p18TestWidgets('P18 $tone real artwork details', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(const IllustLightingPage(id: 180102), mode: mode);
      expect(find.byType(IllustVerticalPage), findsOneWidget);
      expect(find.text('风经过的午后'), findsWidgets);
      expect(
        fixtures.network.calls.any(
          (call) => call.contains('/v1/illust/detail'),
        ),
        isTrue,
      );
      expect(fixtures.images.calls, isNotEmpty);
      render.expectDecodedImages();
      await render.capture(
        '03-artwork-$tone',
        state: 'Single-page original synthetic landscape; production detail controls and information.',
      );
    });

    p18TestWidgets('P18 $tone real novel reader', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(const NovelViewerPage(id: p18NovelId), mode: mode);
      await render.waitFor(find.byType(ParagraphView));
      await render.frames(count: 8);
      final reader = find.byType(ParagraphView);
      expect(reader, findsOneWidget);
      expect(find.textContaining('第一章', findRichText: true), findsWidgets);
      final paragraph = find.textContaining('清晨的河岸还很安静。', findRichText: true);
      expect(paragraph, findsWidgets);
      final bodyRequests = fixtures.network.calls
          .where((call) => call.endsWith('/webview/v2/novel?id=$p18NovelId'))
          .length;
      final detailRequests = fixtures.network.calls
          .where(
            (call) => call.endsWith('/v2/novel/detail?novel_id=$p18NovelId'),
          )
          .length;
      expect(bodyRequests, 1, reason: 'Each test must fetch its own body.');
      expect(detailRequests, 1);
      final paragraphCount = tester.widget<ParagraphView>(reader).count;
      expect(paragraphCount, greaterThan(24));
      expect(tester.state<ParagraphViewState>(reader).scrollable, isTrue);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: reader, matching: find.byType(Scrollable)),
      );
      final before = scrollable.position.pixels;
      final paragraphY = tester.getTopLeft(paragraph.first).dy;
      render.expectDecodedImages();
      render.checks.addAll({
        'bodyRequestCount': bodyRequests,
        'detailRequestCount': detailRequests,
        'paragraphCount': paragraphCount,
        'chapterVisible': '第一章',
        'bodyParagraphVisible': '清晨的河岸还很安静。',
        'scrollPixelsBefore': before,
        'paragraphYBefore': paragraphY,
      });
      await render.capture(
        '04-reader-$tone',
        state: 'Original Chinese fixture text; first paragraph; default reader paper; translation disabled; actual production fetch/parsing/layout.',
      );
      await tester.drag(reader, const Offset(0, -260));
      await render.frames(count: 12);
      expect(reader, findsOneWidget);
      expect(scrollable.position.pixels, greaterThan(before + 100));
      expect(tester.getTopLeft(paragraph.first).dy, lessThan(paragraphY - 100));
      render.checks.addAll({
        'scrollPixelsAfter': scrollable.position.pixels,
        'paragraphYAfter': tester.getTopLeft(paragraph.first).dy,
        'bodyScrollVerified': true,
      });
    });

    p18TestWidgets('P18 $tone real own profile', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(const UsersPage(id: p18UserId), mode: mode);
      expect(find.byType(ProfileSummary), findsOneWidget);
      expect(find.text('青岚 · 离线画室'), findsWidgets);
      render.expectDecodedImages();
      await render.capture(
        '05-profile-$tone',
        state: 'Synthetic own profile, statistics, background image and loaded works; no real account.',
      );
    });

    p18TestWidgets('P18 $tone real bookmarks', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(
        const Scaffold(body: BookmarkPage(id: p18UserId)),
        mode: mode,
      );
      expect(find.byType(IllustCard), findsWidgets);
      expect(
        fixtures.network.calls.any(
          (call) => call.contains('/user/bookmarks/illust'),
        ),
        isTrue,
      );
      render.expectDecodedImages();
      await render.capture(
        '06-bookmarks-$tone',
        state: 'Own public illustration bookmarks; synthetic 6-item collection; all type filter.',
      );
    });

    p18TestWidgets('P18 $tone real settings and search hit target', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(const SettingPage(), mode: mode);
      render.expectTarget(find.byTooltip('搜索设置'));
      render.expectDecodedImages();
      await render.capture(
        '07-settings-$tone',
        state: 'Synthetic signed-in account; production settings; update/board fetch disabled with fixture caches.',
      );
      await tester.tap(find.byTooltip('搜索设置'));
      await render.frames(count: 12);
      expect(find.byType(SettingSearchPage), findsOneWidget);
      await tester.enterText(find.byType(TextField), '私密收藏');
      await render.frames(count: 8);
      expect(find.text('私密收藏'), findsWidgets);
    });
  }

  for (final novel in [false, true]) {
    p18TestWidgets('P18 settings routes to ${novel ? "novels" : "manga"}', (
      tester,
      fixtures,
      render,
    ) async {
      await render.open(
        const SettingPage(),
        size: const Size(320, 480),
        scale: 2,
        mode: Brightness.dark,
      );
      final entry = find.byIcon(
        novel
            ? Icons.auto_stories_outlined
            : Icons.collections_bookmark_outlined,
      );
      await tester.scrollUntilVisible(
        entry,
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await render.frames(count: 3);
      await tester.tap(entry);
      await render.frames(count: 12);
      expect(find.byType(novel ? NovelRail : RecomMangaPage), findsOneWidget);
    });
  }

  p18TestWidgets('P18 narrow large text settings hit testing', (
    tester,
    fixtures,
    render,
  ) async {
    await render.open(
      const SettingPage(),
      size: const Size(320, 640),
      scale: 1.3,
    );
    render.expectTarget(find.byTooltip('搜索设置'));
    render.expectDecodedImages();
    await render.capture(
      '08-settings-narrow-130',
      state: '320x640 small phone, text scale 1.3; real settings.',
    );
  });

  p18TestWidgets('P18 landscape shell uses Android navigation rail', (
    tester,
    fixtures,
    render,
  ) async {
    await render.open(const AndroidHelloPage(), size: const Size(892, 412));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -230),
    );
    await render.frames(count: 8);
    expect(find.byType(IllustCard), findsWidgets);
    expect(tester.getTopLeft(find.byType(IllustCard).first).dy, lessThan(200));
    render.expectDecodedImages();
    render.checks['feedScrolledToShowArtwork'] = true;
    await render.capture(
      '09-shell-landscape',
      state: '892x412 landscape; real Android rail, not Fluent desktop; feed scrolled past the empty synthetic spotlight section so loaded artwork is visible.',
    );
  });
}
