part of '../manga_lifetime_test.dart';

// Hold decoded originals, not file reads: multiple codecs completing after
// one file gate are not guaranteed to produce a single layout pass.
Future<void Function()> _prepareBatch(
  _Reader r,
  Map<int, int> heights, {
  int width = 384,
}) async {
  final ready = <void Function()>[];
  for (final MapEntry(key: i, value: h) in heights.entries) {
    final provider = ResizeImage(PixivProvider.url(_url(i)), width: width);
    final key = await provider.obtainKey(ImageConfiguration.empty);
    expect(imageCache.statusForKey(key).untracked, isTrue);
    final pixels = (await r.tester.runAsync(
      () => createTestImage(width: width, height: h, cache: false),
    ))!;
    final gate = Completer<ImageInfo>.sync();
    addTearDown(() {
      if (!gate.isCompleted) pixels.dispose();
    });
    imageCache.putIfAbsent(
      key,
      () => OneFrameImageStreamCompleter(gate.future),
    );
    ready.add(() => gate.complete(ImageInfo(image: pixels)));
  }
  return () {
    for (final publish in ready) {
      publish();
    }
  };
}

Future<void> _previews(_Reader r, Iterable<int> pages) async {
  for (final i in pages) {
    await r.render.waitFor(
      find.descendant(
        of: r.page(i),
        skipOffstage: false,
        matching: find.byWidgetPredicate(
          (w) => w is RawImage && w.image?.width == 480,
          skipOffstage: false,
        ),
      ),
    );
    expect(r.files.reads[_url(i)], isNull);
  }
}

Future<void> _verifyTarget(_Reader r, int i) async {
  r.checkAnchor(i, label: '翻译本页');
  expect(r.jobs, isEmpty);
  final job = await r.translate(i);
  job.finish();
  await r.render.waitFor(job.decoded);
  r.checkAnchor(i, label: '查看原图');
  expect(r.jobs, hasLength(1));
}

void _heldTailCases() {
  const step = Duration(milliseconds: 12);
  // Original heights at the 448px decode width. Both previews are 540dp.
  for (final (name, previous, last, reverse) in [
    ('hold', null, 112, false),
    ('drag', null, 112, false),
    ('reverse', null, 112, true),
    ('both shrink', 336, 112, true),
    ('unchanged extent', 1008, 112, true),
    ('net growth', 1120, 112, true),
    ('room left', 672, 336, true),
  ]) {
    _case('held tail: $name', (r) async {
      final tester = r.tester;
      tester.view.physicalSize = const Size(720, 360);
      await r.render.frames(count: 15);
      final pane = tester.getRect(r.view);
      final limit =
          pane.bottom - MediaQuery.paddingOf(tester.element(r.view)).bottom;
      final pages = {if (previous != null) 22: previous, 23: last};
      final publish = await _prepareBatch(r, pages, width: 448);
      final pos = r.scroll.position;
      for (var n = 0; n < 6; n++) {
        r.scroll.jumpTo(pos.maxScrollExtent);
        await r.render.frames(count: 4);
        if (pos.extentAfter < .01 && r.page(23).evaluate().isNotEmpty) break;
      }
      final held = name == 'hold';
      final room = name == 'room left';
      final distance = held
          ? 16.0
          : room
          ? 204.0
          : 96.0;
      r.scroll.jumpTo(pos.maxScrollExtent - distance);
      await r.render.frames(count: 4);
      await _previews(r, pages.keys);
      Rect rect(int i) => tester.getRect(r.page(i));
      expect(rect(22).height, closeTo(540, .1));
      expect(rect(23).height, closeTo(540, .1));
      r.checkAnchor(23);
      final oldMax = pos.maxScrollExtent;
      final newMax =
          oldMax +
          pages.values.fold<double>(
            0,
            (sum, h) => sum + h * pane.width / 448 - 540,
          );
      final touchY = held
          ? 270.0
          : room
          ? pane.center.dy
          : 240.0;
      final finger = await tester.startGesture(
        Offset(pane.center.dx, touchY + (held ? 0 : 50)),
      );
      if (!held) {
        await finger.moveBy(const Offset(0, -32));
        await tester.pump(step);
        await finger.moveBy(const Offset(0, -18));
        await tester.pump(step);
      }
      expect(pos.isScrollingNotifier.value, !held);
      final before = rect(23);
      final fraction = (touchY - before.top) / before.height;
      expect(fraction, inExclusiveRange(0, 1));
      final motion = held ? 0.0 : -12.0;
      if (!held) await finger.moveBy(Offset(0, motion));
      publish();
      await tester.pump(step);
      final height = last * pane.width / 448;
      // The same point of the resized page should stay under the finger
      // unless doing so would open a gap below the final page.
      final desiredTop = touchY + motion - fraction * height;
      final target = desiredTop < limit - height ? limit - height : desiredTop;
      print(
        'HELD name=$name input=$motion gap=${limit - rect(23).bottom} maxDelta=${pos.maxScrollExtent - oldMax} excess=${pos.pixels - pos.maxScrollExtent} expectedTop=$target top=${rect(23).top}',
      );
      expect(target > desiredTop, !room);
      expect(pos.maxScrollExtent, closeTo(newMax, .5));
      for (final e in pages.entries) {
        expect(rect(e.key).height, closeTo(e.value * pane.width / 448, .1));
      }
      void check(double top) {
        expect(pos.outOfRange, isFalse);
        expect(rect(23).bottom, greaterThanOrEqualTo(limit - .5));
        expect(rect(23).top, closeTo(top, .5));
        expect(rect(22).bottom, closeTo(top, .5));
        expect(rect(22).top, lessThanOrEqualTo(pane.top));
        expect(pos.extentAfter, closeTo(top + height - limit, .5));
      }

      for (var n = 0; n < 8; n++) {
        check(target);
        expect(pos.isScrollingNotifier.value, !held);
        await tester.pump(step);
      }
      // Cross the touch slop before lifting a stationary finger so this
      // stays a scroll test rather than triggering the normal tap-to-zoom.
      if (held) {
        await finger.moveBy(const Offset(0, 30));
        await tester.pump(step);
        expect(pos.isScrollingNotifier.value, isTrue);
        check(target);
      }
      var travel = 0.0;
      if (reverse || held) {
        for (final dy in [8.0, 12.0, 16.0, 12.0, -10.0]) {
          final top = rect(23).top;
          await finger.moveBy(Offset(0, dy));
          await tester.pump(step);
          travel += dy;
          expect(rect(23).top - top, closeTo(dy, .1));
          expect(pos.isScrollingNotifier.value, isTrue);
          check(target + travel);
        }
      }
      await finger.up();
      for (var n = 0; n < 42; n++) {
        await tester.pump(step);
        check(target + travel);
        expect(pos.isScrollingNotifier.value, isFalse);
      }
      final page = room ? 23 : 22;
      print(
        'HELD_REST name=$name travel=$travel extraBlank=${limit - rect(23).bottom + pos.extentAfter} target=${page + 1}',
      );
      await _verifyTarget(r, page);
      tester.view.physicalSize = const Size(360, 640);
      await r.render.frames(count: 15);
      await r.leave();
    });
  }
}

void _springCases() {
  const step = Duration(milliseconds: 12);
  for (final (bounce, top, h, retake) in [
    for (final h in [112, 336]) (false, false, h, false),
    for (final top in [true, false]) ...[
      for (final h in [112, 896]) (true, top, h, false),
      (true, top, top ? 112 : 896, true),
    ],
  ]) {
    final label = 'spring: bounce=$bounce top=$top h=$h retake=$retake';
    final i = top ? 1 : _count - 1;
    late void Function() publish;
    Future<void> prepare(_Reader r) async {
      publish = await _prepareBatch(r, {i: h}, width: 448);
    }

    _case(label, (r) async {
      final tester = r.tester;
      if (!bounce) {
        await prepare(r);
        tester.view.physicalSize = const Size(720, 360);
        await r.render.frames(count: 15);
      }
      final pos = r.scroll.position;
      final pane = tester.getRect(r.view);
      final bottom =
          pane.bottom - MediaQuery.paddingOf(tester.element(r.view)).bottom;
      if (top) {
        r.scroll.jumpTo(pos.minScrollExtent);
        await r.render.frames(count: 4);
      } else {
        for (var n = 0; n < 6; n++) {
          r.scroll.jumpTo(pos.maxScrollExtent);
          await r.render.frames(count: 4);
          if (pos.extentAfter < .01 && r.page(i).evaluate().isNotEmpty) break;
        }
      }
      await _previews(r, [i]);
      Rect edge() => tester.getRect(r.page(i));
      double gap() => top
          ? tester.getRect(r.page(0)).top - pane.top
          : bottom - edge().bottom;
      double over() => top
          ? pos.minScrollExtent - pos.pixels
          : pos.pixels - pos.maxScrollExtent;
      // The first jump can hit the bottom of a numbered placeholder. A late
      // preview grows the range while the reader preserves the center page.
      // Position the gesture at the decoded edge, not the old scroll extent.
      if (!top && pos.extentAfter > .01) {
        expect(gap(), closeTo(over(), .1));
        r.scroll.jumpTo(pos.maxScrollExtent);
        await r.render.frames(count: 4);
      }
      expect(edge().height, closeTo(540, .1));
      expect(gap(), closeTo(0, .1));
      if (bounce) {
        final drag = await tester.startGesture(pane.center);
        final direction = top ? 1.0 : -1.0;
        for (final distance in [30, 32, 28, 24]) {
          await drag.moveBy(Offset(0, direction * distance));
          await tester.pump(step);
        }
        expect(
          over(),
          greaterThan(20),
          reason: 'must actually pull past the edge',
        );
        await drag.up();
        await tester.pump(step);
        final pulled = over();
        await tester.pump(step);
        await tester.pump(step);
        expect(over(), inExclusiveRange(5, pulled));
        expect(gap(), closeTo(over(), .1));
      } else {
        r.scroll.jumpTo(pos.maxScrollExtent - 200);
        await r.render.frames(count: 4);
        await tester.flingFrom(pane.center, const Offset(0, -72), 1250);
        await tester.pump(step);
        final coast = pos.pixels;
        await tester.pump(step);
        expect(pos.pixels - coast, greaterThan(5));
        expect(pos.extentAfter, greaterThan(0));
        expect(pos.outOfRange, isFalse);
      }
      expect(pos.isScrollingNotifier.value, isTrue);
      final before = over();
      final oldMax = pos.maxScrollExtent;
      // Capture the physics step before any layout correction. The spring
      // should retain exactly this much pull, not the image height delta.
      var physics = before;
      void sample() => physics = over();
      r.scroll.addListener(sample);
      publish();
      try {
        await tester.pump(step);
      } finally {
        r.scroll.removeListener(sample);
      }
      final newHeight = h * pane.width / 448;
      expect(edge().height, closeTo(newHeight, .1));
      print(
        'EDGE $label before=$before physics=$physics first=${over()} gap=${gap()} oldMax=$oldMax max=${pos.maxScrollExtent}',
      );
      if (bounce) {
        expect(physics, inExclusiveRange(0, before));
        expect(over(), closeTo(physics, .5));
        expect(pos.isScrollingNotifier.value, isTrue);
      } else {
        expect(pos.maxScrollExtent, closeTo(oldMax + newHeight - 540, .1));
        expect(pos.outOfRange, isFalse);
        if (h == 336) {
          expect(pos.extentAfter, greaterThan(1));
          expect(pos.isScrollingNotifier.value, isTrue);
        }
      }
      if (retake) {
        // Catch the live spring, pull farther, then guide it back.
        final drag = await tester.startGesture(pane.center);
        final direction = top ? 1.0 : -1.0;
        await drag.moveBy(Offset(0, 30 * direction));
        await tester.pump(step);
        final held = over();
        await drag.moveBy(Offset(0, 16 * direction));
        await tester.pump(step);
        expect(over(), greaterThan(held));
        final stretched = over();
        await drag.moveBy(Offset(0, -12 * direction));
        await tester.pump(step);
        expect(over(), inExclusiveRange(0, stretched));
        expect(gap(), closeTo(over(), .5));
        await drag.up();
      }
      var frames = 0;
      var idle = 0;
      var previous = over();
      const quietFrames = 42; // keep checking for 504ms after coming to rest
      while (frames < 150 && idle < quietFrames) {
        frames++;
        expect(gap(), closeTo(over(), .5));
        if (bounce) {
          expect(over(), inInclusiveRange(-.1, previous + .1));
          expect(previous - over(), lessThan(15));
        } else {
          expect(pos.outOfRange, isFalse);
          expect(over(), greaterThanOrEqualTo(previous - .1));
          expect(over() - previous, lessThan(20));
        }
        if (!pos.isScrollingNotifier.value) {
          idle++;
          expect(over(), closeTo(0, .1));
        } else {
          expect(idle, 0, reason: 'scroll restarted after settling');
        }
        previous = over();
        await tester.pump(step);
      }
      expect(idle, quietFrames);
      expect(pos.outOfRange, isFalse);
      expect(gap(), closeTo(0, .1));
      final target = !top && h == 112 ? _count - 2 : i;
      print('REST $label frames=$frames gap=${gap()} target=${target + 1}');
      await _verifyTarget(r, target);
      if (!bounce) {
        tester.view.physicalSize = const Size(360, 640);
        await r.render.frames(count: 15);
      }
      await r.leave();
    }, beforeBounce: bounce ? prepare : null);
  }
}

void _boundaryCases() {
  late void Function() growTail;
  _case(
    'boundary: two growing pages at rest do not start a spring',
    (r) async {
      final tester = r.tester;
      final pos = r.scroll.position;
      final pane = tester.getRect(r.view);
      for (var n = 0; n < 6; n++) {
        r.scroll.jumpTo(pos.maxScrollExtent);
        await r.render.frames(count: 4);
        if (pos.extentAfter < .01 && r.page(23).evaluate().isNotEmpty) break;
      }
      await _previews(r, [22, 23]);
      Rect page(int i) => tester.getRect(r.page(i));
      expect(pos.pixels, closeTo(pos.maxScrollExtent, .1));
      expect(page(22).height, closeTo(90, .1));
      expect(page(23).height, closeTo(90, .1));
      final fraction = (pane.center.dy - page(22).top) / page(22).height;
      expect(fraction, inExclusiveRange(0, 1));
      final oldMax = pos.maxScrollExtent;
      // Both pages grow in one layout. Even the first painted frame must
      // preserve the reading point, not pin to the old scroll boundary.
      growTail();
      for (var n = 0; n < 4; n++) {
        await tester.pump(const Duration(milliseconds: 12));
        expect(page(22).height, closeTo(540, .1));
        expect(page(23).height, closeTo(540, .1));
        expect(page(22).bottom, closeTo(page(23).top, .1));
        expect(page(22).top + fraction * page(22).height, closeTo(pane.center.dy, .1));
        expect(pos.maxScrollExtent, closeTo(oldMax + 900, .1));
        expect(pos.pixels, closeTo(oldMax + 450 * fraction, .1));
        expect(pos.isScrollingNotifier.value, isFalse);
      }
      await _verifyTarget(r, 22);
      await r.leave();
    },
    beforeBounce: (r) async {
      final short = img.encodePng(img.Image(width: 480, height: 100));
      for (final i in [22, 23]) {
        r.files.images[_url(i, 'medium')] = short;
      }
      growTail = await _prepareBatch(r, {22: 560, 23: 560}, width: 448);
    },
  );

  for (final (name, heights) in [
    ('grow', {6: 768, 7: 672, 8: 640}),
    ('shrink', {6: 192, 7: 240, 8: 320}),
    ('mixed', {6: 864, 7: 192, 8: 576}),
  ]) {
    _case('boundary: simultaneous $name above and at anchor', (r) async {
      final publish = await _prepareBatch(r, heights);
      final center = r.tester.getCenter(r.view);
      r.scroll.jumpTo(8.5 * 450 - center.dy);
      await r.render.frames(count: 5);
      await _previews(r, heights.keys);
      for (final i in heights.keys) {
        expect(r.tester.getRect(r.page(i)).height, 450);
      }
      r.checkAnchor(8, within: .5);
      final start = r.scroll.offset;
      publish();
      await r.tester.pump();
      // The three painted dimensions must already have changed on this pump.
      var expected = 0.0;
      for (final entry in heights.entries) {
        final h = entry.value * 360 / 384;
        expect(r.frame(entry.key), findsOneWidget);
        expect(r.tester.getRect(r.page(entry.key)).height, closeTo(h, .01));
        expected += (h - 450) * (entry.key == 8 ? .5 : 1);
      }
      print(
        'BATCH name=$name delta=${r.scroll.offset - start} expected=$expected',
      );
      expect(r.scroll.offset - start, closeTo(expected, .5));
      r.checkAnchor(8, within: .5);
      await r.render.frames(count: 4);
      expect(r.scroll.offset - start, closeTo(expected, .5));
      await _verifyTarget(r, 8);
      await r.leave();
    });
  }

  for (final atEnd in [true, false]) {
    _case('boundary: last image shrinks in landscape atEnd=$atEnd', (r) async {
      // The portrait route has metadata below the artwork. The split pane
      // instead ends at the final image, so this reaches the real scroll limit.
      r.tester.view.physicalSize = const Size(720, 360);
      await r.render.frames(count: 15);
      final pane = r.tester.getRect(r.view);
      expect(pane.size, const Size(432, 360));
      final publish = await _prepareBatch(r, {
        23: atEnd ? 112 : 336,
      }, width: 448);
      final pos = r.scroll.position;
      for (var n = 0; n < 6; n++) {
        r.scroll.jumpTo(pos.maxScrollExtent);
        await r.render.frames(count: 4);
        if (pos.extentAfter < .01 && r.page(23).evaluate().isNotEmpty) break;
      }
      await _previews(r, [23]);
      final last = r.tester.getRect(r.page(23));
      expect(last.height, closeTo(540, .01));
      // The image pane includes the system bottom inset as its final sliver.
      final limit =
          pane.bottom - MediaQuery.paddingOf(r.tester.element(r.view)).bottom;
      expect(last.bottom, closeTo(limit, .01));
      expect(pos.extentAfter, 0);
      if (!atEnd) {
        r.scroll.jumpTo(pos.maxScrollExtent - 168);
        await r.render.frames(count: 3);
      }
      final fraction = r.checkAnchor(23);
      final oldMax = pos.maxScrollExtent;
      final oldOffset = pos.pixels;
      final loss = atEnd ? 432.0 : 216.0;
      final target = (oldOffset - fraction * loss).clamp(
        pos.minScrollExtent,
        oldMax - loss,
      );
      if (!atEnd) expect(target, lessThan(oldMax - loss));
      publish();
      for (var n = 0; n < 16; n++) {
        await r.tester.pump(const Duration(milliseconds: 16));
        final end = r.tester.getRect(r.page(23));
        final previous = r.tester.getRect(r.page(22));
        if (n < 3 || n == 15)
          print(
            'TAIL atEnd=$atEnd frame=$n offset=${pos.pixels} max=${pos.maxScrollExtent} bottom=${end.bottom} limit=$limit',
          );
        expect(end.height, closeTo(last.height - loss, .01));
        expect(pos.maxScrollExtent, closeTo(oldMax - loss, .5));
        expect(pos.outOfRange, isFalse);
        expect(pos.pixels, closeTo(target, .5));
        expect(end.bottom, closeTo(limit + pos.extentAfter, .5));
        expect(previous.bottom, closeTo(end.top, .5));
        expect(previous.top, lessThanOrEqualTo(pane.top));
        expect(pos.isScrollingNotifier.value, isFalse);
      }
      if (!atEnd) r.checkAnchor(23, within: fraction);
      await _verifyTarget(r, atEnd ? 22 : 23);
      r.tester.view.physicalSize = const Size(360, 640);
      await r.render.frames(count: 15);
      await r.leave();
    });
  }

  for (final sign in [1, -1]) {
    _case('boundary: take over a moving fling in reverse sign=$sign', (
      r,
    ) async {
      final tester = r.tester;
      final center = tester.getCenter(r.view);
      final publish = await _prepareBatch(r, {7: 864, 8: 640, 9: 192});
      final pos = r.scroll.position;
      r.scroll.jumpTo(8.5 * 450 - center.dy);
      await r.render.frames(count: 5);
      await _previews(r, [7, 8, 9]);
      await tester.flingFrom(center, Offset(0, -80.0 * sign), 1250);
      const step = Duration(milliseconds: 12);
      await tester.pump(step);
      final coast = pos.pixels;
      await tester.pump(step);
      expect((pos.pixels - coast) * sign, greaterThan(5));
      expect(pos.isScrollingNotifier.value, isTrue);
      final drag = await tester.startGesture(Offset(180, sign > 0 ? 120 : 550));
      await drag.moveBy(Offset(0, 30.0 * sign));
      await tester.pump(step);
      final before = tester.getRect(r.page(8));
      final fraction = (center.dy - before.top) / before.height;
      final start = pos.pixels;
      await drag.moveBy(Offset(0, 40.0 * sign));
      expect(pos.pixels - start, closeTo(-40 * sign, .1));
      publish();
      await tester.pump(step);
      final after = tester.getRect(r.page(8));
      for (final i in [7, 8, 9]) {
        expect(r.frame(i), findsOneWidget);
      }
      final visual = after.top + after.height * fraction - center.dy;
      print(
        'TAKEOVER sign=$sign input=${40 * sign} visual=$visual offsetDelta=${pos.pixels - start}',
      );
      expect(visual, closeTo(40 * sign, .5));
      expect(pos.isScrollingNotifier.value, isTrue);
      // Continue across the boundary in the new direction, then release
      // without a second fling. The last finger movement must not be undone.
      final distance =
          (sign > 0 ? center.dy - after.top : after.bottom - center.dy) + 30;
      for (var i = 0; i < 5; i++) {
        final old = pos.pixels;
        await drag.moveBy(Offset(0, sign * distance / 5));
        await tester.pump(step);
        expect((old - pos.pixels) * sign, closeTo(distance / 5, .1));
      }
      await drag.up();
      expect(pos.isScrollingNotifier.value, isFalse);
      final target = 8 - sign;
      expect(tester.getRect(r.page(target)).contains(center), isTrue);
      expect(r.jobs, isEmpty);
      // Tap before pumping the first idle frame. The tap must use the actual
      // pane center even if the last drag frame just crossed a boundary.
      await tester.tap(find.text('翻译本页').hitTestable());
      await tester.pump(step);
      r.checkAnchor(target);
      await r.render.frames(count: 3);
      expect(r.jobs, hasLength(1));
      expect(r.jobs.single.url, _url(target, 'large'));
      r.jobs.single.finish();
      await r.render.waitFor(r.jobs.single.decoded);
      r.checkAnchor(target, label: '查看原图');
      await r.leave();
    });
  }
}
