part of '../manga_lifetime_test.dart';

void _recoveryReturnCases() {
  for (final scenario in [
    'fullscreen',
    'menu',
    'deck',
    'neighbor',
    'menu no signal',
    'fullscreen no signal',
    'deck no signal',
    'menu queued',
    'menu manual',
    'menu then exit',
  ]) {
    final neighbor = scenario == 'neighbor';
    final deck = scenario.startsWith('deck');
    final fullscreen = scenario.startsWith('fullscreen');
    final silent = scenario.endsWith('no signal');
    final queued = scenario == 'menu queued';
    final pages = [1, 2, if (!neighbor) 5];
    _case(
      'recovery return: $scenario',
      (r) async {
        final t = r.tester;
        final activity = ImageActivity.instance;
        _RetryScript source(int i) => r.files.scripts[_url(i)]!;
        Finder retry(int i) => find.descendant(
          of: r.page(i),
          matching: find.byType(TextButton, skipOffstage: false),
          skipOffstage: false,
        );
        List<int> counts() => [for (final i in pages) source(i).streams];
        void check(int first, int second) {
          final expected = [first, second, if (!neighbor) 1];
          expect(counts(), expected, reason: 'stream starts before coalescing');
          expect([for (final i in pages) r.files.reads[_url(i)]], expected);
          expect(r.jobs, isEmpty);
          for (final i in pages) {
            expect(source(i).peak, 1);
          }
        }

        Future<void> advance(int ms) => t.pump(Duration(milliseconds: ms));
        Future<void> signal() async {
          final before = activity.recovery.value;
          activity.recovered();
          await advance(450);
          expect(activity.recovery.value, before + 1);
        }

        await r.render.frames(count: 16);
        final entry = t.state(r.view);
        final route = ModalRoute.of(entry.context)!;
        final nav = Navigator.of(entry.context);
        for (final i in pages) {
          source(i).attempts.single.complete(false);
        }
        for (final i in pages) {
          await r.render.waitFor(retry(i));
        }
        expect(retry(1).hitTestable(), findsOneWidget);
        if (!neighbor)
          expect(
            t.getRect(r.page(5)).top,
            greaterThan(t.getRect(r.view).bottom),
          );
        if (queued) await signal();
        final pager = neighbor
            ? t.widget<PageView>(find.byType(PageView).first).controller
            : null;
        if (neighbor) {
          pager!.jumpToPage(1);
        } else if (deck) {
          r.files.deck!.value = 1;
        } else if (fullscreen) {
          await t.tapAt(const Offset(150, 92));
        } else {
          await t.tap(find.byIcon(Icons.more_horiz).hitTestable());
        }
        await r.render.frames(count: 12);
        if (neighbor) {
          expect(pager!.page, 1);
        } else if (deck) {
          expect(find.text('Other tab'), findsOneWidget);
          expect(TickerMode.valuesOf(entry.context).enabled, isFalse);
        } else {
          expect(route.isCurrent, isFalse);
          if (fullscreen) expect(find.byType(PhotoZoomPage), findsOneWidget);
        }
        print('HIDDEN $scenario before network reads=${counts()}');
        check(1, 1);
        if (!silent && !queued) {
          for (var n = 0; n < 2; n++) {
            await signal();
            await advance(500);
          }
        }
        await advance(500);
        print(
          'COVERED $scenario reads=${counts()} mounted=${entry.mounted} idle=${PixivImage.debugRecoveryIdle}',
        );
        check(1, 1);
        expect(PixivImage.debugRecoveryIdle, isTrue);
        if (neighbor) {
          pager!.jumpToPage(0);
        } else if (deck) {
          r.files.deck!.value = 0;
        } else {
          nav.pop();
        }
        if (scenario == 'menu then exit') {
          await advance(16);
          await r.leave();
          await advance(700);
          check(1, 1);
          expect(PixivImage.debugRecoveryIdle, isTrue);
          return;
        }
        // Sample from the return action, including the transition. The
        // 100ms queue should start both visible reads within this window.
        final startedAt = <int, int>{};
        for (var frame = 1; frame <= 9; frame++) {
          await r.render.frames(count: 1);
          for (final i in pages) {
            if (source(i).streams > 1)
              startedAt.putIfAbsent(i, () => frame * 50);
          }
        }
        expect(startedAt.keys, silent ? isEmpty : unorderedEquals([1, 2]));
        expect(route.isCurrent, isTrue);
        expect(r.view, findsOneWidget);
        if (!neighbor) expect(t.state(r.view), same(entry));
        print(
          'RETURN $scenario reads=${counts()} retained=${entry.mounted} startedByMs=$startedAt idle=${PixivImage.debugRecoveryIdle}',
        );
        if (silent) {
          check(1, 1);
          await t.tap(retry(1).hitTestable());
          await advance(20);
          check(2, 1);
        } else {
          check(2, 2);
          if (scenario == 'menu manual') {
            source(1).attempts.last.complete(false);
            await r.render.waitFor(retry(1).hitTestable());
            await advance(550);
            check(2, 2);
            await t.tap(retry(1).hitTestable());
            await advance(20);
            check(3, 2);
          }
        }
        final expected = scenario == 'menu manual' ? 3 : 2;
        for (final i in [1, if (!silent) 2]) {
          source(i).attempts.last.complete(true);
          await r.render.waitFor(r.frame(i));
        }
        await advance(800);
        check(expected, silent ? 1 : 2);
        expect(PixivImage.debugRecoveryIdle, isTrue);
        expect(r.scroll.offset, 0);
        expect(find.byType(PhotoZoomPage), findsNothing);
        await r.leave();
        expect(PixivImage.debugRecoveryIdle, isTrue);
      },
      firstCover: (files) {
        if (deck) {
          files.deck = ValueNotifier<int>(0);
          addTearDown(files.deck!.dispose);
        }
        files.neighbor = neighbor;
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
