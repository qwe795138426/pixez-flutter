import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/models/novel_viewer_persist.dart';
import 'package:pixez/page/novel/viewer/paragraph_view.dart';

const railKey = ValueKey('novel.android.scrollbar');

/// Match the novel host's Padding(20) → SelectionArea → GestureDetector
/// → Text.rich arrangement, using only synthetic rows.
Widget page(
  GlobalKey<ParagraphViewState> key, {
  int count = 150,
  NovelPosition? initial,
  bool immersive = true,
  double rowHeightFactor = 1,
  VoidCallback? onTap,
  ValueChanged<String>? onSelection,
  ValueChanged<NovelPosition>? onSettled,
}) => MaterialApp(
  home: StatefulBuilder(
    builder: (context, update) {
      void toggle() {
        onTap?.call();
        update(() => immersive = !immersive);
      }

      return Scaffold(
        appBar: immersive ? null : AppBar(title: const Text('Reader')),
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: toggle,
          child: ParagraphView(
            key: key,
            initial: initial ?? NovelPosition(0),
            count: count,
            builder: (_, row) => SizedBox(
              height: (50.0 + (row % 5) * 10.0) * rowHeightFactor,
              child: onSelection == null
                  ? Text('row $row')
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: SelectionArea(
                        key: ValueKey('novel-row-$row'),
                        onSelectionChanged: (value) =>
                            onSelection(value?.plainText ?? ''),
                        child: GestureDetector(
                          onTap: toggle,
                          child: Text.rich(
                            TextSpan(text: 'row $row alpha bravo charlie delta'),
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ),
                    ),
            ),
            onProgress: (position, _, settled) {
              if (settled) onSettled?.call(position);
            },
          ),
        ),
      );
    },
  ),
);

Finder get rail => find.byKey(railKey);
Finder get viewport => find.byType(CustomScrollView);

ScrollbarPainter painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(
      find.descendant(of: rail, matching: find.byType(CustomPaint)),
    )
    .map((widget) => widget.foregroundPainter)
    .whereType<ScrollbarPainter>()
    .single;

ScrollController controller(WidgetTester tester) =>
    tester.widget<CustomScrollView>(viewport).controller!;

Future<TestGesture> revealRail(WidgetTester tester) async {
  final area = tester.getRect(viewport);
  final gesture = await tester.startGesture(
    Offset(area.right - 5, area.center.dy),
  );
  // The first motion crosses touch slop; default DragStartBehavior.start
  // can consume that motion. The second must actually advance the viewport.
  await gesture.moveBy(const Offset(0, -35));
  await tester.pump(const Duration(milliseconds: 16));
  await gesture.moveBy(const Offset(0, -120));
  // A ticker's first frame fixes its start timestamp. Pump that frame before
  // advancing fake time, otherwise the 250ms frame itself can still be t=0.
  await tester.pump();
  expect(controller(tester).offset, greaterThan(0));
  expect(painter(tester).fadeoutOpacityAnimation.status,
      isNot(AnimationStatus.dismissed),
      reason: 'a real scroll update must start the fade-in');
  await tester.pump(const Duration(milliseconds: 250));
  expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
  return gesture;
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('edge scrolls, visible thumb does not steal tap, and fades', (tester) async {
    final key = GlobalKey<ParagraphViewState>();
    var taps = 0;
    await tester.pumpWidget(page(key, onTap: () => taps++));
    await tester.pumpAndSettle();
    final bar = tester.widget<RawScrollbar>(rail);
    final c = controller(tester);
    expect(bar.controller, same(c));
    expect(bar.interactive, isFalse);
    expect(bar.trackVisibility, isFalse);
    expect(bar.thumbVisibility, isFalse);
    expect(bar.scrollbarOrientation, ScrollbarOrientation.right);
    expect(painter(tester).fadeoutOpacityAnimation.value, 0);

    final gesture = await revealRail(tester);
    // Hold until the drag velocity decays so the next tap cannot merely
    // stop a ballistic scroll rather than exercise the immersion toggle.
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 16));
    expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
    final before = c.offset;
    final edge = tester.getRect(viewport);
    await tester.tapAt(Offset(edge.right - 5, edge.center.dy));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.byType(AppBar), findsOneWidget);
    expect(controller(tester), same(c));
    expect(c.offset, closeTo(before, .01));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(painter(tester).fadeoutOpacityAnimation.value, 0);
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('short chapter has no scroll rail while overscrolled', (tester) async {
    final key = GlobalKey<ParagraphViewState>();
    await tester.pumpWidget(page(key, count: 1));
    await tester.pumpAndSettle();
    expect(key.currentState!.scrollable, isFalse);
    await tester.drag(viewport, const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 300));
    expect(painter(tester).fadeoutOpacityAnimation.value, 0);
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('chapter reopen at an existing row survives reflow', (tester) async {
    var key = GlobalKey<ParagraphViewState>();
    NovelPosition? saved;
    await tester.pumpWidget(page(key, onSettled: (position) => saved = position));
    await tester.pumpAndSettle();
    key.currentState!.jump(60, within: .4);
    await tester.pumpAndSettle();
    expect(saved?.row, 60);
    expect(saved?.within, closeTo(.4, .02));
    expect(controller(tester).position.minScrollExtent, lessThan(0));
    expect(tester.widget<RawScrollbar>(rail).controller, same(controller(tester)));
    final anchor = saved!;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    key = GlobalKey<ParagraphViewState>();
    saved = null;
    await tester.pumpWidget(page(key,
      initial: anchor,
      rowHeightFactor: 1.6,
      immersive: false,
      onSettled: (position) => saved = position,
    ));
    await tester.pumpAndSettle();
    expect(saved?.row, anchor.row);
    expect(saved?.within, closeTo(anchor.within, .02));
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('visible rail does not steal near-edge SelectionArea long press and drag', (tester) async {
    final key = GlobalKey<ParagraphViewState>();
    String selected = '';
    var taps = 0;
    await tester.pumpWidget(page(
      key,
      onSelection: (value) => selected = value,
      onTap: () => taps++,
    ));
    await tester.pumpAndSettle();
    final reveal = await revealRail(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await reveal.up();
    await tester.pump(const Duration(milliseconds: 16));
    expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
    final visible = tester.getRect(viewport);
    final row = find.byType(SelectionArea).evaluate().firstWhere((element) {
      final object = element.findRenderObject()! as RenderBox;
      final top = object.localToGlobal(Offset.zero).dy;
      return top >= visible.top + 80 &&
          top + object.size.height <= visible.bottom - 80;
    });
    final text = find.descendant(
      of: find.byWidget(row.widget),
      matching: find.byType(Text),
    );
    final box = tester.getRect(text);
    final before = controller(tester).offset;
    // The actual text ends just inside the reader's 20dp side margin.
    final start = Offset(box.right - 6, box.top + 8);
    final select = await tester.startGesture(start);
    // Verify that the thumb really is visible when the long press begins.
    expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 550));
    expect(selected, isNotEmpty);
    final word = selected;
    await select.moveBy(const Offset(-90, 0));
    await tester.pump(const Duration(milliseconds: 50));
    expect(selected, isNot(equals(word)));
    expect(selected.length, greaterThan(word.length));
    await select.up();
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(find.byType(AppBar), findsNothing);
    expect(controller(tester).offset, closeTo(before, .01));
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('desktop does not add the mobile rail', (tester) async {
    await tester.pumpWidget(page(GlobalKey<ParagraphViewState>()));
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
