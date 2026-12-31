import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/illust.dart' show Illusts;
import 'package:pixez/page/picture/illust_about_store.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/picture/illust_row_page.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/user_setting.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

class _Saves extends Fake implements SaveStore {
  final ids = <int>[];
  @override
  Future<void> saveImage(Illusts art, {int? index, bool redo = false}) async {
    ids.add(art.id);
  }
}

void main() {
  setUpAll(P18Fixtures.initialize);

  test('related grid: old, malformed and stored preferences survive real initialization', () async {
    final prefs = await Prefer.getInstance();
    const key = UserSetting.RELATED_COLUMNS_KEY;
    await prefs.clear();
    Future<int> restored() async {
      final c = ProviderContainer();
      try {
        expect(c.read(userSettingProvider).relatedColumns, 3);
        await c.read(userSettingProvider.notifier).init();
        return c.read(userSettingProvider).relatedColumns;
      } finally {
        c.dispose();
      }
    }

    expect(await restored(), 3);
    expect(prefs.containsKey(key), isFalse);
    await prefs.setString(key, '2');
    expect(await restored(), 3);
    await prefs.setInt(key, 4);
    expect(await restored(), 3);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final settings = c.read(userSettingProvider.notifier);
    await settings.init();
    await settings.setRelatedColumns(2);
    expect(await restored(), 2);
    await settings.setRelatedColumns(3);
    expect(await restored(), 3);
    await settings.setRelatedColumns(-1);
    expect(prefs.getInt(key), 3);
  });

  for (final split in [false, true]) {
    p18TestWidgets(
      'related grid: split=$split keeps identity through resize and pagination',
      (tester, fixtures, render) async {
        const id = 180101;
        const first = 180111;
        final pages = <int>[];
        final saves = _Saves();
        fixtures.overrides.add(saveStoreProvider.overrideWithValue(saves));
        String square(int i) => '$p18ImageHost/square-$i.png';
        Map<String, dynamic> work(int i) {
          fixtures.images.images[square(i)] =
              fixtures.images.images['$p18ImageHost/art-${i % 6}.png']!;
          return p18Work(i + 10)
            ..['image_urls'] = {
              'square_medium': square(i),
              'medium': '$p18ImageHost/not-medium-$i.png',
              'large': '$p18ImageHost/not-large-$i.png',
            };
        }

        fixtures.network.routes.add((request) {
          final uri = request.uri;
          if (uri.path != '/v2/illust/related' ||
              uri.queryParameters['illust_id'] != '$id')
            return null;
          final offset = int.parse(uri.queryParameters['offset'] ?? '0');
          pages.add(offset);
          return {
            'illusts': [
              for (int i = offset; i < (offset == 0 ? 7 : 12); i++) work(i),
            ],
            'next_url': offset == 0
                ? 'https://p18-api.invalid/v2/illust/related?illust_id=$id&offset=7'
                : null,
          };
        });
        const portrait = Size(320, 568);
        const landscape = Size(568, 320);
        await render.open(
          const IllustLightingPage(id: id),
          size: split ? landscape : portrait,
          scale: 1.5,
        );
        final detail = find.byType(IllustLightingPage);
        final c = ProviderScope.containerOf(
          tester.element(detail),
          listen: false,
        );
        final settings = c.read(userSettingProvider.notifier);
        final about = illustAboutStoreProvider(id);
        // The grid starts below the fold. Only use the offscreen sliver to
        // locate its scroll position; all tile assertions require visible rows.
        final grid = find.byKey(
          const ValueKey(('related-grid', id)),
          skipOffstage: false,
        );
        Finder tile(int i) => find.byKey(ValueKey(('related', first + i, i)));
        Future<void> reveal() async {
          await render.waitFor(grid);
          final position = Scrollable.of(tester.element(grid)).position;
          position.jumpTo(position.maxScrollExtent);
          await render.frames(count: 8);
          await render.waitFor(tile(0));
          await Scrollable.ensureVisible(
            tester.element(tile(0)),
            alignment: .4,
          );
          await render.frames(count: 4);
        }

        void check(int columns) {
          final width = tester
              .renderObject<RenderSliver>(grid)
              .constraints
              .crossAxisExtent;
          final box = tester.getRect(tile(0));
          expect(box.width, closeTo(width / columns, .01));
          expect(box.height, closeTo(box.width, .01));
          expect(
            tester.getTopLeft(tile(columns - 1)).dy,
            closeTo(box.top, .01),
          );
          expect(tester.getTopLeft(tile(columns)).dy, closeTo(box.bottom, .01));
          final thumb = tester.widget<PixivImage>(
            find.descendant(of: tile(0), matching: find.byType(PixivImage)),
          );
          expect(thumb.url, square(0));
          expect(thumb.enableMemoryCache, isFalse);
          render.expectNoOverflowOrException();
        }

        await reveal();
        expect(pages, [0]);
        expect(c.read(about).illusts, hasLength(7));
        check(3);
        final original = tester.element(tile(0));
        await settings.setCrossCount(4);
        await settings.setHCrossCount(2);
        await settings.setCrossAdapt(true);
        await render.frames(count: 3);
        check(3);
        await settings.setRelatedColumns(2);
        await render.frames(count: 4);
        check(2);
        expect(tester.element(tile(0)), same(original));
        expect(pages, [0]);
        await settings.setLongPressSaveConfirm(true);
        await render.frames(count: 2);
        await tester.longPress(tile(0).hitTestable());
        await render.frames(count: 10);
        if (split) {
          expect(saves.ids, [first]);
        } else {
          expect(find.byType(AlertDialog), findsOneWidget);
          await tester.tap(find.text('取消'));
          await render.frames(count: 8);
          expect(saves.ids, isEmpty);
        }
        final refresh = tester.widget<EasyRefresh>(
          find.ancestor(of: grid, matching: find.byType(EasyRefresh)).first,
        );
        refresh.onLoad!();
        expect(c.read(about.notifier).fetching, isTrue);
        await settings.setRelatedColumns(3);
        await render.frames(count: 8);
        check(3);
        expect(tester.element(tile(0)), same(original));
        expect(pages, [0, 7]);
        expect(
          c.read(about).illusts.map((art) => art.id),
          List.generate(12, (i) => first + i),
        );
        await settings.setRelatedColumns(2);
        await render.frames(count: 4);
        final position = Scrollable.of(tester.element(grid)).position;
        position.jumpTo(position.maxScrollExtent);
        await render.frames(count: 6);
        final last = tester.getRect(tile(11));
        final bookmark = tester.getRect(find.byType(FloatingActionButton));
        expect(
          last.bottom,
          lessThanOrEqualTo(bookmark.top),
          reason: 'Last thumbnail $last must clear the bookmark $bookmark',
        );
        expect(tile(11).hitTestable(), findsOneWidget);
        expect(fixtures.images.calls, contains(square(11)));
        tester.view.physicalSize = split ? portrait : landscape;
        await render.frames(count: 12);
        expect(
          find.byType(split ? IllustVerticalPage : IllustRowPage),
          findsOneWidget,
        );
        expect(c.read(about).illusts, hasLength(12));
        expect(pages, [0, 7]);
        expect(
          (tester.widget<SliverGrid>(grid).gridDelegate
                  as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount,
          2,
        );
        expect(c.read(userSettingProvider).crossCount, 4);
        expect(c.read(userSettingProvider).hCrossCount, 2);
        expect(c.read(userSettingProvider).crossAdapt, isTrue);
        expect(
          fixtures.images.calls.where((url) => url.contains('/not-')),
          isEmpty,
        );
      },
    );
  }
}
