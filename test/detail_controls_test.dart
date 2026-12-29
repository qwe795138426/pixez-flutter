import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/detail_jump_button.dart';
import 'package:pixez/page/picture/artwork_chrome.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/translation/manga_reader_translation.dart';

import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/artwork_peek.dart';

import 'support/personal_18_fixtures.dart';

void main() {
  testWidgets('small drag previews credits without covering real details', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final anchor = GlobalKey();
    final art = Illusts.fromJson(p18Work(0));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ArtworkPeek(
            art: art,
            anchor: anchor,
            child: CustomScrollView(
              controller: controller,
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: 1500)),
                SliverToBoxAdapter(child: SizedBox.shrink(key: anchor)),
                const SliverToBoxAdapter(child: SizedBox(height: 900)),
              ],
            ),
          ),
        ),
      ),
    );
    final view = find.byType(CustomScrollView);
    Future<void> settle() async {
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
    }

    expect(find.text(art.title), findsNothing);
    await tester.drag(view, const Offset(0, -32));
    await settle();
    expect(find.text(art.title), findsNothing);
    await tester.drag(view, const Offset(0, -250));
    await settle();
    expect(find.text(art.title), findsNothing);
    await tester.fling(view, const Offset(0, -80), 900);
    await settle();
    expect(find.text(art.title), findsNothing);
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.drag(view, const Offset(0, -80));
    await settle();
    expect(find.text(art.title), findsOneWidget);
    await tester.drag(view, const Offset(0, -80));
    await settle();
    expect(
      find.text(art.title),
      findsNothing,
      reason: 'forward reading should dismiss the peek',
    );
    await tester.drag(view, const Offset(0, -80));
    await settle();
    expect(
      find.text(art.title),
      findsNothing,
      reason: 'short advances must not re-trigger it',
    );
    controller.jumpTo(500);
    await tester.pumpAndSettle();
    await tester.drag(view, const Offset(0, 80));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text(art.title), findsNothing);
    final hold = await tester.startGesture(tester.getCenter(view));
    await settle();
    await hold.up();
    expect(find.text(art.title), findsNothing);
    final gesture = await tester.startGesture(tester.getCenter(view));
    await gesture.moveBy(const Offset(0, 22));
    await gesture.moveBy(const Offset(0, 55));
    await settle();
    expect(find.text(art.title), findsNothing);
    await gesture.up();
    await settle();
    expect(find.text(art.title), findsOneWidget);
    expect(find.text(art.user.name), findsOneWidget);
    expect(find.textContaining('#${art.tags.first.name}'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text(art.title), findsNothing);
    controller.jumpTo(1200);
    await tester.pumpAndSettle();
    await tester.drag(view, const Offset(0, -65));
    await settle();
    expect(find.text(art.title), findsNothing);
  });
  for (final restored in [false, true]) {
    testWidgets('detail and back to first image, restored=$restored', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final anchor = GlobalKey();
      final center = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: Stack(
              children: [
                CustomScrollView(
                  controller: controller,
                  center: restored ? center : null,
                  slivers: [
                    if (restored)
                      const SliverToBoxAdapter(child: SizedBox(height: 950)),
                    SliverToBoxAdapter(
                      key: center,
                      child: const SizedBox(height: 1600),
                    ),
                    SliverToBoxAdapter(child: SizedBox.shrink(key: anchor)),
                    const SliverToBoxAdapter(child: SizedBox(height: 1200)),
                  ],
                ),
                DetailJumpButton(
                  anchorKey: anchor,
                  scrollController: controller,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      controller.jumpTo(1200);
      await tester.pumpAndSettle();
      expect(
        controller.offset,
        1200,
        reason: 'interrupted jumps must not realign',
      );
      expect(
        find.byIcon(Icons.expand_more),
        findsOneWidget,
        reason: 'a partial title should still jump down',
      );
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(anchor, skipOffstage: false)).dy,
        closeTo(72, 1),
      );
      expect(find.byTooltip('Back to top'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.expand_less));
      await tester.pumpAndSettle();
      expect(controller.offset, restored ? -950 : 0);
      expect(find.byIcon(Icons.expand_more), findsOneWidget);
    });
  }

  testWidgets(
    'nested translation surface has concentric corners and a 48dp target',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArtworkChrome(
              actions: [
                MangaTranslateButton(inToolbar: true, onPressed: () {}),
                const SizedBox.square(dimension: 48),
              ],
            ),
          ),
        ),
      );
      final label = find.text('翻译本页');
      final surfaces = find
          .ancestor(of: label, matching: find.byType(Material))
          .evaluate()
          .where((e) => (e.widget as Material).shape is RoundedRectangleBorder)
          .toList();
      expect(surfaces.length, greaterThanOrEqualTo(2));
      final inner = tester.getRect(find.byWidget(surfaces.first.widget));
      final outer = tester.getRect(find.byWidget(surfaces[1].widget));
      expect(inner.left - outer.left, 4);
      expect(inner.top - outer.top, 4);
      expect(inner.bottom, outer.bottom - 4);
      expect(
        tester.getSize(find.byType(MangaTranslateButton)).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        (surfaces.first.widget as Material).shape,
        ArtworkChrome.actionShape,
      );
    },
  );
}
