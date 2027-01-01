import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/novel/viewer/novel_scroll_indicator.dart';

const railKey = ValueKey('novel.android.scrollbar');

/// Match the upstream novel reader's ListView.builder and 16dp-padded
/// SelectionArea → Text.rich normal paragraph, with no account or network.
class _ReaderFixture extends StatefulWidget {
  const _ReaderFixture({
    super.key,
    this.count = 150,
    this.initialOffset = 0,
    this.onTap,
    this.onSelection,
  });

  final int count;
  final double initialOffset;
  final VoidCallback? onTap;
  final ValueChanged<String>? onSelection;

  @override
  State<_ReaderFixture> createState() => _ReaderFixtureState();
}

class _ReaderFixtureState extends State<_ReaderFixture> {
  late final ScrollController controller = ScrollController(
    initialScrollOffset: widget.initialOffset,
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTap,
      child: NovelScrollIndicator(
        controller: controller,
        child: ListView.builder(
          padding: EdgeInsets.zero,
          controller: controller,
          itemCount: widget.count,
          itemBuilder: (context, row) => SizedBox(
            height: 50.0 + (row % 5) * 10.0,
            child: widget.onSelection == null
                ? Text('row $row')
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SelectionArea(
                      key: ValueKey('novel-row-$row'),
                      onSelectionChanged: (value) =>
                          widget.onSelection!(value?.plainText ?? ''),
                      child: Text.rich(
                        TextSpan(text: 'row $row alpha bravo charlie delta'),
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
}

Finder get rail => find.byKey(railKey);
Finder get viewport => find.byType(ListView);

ScrollbarPainter painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(
      find.descendant(of: rail, matching: find.byType(CustomPaint)),
    )
    .map((widget) => widget.foregroundPainter)
    .whereType<ScrollbarPainter>()
    .single;

ScrollController controller(WidgetTester tester) =>
    tester.widget<ListView>(viewport).controller!;

Future<TestGesture> revealRail(WidgetTester tester) async {
  final area = tester.getRect(viewport);
  final gesture = await tester.startGesture(
    Offset(area.right - 5, area.center.dy),
  );
  await gesture.moveBy(const Offset(0, -35));
  await tester.pump(const Duration(milliseconds: 16));
  await gesture.moveBy(const Offset(0, -120));
  // Establish the ticker's first frame before advancing the fake clock.
  await tester.pump();
  expect(controller(tester).offset, greaterThan(0));
  expect(
    painter(tester).fadeoutOpacityAnimation.status,
    isNot(AnimationStatus.dismissed),
  );
  await tester.pump(const Duration(milliseconds: 250));
  expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
  return gesture;
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('edge scrolls, visible indicator does not steal tap, and fades', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: _ReaderFixture(onTap: () => taps++),
    ));
    await tester.pumpAndSettle();
    final bar = tester.widget<RawScrollbar>(rail);
    final c = controller(tester);
    expect(bar.controller, same(c));
    expect(bar.interactive, isFalse);
    expect(bar.trackVisibility, isFalse);
    expect(bar.thumbVisibility, isFalse);
    expect(bar.scrollbarOrientation, ScrollbarOrientation.right);
    expect(painter(tester).fadeoutOpacityAnimation.value, 0);

    final drag = await revealRail(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pump(const Duration(milliseconds: 16));
    expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
    final before = c.offset;
    final edge = tester.getRect(viewport);
    await tester.tapAt(Offset(edge.right - 5, edge.center.dy));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(c.offset, closeTo(before, .01));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(painter(tester).fadeoutOpacityAnimation.value, 0);
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('short novel stays hidden while overscrolled', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: _ReaderFixture(count: 1)),
    );
    await tester.pumpAndSettle();
    expect(controller(tester).position.maxScrollExtent, 0);
    await tester.drag(viewport, const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 300));
    expect(painter(tester).fadeoutOpacityAnimation.value, 0);
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('reader keeps its saved pixel position on reopen', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: _ReaderFixture(initialOffset: 300)),
    );
    await tester.pumpAndSettle();
    final c = controller(tester);
    expect(c.offset, closeTo(300, .01));
    expect(tester.widget<RawScrollbar>(rail).controller, same(c));
    final drag = await revealRail(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
    await tester.pumpAndSettle();
    final saved = c.offset;
    expect(saved, greaterThan(300));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(
      home: _ReaderFixture(initialOffset: saved),
    ));
    await tester.pumpAndSettle();
    expect(controller(tester).offset, closeTo(saved, .01));
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('visible indicator preserves near-edge text selection', (
    tester,
  ) async {
    String selected = '';
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: _ReaderFixture(
        onSelection: (value) => selected = value,
        onTap: () => taps++,
      ),
    ));
    await tester.pumpAndSettle();
    final drag = await revealRail(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await drag.up();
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
    final select = await tester.startGesture(
      Offset(box.right - 6, box.top + 8),
    );
    expect(painter(tester).fadeoutOpacityAnimation.value, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 550));
    expect(selected, isNotEmpty);
    final word = selected;
    await select.moveBy(const Offset(-90, 0));
    await tester.pump(const Duration(milliseconds: 50));
    expect(selected.length, greaterThan(word.length));
    await select.up();
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(controller(tester).offset, closeTo(before, .01));
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets('desktop does not add the mobile indicator', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _ReaderFixture()));
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
