import 'dart:async';

import 'package:flutter/rendering.dart' show RenderImage;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/component/feed_preview.dart';
import 'package:pixez/component/image_activity.dart';

void main() {
  testWidgets(
    'visible items bypass prefetch timers and stale timers are disposed',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final started = <int>{};
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListView.builder(
            controller: controller,
            itemCount: 100,
            itemExtent: 200,
            scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
            itemBuilder: (_, index) => FeedPreview(
              child: Builder(
                builder: (_) {
                  started.add(index);
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(started, {0, 1, 2});
      controller.jumpTo(1000);
      await tester.pump();
      await tester.pump();
      expect(started, {0, 1, 2, 5, 6, 7});
      await tester.pump(const Duration(milliseconds: 300));
      // Admission is revalidated after layout, then built on the next frame.
      await tester.pump();
      expect(started, contains(8));
      controller.jumpTo(10000);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(started, isNot(contains(54)));
    },
  );
  testWidgets('wide sliver cache retains only nearby image subtrees', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final oldBudget = imageCache.maximumSizeBytes;
    addTearDown(() => imageCache.maximumSizeBytes = oldBudget);
    imageCache.maximumSizeBytes = 64 * 1024 * 1024;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListView.builder(
          controller: controller,
          itemCount: 2000,
          itemExtent: 200,
          scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
          itemBuilder: (_, i) => FeedPreview(child: Text('tile $i')),
        ),
      ),
    );
    final children = find.byType(Text, skipOffstage: false);
    for (var i = 1; i <= 30; i++) {
      final first = i * 4;
      controller.jumpTo(first * 200);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('tile $first'), findsOneWidget);
      expect(find.text('tile ${first + 2}'), findsOneWidget);
      // Three visible, two prefetched on each side and at most one retained
      // behind the scroll direction, despite a much larger sliver cache.
      expect(children.evaluate().length, inInclusiveRange(7, 8));
      expect(find.text('tile ${first - 4}', skipOffstage: false), findsNothing);
    }
    expect(find.byType(FeedPreview, skipOffstage: false), findsNWidgets(27));
    await tester.pumpWidget(const SizedBox());
    expect(children, findsNothing);
  });
  testWidgets('nearby prefetch keeps its deadline during slow scrolling', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_feed(controller));
    await tester.pump();
    expect(find.text('tile 4', skipOffstage: false), findsNothing);

    // Every tick used to cancel and restart the 78 ms admission timer.
    for (var i = 1; i <= 6; i++) {
      controller.jumpTo(i.toDouble());
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('tile 4', skipOffstage: false), findsOneWidget);
    expect(find.text('tile 5', skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'fast flings defer new offscreen work, retain shown tiles and resume on idle',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final started = <int>{};
      await tester.pumpWidget(_feed(controller, started: started));
      await tester.pump();
      final shown = tester.element(find.text('tile 2'));
      final position = controller.position as ScrollPositionWithSingleContext;
      position.goBallistic(5000);
      expect(position.isScrollingNotifier.value, isTrue);
      expect(position.recommendDeferredLoading(shown), isTrue);

      // Let the old offscreen deadlines expire before the first fling frame.
      // They must not admit work using pre-fling geometry or activity.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(started, {0, 1, 2});
      expect(tester.element(find.text('tile 2')), same(shown));

      // An idle notification alone (no pixel change) must restart prefetch.
      position.goIdle();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(started, {0, 1, 2, 3, 4});
      position.goBallistic(5000);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        final previous = Set<int>.of(started);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump();
        expect(position.recommendDeferredLoading(shown), isTrue);
        for (final index in started.difference(previous)) {
          expect(index * 200, lessThan(controller.offset + 600));
          expect((index + 1) * 200, greaterThan(controller.offset));
        }
      }

      controller.jumpTo(2000);
      await tester.pump();
      await tester.pump();
      expect(position.isScrollingNotifier.value, isFalse);
      for (final index in [10, 11, 12]) {
        expect(find.text('tile $index'), findsOneWidget);
      }
      expect(find.text('tile 13', skipOffstage: false), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.byType(Text, skipOffstage: false), findsNWidgets(7));
      for (final index in [8, 9, 13, 14]) {
        expect(find.text('tile $index', skipOffstage: false), findsOneWidget);
      }

      // Reversing into an already admitted neighbour must reuse its subtree,
      // even when physics recommends deferring new loads again.
      final neighbour = tester.element(
        find.text('tile 9', skipOffstage: false),
      );
      position.goBallistic(-5000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump();
      expect(position.recommendDeferredLoading(neighbour), isTrue);
      expect(tester.element(find.text('tile 9')), same(neighbour));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('expired deadlines recheck geometry after a jump', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final started = <int>{};
    await tester.pumpWidget(_feed(controller, started: started));
    await tester.pump();
    controller.jumpTo(2000);
    // Timers fire before this frame lays out the new scroll offset.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(started, {0, 1, 2, 10, 11, 12});
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(started, {0, 1, 2, 8, 9, 10, 11, 12, 13, 14});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('deadlines use the current low-memory budget and backpressure', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final oldBudget = imageCache.maximumSizeBytes;
    addTearDown(() {
      imageCache.clear();
      imageCache.maximumSizeBytes = oldBudget;
    });
    imageCache.maximumSizeBytes = 64 * 1024 * 1024;
    for (var i = 0; i < 3; i++) {
      imageCache.putIfAbsent(
        Object(),
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
    }
    expect(imageCache.pendingImageCount, 3);
    final started = <int>{};
    await tester.pumpWidget(_feed(controller, started: started));
    await tester.pump();
    expect(started, {0, 1, 2});

    // Change the cache budget while admissions are pending, without scrolling.
    imageCache.maximumSizeBytes = 24 * 1024 * 1024;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(started, {0, 1, 2});
    imageCache.clear();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(started, {0, 1, 2, 3});
    expect(find.text('tile 4', skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'background cancels pending prefetch and resume admits it again',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final started = <int>{};
      await tester.pumpWidget(_feed(controller, started: started));
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(milliseconds: 500));
      expect(ImageActivity.instance.paused, isTrue);
      expect(started, {0, 1, 2});

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(ImageActivity.instance.paused, isFalse);
      for (final index in [0, 1, 2]) {
        expect(find.text('tile $index'), findsOneWidget);
      }
      expect(find.text('tile 3', skipOffstage: false), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(started, {0, 1, 2, 3, 4});
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final mode in ['short', 'long', 'pressure']) {
    testWidgets(
      'background trim: $mode keeps scroll and respects cache lifetime',
      (tester) async {
        final activity = ImageActivity.instance;
        final controller = ScrollController();
        addTearDown(controller.dispose);
        final key = Object();
        final source = (await tester.runAsync(
          () => createTestImage(cache: false),
        ))!;
        final ready = Completer<ImageInfo>();
        imageCache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(ready.future),
        );
        ready.complete(ImageInfo(image: source));
        await tester.pumpWidget(_feed(controller));
        await tester.pump();
        final tile = find.text('tile 0');
        final previous = tester.element(tile);
        expect(imageCache.statusForKey(key).keepAlive, isTrue);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        try {
          await tester.pump(const Duration(seconds: 5));
          expect(imageCache.statusForKey(key).keepAlive, isTrue);
          expect(activity.releasePreviews, isFalse);
          if (mode == 'pressure') tester.binding.handleMemoryPressure();
          if (mode == 'long') await tester.pump(const Duration(seconds: 56));
          expect(activity.releasePreviews, mode != 'short');
          expect(imageCache.statusForKey(key).keepAlive, mode == 'short');
        } finally {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        await tester.pump();
        await tester.pump();
        expect(tester.element(tile) == previous, mode == 'short');
        expect(controller.offset, 0);
        await tester.pump(const Duration(seconds: 65));
        expect(imageCache.statusForKey(key).keepAlive, mode == 'short');
        await tester.pumpWidget(const SizedBox());
        imageCache.evict(key);
      },
    );
  }

  testWidgets(
    'repeated pressure renews cooldown then neighbor prefetch resumes',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_feed(controller));
      await tester.pump();
      final neighbor = find.text('tile 3', skipOffstage: false);
      tester.binding.handleMemoryPressure();
      await tester.pump(const Duration(seconds: 25));
      tester.binding.handleMemoryPressure();
      await tester.pump(const Duration(seconds: 29));
      expect(ImageActivity.instance.conserve, isTrue);
      expect(neighbor, findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(ImageActivity.instance.conserve, isFalse);
      expect(neighbor, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'memory pressure releases hidden tab frames without losing the scroll offset',
    (tester) async {
      final controller = ScrollController(initialScrollOffset: 2000);
      final source = (await tester.runAsync(
        () => createTestImage(cache: false),
      ))!;
      addTearDown(() {
        controller.dispose();
        source.dispose();
      });
      final list = ListView.builder(
        controller: controller,
        itemCount: 2000,
        itemExtent: 200,
        itemBuilder: (_, i) => FeedPreview(
          child: RawImage(key: ValueKey(i), image: source),
        ),
      );
      Future<void> showTab(bool active) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Offstage(
              offstage: !active,
              child: TickerMode(enabled: active, child: list),
            ),
          ),
        );
        await tester.pump();
      }

      await showTab(true);
      final frames = find.byType(RawImage, skipOffstage: false);
      final handles = tester
          .renderObjectList<RenderImage>(frames)
          .map((render) => render.image!)
          .toList();
      expect(handles, hasLength(3));
      await showTab(false);
      // The outgoing page still paints during the dissolve, but its pending
      // offscreen prefetch must not admit any new frames.
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(frames, findsNWidgets(3));
      expect(handles.every((frame) => !frame.debugDisposed), isTrue);
      tester.binding.handleMemoryPressure();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(frames, findsNothing);
      expect(handles.every((frame) => frame.debugDisposed), isTrue);
      expect(source.debugDisposed, isFalse);
      expect(controller.offset, 2000);

      await showTab(true);
      expect(controller.offset, 2000);
      expect(frames, findsNWidgets(3));
      for (final i in [10, 11, 12]) {
        expect(find.byKey(ValueKey(i)), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    },
  );

  testWidgets(
    'pressure releases offscreen previews, background suspends and foreground restores a long list',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final oldBudget = imageCache.maximumSizeBytes;
      imageCache.maximumSizeBytes = 24 * 1024 * 1024;
      addTearDown(() {
        imageCache.maximumSizeBytes = oldBudget;
      });
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListView.builder(
            controller: controller,
            itemCount: 2000,
            itemExtent: 200,
            scrollCacheExtent: const ScrollCacheExtent.pixels(1000),
            itemBuilder: (_, i) => FeedPreview(child: Text('tile $i')),
          ),
        ),
      );
      await tester.pump();
      for (var i = 1; i <= 25; i++) {
        controller.jumpTo(i * 8000);
        await tester.pump();
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('tile 1000'), findsOneWidget);
      final mountedTiles = find.byType(Text, skipOffstage: false);
      expect(mountedTiles, findsNWidgets(5));
      tester.binding.handleMemoryPressure();
      await tester.pump();
      await tester.pump();
      expect(mountedTiles, findsNWidgets(3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      // Paused bindings don't draw frames. Check the synchronous cache and
      // scheduling state here, then the mounted tiles after resuming.
      expect(ImageActivity.instance.paused, isTrue);
      expect(imageCache.currentSizeBytes, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(controller.offset, 200000);
      expect(find.text('tile 1000'), findsOneWidget);
      expect(mountedTiles, findsNWidgets(3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    },
  );
}

Widget _feed(ScrollController controller, {Set<int>? started}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: ListView.builder(
        controller: controller,
        itemCount: 100,
        itemExtent: 200,
        scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
        itemBuilder: (_, index) => FeedPreview(
          child: Builder(
            builder: (_) {
              started?.add(index);
              return Text('tile $index');
            },
          ),
        ),
      ),
    );
