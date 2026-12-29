part of '../manga_lifetime_test.dart';

class _FileStreams extends P18Images {
  final sources = <StreamController<FileResponse>>[];

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) {
    final source = StreamController<FileResponse>();
    sources.add(source);
    return source.stream;
  }
}

class _SharedStreams extends _FileStreams with SharedImageReads {
  Future<List<FileResponse>> read([String key = 'a']) =>
      getFileStream(_url(0), key: key, withProgress: true).toList();
  FileInfo frame(String name) =>
      FileInfo(fs.file(name), FileSource.Cache, DateTime(2040), _url(0));
}

void _retryLifetimeCases() {
  for (final mode in ['timeout', 'dual', '403', 'limit']) {
    _case(
      'cover recovery: $mode',
      (r) async {
        final files = r.files;
        final original = files.scripts[_url(0)]!;
        final buttons = find.descendant(
          of: r.page(0),
          matching: find.byType(TextButton),
        );
        final preview = find.descendant(
          of: r.page(0),
          matching: find.byWidgetPredicate(
            (w) => w is RawImage && w.image?.width == 480,
          ),
        );
        Future<void> signal() async {
          ImageActivity.instance.recovered();
          ImageActivity.instance.recovered();
          await r.render.frames(count: 20);
        }

        await r.render.frames(count: 16);
        expect(files.previewReads, 1);
        if (mode == '403') {
          final request = RequestOptions(path: _url(0, 'medium'));
          files.previewFailure!.completeError(
            DioException.badResponse(
              statusCode: 403,
              requestOptions: request,
              response: Response<void>(
                requestOptions: request,
                statusCode: 403,
              ),
            ),
          );
        } else {
          files.previewFailure!.complete();
        }
        await r.render.frames(count: 5);
        expect(buttons, findsNothing);
        if (mode == 'dual') {
          original.attempts.single.complete(false);
          await r.render.waitFor(buttons.hitTestable());
          expect(buttons, findsOneWidget);
        }
        await r.render.frames(count: 8);
        expect(files.previewReads, 1);
        if (mode != 'limit') files.previewFailure = null;
        await signal();
        if (mode == '403') {
          expect(files.previewReads, 1);
          expect(preview, findsNothing);
        } else if (mode == 'limit') {
          expect(files.previewReads, 2);
          await signal();
          expect(files.previewReads, 3);
          await signal();
          expect(files.previewReads, 3);
        } else {
          await r.render.waitFor(preview);
          expect(files.previewReads, 2);
        }
        expect(buttons, findsNothing);
        expect(original.attempts, hasLength(mode == 'dual' ? 2 : 1));
        original.attempts.last.complete(true);
        await r.render.waitFor(r.frame(0));
        final reads = files.previewReads;
        await signal();
        expect(files.previewReads, reads);
        expect(buttons, findsNothing);
        expect(original.peak, 1);
        expect(PixivImage.debugRecoveryIdle, isTrue);
        await r.leave();
      },
      firstCover: (files) {
        files.scripts[_url(0)] = _RetryScript();
        files.previewFailure = Completer<void>();
      },
    );
  }
  test(
    'retry lifetime: file errors release the key and isolate accounts',
    () async {
      final files = _SharedStreams();
      final a = expectLater(files.read(), throwsA(isA<TimeoutException>()));
      final b = expectLater(files.read(), throwsA(isA<TimeoutException>()));
      final other = files.read('other-account');
      await Future<void>.delayed(Duration.zero);
      expect(files.sources, hasLength(2));
      files.sources.first.addError(TimeoutException('offline'));
      await files.sources.first.close();
      await a;
      await b;
      final retry = files.read();
      await Future<void>.delayed(Duration.zero);
      expect(files.sources, hasLength(3));
      final first = files.frame('retry');
      final second = files.frame('other');
      files.sources.last.add(first);
      await files.sources.last.close();
      files.sources[1].add(second);
      await files.sources[1].close();
      expect(await retry, [first]);
      expect(await other, [second]);
    },
  );

  test(
    'retry lifetime: stale refresh cannot detach a newer in-flight read',
    () async {
      final files = _SharedStreams();
      final old = files.read();
      await Future<void>.delayed(Duration.zero);
      final stale = files.frame('stale');
      final fresh = files.frame('fresh');
      files.sources.single.add(stale);
      await Future<void>.delayed(Duration.zero);
      final next = files.read();
      await Future<void>.delayed(Duration.zero);
      expect(files.sources, hasLength(2));
      files.sources.first.add(fresh);
      await files.sources.first.close();
      expect(await old, [stale, fresh]);
      final joined = files.read();
      await Future<void>.delayed(Duration.zero);
      expect(files.sources, hasLength(2));
      files.sources.last.add(fresh);
      await files.sources.last.close();
      expect(await next, [fresh]);
      expect(await joined, [fresh]);
    },
  );
  for (final scenario in [
    'preview first',
    'original first',
    'rotate',
    'dual rotate',
    'exit',
    'exit pressure',
  ]) {
    final dual = scenario.endsWith('first') || scenario == 'dual rotate';
    _case(
      'retry lifetime: $scenario',
      (r) async {
        final t = r.tester;
        final files = r.files;
        final original = _url(0);
        final buttons = find.descendant(
          of: r.page(0),
          matching: find.byType(TextButton),
        );
        void checkPage() {
          expect(find.text('1/$_count'), findsOneWidget);
          expect(r.scroll.offset, 0);
          expect(r.jobs, isEmpty);
          expect(t.getRect(r.page(0)).top, closeTo(t.getRect(r.view).top, .1));
        }

        void trace(String stage) {
          print(
            'RETRY_LIFE $scenario $stage original=${files.reads[original]} preview=${files.previewReads} buttons=${buttons.evaluate().length} hits=${buttons.hitTestable().evaluate().length}',
          );
        }

        await r.render.frames(count: 16);
        checkPage();
        expect(files.reads[original], 1);
        expect(files.previewReads, 1);
        if (dual && scenario != 'original first') {
          files.previewFailure!.complete();
          await r.render.frames(count: 4);
          trace('previewFailed');
          expect(buttons, findsNothing);
        }
        files.gates[0]!.complete();
        await r.render.frames(count: 5);
        if (scenario == 'original first') {
          files.previewFailure!.complete();
          await r.render.frames(count: 5);
        }
        trace('failed');
        expect(buttons, findsOneWidget);
        for (final spot in [
          Alignment.center,
          const Alignment(-.85, 0),
          const Alignment(.85, 0),
          const Alignment(0, -.85),
          const Alignment(0, .85),
        ]) {
          expect(buttons.hitTestable(at: spot), findsOneWidget);
        }
        final rect = t.getRect(buttons);
        expect(
          rect.top,
          greaterThanOrEqualTo(t.getRect(find.byType(CommonBackArea)).bottom),
        );
        expect(files.previewReads, 1);
        expect(files.reads[original], 1);
        await t.tapAt(rect.center);
        await r.render.frames(count: 5);
        trace('pending');
        checkPage();
        expect(buttons, findsNothing);
        expect(files.reads[original], 2);
        expect(files.previewReads, 1);
        final key = await r.key(0);
        expect(imageCache.statusForKey(key).pending, isTrue);
        if (scenario.startsWith('exit')) {
          final pressure = scenario.endsWith('pressure');
          final state = t.state(r.view);
          final loader = t.state(
            find.descendant(of: r.page(0), matching: find.byType(Image)).first,
          );
          await r.leave();
          expect(loader.mounted, isFalse);
          if (pressure) {
            t.binding.handleMemoryPressure();
            await r.render.frames(count: 3);
            expect(imageCache.statusForKey(key).untracked, isTrue);
          }
          files.retryCover.complete();
          await r.render.frames(count: 16);
          final status = imageCache.statusForKey(key);
          print(
            'RETRY_EXIT pressure=$pressure status=$status mounted=${state.mounted}/${loader.mounted}',
          );
          expect(files.calls.where((url) => url == original), hasLength(1));
          expect(files.reads[original], 2);
          expect(state.mounted || loader.mounted, isFalse);
          expect(status.pending || status.live, isFalse);
          expect(status.keepAlive, !pressure);
          expect(r.view, findsNothing);
          expect(r.jobs, isEmpty);
          expect(r.list.offset, 900);
          t.binding.handleMemoryPressure();
          await r.render.frames(count: 3);
          expect(imageCache.statusForKey(key).untracked, isTrue);
          r.render.expectNoOverflowOrException();
          return;
        }
        if (scenario.endsWith('rotate')) {
          for (final size in [
            const Size(720, 360),
            const Size(360, 640),
            const Size(720, 360),
          ]) {
            t.view.physicalSize = size;
            for (var n = 0; n < 8; n++) {
              await r.render.frames(count: 1);
              checkPage();
            }
            expect(
              t.getRect(r.view).width,
              closeTo(size.width == 720 ? 432 : 360, .1),
            );
            trace('width=${size.width}');
            expect(buttons, findsNothing);
            expect(files.reads[original], 2);
            expect(files.previewReads, 1);
            expect(imageCache.statusForKey(await r.key(0)).pending, isTrue);
          }
        }
        files.retryCover.complete();
        final width = (t.getRect(r.view).width / 64).ceil() * 64;
        await r.render.waitFor(
          find.descendant(
            of: r.page(0),
            matching: find.byWidgetPredicate(
              (w) => w is RawImage && w.image?.width == width,
            ),
          ),
        );
        await r.render.frames(count: 4);
        trace('decoded');
        checkPage();
        expect(buttons, findsNothing);
        expect(files.reads[original], 2);
        expect(files.previewReads, 1);
        await r.leave();
      },
      firstCover: (files) {
        files.failCoverOnce = true;
        files.gates[0] = Completer<void>();
        if (dual) files.previewFailure = Completer<void>();
      },
    );
  }
}
