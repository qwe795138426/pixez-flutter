part of '../manga_lifetime_test.dart';

// Model a file available for a new decode width only after the controlled
// retry succeeds. Count cache hits separately from unresolved attempts.
class _RotatedFile extends _RetryScript {
  bool stored = false;
  int hits = 0;

  @override
  Future<void> read() async {
    if (stored) {
      hits++;
      return;
    }
    await super.read();
    stored = true;
  }
}

void _retryRotationCases() {
  const portrait = Size(360, 640);
  const landscape = Size(720, 360);
  for (final (page, start, timing) in [
    (0, portrait, 'pending'),
    (0, landscape, 'pending'),
    (1, portrait, 'pending'),
    (1, landscape, 'pending'),
    (1, portrait, 'stored'),
    (1, landscape, 'stored'),
    (1, portrait, 'failure'),
    (1, landscape, 'failure'),
    (1, portrait, 'repeat'),
    (1, landscape, 'repeat'),
  ]) {
    final wide = start == landscape;
    final end = wide ? portrait : landscape;
    final oldWidth = wide ? 448 : 384;
    final width = wide ? 384 : 448;
    final label = 'page=${page + 1} $oldWidth->$width $timing';
    final file = _RotatedFile();
    final url = _url(page);
    _case(
      'retry rotation: $label',
      (r) async {
        final t = r.tester;
        final activity = ImageActivity.instance;
        final retry = find.descendant(
          of: r.page(page),
          matching: find.byType(TextButton),
        );
        Finder decoded(int px) => find.descendant(
          of: r.page(page),
          matching: find.byWidgetPredicate(
            (w) => w is RawImage && w.image?.width == px,
          ),
        );
        Future<void> step(int ms) => t.pump(Duration(milliseconds: ms));
        void lifecycle(AppLifecycleState state) =>
            t.binding.handleAppLifecycleStateChanged(state);
        void position() {
          if (page == 0) {
            expect(r.scroll.offset, 0);
            expect(find.text('1/$_count'), findsOneWidget);
            expect(
              t.getRect(r.page(0)).top,
              closeTo(t.getRect(r.view).top, .1),
            );
          } else {
            r.checkAnchor(page, within: .63);
          }
        }

        await r.render.frames(count: 16);
        await r.render.waitFor(decoded(480));
        if (page != 0) await r.moveTo(page, .63);
        file.attempts.single.complete(false);
        await r.render.waitFor(retry);
        position();
        activity.recovered();
        await step(550);
        await r.render.frames(count: 4);
        await r.render.waitFor(decoded(480));
        position();
        expect(file.attempts, hasLength(2));
        expect(file.active, 1);
        final oldPane = t.state(r.view);
        final oldPreview = t.renderObject<RenderImage>(decoded(480)).image!;
        final oldFrames = t
            .renderObjectList<RenderImage>(
              find.descendant(
                of: r.view,
                matching: find.byType(RawImage, skipOffstage: false),
                skipOffstage: false,
              ),
            )
            .map((render) => render.image)
            .nonNulls
            .where((image) => image.width == oldWidth)
            .toList();
        expect(oldFrames, isNotEmpty);
        final oldKey = await r.key(page);
        expect(imageCache.statusForKey(oldKey).pending, isTrue);
        final reads = Map.of(r.files.reads);
        int backgroundReads = 0;
        try {
          lifecycle(AppLifecycleState.inactive);
          lifecycle(AppLifecycleState.hidden);
          lifecycle(AppLifecycleState.paused);
          if (wide) t.view.physicalSize = end;
          t.binding.handleMemoryPressure();
          if (!wide) t.view.physicalSize = end;
          if (timing == 'repeat') {
            // Discard a deferred pane before it can ever start a decode.
            await step(16);
            t.view.physicalSize = start;
            await step(16);
            t.view.physicalSize = end;
          }
          if (timing == 'stored') file.attempts.last.complete(true);
          if (timing != 'failure') activity.recovered();
          await r.render.frames(count: 16);
          t.binding.handleMemoryPressure();
          await step(600);
          expect(activity.paused, isTrue);
          for (final e in r.files.reads.entries) {
            backgroundReads += e.value - (reads[e.key] ?? 0);
          }
          print(
            'ROTATE_BACKGROUND $label reads=$backgroundReads clients=${file.streams} oldPane=${oldPane.mounted} oldDisposed=${oldPreview.debugDisposed}',
          );
          expect(file.stored, timing == 'stored');
          if (!oldPane.mounted) expect(oldPreview.debugDisposed, isTrue);
        } finally {
          lifecycle(AppLifecycleState.hidden);
          lifecycle(AppLifecycleState.inactive);
          lifecycle(AppLifecycleState.resumed);
        }
        for (var n = 0; n < 12; n++) {
          await r.render.frames(count: 1);
          expect(decoded(oldWidth), findsNothing);
        }
        final newKey = await r.key(page);
        print(
          'ROTATE_HANDOFF $label clients=${file.streams} reads=${r.files.reads[url]} attempts=${file.attempts.length} hits=${file.hits} oldPane=${oldPane.mounted} oldPreviewDisposed=${oldPreview.debugDisposed} old=${imageCache.statusForKey(oldKey)} new=${imageCache.statusForKey(newKey)}',
        );
        expect(t.getRect(r.view).width, closeTo(wide ? 360 : 432, .1));
        expect(newKey, isNot(oldKey));
        expect(oldPane.mounted, isFalse);
        expect(oldPreview.debugDisposed, isTrue);
        expect(oldFrames.every((image) => image.debugDisposed), isTrue);
        expect(decoded(oldWidth), findsNothing);
        expect(file.attempts, hasLength(2));
        expect(file.streams, 3, reason: 'initial, retry, new decode width');
        expect(file.peak, 1);
        expect(r.files.reads[url], 2 + file.hits);
        expect(file.hits, timing == 'stored' ? 1 : 0);
        position();
        if (timing != 'stored') {
          // A pressure clear can drop the pending cache entry while a live
          // listener still awaits the same file. Inspect both independently.
          expect(imageCache.statusForKey(newKey).live, isTrue);
          expect(decoded(width), findsNothing);
          expect(file.active, 1);
          await r.render.waitFor(decoded(480));
          final preview = t.renderObject<RenderImage>(decoded(480)).image!;
          if (timing == 'failure') {
            file.attempts.last.complete(false);
            await r.render.waitFor(retry);
            await step(800);
            expect(file.attempts, hasLength(2));
            expect(file.active, 0);
            position();
            activity.recovered();
            await step(550);
            expect(file.attempts, hasLength(3));
          }
          file.attempts.last.complete(true);
          await r.render.waitFor(decoded(width));
          position();
          await r.render.frames(count: 3);
          expect(preview.debugDisposed, isTrue);
        } else {
          await r.render.waitFor(decoded(width));
        }
        await r.render.frames(count: 6);
        position();
        final current = t.renderObject<RenderImage>(decoded(width)).image!;
        expect(current.height, width * 5 ~/ 2);
        expect(decoded(oldWidth), findsNothing);
        final status = imageCache.statusForKey(oldKey);
        expect(status.live || status.pending, isFalse);
        expect(imageCache.statusForKey(newKey).live, isTrue);
        t.binding.handleMemoryPressure();
        await r.render.frames(count: 4);
        expect(imageCache.statusForKey(oldKey).untracked, isTrue);
        expect(current.debugDisposed, isFalse);
        expect(
          t.renderObject<RenderImage>(decoded(width)).image,
          same(current),
        );
        final job = await r.translate(page);
        job.finish();
        await r.render.waitFor(job.decoded);
        position();
        expect(r.jobs, hasLength(1));
        expect(t.getRect(job.decoded), t.getRect(r.page(page)));
        expect(file.peak, 1);
        expect(file.attempts, hasLength(timing == 'failure' ? 3 : 2));
        expect(r.files.reads[url], file.attempts.length + file.hits);
        expect(
          PixivImage.debugRecoveryIdle && activity.debugRecoveryIdle,
          isTrue,
        );
        await r.leave();
        expect(current.debugDisposed, isTrue);
        t.binding.handleMemoryPressure();
        await r.render.frames(count: 4);
        expect(imageCache.statusForKey(newKey).untracked, isTrue);
        expect(job.status.untracked, isTrue);
        expect(file.streams, timing == 'failure' ? 4 : 3);
        expect(
          backgroundReads,
          0,
          reason: 'rotation triggered reads while paused',
        );
        print(
          'ROTATE_END $label clients=${file.streams} reads=${r.files.reads[url]} attempts=${file.attempts.length} hits=${file.hits} peak=${file.peak} target=${page + 1} oldFrames=${oldFrames.length} released=true',
        );
      },
      firstCover: (files) {
        files.retryViewport = (
          start,
          1,
          const FakeViewPadding(top: 24, bottom: 24),
        );
        files.scripts[url] = file;
        files.images[url] = img.encodePng(img.Image(width: 480, height: 1200));
      },
    );
  }
}
