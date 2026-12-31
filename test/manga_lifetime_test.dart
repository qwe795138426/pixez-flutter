import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart'
    show CachedNetworkImage;
import 'package:dio/dio.dart'
    show CancelToken, DioException, RequestOptions, Response;
import 'package:file/file.dart' show File;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart' show RenderImage;
import 'package:flutter_cache_manager/flutter_cache_manager.dart'
    show FileInfo, FileResponse, FileSource;
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/common_back_area.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/image_activity.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/network/pixiv_cache_manager.dart' show SharedImageReads;
import 'package:pixez/page/hello/gallery_deck.dart';
import 'package:pixez/page/picture/artwork_scroll_view.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart' show PhotoZoomPage;
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/translation/manga_reader_translation.dart';
import 'package:pixez/translation/translation_service.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

part 'support/manga_boundaries.dart';
part 'support/manga_first_open.dart';
part 'support/manga_retry_lifetime.dart';
part 'support/manga_retry_races.dart';
part 'support/manga_recovery_queue.dart';
part 'support/manga_recovery_return.dart';
part 'support/manga_recovery_lifecycle.dart';
part 'support/manga_retry_inflight.dart';
part 'support/manga_retry_rotation.dart';

const _count = 24;
String _url(int page, [String size = 'original']) =>
    '$p18ImageHost/$size-$page.png';

class _Files extends P18Images with SharedImageReads {
  final scripts = <String, _RetryScript>{};
  ValueNotifier<int>? deck;
  bool neighbor = false;
  final blocked = Completer<void>();
  final reads = <String, int>{};
  final bool delay;
  final bool mixed;
  final gates = <int, Completer<void>>{};
  (Size, double, FakeViewPadding)? retryViewport;
  bool failCoverOnce = false;
  final retryCover = Completer<void>();
  Completer<void>? previewFailure;
  int? cardReads;
  int get previewReads => (reads[_url(0, 'medium')] ?? 0) - (cardReads ?? 0);
  _Files(this.delay, this.mixed, {required bool motion}) {
    for (var i = 0; i < _count; i++) {
      for (final size in ['original', 'medium', 'large']) {
        images[_url(i, size)] = images['$p18ImageHost/art-0.png']!;
      }
    }
    if (motion) {
      // Keep all three previews at 450dp until the test releases each file.
      for (final (i, h) in [(1, 1200), (2, 1000), (3, 240)]) {
        gates[i] = Completer<void>();
        images[_url(i)] = img.encodePng(img.Image(width: 480, height: h));
      }
    }
    if (mixed) {
      // One preview deliberately has the wrong ratio. Other previews agree
      // with their originals so their arrival cannot mask a bad anchor.
      final strip = img.encodePng(img.Image(width: 480, height: 3000));
      final short = img.encodePng(img.Image(width: 480, height: 120));
      for (final i in [1, 2, 3, 4, 5]) {
        final bytes = i == 1 || i == 4 ? strip : short;
        images[_url(i)] = bytes;
        if (i != 1 || !delay) images[_url(i, 'medium')] = bytes;
      }
    }
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) {
    // Count client calls before SharedImageReads can merge duplicate reads.
    scripts[url]?.streams++;
    return super.getFileStream(
      url,
      key: key,
      headers: headers,
      withProgress: withProgress,
    );
  }

  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    reads.update(url, (n) => n + 1, ifAbsent: () => 1);
    if (url == _url(0, 'medium') &&
        cardReads != null &&
        previewFailure != null) {
      await previewFailure!.future;
      throw TimeoutException('offline cover preview timeout');
    }
    if (scripts[url] case final script?) await script.read();
    if (delay && url == _url(mixed ? 1 : 0)) await blocked.future;
    for (final entry in gates.entries) {
      if (url == _url(entry.key)) await entry.value.future;
    }
    if (failCoverOnce && url == _url(0)) {
      if (reads[url] == 1) throw TimeoutException('offline cover timeout');
      await retryCover.future;
    }
    return super.getSingleFile(url, key: key, headers: headers);
  }
}

class _DelayedSettings extends TestFlutterSecureStoragePlatform {
  _DelayedSettings(super.data);
  final gate = Completer<void>();
  bool requested = false;
  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    requested = true;
    await gate.future;
    return super.read(key: key, options: options);
  }
}

class _Translation {
  _Translation(this.url, this.token, this.bytes);
  final String url;
  final CancelToken token;
  final Uint8List bytes;
  final reply = Completer<Uint8List>();
  MemoryImage get key => MemoryImage(bytes);
  Finder get image => find.byWidgetPredicate(
    (w) => w is Image && w.image == key,
    skipOffstage: false,
  );
  Finder get decoded => find.descendant(
    of: image,
    matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
  );
  ImageCacheStatus get status => imageCache.statusForKey(key);
  void finish() => reply.complete(bytes);
}

class _Reader {
  _Reader(this.tester, this.render, this.files);
  final WidgetTester tester;
  final P18Rendering render;
  final _Files files;
  final list = ScrollController(initialScrollOffset: 900);
  final jobs = <_Translation>[];
  final view = find.byType(ArtworkScrollView);
  final card = find.byType(IllustCard);
  ScrollController get scroll =>
      tester.widget<ArtworkScrollView>(view).controller;
  Finder page(int i) => find.byWidgetPredicate(
    (w) => w is PixivImage && w.url == _url(i),
    skipOffstage: false,
  );
  Finder frame(int i) => find.descendant(
    of: page(i),
    matching: find.byWidgetPredicate(
      (w) => w is RawImage && w.image?.width == 384,
      skipOffstage: false,
    ),
    skipOffstage: false,
  );
  ImageProvider originalProvider(int i) => tester
      .widget<Image>(
        find.descendant(of: page(i), matching: find.byType(Image)).first,
      )
      .image;
  Future<Object> key(int i) =>
      originalProvider(i).obtainKey(ImageConfiguration.empty);
  List<int> get mountedPages => [
    for (var n = 0; n < _count; n++)
      if (page(n).evaluate().isNotEmpty) n + 1,
  ];

  Future<void> open(
    P18Fixtures fixtures, {
    Future<void> Function(_Reader)? beforeBounce,
    bool firstCover = false,
  }) async {
    final bounce = beforeBounce != null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    fixtures.overrides.add(
      mangaTranslationProvider.overrideWithValue((url, _, token) {
        // Ignore cancellation deliberately so late publication is exercised.
        final job = _Translation(
          url,
          token,
          Uint8List.fromList(files.images['$p18ImageHost/art-3.png']!),
        );
        jobs.add(job);
        return job.reply.future;
      }),
    );
    await const TranslationSettings(
      imageAppId: 'fake',
      imageKey: 'fake',
    ).save();
    await appContainer.read(userSettingProvider.notifier).setMangaQuality(2);
    final pages = [
      for (var i = 0; i < _count; i++)
        {
          'image_urls': {
            'square_medium': _url(i, 'medium'),
            'medium': _url(i, 'medium'),
            'large': _url(i, 'large'),
            'original': _url(i),
          },
        },
    ];
    final art = Illusts.fromJson({
      ...p18Work(0),
      // The cover has a fixed aspect ratio. In spring tests use a short
      // cover so the first resizable page is centered at the top edge.
      if (bounce) 'height': 100,
      if (firstCover) 'height': 140,
      'type': 'manga',
      'page_count': _count,
      // A resized feed thumbnail may be requested again behind the route
      // during rotation. Fail and count only the detail's medium image.
      'image_urls': files.previewFailure == null
          ? pages.first['image_urls']
          : p18Work(0)['image_urls'],
      'meta_pages': pages,
      'meta_single_page': <String, dynamic>{},
    });
    await render.open(
      Scaffold(
        body: ListView.builder(
          controller: list,
          itemCount: 12,
          itemExtent: 300,
          itemBuilder: (_, i) => i == 3
              ? Center(
                  child: SizedBox(
                    width: 160,
                    child: IllustCard(
                      illusts: art,
                      illustsList: files.neighbor
                          ? [art, Illusts.fromJson(p18Work(1))]
                          : null,
                    ),
                  ),
                )
              : const SizedBox(),
        ),
      ),
      size:
          files.retryViewport?.$1 ??
          (bounce ? const Size(720, 360) : const Size(360, 640)),
      scale: files.retryViewport?.$2 ?? 1,
    );
    if (files.retryViewport case final viewport?) {
      tester.view.padding = viewport.$3;
      await render.frames(count: 2);
    }
    await ProviderScope.containerOf(tester.element(card))
        .read(userSettingProvider.notifier)
        .setMangaQuality(2);
    if (files.deck case final index?) {
      Navigator.of(tester.element(card)).push<void>(
        MaterialPageRoute(
          builder: (_) => ValueListenableBuilder<int>(
            valueListenable: index,
            child: IllustLightingPage(id: art.id, illusts: art),
            builder: (_, page, child) => GalleryDeck(
              index: page,
              itemBuilder: (_, i) =>
                  i == 0 ? child! : const Scaffold(body: Text('Other tab')),
            ),
          ),
        ),
      );
    } else if (bounce) {
      await beforeBounce(this);
      // Android clamps by default. Opt only this test route into Flutter's
      // spring physics so a pointer drag really can exceed the scroll range.
      Navigator.of(tester.element(card)).push<void>(
        MaterialPageRoute(
          builder: (context) => ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(physics: const BouncingScrollPhysics()),
            child: IllustLightingPage(id: art.id, illusts: art),
          ),
        ),
      );
    } else {
      files.cardReads = files.reads[_url(0, 'medium')] ?? 0;
      await tester.tap(card.hitTestable());
    }
    if (firstCover) return; // First-open tests sample the transition itself.
    await render.frames(count: 14);
    if (bounce) {
      // The second page is centered in landscape, but a fresh reader must
      // start at the cover without the fixture jumping back to the top.
      expect(scroll.offset, 0);
      expect(tester.getRect(page(0)).height, closeTo(90, .1));
      expect(tester.getRect(page(1)).contains(tester.getCenter(view)), isTrue);
    }
    expect(find.text('1/$_count'), findsOneWidget);
    expect(files.reads[_url(0)], 1);
    if (!files.delay && !bounce) await render.waitFor(frame(0));
  }

  Future<_Translation> translate(int i) async {
    final n = jobs.length;
    await tester.tap(find.text('翻译本页').hitTestable());
    await render.frames(count: 5);
    expect(jobs, hasLength(n + 1));
    expect(jobs.last.url, _url(i, 'large'));
    expect(find.text('取消翻译'), findsOneWidget);
    return jobs.last;
  }

  Future<void> jump(int i) async {
    // All source pages are 480x600. At 360dp the page stride is 450dp.
    scroll.jumpTo(450.0 * i);
    await tester.pump(const Duration(milliseconds: 16));
  }

  Future<void> at(int i) async {
    await render.frames(count: 4);
    await render.waitFor(frame(i));
    expect(find.text('${i + 1}/$_count'), findsOneWidget);
    expect(tester.getRect(frame(i)).contains(const Offset(180, 320)), isTrue);
    final label = tester
        .widget<MangaTranslateButton>(find.byType(MangaTranslateButton))
        .label;
    print(
      'MANGA_VIEW page=${i + 1}/$_count toolbar=$label mountedPages=$mountedPages',
    );
  }

  // Independent of the saved shelf and of the page badge. Use the physical
  // center of the image pane (not the full screen in split landscape).
  double checkAnchor(int index, {double? within, String? label}) {
    final center = tester.getCenter(view);
    final hits = mountedPages
        .where((n) => tester.getRect(page(n - 1)).contains(center))
        .toList();
    expect(hits, hasLength(1));
    final actual = hits.single;
    final rect = tester.getRect(page(actual - 1));
    final fraction = (center.dy - rect.top) / rect.height;
    final button = tester
        .widget<MangaTranslateButton>(find.byType(MangaTranslateButton))
        .label;
    final badge = tester
        .widgetList<Text>(
          find.descendant(of: view, matching: find.byType(Text)),
        )
        .map((t) => t.data)
        .where((t) => t?.endsWith('/$_count') ?? false)
        .toList();
    print(
      'REFLOW expected=${index + 1} actual=$actual badge=$badge within=${fraction.toStringAsFixed(4)} height=${rect.height} toolbar=$button',
    );
    expect(badge, ['$actual/$_count']);
    expect(actual, index + 1);
    if (within != null)
      expect(
        (fraction - within).abs() * rect.height,
        lessThanOrEqualTo(2.0),
        reason: 'center drift in logical pixels',
      );
    if (label != null) expect(button, label);
    return fraction;
  }

  Future<void> waitForPreview() async {
    await render.waitFor(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is PixivImage && w.url == _url(1, 'medium'),
        ),
        matching: find.byWidgetPredicate(
          (w) => w is RawImage && w.image?.width == 480,
        ),
      ),
    );
    expect(frame(1), findsNothing);
    expect(tester.getRect(page(1)).height, closeTo(450, 1));
  }

  Future<void> moveTo(int index, double within) async {
    final rect = tester.getRect(page(index));
    scroll.jumpTo(
      scroll.offset +
          rect.top +
          rect.height * within -
          tester.getCenter(view).dy,
    );
    await render.frames(count: 8);
    checkAnchor(index, within: within);
  }

  Future<void> leave() async {
    final state = tester.state(view);
    final current = scroll;
    final handles = tester
        .renderObjectList<RenderImage>(
          find.descendant(of: view, matching: find.byType(RawImage)),
        )
        .map((r) => r.image)
        .nonNulls
        .toList();
    expect(handles, isNotEmpty);
    Navigator.of(tester.element(view)).pop();
    await render.frames(count: 16);
    expect(state.mounted, isFalse);
    expect(current.hasClients, isFalse);
    expect(handles.every((h) => h.debugDisposed), isTrue);
    expect(find.byType(ArtworkScrollView, skipOffstage: false), findsNothing);
    expect(list.offset, 900);
    expect(card.hitTestable(), findsOneWidget);
    render.expectNoOverflowOrException();
  }
}

void _case(
  String label,
  Future<void> Function(_Reader) body, {
  bool delay = false,
  bool mixed = false,
  bool motion = false,
  Future<void> Function(_Reader)? beforeBounce,
  void Function(_Files)? firstCover,
}) {
  p18TestWidgets('continuous manga: $label', (tester, fixtures, render) async {
    final files = _Files(delay, mixed, motion: motion);
    firstCover?.call(files);
    pixivCacheManager = files;
    final reader = _Reader(tester, render, files);
    addTearDown(reader.list.dispose);
    try {
      await reader.open(
        fixtures,
        beforeBounce: beforeBounce,
        firstCover: firstCover != null,
      );
      await body(reader);
      expect(files.unmatched, isEmpty);
      expect(fixtures.noNetwork.attempts, isEmpty);
      print(
        'MANGA_LIFETIME $label originals=${files.reads.entries.where((e) => e.key.contains('/original-')).map((e) => e.value).toList()} mockTranslations=${reader.jobs.length} offset=${reader.list.offset}',
      );
    } finally {
      for (final script in files.scripts.values) {
        script.release();
      }
      if (!files.blocked.isCompleted) files.blocked.complete();
      if (!files.retryCover.isCompleted) files.retryCover.complete();
      if (files.previewFailure case final gate? when !gate.isCompleted)
        gate.complete();
      for (final gate in files.gates.values) {
        if (!gate.isCompleted) gate.complete();
      }
      for (final job in reader.jobs) {
        if (!job.reply.isCompleted) job.finish();
      }
      ImageActivity.instance.debugResetPressure();
    }
  });
}

Future<void> _inMotion(
  _Reader r, {
  required bool fling,
  required int sign,
  bool retake = false,
}) async {
  final tester = r.tester;
  final scroll = r.scroll;
  final center = tester.getCenter(r.view);
  final pos = scroll.position;
  const step = Duration(milliseconds: 8);
  scroll.jumpTo(2 * 450 + (sign > 0 ? 180 : 270) - center.dy);
  await r.render.frames(count: 5);
  for (final i in r.files.gates.keys) {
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
    expect(tester.getRect(r.page(i)).height, 450);
    expect(r.frame(i), findsNothing);
  }
  r.checkAnchor(2, label: '翻译本页');
  TestGesture? drag;
  if (fling) {
    await tester.flingFrom(center, Offset(0, -80.0 * sign), 1250);
  } else {
    drag = await tester.startGesture(center);
    await drag.moveBy(Offset(0, -35.0 * sign));
    await drag.moveBy(Offset(0, -12.0 * sign));
  }
  await tester.pump(step);
  expect(pos.isScrollingNotifier.value, isTrue);
  var stops = 0;
  void activity() {
    if (!pos.isScrollingNotifier.value) stops++;
  }

  pos.isScrollingNotifier.addListener(activity);
  var motion = 0.0;
  var peak = 0.0;
  try {
    for (final i in fling ? [3, 1, 2] : [1, 2, 3]) {
      final oldHeight = tester.getRect(r.page(i)).height;
      r.files.gates[i]!.complete();
      for (var tick = 0; tick < 30 && r.frame(i).evaluate().isEmpty; tick++) {
        final before = tester.getRect(r.page(2));
        final fraction = (center.dy - before.top) / before.height;
        final start = scroll.offset;
        // Scroll notifications carry gesture/physics movement. The viewport's
        // layout-only correction does not notify the controller.
        double moved = 0;
        void sample() => moved = scroll.offset - start;
        scroll.addListener(sample);
        try {
          await drag?.moveBy(Offset(0, -3.0 * sign));
          await r.render.frames(count: 1, step: step);
        } finally {
          scroll.removeListener(sample);
        }
        expect(stops, 0, reason: 'Did the replacement end the scroll?');
        expect(moved * sign, greaterThanOrEqualTo(0));
        if (!fling) expect(moved * sign, closeTo(3, .1));
        motion += moved * sign;
        final after = tester.getRect(r.page(2));
        final extra = after.top + fraction * after.height - (center.dy - moved);
        if (extra.abs() > peak) peak = extra.abs();
        if (r.frame(i).evaluate().isNotEmpty) {
          print(
            'MOTION fling=$fling sign=$sign loaded=${i + 1} input=$moved drift=$extra stops=$stops',
          );
        }
        expect(
          extra.abs(),
          lessThanOrEqualTo(2),
          reason: 'page ${i + 1} changed while reading page 3',
        );
        expect(after.contains(center), isTrue);
      }
      expect(r.frame(i), findsOneWidget);
      expect(tester.getRect(r.page(i)).height, isNot(oldHeight));
    }
    final remaining = scroll.offset;
    if (fling) {
      expect(motion, greaterThan(20));
    } else {
      await drag!.moveBy(Offset(0, -24.0 * sign));
      await tester.pump(step);
      expect((scroll.offset - remaining) * sign, closeTo(24, .1));
      await drag.up();
      drag = null;
    }
    for (var n = 0; n < 300 && pos.isScrollingNotifier.value; n++) {
      final prior = scroll.offset;
      await tester.pump(step);
      expect((scroll.offset - prior) * sign, greaterThanOrEqualTo(-.01));
    }
    expect(stops, 1);
    if (fling) expect((scroll.offset - remaining) * sign, greaterThan(10));
    // No settling pumps between the first idle frame and the button tap.
    var actual =
        r.mountedPages.singleWhere(
          (n) => tester.getRect(r.page(n - 1)).contains(center),
        ) -
        1;
    if (fling) {
      expect(
        (actual - 2) * sign,
        greaterThan(0),
        reason: 'fling must cross a page',
      );
    } else {
      expect(actual, 2);
    }
    r.checkAnchor(actual, label: '翻译本页');
    expect(r.jobs, isEmpty);
    if (retake) {
      // The tap is valid when issued. Resume dragging while its settings are
      // pending and keep the old page partly visible at the top of the pane.
      final old =
          FlutterSecureStoragePlatform.instance
              as TestFlutterSecureStoragePlatform;
      final delayed = _DelayedSettings(old.data);
      FlutterSecureStoragePlatform.instance = delayed;
      try {
        await tester.tap(find.text('翻译本页').hitTestable());
        await tester.pump(step);
        expect(delayed.requested, isTrue);
        drag = await tester.startGesture(const Offset(160, 570));
        await drag.moveBy(const Offset(0, -32));
        await tester.pump(step);
        final toNext = tester.getRect(r.page(3)).top - center.dy + 35;
        await drag.moveBy(Offset(0, -toNext));
        await tester.pump(step);
        await drag.up();
        drag = null;
        expect(pos.isScrollingNotifier.value, isFalse);
        expect(
          tester.getRect(r.page(2)).overlaps(tester.getRect(r.view)),
          isTrue,
        );
        expect(tester.getRect(r.page(3)).contains(center), isTrue);
        delayed.gate.complete();
        await r.render.frames(count: 3, step: step);
        expect(
          r.jobs,
          isEmpty,
          reason: 'tap on page 3 expired before dispatch',
        );
        actual = 3;
        r.checkAnchor(actual, label: '翻译本页');
      } finally {
        if (!delayed.gate.isCompleted) delayed.gate.complete();
        FlutterSecureStoragePlatform.instance = old;
      }
    }
    final job = await r.translate(actual);
    job.finish();
    await r.render.waitFor(job.decoded);
    r.checkAnchor(actual, label: '查看原图');
    expect(r.jobs, hasLength(1));
    print(
      'MOTION_END fling=$fling sign=$sign motion=$motion peak=$peak stops=$stops target=${actual + 1}',
    );
  } finally {
    pos.isScrollingNotifier.removeListener(activity);
    await drag?.cancel();
  }
  await r.leave();
}

void main() {
  setUpAll(P18Fixtures.initialize);
  _boundaryCases();
  _springCases();
  _heldTailCases();
  _firstOpenCases();
  _coverRetryCases();
  _retryLifetimeCases();
  _retryRaceCases();
  _recoveryQueueCases();
  _recoveryReturnCases();
  _recoveryLifecycleCases();
  _retryInflightCases();
  _retryRotationCases();
  for (final fling in [false, true]) {
    for (final sign in [1, -1]) {
      _case(
        'motion: staggered replacements fling=$fling sign=$sign',
        (r) => _inMotion(r, fling: fling, sign: sign),
        motion: true,
      );
    }
  }
  _case(
    'motion: taking over after a stop expires the pending tap',
    (r) => _inMotion(r, fling: false, sign: 1, retake: true),
    motion: true,
  );
  _case('reflow: long and short pages bind to the pane center', (r) async {
    await r.render.waitFor(r.frame(1));
    await r.moveTo(1, .91);
    await r.render.waitFor(r.frame(2));
    await r.moveTo(2, .5);
    final short = await r.translate(2);
    short.finish();
    await r.render.waitFor(short.decoded);
    await r.render.frames(count: 6);
    r.checkAnchor(2, within: .5, label: '查看原图');
    await r.moveTo(3, .5);
    r.checkAnchor(3, label: '翻译本页');
    final next = await r.translate(3);
    next.finish();
    await r.render.waitFor(next.decoded);
    await r.moveTo(4, .22);
    await r.moveTo(3, .7);
    r.checkAnchor(3, label: '查看原图');
    await r.leave();
  }, mixed: true);

  for (final current in [1, 2]) {
    _case(
      'reflow: delayed strip replaces preview with center on page ${current + 1}',
      (r) async {
        await r.waitForPreview();
        await r.render.waitFor(r.frame(2));
        final fraction = current == 1 ? .68 : .5;
        await r.moveTo(current, fraction);
        final job = await r.translate(current);
        r.files.blocked.complete();
        await r.render.waitFor(r.frame(1));
        // Check the first decoded frame too: a correction on the next frame
        // alone would still expose the wrong page during the replacement.
        r.checkAnchor(current, within: fraction, label: '取消翻译');
        await r.render.frames(count: 10);
        expect(r.tester.getRect(r.page(1)).height, closeTo(2250, 1));
        r.checkAnchor(current, within: fraction, label: '取消翻译');
        job.finish();
        await r.render.waitFor(job.decoded);
        r.checkAnchor(current, within: fraction, label: '查看原图');
        await r.render.frames(count: 5);
        r.checkAnchor(current, within: fraction, label: '查看原图');
        expect(r.jobs, hasLength(1));
        await r.leave();
      },
      mixed: true,
      delay: true,
    );
  }

  _case(
    'reflow: replacement above a restored pivot grows upward',
    (r) async {
      await r.waitForPreview();
      await r.render.waitFor(r.frame(2));
      await r.moveTo(2, .5);
      await r.leave();
      await r.tester.tap(r.card.hitTestable());
      await r.render.frames(count: 14);
      r.checkAnchor(2, within: .5);
      await r.waitForPreview();
      await r.moveTo(1, .68);
      expect(r.scroll.offset, isNegative);
      final job = await r.translate(1);
      r.files.blocked.complete();
      await r.render.waitFor(r.frame(1));
      r.checkAnchor(1, within: .68, label: '取消翻译');
      job.finish();
      await r.render.waitFor(job.decoded);
      r.checkAnchor(1, within: .68, label: '查看原图');
      await r.leave();
    },
    mixed: true,
    delay: true,
  );

  _case('reflow: portrait landscape portrait preserves long-page position', (
    r,
  ) async {
    await r.render.waitFor(r.frame(1));
    await r.moveTo(1, .63);
    for (final size in [const Size(720, 360), const Size(360, 640)]) {
      r.tester.view.physicalSize = size;
      await r.render.frames(count: 24);
      r.checkAnchor(1, within: .63, label: '翻译本页');
      final job = await r.translate(1);
      job.finish();
      await r.render.waitFor(job.decoded);
      r.checkAnchor(1, within: .63, label: '查看原图');
    }
    await r.leave();
  }, mixed: true);

  for (final wheel in [false, true]) {
    _case(
      'reflow: a later page resizing cannot undo a ${wheel ? 'wheel step' : 'jump'}',
      (r) async {
        await r.render.waitFor(r.frame(1));
        // Hold the fifth page at the preview height until the input frame.
        r.files.images[_url(4, 'medium')] = r.files.images[_url(0, 'medium')]!;
        final publish = await _prepareBatch(r, {4: 2400});
        await r.moveTo(1, .92);
        await r.render.waitFor(r.frame(2));
        await _previews(r, [4]);
        expect(r.tester.getRect(r.page(4)).height, closeTo(450, 1));
        publish();
        if (wheel) {
          final center = r.tester.getCenter(r.view);
          final delta = r.tester.getCenter(r.page(2)).dy - center.dy;
          await r.tester.sendEventToBinding(
            PointerScrollEvent(position: center, scrollDelta: Offset(0, delta)),
          );
          await r.render.frames(count: 8);
          r.checkAnchor(2, within: .5);
        } else {
          await r.moveTo(2, .5);
        }
        expect(r.tester.getRect(r.page(4)).height, closeTo(2250, 1));
        await _verifyTarget(r, 2);
        await r.leave();
      },
      mixed: true,
    );
  }

  _case('reflow: a settings read cannot authorize a page that lost center', (
    r,
  ) async {
    await r.render.waitFor(r.frame(1));
    await r.moveTo(1, .92);
    await r.render.waitFor(r.frame(2));
    await r.moveTo(2, .5);
    final old =
        FlutterSecureStoragePlatform.instance
            as TestFlutterSecureStoragePlatform;
    final delayed = _DelayedSettings(old.data);
    FlutterSecureStoragePlatform.instance = delayed;
    try {
      await r.tester.tap(find.text('翻译本页').hitTestable());
      await r.render.frames(count: 2);
      expect(delayed.requested, isTrue);
      await r.moveTo(3, .5);
      expect(
        r.tester.getRect(r.page(2)).overlaps(r.tester.getRect(r.view)),
        isTrue,
      );
      delayed.gate.complete();
      await r.render.frames(count: 6);
      expect(
        r.jobs,
        isEmpty,
        reason: 'Neither old nor new page should be billed for an outdated tap',
      );
      r.checkAnchor(3, label: '翻译本页');
      final job = await r.translate(3);
      job.finish();
      await r.render.waitFor(job.decoded);
      r.checkAnchor(3, within: .5, label: '查看原图');
      await r.leave();
    } finally {
      if (!delayed.gate.isCompleted) delayed.gate.complete();
      FlutterSecureStoragePlatform.instance = old;
    }
  }, mixed: true);

  for (final latestFirst in [true, false]) {
    _case(
      'translation intent: latest explicit page wins, newest first=$latestFirst',
      (r) async {
        await r.render.waitFor(r.frame(1));
        await r.moveTo(1, .92);
        await r.render.waitFor(r.frame(2));
        await r.moveTo(2, .5);
        final original =
            FlutterSecureStoragePlatform.instance
                as TestFlutterSecureStoragePlatform;
        final a = _DelayedSettings(original.data);
        final b = _DelayedSettings(original.data);
        Future<void> tap(_DelayedSettings storage) async {
          FlutterSecureStoragePlatform.instance = storage;
          await r.tester.tap(find.text('翻译本页').hitTestable());
          await r.render.frames(count: 2);
          expect(storage.requested, isTrue);
        }

        try {
          await tap(a);
          await r.moveTo(3, .5);
          await tap(b);
          if (!latestFirst) {
            a.gate.complete();
            await r.render.frames(count: 4);
            expect(r.jobs, isEmpty);
          }
          b.gate.complete();
          await r.render.frames(count: 5);
          final job = r.jobs.single;
          expect(job.url, _url(3, 'large'));
          job.finish();
          await r.render.waitFor(job.decoded);
          if (latestFirst) a.gate.complete();
          await r.render.frames(count: 6);
          expect(r.jobs, hasLength(1));
          expect(job.token.isCancelled, isFalse);
          expect(job.decoded, findsOneWidget);
          r.checkAnchor(3, within: .5, label: '查看原图');
          await r.leave();
        } finally {
          if (!a.gate.isCompleted) a.gate.complete();
          if (!b.gate.isCompleted) b.gate.complete();
          FlutterSecureStoragePlatform.instance = original;
        }
      },
      mixed: true,
    );
  }

  _case('rapid scroll, warm revisit, pressure', (r) async {
    final key0 = await r.key(0);
    final original = r.tester.renderObject<RenderImage>(r.frame(0)).image!;
    final job = await r.translate(0);
    job.finish();
    final translated = find.descendant(
      of: job.image,
      matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
    );
    await r.render.waitFor(translated);
    final overlay = r.tester.renderObject<RenderImage>(translated).image!;
    final visited = [key0];
    for (var i = 1; i <= 16; i++) {
      await r.jump(i);
      visited.add(await r.key(i));
    }
    await r.at(16);
    // Allow the real codecs to settle before attributing a live stream to
    // a widget rather than to the cache's own temporary pending listener.
    for (
      var n = 0;
      n < 100 && visited.any((k) => imageCache.statusForKey(k).pending);
      n++
    ) {
      await r.render.frames(count: 1);
    }
    final mounted = r.mountedPages;
    expect(mounted.length, lessThanOrEqualTo(6));
    for (final (i, key) in visited.indexed) {
      final status = imageCache.statusForKey(key);
      expect(status.pending, isFalse);
      expect(
        status.live,
        mounted.contains(i + 1),
        reason: 'original page ${i + 1}',
      );
      expect(r.files.reads[_url(i)], 1);
    }
    final key16 = await r.key(16);
    expect(r.page(0), findsNothing);
    expect(original.debugDisposed, isTrue);
    expect(overlay.debugDisposed, isTrue);
    expect(job.image, findsNothing);
    for (final s in [imageCache.statusForKey(key0), job.status]) {
      expect(s.live, isFalse);
      expect(s.pending, isFalse);
      expect(s.keepAlive, isTrue);
    }
    expect(imageCache.statusForKey(key16).live, isTrue);
    expect(find.text('翻译本页'), findsOneWidget);
    await r.jump(0);
    await r.at(0);
    await r.render.waitFor(translated);
    expect(r.files.reads[_url(0)], 1);
    expect(r.jobs, hasLength(1));
    expect(find.text('查看原图'), findsOneWidget);
    await r.jump(16);
    await r.at(16);
    final visible = r.tester.renderObject<RenderImage>(r.frame(16)).image!;
    r.tester.binding.handleMemoryPressure();
    await r.render.frames(count: 5);
    expect(imageCache.statusForKey(key0).untracked, isTrue);
    expect(job.status.untracked, isTrue);
    expect(visible.debugDisposed, isFalse);
    expect(imageCache.statusForKey(key16).live, isTrue);
    expect(r.files.reads[_url(16)], 1);
    expect(r.jobs, hasLength(1));
    await r.leave();
    for (final key in visited) {
      expect(imageCache.statusForKey(key).untracked, isTrue);
    }
  });

  _case('late A cannot replace B or reappear on return', (r) async {
    final a = await r.translate(0);
    await r.jump(9);
    await r.at(9);
    expect(
      r.tester
          .widget<MangaTranslateButton>(find.byType(MangaTranslateButton))
          .label,
      '翻译本页',
    );
    final b = await r.translate(9);
    expect(a.token.isCancelled, isTrue);
    b.finish();
    await r.render.waitFor(b.image);
    a.finish();
    await r.render.frames(count: 8);
    expect(b.image, findsOneWidget);
    expect(a.image, findsNothing);
    expect(a.status.untracked, isTrue);
    await r.jump(0);
    await r.at(0);
    expect(find.text('翻译本页'), findsOneWidget);
    expect(a.image, findsNothing);
    expect(b.image, findsNothing);
    await r.leave();
    expect(b.token.isCancelled, isTrue);
    expect(b.status.live, isFalse);
  });

  _case('an independent listener survives exit and gets one shared original', (
    r,
  ) async {
    final provider = r.originalProvider(0);
    final key = await r.key(0);
    final stream = provider.resolve(ImageConfiguration.empty);
    var frames = 0;
    final listener = ImageStreamListener((info, _) {
      frames++;
      info.dispose();
    });
    stream.addListener(listener);
    try {
      await r.leave();
      expect(frames, 0);
      r.files.blocked.complete();
      for (var n = 0; n < 100 && frames == 0; n++) {
        await r.render.frames(count: 1);
      }
      expect(frames, 1);
      expect(r.files.reads[_url(0)], 1);
      expect(imageCache.statusForKey(key).live, isTrue);
    } finally {
      stream.removeListener(listener);
    }
    await r.render.frames(count: 3);
    expect(imageCache.statusForKey(key).live, isFalse);
    expect(imageCache.statusForKey(key).keepAlive, isTrue);
    r.tester.binding.handleMemoryPressure();
    await r.render.frames(count: 3);
    expect(imageCache.statusForKey(key).untracked, isTrue);
  }, delay: true);

  for (final pressure in [false, true]) {
    _case('leave with original and translation pending, pressure=$pressure', (
      r,
    ) async {
      final key = await r.key(0);
      final a = await r.translate(0);
      expect(imageCache.statusForKey(key).pending, isTrue);
      await r.leave();
      expect(a.token.isCancelled, isTrue);
      // A pending cache-manager read can be shared; it is not a route-owned
      // cancellation token. Verify what remains after settling and eviction.
      expect(imageCache.statusForKey(key).pending, isTrue);
      if (pressure) {
        r.tester.binding.handleMemoryPressure();
        await r.render.frames(count: 3);
        expect(imageCache.statusForKey(key).untracked, isTrue);
      }
      r.files.blocked.complete();
      a.finish();
      await r.render.frames(count: 16);
      expect(r.files.calls.where((url) => url == _url(0)), hasLength(1));
      final s = imageCache.statusForKey(key);
      expect(s.pending, isFalse);
      expect(s.live, isFalse);
      expect(s.keepAlive, !pressure);
      expect(a.status.untracked, isTrue);
      expect(a.image, findsNothing);
      expect(r.jobs, hasLength(1));
      r.tester.binding.handleMemoryPressure();
      await r.render.frames(count: 3);
      expect(imageCache.statusForKey(key).untracked, isTrue);
      expect(r.list.offset, 900);
    }, delay: true);
  }
}
