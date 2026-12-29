import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/spotlight_card.dart';
import 'package:pixez/er/illust_cacher.dart';
import 'package:pixez/page/picture/picture_list_page.dart';
import 'package:pixez/page/watchlist/watchlist.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/Init/guide_page.dart';
import 'package:pixez/page/Init/init_page.dart';
import 'package:pixez/page/hello/android_hello_page.dart';
import 'package:pixez/page/hello/gallery_deck.dart';
import 'package:pixez/page/hello/new/new_page.dart';
import 'package:pixez/page/hello/ranking/rank_page.dart';
import 'package:pixez/page/hello/recom/recom_manga_page.dart';
import 'package:pixez/page/hello/recom/recom_spotlight_page.dart';
import 'package:pixez/page/network/network_page.dart';
import 'package:pixez/page/novel/component/novel_bookmark_button.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';
import 'package:pixez/store/top_store.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/page/reading_shelf_page.dart';
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/page/splash/splash_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

const _frame = Duration(milliseconds: 16);

int _requests(P18Fixtures f, String endpoint) => f.network.calls
    .where((call) => Uri.parse(call.substring(4)).path == endpoint)
    .length;

void _manyWorks(P18Fixtures f) {
  f.network.routes.add((r) {
    if (r.method == 'GET' &&
        [
          '/v1/illust/recommended',
          '/v1/manga/recommended',
        ].contains(r.uri.path) &&
        r.uri.query == 'filter=for_ios&include_ranking_label=true') {
      return {'illusts': List.generate(24, p18Work), 'next_url': null};
    }
    return null;
  });
}

ScrollPosition _workScroll(WidgetTester tester) {
  final card = find.byType(IllustCard).first;
  return Scrollable.of(tester.element(card)).position;
}

Future<void> _backEvent(
  WidgetTester tester,
  String method, [
  double? progress,
]) async {
  final message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(
      method,
      progress == null
          ? null
          : {
              'touchOffset': [8.0 + 80 * progress, 240.0],
              'progress': progress,
              'swipeEdge': 0,
            },
    ),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    message,
    (_) {},
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await P18Fixtures.initialize();
    await P18Rendering.loadFonts();
  });

  p18TestWidgets(
    'direct destinations request only on first visit; retain selected category and pixels; reselect affects it alone',
    (tester, f, render) async {
      _manyWorks(f);
      await Prefer.setStringList('mode_list', ['day', 'week']);
      await render.open(const AndroidHelloPage(), size: const Size(390, 650));
      expect(_requests(f, '/v1/illust/recommended'), 1);
      expect(_requests(f, '/v1/user/recommended'), 1);
      expect(_requests(f, '/v1/spotlight/articles'), 1);
      expect(_requests(f, '/v1/manga/recommended'), 0);
      expect(
        tester.getTopLeft(find.byType(IllustCard).first).dy,
        lessThan(150),
        reason: 'Empty editorials must not push pictures down.',
      );
      final art = _workScroll(tester)..jumpTo(470);
      await render.frames(count: 3);
      expect(art.pixels, 470);
      await tester.tap(find.text('漫画'));
      await render.frames(count: 12);
      final manga = _workScroll(tester)..jumpTo(340);
      await render.frames(count: 3);
      expect(manga, isNot(same(art)));
      expect(Prefer.getInt('discovery.tab'), 1);
      expect(_requests(f, '/v1/manga/recommended'), 1);
      expect(_requests(f, '/v1/novel/recommended'), 0);

      Finder dest(int i) => find.byType(NavigationDestination).at(i);
      await tester.tap(dest(3));
      await tester.pump();
      final search = find.byType(SearchPage);
      final x = tester.getTopLeft(search).dx;
      for (var i = 0; i < 22; i++) {
        await tester.pump(_frame);
        expect(tester.getTopLeft(search).dx, x);
        expect(find.byType(RankPage, skipOffstage: false), findsNothing);
        expect(find.byType(NewPage, skipOffstage: false), findsNothing);
      }
      expect(_requests(f, '/v1/trending-tags/illust'), 1);
      expect(_requests(f, '/v1/illust/ranking'), 0);
      expect(_requests(f, '/v2/illust/follow'), 0);
      expect(find.byType(SearchSuggestionPage), findsNothing);
      final searchState = tester.state(search);
      await tester.tap(dest(0));
      await render.frames(count: 10);
      expect(find.byType(RecomMangaPage), findsOneWidget);
      expect(_workScroll(tester), same(manga));
      expect(manga.pixels, 340);
      await tester.tap(dest(0));
      await render.frames(count: 10);
      expect(manga.pixels, 0);
      expect(art.pixels, 470);
      expect(_requests(f, '/v1/illust/recommended'), 1);
      expect(_requests(f, '/v1/manga/recommended'), 1);
      expect(find.byType(SearchSuggestionPage), findsNothing);
      await tester.tap(dest(3));
      await render.frames(count: 10);
      expect(tester.state(search), same(searchState));
      expect(_requests(f, '/v1/trending-tags/illust'), 1);
      await tester.tap(dest(3));
      await render.frames(count: 10);
      expect(find.byType(SearchSuggestionPage), findsOneWidget);
      expect(_requests(f, '/v1/trending-tags/illust'), 1);
    },
  );

  p18TestWidgets(
    'artwork leads populated editorials; live column preferences, save cancel and the detail Hero use the same thumbnail',
    (tester, f, render) async {
      f.network.routes.add((r) {
        if (r.method == 'GET' &&
            r.uri.path == '/v1/spotlight/articles' &&
            r.uri.query == 'filter=for_android&category=all') {
          return {
            'spotlight_articles': [
              {
                'id': 7,
                'title': '庭院笔记',
                'pure_title': '第七期',
                'thumbnail': '$p18ImageHost/art-4.png',
                'article_url': 'https://p18-editorial.invalid/7',
                'publish_date': '2026-12-01',
              },
            ],
            'next_url': null,
          };
        }
        return null;
      });
      await render.open(const AndroidHelloPage(), size: const Size(390, 690));
      final first = find.byType(IllustCard).first;
      final ctx = tester.element(first);
      final prefs = ProviderScope.containerOf(
        ctx,
        listen: false,
      ).read(userSettingProvider.notifier);
      final labels = I18n.of(ctx);
      final columnWidth = tester.getSize(first).width;
      expect(
        tester.getTopLeft(first).dy,
        lessThan(tester.getTopLeft(find.byType(SpotlightCard).first).dy),
      );
      await prefs.setCrossCount(3);
      await tester.pump();
      expect(tester.getSize(first).width, closeTo(columnWidth * 2 / 3, 1));
      expect(_requests(f, '/v1/illust/recommended'), 1);
      final card = tester.widget<IllustCard>(first);
      expect(find.text(card.illusts.title), findsNothing);
      expect(find.text(card.illusts.user.name), findsNothing);
      expect(
        find.bySemanticsLabel(
          '${card.illusts.title}, ${card.illusts.user.name}',
        ),
        findsOneWidget,
      );
      final hero = tester.widget<Hero>(
        find.descendant(of: first, matching: find.byType(Hero)),
      );
      final thumbnail = hero.child as PixivImage;
      expect(thumbnail.cacheHeaderData!.key, hero.tag);
      expect(thumbnail.cacheHeaderData!.quality, IllustQuality.medium);
      expect(thumbnail.decodeWidth! % 64, 0);
      expect(thumbnail.fit, BoxFit.fitWidth);
      expect(thumbnail.fade, isFalse);
      await prefs.setLongPressSaveConfirm(true);
      await tester.pump();
      await tester.longPress(first);
      await render.frames(count: 8);
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text(card.illusts.title)),
        findsOneWidget,
      );
      await tester.tap(find.text(labels.cancel));
      await render.frames(count: 8);
      expect(find.byType(PictureListPage), findsNothing);
      final tapped = tester.widget<IllustCard>(first);
      await tester.tap(first);
      await render.frames(count: 12);
      final detail = tester.widget<PictureListPage>(
        find.byType(PictureListPage),
      );
      expect(detail.heroString, hero.tag);
      expect(detail.illusts.id, card.illusts.id);
      expect(detail.lightingStoreTag, card.lightingStoreTag);
      expect(detail.illustsList, same(tapped.illustsList));
    },
  );

  p18TestWidgets(
    'rail jumps directly; reduced motion swaps and rotates the same live viewport',
    (tester, f, render) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await render.open(
        const AndroidHelloPage(),
        size: const Size(736, 368),
        mode: Brightness.dark,
        amoled: true,
      );
      final artState = tester.state(find.byType(RecomSpolightPage));
      final rail = find.byType(NavigationRail);
      expect(rail, findsOneWidget);
      expect(
        Theme.of(tester.element(rail)).scaffoldBackgroundColor,
        Colors.black,
      );
      final strings = I18n.of(tester.element(rail));
      await tester.tap(
        find
            .descendant(of: rail, matching: find.byIcon(Icons.search_rounded))
            .first,
      );
      await tester.pump();
      expect(find.byType(SearchPage), findsOneWidget);
      expect(find.byType(RecomSpolightPage), findsNothing);
      expect(find.byType(RankPage, skipOffstage: false), findsNothing);
      expect(find.byType(NewPage, skipOffstage: false), findsNothing);
      // Rotation must not replace a visited deck with a fresh portrait instance.
      tester.view.physicalSize = const Size(368, 736);
      await tester.pump();
      final home = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(strings.home),
      );
      await tester.tap(home);
      await tester.pump();
      expect(tester.state(find.byType(RecomSpolightPage)), same(artState));
      expect(find.byType(SearchPage), findsNothing);
      expect(_requests(f, '/v1/illust/recommended'), 1);
    },
  );

  p18TestWidgets(
    'ranking swipe, editor cancel, calendar and immersive chrome operate on the actual visible mode',
    (tester, f, render) async {
      await Prefer.setStringList('mode_list', ['day', 'week']);
      f.network.routes.add((r) {
        final q = r.uri.queryParameters;
        if (r.method == 'GET' &&
            r.uri.path == '/v1/illust/ranking' &&
            q['filter'] == 'for_android' &&
            (q['mode'] == 'day' || q['mode'] == 'week') &&
            q.keys.every(['filter', 'mode', 'date'].contains)) {
          return {'illusts': List.generate(24, p18Work), 'next_url': null};
        }
        return null;
      });
      await render.open(const AndroidHelloPage(), size: const Size(368, 620));
      await tester.tap(find.byType(NavigationDestination).at(1));
      await render.frames(count: 14);
      final labels = I18n.of(tester.element(find.byType(RankPage)));
      expect(_requests(f, '/v1/illust/ranking'), 1);
      final daily = _workScroll(tester)..jumpTo(370);
      await tester.pump();
      await tester.drag(find.byType(TabBarView), const Offset(-340, 0));
      await render.frames(count: 14);
      final weekly = _workScroll(tester)..jumpTo(260);
      expect(weekly, isNot(same(daily)));
      expect(_requests(f, '/v1/illust/ranking'), 2);
      await tester.tap(find.byType(NavigationDestination).at(1));
      await render.frames(count: 10);
      expect(weekly.pixels, 0);
      expect(daily.pixels, 370);
      weekly.jumpTo(160);
      await tester.pump();
      await tester.tap(find.byTooltip(labels.choice_you_like));
      await render.frames(count: 10);
      await tester.tap(find.byType(FilterChip).first);
      await tester.tap(find.byTooltip(labels.cancel));
      await render.frames(count: 10);
      expect(_workScroll(tester), same(weekly));
      expect(weekly.pixels, 160);
      expect(Prefer.getStringList('mode_list'), ['day', 'week']);
      expect(_requests(f, '/v1/illust/ranking'), 2);
      await tester.tap(find.text(labels.galleryLatestRanking));
      await render.frames(count: 10);
      final picker = find.byType(DatePickerDialog);
      final ok = MaterialLocalizations.of(tester.element(picker)).okButtonLabel;
      await tester.tap(find.text(ok));
      await render.frames(count: 16);
      final datedRequests = f.network.calls.where(
        (call) => call.contains('/v1/illust/ranking') && call.contains('date='),
      );
      expect(datedRequests, hasLength(1));
      expect(datedRequests.single, contains('mode=week'));
      await tester.tap(find.byTooltip(labels.galleryEnterFullscreen));
      await render.frames(count: 16, step: _frame);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(TabBar), findsNothing);
      expect(
        find.byTooltip(labels.galleryExitFullscreen).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip(labels.galleryExitFullscreen));
      await render.frames(count: 16, step: _frame);
      expect(find.byTooltip(labels.galleryExitFullscreen), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(TabBar), findsOneWidget);
    },
  );

  p18TestWidgets(
    'activity filters take their own space; switching a subtab is not a reselect or a hidden reset',
    (tester, f, render) async {
      f.network.routes.add((r) {
        if (r.method == 'GET' &&
            r.uri.path == '/v2/illust/follow' &&
            ['restrict=all', 'restrict=private'].contains(r.uri.query)) {
          return {'illusts': List.generate(24, p18Work), 'next_url': null};
        }
        return null;
      });
      await render.open(const AndroidHelloPage(), size: const Size(360, 640));
      await tester.tap(find.byType(NavigationDestination).at(2));
      await render.frames(count: 16);
      final page = tester.element(find.byType(NewPage));
      final labels = I18n.of(page);
      final events = <String>[];
      final sub = ProviderScope.containerOf(
        page,
        listen: false,
      ).read(topStoreProvider).topStream.listen(events.add);
      try {
        final chip = find.widgetWithText(ChoiceChip, labels.private);
        await tester.tap(chip);
        await render.frames(count: 10);
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
        expect(_requests(f, '/v2/illust/follow'), 2);
        expect(
          tester.getBottomLeft(chip).dy,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byType(IllustCard).first).dy,
          ),
        );
        final scroll = _workScroll(tester)..jumpTo(300);
        await tester.pump();
        final bookmarkTab = find.widgetWithText(Tab, labels.bookmark);
        await tester.tap(bookmarkTab);
        await render.frames(count: 12);
        expect(find.byType(BookmarkPage), findsOneWidget);
        expect(events, isEmpty);
        expect(scroll.pixels, 300);
        await tester.tap(bookmarkTab);
        await tester.pump();
        expect(events, ['302']);
        await tester.tap(find.widgetWithText(Tab, labels.news));
        await render.frames(count: 12);
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
        expect(_workScroll(tester).pixels, 300);
        await tester.tap(find.byType(NavigationDestination).at(2));
        await render.frames(count: 10);
        expect(_workScroll(tester).pixels, 0);
        expect(events, ['302', '300', '301']);
      } finally {
        // A broadcast listener detaches synchronously; no transport to await.
        sub.cancel();
      }
    },
  );

  p18TestWidgets(
    'watchlist keeps its next page and active scroll position under the activity chrome',
    (tester, f, render) async {
      f.network.routes.add((r) {
        if (r.method != 'GET') return null;
        if (r.uri.path == '/v2/illust/follow' && r.uri.query == 'restrict=all')
          return {
            'illusts': [p18Work(0)],
            'next_url': null,
          };
        if (r.uri.path != '/v1/watchlist/manga' ||
            !['', 'offset=8'].contains(r.uri.query))
          return null;
        final offset = r.uri.query.isEmpty ? 0 : 8;
        return {
          'series': [
            for (var i = offset; i < offset + (offset == 0 ? 8 : 1); i++)
              {
                'id': i + 1,
                'title': '连载 · $i',
                'latest_content_id': 180101,
                'published_content_count': 3,
              },
          ],
          'next_url': offset == 0
              ? 'https://p18-api.invalid/v1/watchlist/manga?offset=8'
              : null,
        };
      });
      await render.open(const AndroidHelloPage(), size: const Size(360, 640));
      await tester.tap(find.byType(NavigationDestination).at(2));
      await render.frames(count: 12);
      final labels = I18n.of(tester.element(find.byType(NewPage)));
      await tester.tap(find.widgetWithText(Tab, labels.watchlist));
      await render.frames(count: 12);
      final scroll = find.descendant(
        of: find.byType(WatchlistPage),
        matching: find.byType(CustomScrollView),
      );
      final pos = tester.widget<CustomScrollView>(scroll).controller!.position;
      expect(find.text('连载 · 0').hitTestable(), findsOneWidget);
      expect(_requests(f, '/v1/watchlist/manga'), 1);
      pos.jumpTo(pos.maxScrollExtent);
      await tester.pump();
      await tester.drag(scroll, const Offset(0, -300));
      await render.frames(count: 18);
      expect(_requests(f, '/v1/watchlist/manga'), 2);
      expect(find.text('连载 · 8'), findsOneWidget);
      await tester.tap(find.byType(NavigationDestination).at(2));
      await render.frames(count: 8);
      expect(pos.pixels, 0);
      expect(find.text('连载 · 0').hitTestable(), findsOneWidget);
    },
  );

  p18TestWidgets(
    'remembered novel category loads alone; large-type bibliography can scroll, reselect and open tools',
    (tester, f, render) async {
      await Prefer.setInt('discovery.tab', 2);
      f.network.routes.add((r) {
        if (r.method == 'GET' &&
            r.uri.path == '/v1/novel/recommended' &&
            r.uri.query ==
                'include_privacy_policy=true&filter=for_android&include_ranking_novels=true') {
          return {
            'novels': List.generate(
              12,
              (i) => {
                ...p18Work(i, novel: true),
                'id': p18NovelId + i,
                'title': '河岸·$i',
              },
            ),
            'next_url': null,
          };
        }
        return null;
      });
      await render.open(
        const AndroidHelloPage(),
        size: const Size(320, 550),
        scale: 1.7,
      );
      expect(_requests(f, '/v1/novel/recommended'), 1);
      expect(_requests(f, '/v1/manga/recommended'), 0);
      expect(_requests(f, '/v1/illust/recommended'), 0);
      expect(find.byType(NovelBookmarkButton), findsWidgets);
      final row = find.text('河岸·0');
      expect(row.hitTestable(), findsOneWidget);
      final pos = Scrollable.of(tester.element(row)).position..jumpTo(330);
      await tester.pump();
      await tester.tap(find.byType(NavigationDestination).first);
      await render.frames(count: 10);
      expect(pos.pixels, 0);
      expect(row.hitTestable(), findsOneWidget);
      final toolbar = find.byTooltip('继续阅读');
      await tester.tap(toolbar);
      await render.frames(count: 10);
      expect(find.byType(ReadingShelfPage), findsOneWidget);
    },
  );

  for (final firstRun in [false, true]) {
    p18TestWidgets(
      'startup ${firstRun ? 'opens guide directly' : 'opens home'} with stationary geometry and no minimum dwell',
      (tester, f, render) async {
        if (firstRun) await Prefer.remove('guide_enable');
        final ready = ValueNotifier(false);
        addTearDown(ready.dispose);
        await render.open(
          ValueListenableBuilder<bool>(
            valueListenable: ready,
            builder: (_, start, _) =>
                start ? const SplashPage() : const LaunchCanvas(),
          ),
        );
        expect(f.network.calls, isEmpty);
        ready.value = true;
        await tester.pump(); // SplashPage's first frame schedules navigation immediately.
        await tester.pump(); // Navigator measures the incoming route offstage for Heroes.
        await tester.pump(); // No elapsed time.
        expect(tester.takeException(), isNull);
        final destination = find.byType(
          firstRun ? GuidePage : AndroidHelloPage,
        );
        expect(destination, findsOneWidget);
        final bounds = tester.getRect(destination);
        final route = ModalRoute.of(tester.element(destination))!;
        var last = route.animation!.value;
        expect(last, lessThan(.1));
        final fade = find
            .ancestor(of: destination, matching: find.byType(FadeTransition))
            .first;
        var visible = tester.widget<FadeTransition>(fade).opacity.value;
        final samples = <double>[];
        for (var i = 0; i < 29; i++) {
          await tester.pump(_frame);
          expect(tester.getRect(destination), bounds);
          expect(route.animation!.value, greaterThanOrEqualTo(last));
          last = route.animation!.value;
          final opacity = tester.widget<FadeTransition>(fade).opacity.value;
          expect(opacity, greaterThanOrEqualTo(visible));
          samples.add(visible = opacity);
        }
        expect(samples.where((v) => v > .08 && v < .92).length, greaterThan(5));
        expect(last, 1);
        if (firstRun) {
          expect(
            find.byType(AndroidHelloPage, skipOffstage: false),
            findsNothing,
          );
          expect(f.network.calls, isEmpty);
          final labels = I18n.of(tester.element(destination));
          await tester.tap(find.text(labels.next));
          await tester.pump();
          await tester.pump();
          final network = find.byType(NetworkPage);
          final left = tester.getTopLeft(network).dx;
          for (var i = 0; i < 22; i++) {
            await tester.pump(_frame);
            expect(tester.getTopLeft(network).dx, left);
          }
          expect(find.byType(InitPage), findsNothing);
          await tester.tap(find.byType(BackButton));
          await render.frames(count: 8);
          expect(find.byType(InitPage), findsOneWidget);
          expect(f.network.calls, isEmpty);
          await tester.tap(find.text(labels.next));
          await render.frames(count: 8);
          await tester.tap(find.text(labels.complete));
          await render.frames(count: 14);
          expect(Prefer.getBool('guide_enable'), isFalse);
          expect(find.byType(GuidePage), findsNothing);
          expect(find.byType(AndroidHelloPage), findsOneWidget);
          expect(_requests(f, '/v1/illust/recommended'), 1);
        } else {
          expect(_requests(f, '/v1/illust/recommended'), 1);
        }
      },
    );
  }

  p18TestWidgets(
    'reduced motion reaches the first guide step and its next page on the same clock tick',
    (tester, f, render) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await Prefer.remove('guide_enable');
      final ready = ValueNotifier(false);
      addTearDown(ready.dispose);
      await render.open(
        ValueListenableBuilder<bool>(
          valueListenable: ready,
          builder: (_, start, _) =>
              start ? const SplashPage() : const LaunchCanvas(),
        ),
      );
      ready.value = true;
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      final guide = find.byType(GuidePage);
      final ctx = tester.element(guide);
      expect(ModalRoute.of(ctx)!.animation!.isCompleted, isTrue);
      await tester.tap(find.text(I18n.of(ctx).next));
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
      expect(find.byType(NetworkPage), findsOneWidget);
      expect(find.byType(InitPage), findsNothing);
      expect(f.network.calls, isEmpty);
    },
  );

  p18TestWidgets(
    'a cancelled system predictive back keeps the actual reading shelf and restores the gallery on commit',
    (tester, f, render) async {
      await render.open(const AndroidHelloPage());
      final shell = tester.state(find.byType(AndroidHelloPage));
      await tester.tap(find.byTooltip('继续阅读'));
      await render.frames(count: 20);
      final shelf = find.byType(ReadingShelfPage);
      final route = ModalRoute.of(tester.element(shelf))!;
      expect(route.isCurrent, isTrue);
      final rect = tester.getRect(shelf);
      await _backEvent(tester, 'startBackGesture', .0);
      await _backEvent(tester, 'updateBackGestureProgress', .42);
      expect(route.popGestureInProgress, isTrue);
      expect(route.animation!.value, closeTo(.58, .01));
      await _backEvent(tester, 'cancelBackGesture');
      await render.frames(count: 20, step: _frame);
      expect(route.isCurrent, isTrue);
      expect(route.animation!.value, 1);
      expect(tester.getRect(shelf), rect);
      await _backEvent(tester, 'startBackGesture', .0);
      await _backEvent(tester, 'updateBackGestureProgress', .85);
      await _backEvent(tester, 'commitBackGesture');
      await render.frames(count: 36, step: _frame);
      expect(shelf, findsNothing);
      expect(tester.state(find.byType(AndroidHelloPage)), same(shell));
      expect(_requests(f, '/v1/illust/recommended'), 1);
    },
  );

  for (final initiallyVisible in [false, true]) {
    testWidgets(
      'fullscreen initial=$initiallyVisible, no invisible hit/semantics/Hero, dispose mid-flight',
      (tester) async {
        final showing = ValueNotifier(initiallyVisible);
        addTearDown(showing.dispose);
        var under = 0;
        var exits = 0;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => under++,
                  ),
                  Center(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: showing,
                      builder: (_, full, _) => AnimatedToggleFullscreenFAB(
                        isFullscreen: full,
                        toggleFullscreen: () => exits++,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        final point = tester.getCenter(find.byType(Scaffold));
        final fab = find.byType(FloatingActionButton, skipOffstage: false);
        expect(tester.widget<FloatingActionButton>(fab).heroTag, isNull);
        bool hasFabSemantics() => find.semantics
            .byPredicate(
              (n) =>
                  n.tooltip == 'Exit full screen' ||
                  n.label.contains('Exit full screen'),
            )
            .evaluate()
            .isNotEmpty;
        expect(hasFabSemantics(), initiallyVisible);
        await tester.tapAt(point);
        expect(exits, initiallyVisible ? 1 : 0);
        expect(under, initiallyVisible ? 0 : 1);
        showing.value = false;
        await tester.pump();
        for (var i = 0; i < 16; i++) {
          expect(hasFabSemantics(), isFalse);
          final before = under;
          await tester.tapAt(point);
          expect(under, before + 1);
          await tester.pump(_frame);
        }
        showing.value = true;
        await tester.pump();
        final before = under;
        expect(hasFabSemantics(), isFalse);
        await tester.tapAt(point);
        expect(under, before + 1);
        await tester.pump(const Duration(milliseconds: 90));
        expect(hasFabSemantics(), isFalse);
        await tester.pump(const Duration(milliseconds: 200));
        expect(hasFabSemantics(), isTrue);
        expect(
          tester
              .getSemantics(fab)
              .getSemanticsData()
              .hasAction(ui.SemanticsAction.tap),
          isTrue,
        );
        showing.value = false;
        await tester.pump();
        await tester.pump(_frame);
        // SingleTickerProviderStateMixin asserts if an active ticker is leaked.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
        expect(tester.binding.transientCallbackCount, 0);
      },
    );
  }

  testWidgets(
    'hidden deck never hits, speaks, ticks or competes in an artwork Hero flight',
    (tester) async {
      final index = ValueNotifier(0);
      addTearDown(index.dispose);
      final ticks = [0, 0, 0, 0];
      final taps = [0, 0, 0, 0];
      await tester.pumpWidget(
        MaterialApp(
          theme: Gallery.theme(ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: Scaffold(
            body: ValueListenableBuilder<int>(
              valueListenable: index,
              builder: (_, i, _) => GalleryDeck(
                index: i,
                itemBuilder: (_, j) =>
                    _Probe(id: j, tick: () => ticks[j]++, tap: () => taps[j]++),
              ),
            ),
          ),
        ),
      );
      await tester.pump(_frame);
      final point = tester.getCenter(find.byType(_Probe));
      await tester.tapAt(point);
      expect(taps, [1, 0, 0, 0]);
      index.value = 3;
      await tester.pump();
      final held = ticks[0];
      for (var i = 0; i < 22; i++) {
        expect(find.semantics.byLabel('probe 0'), findsNothing);
        await tester.tapAt(point);
        await tester.pump(_frame);
      }
      expect(ticks[0], held);
      expect(ticks[1], 0);
      expect(ticks[2], 0);
      expect(ticks[3], greaterThan(15));
      expect(taps[0], 1);
      expect(taps[3], greaterThan(0));
      expect(find.semantics.byLabel('probe 3'), findsOneWidget);
      final ctx = tester.element(find.byType(_Probe));
      Navigator.of(ctx).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(
            body: Center(
              child: Hero(
                tag: 'shared-frame',
                child: SizedBox.square(dimension: 112),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(_frame);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _Probe extends StatefulWidget {
  const _Probe({required this.id, required this.tick, required this.tap});
  final int id;
  final VoidCallback tick, tap;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with SingleTickerProviderStateMixin {
  late final AnimationController controller;
  void _tick() => widget.tick();
  @override
  void initState() {
    super.initState();
    controller =
        AnimationController(vsync: this, duration: const Duration(seconds: 1))
          ..addListener(_tick)
          ..repeat();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: Hero(
      tag: 'shared-frame',
      child: Semantics(
        label: 'probe ${widget.id}',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.tap,
          child: const SizedBox.square(dimension: 56),
        ),
      ),
    ),
  );
}
