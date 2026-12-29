import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file/file.dart' show File;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/store/user_setting.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';
import 'support/reading_ui_fixture.dart';

class _DelayedImages extends P18Images {
  final gate = Completer<void>();
  final waiting = <String>[];
  _DelayedImages() {
    images['$p18ImageHost/late.png'] = p18Image(0);
  }
  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    if (url.endsWith('/late.png')) {
      waiting.add(url);
      await gate.future;
    }
    return super.getSingleFile(url, key: key, headers: headers);
  }
}

/// Measure the actual destination of painted pixels, not the possibly much
/// larger RawImage layout box. Ignore offstage / zero-opacity descendants.
List<(ui.Image, Rect)> _painted(Finder finder, Size viewport) {
  final frames = <(ui.Image, Rect)>[];
  for (final element in finder.evaluate()) {
    final box = element.findRenderObject()! as RenderImage;
    if (!box.hasSize || box.image == null || !box.attached) continue;
    bool painted = true;
    for (RenderObject node = box; node.parent != null; node = node.parent!) {
      if (!node.parent!.paintsChild(node)) {
        painted = false;
        break;
      }
    }
    if (!painted) continue;
    final image = box.image!;
    final dest = applyBoxFit(
      box.fit ?? BoxFit.scaleDown,
      Size(image.width / box.scale, image.height / box.scale),
      box.size,
    ).destination;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      box.alignment
          .resolve(box.textDirection)
          .inscribe(dest, Offset.zero & box.size),
    );
    if (rect.isFinite && rect.overlaps(Offset.zero & viewport))
      frames.add((image, rect));
  }
  return frames;
}

/// Sample the composited output in memory: finding an offscreen route's
/// decoded Image alone doesn't establish anything about what the reader sees.
Future<List<int>> _sample(
  WidgetTester tester,
  P18Rendering render,
  Offset point,
) async {
  final box =
      render.boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await box.toImage();
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final local = box.globalToLocal(point);
      final index = (local.dy.floor() * image.width + local.dx.floor()) * 4;
      return [for (var i = index; i < index + 3; i++) bytes.getUint8(i)];
    } finally {
      image.dispose();
    }
  }))!;
}

List<double> _coords(Rect rect) => [
  rect.left,
  rect.top,
  rect.width,
  rect.height,
];

void main() {
  setUpAll(P18Fixtures.initialize);
  for (final reduced in [false, true]) {
    p18TestWidgets(
      'P18 real card-detail-zoom: delayed HD and quick return, reduced=$reduced',
      (tester, fixtures, render) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        final images = _DelayedImages();
        pixivCacheManager = images;
        final data = p18Work(0);
        data['image_urls'] = <String, dynamic>{
          ...data['image_urls'],
          'large': '$p18ImageHost/late.png',
        };
        final art = Illusts.fromJson(data);
        try {
          await render.open(
            Scaffold(
              body: Center(
                child: SizedBox(width: 160, child: IllustCard(illusts: art)),
              ),
            ),
            size: const Size(360, 640),
          );
          render.expectDecodedImages();
          final geometry = <List<double>>[];
          await tester.tap(find.byType(IllustCard));
          await tester.pump();
          for (var i = 0; i < 28; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            final frames = find.byWidgetPredicate(
              (w) =>
                  w is RawImage &&
                  w.image != null &&
                  (w.image!.width / w.image!.height - .8).abs() < .01,
            );
            expect(
              frames,
              findsWidgets,
              reason: 'The real Hero may not flash blank at frame $i',
            );
            final rect = tester.getRect(frames.last);
            expect(rect.width / rect.height, closeTo(.8, .015));
            geometry.add([rect.left, rect.top, rect.width, rect.height]);
          }
          await render.frames(count: 8);
          final detail = find.byType(NullHero).first;
          final entryPreview = tester
              .widget<RawImage>(
                find
                    .descendant(of: detail, matching: find.byType(RawImage))
                    .first,
              )
              .image!;
          final source = tester
              .widget<RawImage>(
                find
                    .descendant(of: detail, matching: find.byType(RawImage))
                    .last,
              )
              .image!;
          await tester.tap(detail);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 64));
          final zoom = tester.widget<PhotoZoomPage>(find.byType(PhotoZoomPage));
          final preview = zoom.preview!;
          expect(preview.image.isCloneOf(source), isTrue);
          expect(preview.image.debugDisposed, isFalse);
          // HD is still blocked. Exit during entry, not just after settling.
          Navigator.of(tester.element(find.byType(PhotoZoomPage))).pop();
          await tester.pump();
          if (!reduced) expect(preview.image.debugDisposed, isFalse);
          await render.frames(
            count: 12,
            step: const Duration(milliseconds: 32),
          );
          expect(preview.image.debugDisposed, isTrue);
          expect(source.debugDisposed, isFalse);
          final sourceRetainedWhileDetailMounted = !source.debugDisposed;
          expect(find.byType(NullHero), findsWidgets);
          images.gate.complete();
          await render.frames(count: 8);
          render.expectNoOverflowOrException();
          expect(images.unmatched, isEmpty);
          Navigator.of(tester.element(detail)).pop();
          await render.frames(
            count: 20,
            step: const Duration(milliseconds: 32),
          );
          expect(find.byType(IllustCard), findsOneWidget);
          expect(entryPreview.debugDisposed, isTrue);
          render.expectDecodedImages();

          print(
            'T2_EVIDENCE ${jsonEncode({'scenario': 'real-hero', 'reduced': reduced, 'frames': geometry, 'cloneDisposedAfterRoute': preview.image.debugDisposed, 'detailPreviewDisposedAfterRoute': entryPreview.debugDisposed, 'sourceRetainedWhileDetailMounted': sourceRetainedWhileDetailMounted, 'sourceReleasedWithDetail': source.debugDisposed, 'images': images.calls})}',
          );
        } finally {
          if (!images.gate.isCompleted) images.gate.complete();
        }
      },
    );
  }

  p18TestWidgets(
    'P18 list card A to cold work B: never loan the wrong cover to B or fullscreen',
    (tester, f, render) async {
      final cache = _DelayedImages();
      const pendingUrl = '$p18ImageHost/late.png';
      cache.images[pendingUrl] = cache.images['$p18ImageHost/art-1.png']!;
      pixivCacheManager = cache;
      final a = Illusts.fromJson(p18Work(0));
      final b = Illusts.fromJson({
        ...p18Work(1),
        'image_urls': <String, dynamic>{
          for (final key in ['square_medium', 'medium', 'large'])
            key: pendingUrl,
        },
        'meta_single_page': <String, dynamic>{'original_image_url': pendingUrl},
      });
      try {
        await render.open(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 160,
                child: IllustCard(illusts: a, illustsList: [a, b]),
              ),
            ),
          ),
          size: const Size(360, 640),
        );
        final card = find.byType(IllustCard);
        final settings = ProviderScope.containerOf(tester.element(card))
            .read(userSettingProvider.notifier);
        await settings.setSwipeChangeArtwork(true);
        await tester.pump();
        await tester.tap(card);
        await render.frames(count: 16);
        final aHero = find.byType(NullHero);
        expect(tester.widget<NullHero>(aHero).tag, isNotNull);
        // Keep our own comparison handle: A may legitimately unmount mid-swipe.
        final first = tester
            .widget<RawImage>(
              find.descendant(of: aHero, matching: find.byType(RawImage)).first,
            )
            .image!
            .clone();
        try {
          final detailB = find.byWidgetPredicate(
            (w) => w is IllustLightingPage && w.id == b.id,
          );
          final bPage = find.descendant(
            of: detailB,
            matching: find.byType(NullHero),
          );
          final bFrames = find.descendant(
            of: bPage,
            matching: find.byType(RawImage),
          );
          // The bookmark's real horizontal gesture changes the work just like
          // a normal PageView swipe, but used to relabel B with A's Hero tag.
          await tester.fling(
            find.byType(FloatingActionButton),
            const Offset(-240, 0),
            1200,
          );
          var coldFrames = 0;
          for (var i = 0; i < 32; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (bPage.evaluate().isNotEmpty) {
              expect(tester.widget<NullHero>(bPage).tag, isNull);
              expect(
                _painted(bFrames, render.viewport),
                isEmpty,
                reason: 'Cold B must not paint A at frame $i',
              );
              coldFrames++;
            }
          }
          expect(coldFrames, greaterThan(10));
          expect(
            tester.widget<PageView>(find.byType(PageView)).controller!.page,
            closeTo(1, .001),
          );
          expect(cache.waiting, isNotEmpty);
          await tester.tapAt(tester.getCenter(bPage));
          await render.frames(count: 8);
          final reader = find.byType(PhotoZoomPage);
          final zoom = tester.widget<PhotoZoomPage>(reader);
          expect(zoom.illusts.id, b.id);
          expect(zoom.index, 0);
          expect(
            zoom.preview,
            isNull,
            reason: 'A cold page has nothing to capture',
          );
          final zoomImages = find.descendant(
            of: reader,
            matching: find.byType(RawImage),
          );
          expect(_painted(zoomImages, render.viewport), isEmpty);
          cache.gate.complete();
          await render.frames(count: 16);
          final frame = _painted(zoomImages, render.viewport).single;
          expect(frame.$1.isCloneOf(first), isFalse);
          expect(frame.$1.height, 400);
          expect(frame.$2.width / frame.$2.height, closeTo(1.2, .002));
          expect(cache.unmatched, isEmpty);
          render.expectNoOverflowOrException();
          print(
            'T2_EVIDENCE ${jsonEncode({'scenario': 'cold-list-source-isolation', 'from': a.id, 'to': b.id, 'page': zoom.index, 'coldFramesWithoutA': coldFrames, 'captured': false, 'loadedBRect': _coords(frame.$2), 'waitingRequests': cache.waiting.length})}',
          );
        } finally {
          first.dispose();
        }
      } finally {
        if (!cache.gate.isCompleted) cache.gate.complete();
      }
    },
  );

  for (final reduced in [false, true]) {
    p18TestWidgets(
      'P18 real detail to fullscreen: predictive start, progress, cancel, commit (reduced=$reduced)',
      (tester, f, render) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        final cache = _DelayedImages();
        pixivCacheManager = cache;
        final art = p18Manga(firstLarge: '$p18ImageHost/late.png');
        const viewport = Size(360, 640);
        try {
          await render.open(
            Scaffold(
              body: Center(
                child: SizedBox(
                  width: 160,
                  child: IllustCard(illusts: art, illustsList: [art]),
                ),
              ),
            ),
            size: viewport,
          );
          await tester.tap(find.byType(IllustCard));
          await render.frames(count: 16);
          final hero = find.byType(NullHero);
          final details = find.descendant(
            of: hero,
            matching: find.byType(RawImage),
          );
          final sourceFrames = _painted(details, viewport);
          expect(
            sourceFrames,
            hasLength(2),
          ); // borrowed cover below the detail decode.
          final entry = tester.widget<RawImage>(details.first).image!;
          // ZoomPreview.capture borrows the RenderImage's handle. ImageState may
          // legitimately refresh its *widget* ImageInfo when a route uncloaks.
          final (source, sourceRect) = sourceFrames.last;
          final detailState = tester.state(hero);
          await tester.tap(hero.hitTestable());
          await tester.pump();
          await tester.pump(); // Lay out the navigator's first offstage frame.
          final reader = find.byType(PhotoZoomPage);
          final readerImages = find.descendant(
            of: reader,
            matching: find.byType(RawImage),
          );
          final gallery = find.descendant(
            of: reader,
            matching: find.byType(PageView),
          );
          final preview = tester.widget<PhotoZoomPage>(reader).preview!;
          final destination = preview.destination(viewport);
          expect(preview.bounds, sourceRect);
          expect(preview.image.isCloneOf(source), isTrue);
          final entryGeometry = <List<double>>[];
          final raw = find.byType(RawImage);
          for (var i = 0; i < 28; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            final own = _painted(
              raw,
              viewport,
            ).where((p) => p.$1.isCloneOf(preview.image));
            expect(own, isNotEmpty, reason: 'entry $i');
            final rect = own.last.$2;
            expect(rect.width / rect.height, closeTo(.8, .002));
            expect(
              rect.top,
              inInclusiveRange(sourceRect.top - .01, destination.top + .01),
            );
            if (reduced) expect(rect, destination);
            entryGeometry.add(_coords(rect));
          }
          expect(entryGeometry.last, _coords(destination));
          if (!reduced)
            expect(
              entryGeometry.map((r) => r[1]).toSet().length,
              greaterThan(8),
            );
          final controller = tester.widget<PageView>(gallery).controller!;
          final pageState = tester.state(reader);
          final route = ModalRoute.of(tester.element(reader))!;
          var completed = false;
          route.completed.then((_) => completed = true);
          final samples = <String, List<int>>{};
          final progress = <double>[];
          void checkReader({required bool hd}) {
            expect(completed, isFalse);
            expect(tester.state(reader), same(pageState));
            expect(
              tester.widget<PageView>(gallery).controller,
              same(controller),
            );
            expect(controller.page, closeTo(0, .001));
            expect(preview.image.debugDisposed, isFalse);
            expect(entry.debugDisposed, isFalse);
            expect(source.debugDisposed, isFalse);
            final current = _painted(readerImages, viewport);
            expect(current, isNotEmpty);
            final (image, rect) = current.last;
            expect(rect.left, closeTo(destination.left, .01));
            expect(rect.top, closeTo(destination.top, .01));
            expect(rect.width / rect.height, closeTo(.8, .002));
            expect(image.isCloneOf(preview.image), !hd);
          }

          Future<void> sample(String stage) async {
            final rgb = samples[stage] = await _sample(
              tester,
              render,
              const Offset(130, 285),
            );
            // The offline artwork has green pigment here, not paper/black.
            expect(
              rgb[1],
              greaterThan(rgb[0] + 3),
              reason: 'visible pixels at $stage',
            );
            expect(rgb[0], greaterThan(35));
          }

          checkReader(hd: false);
          await sample('waiting');
          await p18BackGesture(tester, 'startBackGesture', 0);
          await p18BackGesture(tester, 'updateBackGestureProgress', .42);
          expect(route.popGestureInProgress, isTrue);
          expect(route.animation!.value, closeTo(.58, .001));
          progress.add(route.animation!.value);
          checkReader(hd: false);
          await sample('scrub');
          cache.gate.complete();
          final page0 = find.descendant(
            of: reader,
            matching: find.byKey(const ObjectKey(0)),
          );
          await render.waitFor(
            find.descendant(
              of: page0,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is RawImage &&
                    w.image != null &&
                    !w.image!.isCloneOf(preview.image),
              ),
            ),
          );
          checkReader(hd: true);
          await sample('lateHD');
          await p18BackGesture(tester, 'cancelBackGesture');
          for (var i = 0; i < 28; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            checkReader(hd: true);
          }
          expect(route.popGestureInProgress, isFalse);
          expect(route.isCurrent, isTrue);
          expect(route.animation!.value, 1);
          progress.add(route.animation!.value);
          await sample('cancelled');
          await p18BackGesture(tester, 'startBackGesture', 0);
          await p18BackGesture(tester, 'updateBackGestureProgress', .78);
          expect(route.popGestureInProgress, isTrue);
          expect(route.animation!.value, closeTo(.22, .001));
          progress.add(route.animation!.value);
          checkReader(hd: true);
          await sample('beforeCommit');
          await p18BackGesture(tester, 'commitBackGesture');
          var settling = 0;
          for (var i = 0; i < 28; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (!completed) {
              expect(preview.image.debugDisposed, isFalse);
              expect(controller.hasClients, isTrue);
              settling++;
            }
          }
          if (!reduced) expect(settling, greaterThan(0));
          expect(completed, isTrue);
          expect(reader, findsNothing);
          expect(preview.image.debugDisposed, isTrue);
          expect(() => controller.addListener(() {}), throwsFlutterError);
          expect(tester.state(hero), same(detailState));
          expect(_painted(details, viewport).last.$2, sourceRect);
          expect(source.debugDisposed, isFalse);
          expect(entry.debugDisposed, isFalse);
          await sample('detail');
          await tester.binding.handlePopRoute();
          await render.frames(count: 14);
          expect(entry.debugDisposed, isTrue);
          expect(find.byType(IllustCard), findsOneWidget);
          expect(cache.unmatched, isEmpty);
          render.expectNoOverflowOrException();
          print(
            'T2_EVIDENCE ${jsonEncode({'scenario': 'real-predictive-back', 'reduced': reduced, 'progress': progress, 'visiblePixels': samples, 'zoomEntryFrames': entryGeometry, 'cancelFramesOnHD': 28, 'commitSettleFrames': settling, 'preservedControllerOnCancel': true, 'disposedControllerOnCommit': true, 'releasedZoomClone': preview.image.debugDisposed, 'releasedDetailClone': entry.debugDisposed, 'hdRequests': cache.waiting.length})}',
          );
        } finally {
          if (!cache.gate.isCompleted) cache.gate.complete();
        }
      },
    );
  }

  testWidgets('cold and cached artwork flights have the same proportions', (
    tester,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    const flight = Key('flight');
    const target = Key('target');
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: Center(
          child: SizedBox(
            width: 100,
            height: 150,
            child: Hero(
              tag: 'art',
              flightShuttleBuilder: (_, _, _, _, _) =>
                  const SizedBox.expand(key: flight),
              child: const ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      ),
    );
    Future<List<Size>> open(bool cached) async {
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: ListView(
                  children: [
                    NullHero(
                      tag: 'art',
                      aspectRatio: 2 / 3,
                      child: SizedBox(key: target, height: cached ? 480 : 20),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final frames = <Size>[];
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final size = tester.getSize(find.byKey(flight));
        expect(size.aspectRatio, closeTo(2 / 3, .001));
        expect(
          size.height,
          greaterThanOrEqualTo(frames.isEmpty ? 150.0 : frames.last.height),
        );
        frames.add(size);
      }
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(target)), const Size(320, 480));
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      return frames;
    }

    final cold = await open(false);
    expect(await open(true), cold);
  });
}
