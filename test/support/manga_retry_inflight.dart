part of '../manga_lifetime_test.dart';

// Every case pauses after a real automatic retry has reached the file manager.
// 'before' and 'after' refer to the network event relative to the late result.
void _retryInflightCases() {
  for (final (success, last, order) in [
    (true, false, 'none'),
    (true, false, 'before'),
    (true, false, 'after'),
    (true, true, 'burst'),
    (true, false, 'still pending'),
    (false, false, 'none'),
    (false, false, 'before'),
    (false, false, 'after'),
    (false, false, 'burst'),
    (false, false, 'after resume'),
    (false, true, 'burst'),
    (false, false, 'still pending'),
  ]) {
    final label = 'success=$success last=$last signal=$order';
    final latePreview = success && order == 'after';
    final crossesResume = order == 'still pending';
    _case(
      'retry inflight: $label',
      (r) async {
        final t = r.tester;
        final activity = ImageActivity.instance;
        final url = _url(0);
        final script = r.files.scripts[url]!;
        final retry = find.descendant(
          of: r.page(0),
          matching: find.byType(TextButton),
        );
        final primary = find
            .descendant(
              of: r.page(0),
              matching: find.byType(CachedNetworkImage),
            )
            .first;
        final retired = <CachedNetworkImage>[];
        Future<void> advance(int ms) => t.pump(Duration(milliseconds: ms));
        void check(int count, {required bool pending}) {
          expect(
            script.streams,
            count,
            reason: 'file stream starts before coalescing',
          );
          expect(r.files.reads[url], count);
          expect(script.attempts, hasLength(count));
          expect(script.active, pending ? 1 : 0);
          expect(script.peak, 1);
          expect(r.jobs, isEmpty);
        }

        Future<void> reconnect() async {
          final revision = activity.recovery.value;
          activity.recovered();
          await advance(550);
          expect(activity.recovery.value, revision + 1);
        }

        Future<void> fail(int count) async {
          check(count, pending: true);
          retired.add(t.widget<CachedNetworkImage>(primary));
          script.attempts.last.complete(false);
          await r.render.waitFor(retry.hitTestable());
          check(count, pending: false);
        }

        await r.render.frames(count: 16);
        await fail(1);
        await reconnect();
        if (last) {
          await fail(2);
          await reconnect();
        }
        final attempt = last ? 3 : 2;
        await r.render.frames(count: 2);
        check(attempt, pending: true);
        expect(retry, findsNothing);
        expect(r.frame(0), findsNothing);
        final pending = t.widget<CachedNetworkImage>(primary);
        expect(pending.key, isNot(retired.last.key));
        final key = await r.key(0);
        expect(imageCache.statusForKey(key).pending, isTrue);
        final before = Map.of(r.files.reads);
        final revision = activity.recovery.value;
        final result = script.attempts.last;
        final state = t.state(r.view);
        final inBackground = order != 'none' && order != 'after resume';
        void lifecycle(AppLifecycleState state) =>
            t.binding.handleAppLifecycleStateChanged(state);
        try {
          lifecycle(AppLifecycleState.inactive);
          lifecycle(AppLifecycleState.hidden);
          lifecycle(AppLifecycleState.paused);
          expect(activity.paused, isTrue);
          if (order == 'before' || order == 'burst' || crossesResume) {
            activity.recovered();
            await advance(650);
            check(attempt, pending: true);
          }
          if (order == 'burst') activity.recovered();
          if (!crossesResume) result.complete(success);
          if (!success) retired.add(pending);
          if (order == 'burst') activity.recovered();
          // Yield for the existing codec/file stream without drawing the UI.
          await r.render.frames(count: 16);
          check(attempt, pending: crossesResume);
          if (order == 'after' || order == 'burst') activity.recovered();
          await advance(900);
          expect(activity.recovery.value, revision);
          expect(r.files.reads, before, reason: 'new read while paused');
          expect(
            r.files.calls.where((u) => u == url),
            hasLength(success && !crossesResume ? 1 : 0),
          );
          expect(PixivImage.debugRecoveryIdle, isTrue);
        } finally {
          lifecycle(AppLifecycleState.hidden);
          lifecycle(AppLifecycleState.inactive);
          lifecycle(AppLifecycleState.resumed);
        }
        expect(activity.recovery.value, revision + (inBackground ? 1 : 0));
        await advance(16);
        expect(t.state(r.view), same(state));
        final firstFrame = r.frame(0).evaluate().isNotEmpty;
        print(
          'INFLIGHT_RETURN $label firstFrame=$firstFrame attempts=${script.streams} peak=${script.peak}',
        );
        expect(firstFrame, success && !crossesResume);
        if (crossesResume) {
          // Even after a complete new debounce + queue cycle, the old read
          // still owns the attempt until its actual result is known.
          await reconnect();
          await advance(700);
          check(attempt, pending: true);
          expect(retry, findsNothing);
          expect(r.frame(0), findsNothing);
          result.complete(success);
          if (success) await r.render.waitFor(r.frame(0));
        }
        var total = attempt;
        if (!success) {
          if (order == 'after resume') {
            // Notify while the foreground is publishing the old failure.
            activity.recovered();
          }
          await r.render.frames(count: 16);
          if (!last) {
            if (order == 'none') {
              check(attempt, pending: false);
              expect(retry.hitTestable(), findsOneWidget);
              await reconnect();
            }
            // The remaining automatic attempt can start only once. Exhaust it
            // in two cases; let it succeed in the others to test stale errors.
            total++;
            check(total, pending: true);
            expect(retry, findsNothing);
            if (order == 'burst' || order == 'none') {
              await fail(total);
            }
          }
          if (last || order == 'burst' || order == 'none') {
            check(3, pending: false);
            await reconnect();
            await advance(700);
            check(3, pending: false);
            expect(retry.hitTestable(), findsOneWidget);
            await t.tap(retry.hitTestable());
            await advance(16);
            total++;
            check(total, pending: true);
          }
          script.attempts.last.complete(true);
          await r.render.waitFor(r.frame(0));
        }
        final handle = t.renderObject<RenderImage>(r.frame(0)).image!;
        final current = t.widget<CachedNetworkImage>(primary);
        if (latePreview) r.files.previewFailure!.complete();
        // Replay the actual error builders from retired primary attempts, rather
        // than incorrectly completing an already completed file Future twice.
        for (final old in retired) {
          expect(old.key, isNot(current.key));
          old.errorWidget!(
            t.element(primary),
            old.imageUrl,
            TimeoutException('retired retry'),
          );
        }
        activity.recovered();
        for (var frame = 0; frame < 18; frame++) {
          await r.render.frames(count: 1);
          expect(retry, findsNothing);
          expect(handle.debugDisposed, isFalse);
          expect(t.renderObject<RenderImage>(r.frame(0)).image, same(handle));
          check(total, pending: false);
        }
        expect(r.files.calls.where((u) => u == url), hasLength(1));
        expect(r.scroll.offset, 0);
        expect(find.text('1/$_count'), findsOneWidget);
        expect(
          PixivImage.debugRecoveryIdle && activity.debugRecoveryIdle,
          isTrue,
        );
        print(
          'INFLIGHT_END $label streams=${script.streams} reads=${script.attempts.length} old=${retired.length} sameFrame=true idle=true',
        );
        await r.leave();
        expect(handle.debugDisposed, isTrue);
      },
      firstCover: (files) {
        files.scripts[_url(0)] = _RetryScript();
        if (latePreview) files.previewFailure = Completer<void>();
      },
    );
  }
}
