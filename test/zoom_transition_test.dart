import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/zoom/zoom_transition.dart';

void main() {
  testWidgets('zoom uses the tapped page and keeps its frame through loading', (
    tester,
  ) async {
    final first = (await tester.runAsync(
      () => createTestImage(width: 100, height: 100),
    ))!;
    final second = (await tester.runAsync(
      () => createTestImage(width: 100, height: 200),
    ))!;
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    ZoomPreview? captured;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: ListView.builder(
            itemCount: 2,
            itemBuilder: (_, i) => Builder(
              builder: (context) => GestureDetector(
                onTap: () => openZoom(context, (preview) {
                  captured = preview;
                  return ColoredBox(
                    color: Colors.black,
                    child: preview!.frame(),
                  );
                }),
                child: RawImage(
                  image: i == 0 ? first : second,
                  height: i == 0 ? 100 : 200,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final target = find.byType(RawImage).last;
    final bounds = Alignment.center.inscribe(
      const Size(100, 200),
      tester.getRect(target),
    );
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(captured!.bounds, bounds);
    expect(captured!.image.isCloneOf(second), isTrue);
    expect(
      captured!.destination(const Size(800, 600)),
      const Rect.fromLTWH(250, 0, 300, 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsNWidgets(2));
    expect(captured!.image.debugDisposed, isTrue);
    expect(second.debugDisposed, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
