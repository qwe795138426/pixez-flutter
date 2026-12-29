import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';

Widget _app(
  ValueNotifier<bool> visible, {
  Axis? axis,
  Widget child = const SizedBox(width: 120, height: 80),
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: ValueListenableBuilder<bool>(
        valueListenable: visible,
        child: child,
        builder: (context, value, child) =>
            GalleryVisibility(visible: value, axis: axis, child: child!),
      ),
    ),
  ),
);

T _part<T extends Widget>(WidgetTester tester) => tester.widget<T>(
  find
      .descendant(
        of: find.byType(GalleryVisibility, skipOffstage: false),
        matching: find.byType(T, skipOffstage: false),
        skipOffstage: false,
      )
      .first,
);

double _opacity(WidgetTester tester) =>
    _part<FadeTransition>(tester).opacity.value;

class _TickingChild extends StatefulWidget {
  const _TickingChild({super.key});

  @override
  State<_TickingChild> createState() => _TickingChildState();
}

class _TickingChildState extends State<_TickingChild>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller;
  int ticks = 0;

  @override
  void initState() {
    super.initState();
    controller =
        AnimationController(vsync: this, duration: const Duration(seconds: 1))
          ..addListener(() => ticks++)
          ..repeat();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Hero(
    tag: 'ticking-control',
    child: SizedBox(width: 120, height: 80),
  );
}

void main() {
  for (final axis in <Axis?>[null, Axis.horizontal, Axis.vertical]) {
    testWidgets(
      'visibility reverses continuously without rebuilding gates: $axis',
      (tester) async {
        final visible = ValueNotifier(true);
        addTearDown(visible.dispose);
        await tester.pumpWidget(_app(visible, axis: axis));
        expect(_opacity(tester), 1);
        expect(_part<GalleryGate>(tester).active, isTrue);

        visible.value = false;
        await tester.pump();
        final offstage = _part<Offstage>(tester);
        final gate = _part<GalleryGate>(tester);
        final tickers = _part<TickerMode>(tester);
        final heroes = _part<HeroMode>(tester);
        expect(gate.active, isFalse);
        for (var frame = 0; frame < 5; frame++) {
          await tester.pump(const Duration(milliseconds: 11));
          expect(_part<Offstage>(tester), same(offstage));
          expect(_part<GalleryGate>(tester), same(gate));
          expect(_part<TickerMode>(tester), same(tickers));
          expect(_part<HeroMode>(tester), same(heroes));
        }
        // 55 ms is one quarter of the original 220 ms control animation.
        expect(
          _opacity(tester),
          closeTo(Curves.easeInOutCubic.transform(.75), 1e-6),
        );
        final opacity = _opacity(tester);
        final size = tester.getSize(find.byType(GalleryVisibility));
        // SizeTransition expands the cross axis to the incoming constraint.
        final viewport = tester.getSize(find.byType(Scaffold));
        final full = switch (axis) {
          Axis.horizontal => Size(120, viewport.height),
          Axis.vertical => Size(viewport.width, 80),
          null => const Size(120, 80),
        };
        expect(
          size.width,
          closeTo(axis == Axis.horizontal ? 120 * opacity : full.width, 1e-6),
        );
        expect(
          size.height,
          closeTo(axis == Axis.vertical ? 80 * opacity : full.height, 1e-6),
        );
        if (axis != null) {
          expect(_part<SizeTransition>(tester).sizeFactor.value, opacity);
        }

        visible.value = true;
        await tester.pump();
        expect(_opacity(tester), opacity, reason: 'hide-to-show must not jump');
        expect(_part<GalleryGate>(tester).active, isFalse);
        await tester.pump(const Duration(milliseconds: 22));
        expect(
          _opacity(tester),
          closeTo(Curves.easeInOutCubic.transform(.85), 1e-6),
        );
        final reversedOpacity = _opacity(tester);
        visible.value = false;
        await tester.pump();
        expect(
          _opacity(tester),
          reversedOpacity,
          reason: 'show-to-hide must not jump',
        );
        await tester.pump(const Duration(milliseconds: 186));
        expect(_part<Offstage>(tester).offstage, isFalse);
        await tester.pump(const Duration(milliseconds: 2));
        expect(_opacity(tester), 0);
        expect(_part<Offstage>(tester).offstage, isTrue);
        expect(tester.getSize(find.byType(GalleryVisibility)), Size.zero);

        visible.value = true;
        await tester.pump();
        expect(_opacity(tester), 0);
        expect(_part<Offstage>(tester).offstage, isFalse);
        expect(_part<GalleryGate>(tester).active, isFalse);
        await tester.pump(const Duration(milliseconds: 110));
        expect(
          _opacity(tester),
          closeTo(Curves.easeInOutCubic.transform(.5), 1e-6),
        );
        await tester.pump(const Duration(milliseconds: 109));
        expect(_part<GalleryGate>(tester).active, isFalse);
        await tester.pump(const Duration(milliseconds: 2));
        expect(_opacity(tester), 1);
        expect(_part<GalleryGate>(tester).active, isTrue);
        expect(tester.getSize(find.byType(GalleryVisibility)), full);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'hidden children retain state but stop ticking, including initial hide',
    (tester) async {
      final visible = ValueNotifier(false);
      final key = GlobalKey<_TickingChildState>();
      addTearDown(visible.dispose);
      await tester.pumpWidget(_app(visible, child: _TickingChild(key: key)));
      final child = key.currentState!;
      final initiallyHiddenTicks = child.ticks;
      expect(_part<TickerMode>(tester).enabled, isFalse);
      expect(_part<HeroMode>(tester).enabled, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(child.ticks, initiallyHiddenTicks);
      expect(tester.binding.transientCallbackCount, 0);

      visible.value = true;
      await tester.pump();
      expect(_part<TickerMode>(tester).enabled, isTrue);
      expect(_part<HeroMode>(tester).enabled, isTrue);
      await tester.pump(const Duration(milliseconds: 55));
      expect(child.ticks, greaterThan(initiallyHiddenTicks));
      await tester.pump(Gallery.controls);
      expect(_part<GalleryGate>(tester).active, isTrue);

      visible.value = false;
      await tester.pump();
      final beforeFade = child.ticks;
      await tester.pump(const Duration(milliseconds: 55));
      expect(
        child.ticks,
        greaterThan(beforeFade),
        reason: 'still painted during fade',
      );
      await tester.pump(Gallery.controls);
      expect(_part<Offstage>(tester).offstage, isTrue);
      expect(_part<TickerMode>(tester).enabled, isFalse);
      expect(_part<HeroMode>(tester).enabled, isFalse);
      final hiddenTicks = child.ticks;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(child.ticks, hiddenTicks);
      expect(
        child.controller.isAnimating,
        isTrue,
        reason: 'muted, not destroyed',
      );
      expect(key.currentState, same(child));
      expect(tester.binding.transientCallbackCount, 0);

      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 55));
      expect(child.ticks, greaterThan(hiddenTicks));
      expect(
        _opacity(tester),
        greaterThan(0),
        reason: 'visibility ticker must not mute itself',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  for (final hidden in [false, true]) {
    testWidgets(
      'real Hero only flies when the controls are onstage: hidden=$hidden',
      (tester) async {
        final visible = ValueNotifier(true);
        addTearDown(visible.dispose);
        var flights = 0;
        await tester.pumpWidget(
          _app(
            visible,
            child: Hero(
              tag: 'chrome',
              flightShuttleBuilder: (context, animation, direction, from, to) {
                flights++;
                return const SizedBox(width: 120, height: 80);
              },
              child: const SizedBox(width: 120, height: 80),
            ),
          ),
        );
        if (hidden) {
          visible.value = false;
          await tester.pump();
          await tester.pump(Gallery.controls + const Duration(milliseconds: 1));
        }
        Navigator.of(tester.element(find.byType(GalleryVisibility))).push(
          MaterialPageRoute<void>(
            builder: (context) => const Scaffold(
              body: Center(
                child: Hero(
                  tag: 'chrome',
                  child: SizedBox(width: 240, height: 160),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(flights, hidden ? 0 : 1);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'pointer, focus and semantics stay gated through fade and reversal',
    (tester) async {
      final visible = ValueNotifier(true);
      final focus = FocusNode();
      bool hasActionSemantics() => find.semantics
          .byPredicate((n) => n.label == 'Chrome action')
          .evaluate()
          .isNotEmpty;
      addTearDown(visible.dispose);
      addTearDown(focus.dispose);
      var taps = 0;
      await tester.pumpWidget(
        _app(
          visible,
          child: TextButton(
            focusNode: focus,
            onPressed: () => taps++,
            child: const Text('Chrome action'),
          ),
        ),
      );
      final point = tester.getCenter(find.text('Chrome action'));
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      expect(hasActionSemantics(), isTrue);
      await tester.tapAt(point);
      expect(taps, 1);

      visible.value = false;
      await tester.pump();
      expect(focus.canRequestFocus, isFalse);
      expect(focus.hasFocus, isFalse);
      expect(hasActionSemantics(), isFalse);
      await tester.tapAt(point);
      expect(
        taps,
        1,
        reason: 'the outgoing control is inert from the first frame',
      );
      await tester.pump(const Duration(milliseconds: 110));
      await tester.tapAt(point);
      expect(taps, 1);

      visible.value = true;
      await tester.pump();
      focus.requestFocus();
      await tester.pump(const Duration(milliseconds: 60));
      expect(focus.hasFocus, isFalse);
      expect(hasActionSemantics(), isFalse);
      await tester.tapAt(point);
      expect(taps, 1, reason: 'a reversal must not reopen interaction early');
      await tester.pump(const Duration(milliseconds: 51));
      expect(focus.canRequestFocus, isTrue);
      expect(hasActionSemantics(), isTrue);
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.tapAt(point);
      expect(taps, 2);

      visible.value = false;
      await tester.pump();
      await tester.pump(Gallery.controls + const Duration(milliseconds: 1));
      expect(find.text('Chrome action'), findsNothing);
      expect(find.text('Chrome action', skipOffstage: false), findsOneWidget);
      expect(hasActionSemantics(), isFalse);
      expect(focus.canRequestFocus, isFalse);
      await tester.tapAt(point);
      expect(taps, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'system reduced motion snaps mid-flight and uses the current preference',
    (tester) async {
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: false);
      var taps = 0;
      await tester.pumpWidget(
        _app(
          visible,
          child: TextButton(
            onPressed: () => taps++,
            child: const Text('Chrome action'),
          ),
        ),
      );
      final point = tester.getCenter(find.text('Chrome action'));
      visible.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 55));
      expect(_opacity(tester), inExclusiveRange(0, 1));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(_opacity(tester), 0);
      expect(_part<Offstage>(tester).offstage, isTrue);
      expect(_part<TickerMode>(tester).enabled, isFalse);
      expect(_part<HeroMode>(tester).enabled, isFalse);
      await tester.tapAt(point);
      expect(taps, 0);

      visible.value = true;
      await tester.pump();
      expect(_opacity(tester), 1);
      expect(_part<GalleryGate>(tester).active, isTrue);
      await tester.tapAt(point);
      expect(taps, 1);
      visible.value = false;
      await tester.pump();
      expect(_opacity(tester), 0);
      expect(_part<Offstage>(tester).offstage, isTrue);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pump();
      expect(
        _opacity(tester),
        0,
        reason: 'turning motion back on must not replay',
      );
      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 55));
      expect(
        _opacity(tester),
        closeTo(Curves.easeInOutCubic.transform(.25), 1e-6),
      );
      expect(_part<GalleryGate>(tester).active, isFalse);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(
        _opacity(tester),
        1,
        reason: 'an entering control also snaps immediately',
      );
      expect(_part<GalleryGate>(tester).active, isTrue);
      await tester.tapAt(point);
      expect(taps, 2);
      await tester.pump(Gallery.controls);
      expect(_opacity(tester), 1);

      // Changing visibility and the system preference in one frame must not use
      // a cached disableAnimations value from the previous dependencies.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: false);
      visible.value = false;
      await tester.pump();
      expect(_opacity(tester), 1);
      expect(_part<GalleryGate>(tester).active, isFalse);
      await tester.pump(const Duration(milliseconds: 55));
      expect(
        _opacity(tester),
        closeTo(Curves.easeInOutCubic.transform(.75), 1e-6),
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: true);
      visible.value = true;
      await tester.pump();
      expect(_opacity(tester), 1);
      expect(_part<GalleryGate>(tester).active, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
