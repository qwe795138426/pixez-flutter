part of '../manga_lifetime_test.dart';

void _coverRetryCases() {
  for (final (size, scale, padding) in [
    (const Size(360, 640), 1.0, const FakeViewPadding(top: 24, bottom: 24)),
    (
      const Size(320, 568),
      2.0,
      const FakeViewPadding(top: 44, right: 24, bottom: 24),
    ),
    (const Size(640, 360), 1.0, const FakeViewPadding(left: 32, top: 24)),
    (const Size(568, 320), 2.0, const FakeViewPadding(top: 36, right: 36)),
  ]) {
    _case(
      'cover hit: $size scale=$scale',
      (r) async {
        final t = r.tester;
        await r.render.frames(count: 14);
        final pane = t.getRect(r.view);
        final cover = r.page(0);
        final before = t.getRect(cover);
        expect(before.height, closeTo(pane.width * 140 / 480, .1));
        final controls = [
          find.byType(CommonBackArea),
          find.byType(MangaTranslateButton),
          for (final icon in [Icons.save_alt, Icons.more_horiz])
            find
                .ancestor(
                  of: find.byIcon(icon),
                  matching: find.byType(IconButton),
                )
                .first,
        ];
        final chrome = controls.map(t.getRect).toList();
        final retry = find.descendant(
          of: cover,
          matching: find.byType(TextButton),
        );
        expect(retry, findsNothing);
        r.files.gates[0]!.complete();
        await r.render.waitFor(retry);
        // The very first frame that presents a retry must already be safe.
        final box = t.getRect(retry);
        final spots = [
          Alignment.center,
          const Alignment(-.85, 0),
          const Alignment(.85, 0),
          const Alignment(0, -.85),
          const Alignment(0, .85),
        ];
        final hits = [
          for (final spot in spots)
            retry.hitTestable(at: spot).evaluate().isNotEmpty,
        ];
        print(
          'COVER_HIT $size scale=$scale before=$before retry=$box hits=$hits chrome=$chrome',
        );
        expect(hits, everyElement(isTrue));
        expect(box.shortestSide, greaterThanOrEqualTo(48));
        expect(box.top, greaterThanOrEqualTo(padding.top));
        expect(box.left, greaterThanOrEqualTo(padding.left));
        expect(box.right, lessThanOrEqualTo(size.width - padding.right));
        expect(box.bottom, lessThanOrEqualTo(size.height - padding.bottom));
        for (final control in chrome) {
          expect(box.overlaps(control), isFalse);
        }
        expect(controls.map(t.getRect), chrome);
        expect(r.scroll.offset, 0);
        expect(r.files.reads[_url(0)], 1);
        await t.tapAt(box.center);
        await r.render.frames(count: 3);
        expect(r.files.reads[_url(0)], 2);
        expect(retry, findsNothing);
        expect(r.jobs, isEmpty);
        expect(r.view, findsOneWidget);
        r.files.retryCover.complete();
        await r.render.waitFor(
          find.descendant(
            of: cover,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is RawImage &&
                  w.image?.width == (pane.width / 64).ceil() * 64,
            ),
          ),
        );
        await r.render.frames(count: 4);
        expect(t.getRect(cover), before);
        expect(controls.map(t.getRect), chrome);
        expect(r.scroll.offset, 0);
        expect(find.text('1/$_count'), findsOneWidget);
        expect(r.jobs, isEmpty);
        expect(r.files.reads[_url(0)], 2);
        if (scale == 1) {
          // A separate, intentional toolbar tap must still target page one.
          final translation = await r.translate(0);
          translation.finish();
          await r.render.waitFor(translation.decoded);
        }
        await t.tap(controls.first.hitTestable());
        await r.render.frames(count: 16);
        expect(r.view, findsNothing);
        expect(r.card.hitTestable(), findsOneWidget);
        r.render.expectNoOverflowOrException();
      },
      firstCover: (files) {
        files.retryViewport = (size, scale, padding);
        files.failCoverOnce = true;
        files.gates[0] = Completer<void>();
      },
    );
  }
}

void _firstOpenCases() {
  for (final (label, heights, order, retry) in [
    ('cover first', [1200, 1000, 80], [0, 1, 2], false),
    ('cover last', [80, 1000, 1200], [2, 1, 0], false),
    ('all short', [80, 100, 120], [1, 0, 2], false),
    ('cover retry', [1200, 80, 1000], [0, 2, 1], true),
  ]) {
    _case(
      'first open: $label',
      (r) async {
        final tester = r.tester;
        final samples = <double>[];
        final badges = <String>{};
        bool hasProgress() {
          final pane = tester.widget<ArtworkScrollView>(r.view);
          return pane.shelf.read().any(
            (entry) => entry.key == (true, pane.art.id),
          );
        }

        Future<void> sample() async {
          await r.render.frames(
            count: 1,
            step: const Duration(milliseconds: 16),
          );
          if (r.view.evaluate().isEmpty || !r.scroll.hasClients) return;
          samples.add(r.scroll.offset);
          if (samples.length > 36) {
            expect(r.page(0), findsOneWidget);
            expect(
              tester.getRect(r.page(0)).top,
              closeTo(tester.getRect(r.view).top, .1),
            );
          }
          final labels = tester
              .widgetList<Text>(
                find.descendant(of: r.view, matching: find.byType(Text)),
              )
              .map((t) => t.data)
              .whereType<String>()
              .where((s) => s.endsWith('/$_count'));
          badges.addAll(labels);
        }

        Future<void> until(Finder finder) async {
          for (var n = 0; n < 100 && finder.evaluate().isEmpty; n++) {
            await sample();
          }
          expect(finder, findsWidgets);
        }

        for (var n = 0; n < 36; n++) {
          await sample();
        }
        expect(r.view, findsOneWidget);
        expect(hasProgress(), isFalse);
        for (var i = 0; i < 3; i++) {
          await until(
            find.descendant(
              of: r.page(i),
              skipOffstage: false,
              matching: find.byWidgetPredicate(
                (w) => w is RawImage && w.image?.width == 480,
                skipOffstage: false,
              ),
            ),
          );
          expect(r.frame(i), findsNothing);
        }
        final initial = r.scroll.offset;
        final button = find.descendant(
          of: r.page(0),
          matching: find.byType(TextButton),
        );
        for (final i in order) {
          r.files.gates[i]!.complete();
          if (retry && i == 0) {
            await until(button);
            expect(r.files.reads[_url(0)], 1);
            await sample();
            await tester.tap(button.hitTestable());
            await sample();
            expect(button, findsNothing);
            expect(r.files.reads[_url(0)], 2);
            expect(r.frame(0), findsNothing);
            r.files.retryCover.complete();
          }
          await until(r.frame(i));
          // The Hero cover reserves its advertised ratio even if the bytes
          // disagree. The other pages use the decoded image's aspect ratio.
          final frame = tester.widget<RawImage>(r.frame(i)).image!;
          expect(frame.height, closeTo(heights[i] * .8, 1));
          expect(
            tester.getRect(r.page(i)).height,
            closeTo(i == 0 ? 105 : heights[i] * .75, 1),
          );
          await sample();
        }
        for (var n = 0; n < 8; n++) {
          await sample();
        }
        final top = tester.getRect(r.page(0)).top - tester.getRect(r.view).top;
        final peak = samples
            .map((p) => p.abs())
            .reduce((a, b) => a > b ? a : b);
        await tester.tap(find.text('翻译本页').hitTestable());
        await r.render.frames(count: 4);
        final job = r.jobs.single;
        final target =
            List.generate(_count, (n) => _url(n, 'large')).indexOf(job.url) + 1;
        print(
          'FIRST_OPEN $label initial=$initial peak=$peak top=$top badges=$badges target=$target progress=${hasProgress()}',
        );
        expect(peak, closeTo(0, .1));
        expect(top, closeTo(0, .1));
        expect(badges, {'1/$_count'});
        expect(find.text('1/$_count'), findsOneWidget);
        expect(hasProgress(), isFalse);
        expect(job.url, _url(0, 'large'));
        job.finish();
        await r.render.waitFor(job.decoded);
        expect(tester.getRect(job.decoded), tester.getRect(r.page(0)));
        expect(find.text('查看原图'), findsOneWidget);
        expect(r.scroll.offset, 0);
        expect(hasProgress(), isFalse);
        final pane = tester.widget<ArtworkScrollView>(r.view);
        if (label == 'all short') {
          // Once the user scrolls, the pane center must take over, even if
          // the short cover remains visible. A new tap must not toggle page 1.
          final gesture = await tester.startGesture(const Offset(180, 430));
          await gesture.moveBy(const Offset(0, -32));
          await gesture.moveBy(const Offset(0, -45));
          await tester.pump();
          await gesture.up();
          await r.render.frames(count: 3);
          expect(r.scroll.offset, inExclusiveRange(0, 105));
          r.checkAnchor(3, label: '翻译本页');
          final next = await r.translate(3);
          next.finish();
          await r.render.waitFor(next.decoded);
          expect(hasProgress(), isTrue);
        }
        await r.leave();
        if (label != 'all short') {
          expect(
            pane.shelf.read().any((e) => e.key == (true, pane.art.id)),
            isFalse,
          );
        }
      },
      firstCover: (files) {
        files.failCoverOnce = retry;
        final short = img.encodePng(img.Image(width: 480, height: 140));
        for (var i = 0; i < 3; i++) {
          files.images[_url(i, 'medium')] = short;
          files.images[_url(i)] = img.encodePng(
            img.Image(width: 480, height: heights[i]),
          );
          files.gates[i] = Completer<void>();
        }
      },
    );
  }
}
