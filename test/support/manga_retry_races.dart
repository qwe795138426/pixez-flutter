part of '../manga_lifetime_test.dart';

class _RetryScript {
  final attempts = <Completer<bool>>[];
  int streams = 0;
  int active = 0;
  int peak = 0;

  Future<void> read() async {
    final result = Completer<bool>();
    attempts.add(result);
    active++;
    if (active > peak) peak = active;
    try {
      if (!await result.future) throw TimeoutException('offline retry');
    } finally {
      active--;
    }
  }

  void release() {
    for (final attempt in attempts) {
      if (!attempt.isCompleted) attempt.complete(true);
    }
  }
}

void _retryRaceCases() {
  for (final scenario in [
    'manual then signal',
    'before notify',
    'same tick',
    'before drain',
    'pointer across drain',
    'cancel across drain',
    'two failures',
    'three failures',
    'automatic limit',
    'late callbacks',
  ]) {
    final lateFailure = scenario == 'late callbacks';
    _case(
      'retry race: $scenario',
      (r) async {
        final t = r.tester;
        final s = r.files.scripts[_url(0)]!;
        final activity = ImageActivity.instance;
        final buttons = find.descendant(
          of: r.page(0),
          matching: find.byType(TextButton),
        );
        final images = find.descendant(
          of: r.page(0),
          matching: find.byType(CachedNetworkImage),
        );
        Future<void> advance(int ms) => t.pump(Duration(milliseconds: ms));
        void check(int n, {required bool pending}) {
          expect(s.streams, n, reason: 'client requests');
          expect(r.files.reads[_url(0)], n, reason: 'underlying file reads');
          expect(s.attempts, hasLength(n));
          expect(s.active, pending ? 1 : 0);
          expect(s.peak, 1);
          expect(r.files.previewReads, 1);
          expect(
            find.byType(PhotoZoomPage),
            findsNothing,
            reason: 'release over retry must not open the parent image',
          );
          expect(find.text('1/$_count'), findsOneWidget);
          expect(r.scroll.offset, 0);
          expect(r.jobs, isEmpty);
        }

        Future<void> fail(int n) async {
          check(n, pending: true);
          s.attempts.last.complete(false);
          await r.render.waitFor(buttons.hitTestable());
          check(n, pending: false);
          expect(buttons, findsOneWidget);
          expect(t.widget<TextButton>(buttons).onPressed, isNotNull);
          expect(r.frame(0), findsNothing);
        }

        Future<void> pending(int n) async {
          await r.render.frames(
            count: 3,
            step: const Duration(milliseconds: 10),
          );
          check(n, pending: true);
          expect(buttons, findsNothing);
          expect(imageCache.statusForKey(await r.key(0)).pending, isTrue);
        }

        await r.render.frames(count: 16);
        expect(activity.paused, isFalse);
        final revision = activity.recovery.value;
        final initial = t.widget<CachedNetworkImage>(images.first);
        await fail(1);
        final oldTap = t.widget<TextButton>(buttons).onPressed!;
        var expected = 2;
        switch (scenario) {
          case 'manual then signal':
            await t.tap(buttons.hitTestable());
            activity.recovered();
            activity.recovered();
          case 'before notify':
          case 'same tick':
          case 'before drain':
            activity.recovered();
            final ms = switch (scenario) {
              'before notify' => 449,
              'same tick' => 450,
              _ => 549,
            };
            await advance(ms);
            expect(activity.recovery.value, revision + (ms >= 450 ? 1 : 0));
            expect(s.streams, 1);
            await t.tap(buttons.hitTestable());
          case 'pointer across drain':
          case 'cancel across drain':
            activity.recovered();
            await advance(549);
            final touch = await t.startGesture(
              t.getCenter(buttons.hitTestable()),
            );
            await advance(1);
            expect(s.streams, 1);
            expect(buttons.hitTestable(), findsOneWidget);
            if (scenario == 'pointer across drain') {
              await touch.up();
            } else {
              await touch.cancel();
              await advance(110);
            }
            await advance(1);
            expect(s.streams, 2);
          case 'two failures':
          case 'three failures':
            final failures = scenario == 'two failures' ? 2 : 3;
            for (var n = 2; n <= failures; n++) {
              await t.tap(buttons.hitTestable());
              await pending(n);
              await fail(n);
              await advance(700);
              check(n, pending: false);
            }
            expected = failures + 1;
            await t.tap(buttons.hitTestable());
          case 'automatic limit':
            for (var n = 2; n <= 3; n++) {
              activity.recovered();
              await advance(550);
              await pending(n);
              await fail(n);
            }
            activity.recovered();
            await advance(700);
            check(3, pending: false);
            expect(buttons.hitTestable(), findsOneWidget);
            expected = 4;
            await t.tap(buttons.hitTestable());
          case 'late callbacks':
            await t.tap(buttons.hitTestable());
        }
        await pending(expected);
        await advance(750);
        check(expected, pending: true);
        expect(buttons, findsNothing);
        s.attempts.last.complete(true);
        await r.render.waitFor(r.frame(0));
        final rendered = t.renderObject<RenderImage>(r.frame(0)).image!;
        final key = await r.key(0);
        if (lateFailure) {
          // A real preview read outlives the retry. Also replay the retired
          // primary error callback, not a second completion of a Future.
          expect(r.files.previewFailure!.isCompleted, isFalse);
          r.files.previewFailure!.complete();
          await r.render.frames(count: 4);
          final current = t.widget<CachedNetworkImage>(images.first);
          expect(current.key, isNot(initial.key));
          initial.errorWidget!(
            t.element(images.first),
            initial.imageUrl,
            TimeoutException('retired attempt'),
          );
          oldTap();
          await r.render.frames(count: 3);
        }
        // Flush the automatic recovery queue again after success. A stale
        // failure flag can restart a request even if no error UI was painted.
        activity.recovered();
        await advance(700);
        await r.render.frames(count: 4);
        check(expected, pending: false);
        expect(buttons, findsNothing);
        expect(rendered.debugDisposed, isFalse);
        expect(t.renderObject<RenderImage>(r.frame(0)).image, same(rendered));
        expect(imageCache.statusForKey(key).live, isTrue);
        expect(r.files.calls.where((url) => url == _url(0)), hasLength(1));
        print(
          'RETRY_RACE $scenario signals=${activity.recovery.value - revision} streams=${s.streams} reads=${s.attempts.length} peak=${s.peak} preview=${r.files.previewReads} sameFrame=true',
        );
        await r.leave();
        expect(rendered.debugDisposed, isTrue);
      },
      firstCover: (files) {
        files.scripts[_url(0)] = _RetryScript();
        if (lateFailure) files.previewFailure = Completer<void>();
      },
    );
  }
}
