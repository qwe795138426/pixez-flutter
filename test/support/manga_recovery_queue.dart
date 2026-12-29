part of '../manga_lifetime_test.dart';

void _recoveryQueueCases() {
  for (final scenario in [
    'hold',
    'prefetch',
    'scroll nearby',
    'scroll return',
    'scroll bounce',
    'scroll drag',
    'scroll far',
    'exit queued',
    'exit after one',
    'exit held',
  ]) {
    final pages = [
      1,
      2,
      3,
      if (scenario == 'prefetch' ||
          scenario == 'scroll nearby' ||
          scenario == 'scroll return' ||
          scenario == 'scroll bounce' ||
          scenario == 'scroll drag') ...[
        4,
        5,
      ],
    ];
    _case(
      'recovery queue: $scenario',
      (r) async {
        final t = r.tester;
        _RetryScript source(int i) => r.files.scripts[_url(i)]!;
        Finder retry(int i) => find.descendant(
          of: r.page(i),
          matching: find.byType(TextButton, skipOffstage: false),
          skipOffstage: false,
        );
        List<int> requests() => [for (final i in pages) source(i).streams];
        void checkRequests(List<int> expected) {
          expect(requests(), expected, reason: 'file stream clients');
          expect(
            [for (final i in pages) r.files.reads[_url(i)]],
            expected,
            reason: 'file reads',
          );
          for (final i in pages) {
            expect(source(i).peak, 1);
          }
          expect(r.jobs, isEmpty);
          expect(find.byType(PhotoZoomPage), findsNothing);
        }

        List<int> visible() => [
          for (final i in pages)
            if (r.page(i).evaluate().isNotEmpty &&
                t.getRect(r.page(i)).overlaps(t.getRect(r.view)))
              i,
        ];
        Future<void> advance(int ms) => t.pump(Duration(milliseconds: ms));
        await r.render.frames(count: 16);
        for (final i in pages) {
          expect(source(i).attempts, hasLength(1));
          source(i).attempts.single.complete(false);
        }
        for (final i in pages) {
          await r.render.waitFor(retry(i));
        }
        await r.render.frames(count: 3);
        expect(visible(), pages.where((i) => i != 5).toList());
        expect(retry(1).hitTestable(), findsOneWidget);
        final activity = ImageActivity.instance;
        final before = activity.recovery.value;
        activity.recovered();
        await advance(450);
        expect(activity.recovery.value, before + 1);
        expect(PixivImage.debugRecoveryIdle, isFalse);
        checkRequests([for (final _ in pages) 1]);
        final held = scenario.endsWith('held') || scenario == 'hold'
            ? await t.startGesture(t.getCenter(retry(1)))
            : null;
        if (scenario.startsWith('exit')) {
          final started = scenario == 'exit after one';
          if (started || held != null) await advance(110);
          final expected = [started ? 2 : 1, 1, 1];
          checkRequests(expected);
          final states = [
            for (final i in pages)
              ...t.stateList<State>(
                find.descendant(of: r.page(i), matching: find.byType(Image)),
              ),
          ];
          expect(states.length, greaterThanOrEqualTo(pages.length));
          await r.leave();
          await held?.cancel();
          final remaining = states.where((s) => s.mounted).length;
          expect(PixivImage.debugRecoveryIdle, isTrue);
          print(
            'QUEUE_EXIT $scenario before=$expected after=${requests()} mounted=$remaining idle=${PixivImage.debugRecoveryIdle}',
          );
          expect(remaining, 0);
          for (final i in pages) {
            source(i).release();
          }
          activity.recovered();
          await advance(950);
          await r.render.frames(count: 5);
          checkRequests(expected);
          expect(PixivImage.debugRecoveryIdle, isTrue);
          expect(r.view, findsNothing);
          expect(r.list.offset, 900);
          r.render.expectNoOverflowOrException();
          return;
        }
        TestGesture? drag;
        if (scenario.startsWith('scroll')) {
          if (scenario == 'scroll drag') {
            drag = await t.startGesture(const Offset(160, 530));
            await drag.moveBy(const Offset(0, -30));
            await advance(8);
            await drag.moveBy(const Offset(0, -310));
          } else {
            r.scroll.jumpTo(scenario == 'scroll far' ? 3600 : 310);
          }
          await advance(16);
          if (scenario == 'scroll far') {
            expect(r.page(1), findsNothing);
          } else {
            expect(r.page(1), findsOneWidget);
            expect(
              t.getRect(r.page(1)).bottom,
              lessThan(t.getRect(r.view).top),
            );
            expect(visible(), [2, 3, 4, 5]);
          }
        }
        final inPane = visible();
        for (var tick = 0; tick < pages.length + 1; tick++) {
          await advance(100);
          if (tick == 0 && drag != null) {
            // A skipped offscreen item must not consume a visible tile's turn.
            checkRequests([1, 2, 1, 1, 1]);
            await drag.cancel();
          }
        }
        final expected = [
          for (final i in pages)
            inPane.contains(i) && !(i == 1 && held != null) ? 2 : 1,
        ];
        print(
          'QUEUE $scenario visible=$inPane requests=${requests()} expected=$expected mounted=${r.mountedPages}',
        );
        checkRequests(expected);
        expect(PixivImage.debugRecoveryIdle, isTrue);
        for (final i in pages) {
          if (source(i).streams == 2) source(i).attempts.last.complete(true);
        }
        for (final i in pages) {
          if (source(i).streams == 2) await r.render.waitFor(r.frame(i));
        }
        if (held != null) {
          expect(retry(1).hitTestable(), findsOneWidget);
          await held.up();
          // A long press can be consumed by Tooltip. Its cancelled tap lets
          // deferred automatic recovery resume on the next 100ms tick.
          await advance(120);
          print('QUEUE_RELEASE $scenario requests=${requests()}');
          checkRequests([2, 2, 2]);
          source(1).attempts.last.complete(true);
          await r.render.waitFor(r.frame(1));
          expect(find.byType(PhotoZoomPage), findsNothing);
        }
        if (scenario == 'scroll nearby' ||
            scenario == 'scroll return' ||
            scenario == 'scroll bounce') {
          // A second notification while offscreen must not stack retries.
          activity.recovered();
          await advance(750);
          checkRequests([1, 2, 2, 2, 2]);
          expect(PixivImage.debugRecoveryIdle, isTrue);
          r.scroll.jumpTo(0);
          await advance(16);
          expect(retry(1).hitTestable(), findsOneWidget);
          if (scenario == 'scroll nearby') {
            await t.tap(retry(1).hitTestable());
          } else if (scenario == 'scroll bounce') {
            r.scroll.jumpTo(310);
            await advance(16);
            await advance(250);
            checkRequests([1, 2, 2, 2, 2]);
            r.scroll.jumpTo(0);
            await advance(16);
          }
          await advance(150);
          checkRequests([2, 2, 2, 2, 2]);
          source(1).attempts.last.complete(true);
          await r.render.waitFor(r.frame(1));
          r.scroll.jumpTo(310);
          await advance(16);
          r.scroll.jumpTo(0);
          await advance(300);
          checkRequests([2, 2, 2, 2, 2]);
          expect(PixivImage.debugRecoveryIdle, isTrue);
        }
        await r.render.frames(count: 5);
        await r.leave();
      },
      firstCover: (files) {
        final short = img.encodePng(img.Image(width: 480, height: 200));
        for (final i in pages) {
          files.scripts[_url(i)] = _RetryScript();
          files.images[_url(i, 'medium')] = short;
          files.images[_url(i)] = short;
        }
      },
    );
  }
}
