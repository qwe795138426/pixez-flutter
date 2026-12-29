part of '../manga_lifetime_test.dart';

void _recoveryLifecycleCases() {
  for (final label in [
    'menu resume first',
    'menu dismiss first',
    'fullscreen resume first',
    'deck dismiss first',
    'silent resume first',
    'silent dismiss first',
    'silent deck dismiss first',
    'debouncing dismiss first',
    'queued dismiss first',
    'queued resume first',
    'exit queued dismiss first',
    'deferred plus new dismiss first',
    'exit resume first',
    'exit dismiss first',
  ]) {
    final deck = label.contains('deck');
    final fullscreen = label.startsWith('fullscreen');
    final silent = label.startsWith('silent');
    final exiting = label.startsWith('exit');
    final closeFirst = label.endsWith('dismiss first');
    final debounce = label.startsWith('debouncing');
    final queued = label.contains('queued');
    final deferred = label.startsWith('deferred');
    const pages = [1, 2, 5];
    _case(
      'recovery lifecycle: $label',
      (r) async {
        final t = r.tester;
        final a = ImageActivity.instance;
        final binding = t.binding;
        _RetryScript source(int i) => r.files.scripts[_url(i)]!;
        Finder retry(int i) => find.descendant(
          of: r.page(i),
          matching: find.byType(TextButton, skipOffstage: false),
          skipOffstage: false,
        );
        List<int> counts() => [for (final i in pages) source(i).streams];
        void check(int first, int second) {
          final expected = [first, second, 1];
          expect(
            counts(),
            expected,
            reason: 'original streams, before coalescing',
          );
          expect([for (final i in pages) r.files.reads[_url(i)]], expected);
          expect(r.jobs, isEmpty);
          for (final i in pages) {
            expect(source(i).peak, 1);
          }
        }

        Future<void> advance(int ms) => t.pump(Duration(milliseconds: ms));
        void foreground() {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          expect(a.paused, isFalse);
        }

        await r.render.frames(count: 16);
        final state = t.state(r.view);
        final route = ModalRoute.of(state.context)!;
        final nav = Navigator.of(state.context);
        void dismiss() {
          if (deck) {
            r.files.deck!.value = 0;
          } else {
            nav.pop();
          }
        }

        for (final i in pages) {
          source(i).attempts.single.complete(false);
        }
        for (final i in pages) {
          await r.render.waitFor(retry(i));
        }
        expect(t.getRect(r.page(5)).top, greaterThan(t.getRect(r.view).bottom));
        if (deck) {
          r.files.deck!.value = 1;
        } else if (fullscreen) {
          await t.tapAt(const Offset(150, 92));
        } else {
          await t.tap(find.byIcon(Icons.more_horiz).hitTestable());
        }
        await r.render.frames(count: 14);
        if (deck) {
          expect(TickerMode.valuesOf(state.context).enabled, isFalse);
        } else {
          expect(route.isCurrent, isFalse);
        }
        if (fullscreen) expect(find.byType(PhotoZoomPage), findsOneWidget);
        check(1, 1);
        final start = a.recovery.value;
        if (debounce || queued || deferred) {
          a.recovered();
          await advance(
            debounce
                ? 449
                : queued
                ? 450
                : 750,
          );
          expect(a.recovery.value, start + (debounce ? 0 : 1));
          expect(PixivImage.debugRecoveryIdle, !queued);
        }
        final beforePause = a.recovery.value;
        final reads = Map.of(r.files.reads);
        try {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          expect(a.paused, isTrue);
          for (final ms in [600, 50, 575]) {
            if (!silent && !debounce && !queued) a.recovered();
            await advance(ms);
            expect(a.recovery.value, beforePause);
            expect(r.files.reads, reads, reason: 'no background file reads');
          }
          if (closeFirst) {
            dismiss();
            await advance(800);
            expect(
              r.files.reads,
              reads,
              reason: 'still backgrounded after dismiss',
            );
          }
          check(1, 1);
          expect(PixivImage.debugRecoveryIdle, isTrue);
        } finally {
          foreground();
        }
        expect(a.debugRecoveryIdle, isTrue);
        expect(
          a.recovery.value - start,
          silent
              ? 0
              : deferred
              ? 2
              : 1,
        );
        if (!closeFirst) {
          await r.render.frames(count: 18);
          check(1, 1);
          expect(PixivImage.debugRecoveryIdle, isTrue);
          dismiss();
        }
        if (exiting) {
          await advance(16);
          await r.leave();
          expect(PixivImage.debugRecoveryIdle && a.debugRecoveryIdle, isTrue);
          await advance(950);
          check(1, 1);
          expect(state.mounted, isFalse);
          expect(PixivImage.debugRecoveryIdle, isTrue);
          print(
            'LIFE_EXIT $label counts=${counts()} idle=${PixivImage.debugRecoveryIdle} networkIdle=${a.debugRecoveryIdle}',
          );
          return;
        }
        // Fail the first visible retry immediately, before any redundant
        // delayed foreground signal could trigger another recovery.
        final byMs = <int, int>{};
        for (var frame = 1; frame <= 24; frame++) {
          await r.render.frames(count: 1);
          for (final i in [1, 2]) {
            if (source(i).streams > 1 && !byMs.containsKey(i)) {
              byMs[i] = frame * 50;
              source(i).attempts[1].complete(i == 2);
            }
          }
        }
        print(
          'LIFE_RETURN $label counts=${counts()} startedByMs=$byMs signals=${a.recovery.value - start} idle=${PixivImage.debugRecoveryIdle}',
        );
        expect(route.isCurrent, isTrue);
        expect(t.state(r.view), same(state));
        expect(PixivImage.debugRecoveryIdle, isTrue);
        if (silent) {
          check(1, 1);
          expect(a.recovery.value, start);
          await t.tap(retry(1).hitTestable());
          await advance(20);
          check(2, 1);
        } else {
          check(2, 2);
          await r.render.waitFor(r.frame(2));
          expect(retry(1).hitTestable(), findsOneWidget);
          // A separate, new network recovery must still have one retry left.
          a.recovered();
          await advance(550);
          check(3, 2);
          source(1).attempts.last.complete(false);
          await r.render.waitFor(retry(1).hitTestable());
          a.recovered();
          await advance(800);
          check(3, 2);
          await t.tap(retry(1).hitTestable());
          await advance(20);
          check(4, 2);
        }
        source(1).attempts.last.complete(true);
        await r.render.waitFor(r.frame(1));
        await advance(850);
        check(silent ? 2 : 4, silent ? 1 : 2);
        expect(PixivImage.debugRecoveryIdle && a.debugRecoveryIdle, isTrue);
        await r.leave();
        expect(PixivImage.debugRecoveryIdle && a.debugRecoveryIdle, isTrue);
      },
      firstCover: (files) {
        if (deck) {
          files.deck = ValueNotifier<int>(0);
          addTearDown(files.deck!.dispose);
        }
        final short = img.encodePng(img.Image(width: 480, height: 200));
        for (var i = 1; i <= 5; i++) {
          files.images[_url(i, 'medium')] = short;
          files.images[_url(i)] = short;
        }
        for (final i in pages) {
          files.scripts[_url(i)] = _RetryScript();
        }
      },
    );
  }
}
