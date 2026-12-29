import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:file/file.dart' show File;
import 'package:flutter/rendering.dart' show RenderImage;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/image_activity.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/translation/manga_reader_translation.dart';
import 'package:pixez/translation/translation_service.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

const _large = '$p18ImageHost/detail-only.png';
const _thumb = '$p18ImageHost/card-only.png';

// Count file requests at the cache-manager boundary, not HTTP downloads.
class _Images extends P18Images {
  _Images() {
    images[_large] = images[_thumb] = images['$p18ImageHost/art-0.png']!;
  }
  final gate = Completer<void>();
  int largeReads = 0;
  int get thumbReads => calls.where((url) => url == _thumb).length;

  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    if (url == _large) {
      largeReads++;
      await gate.future;
    }
    return super.getSingleFile(url, key: key, headers: headers);
  }
}

void main() {
  setUpAll(P18Fixtures.initialize);
  for (final (scenario, delayed, abandon) in [
    ('warm revisits and pressure', false, false),
    ('pop and rejoin pending load', true, false),
    ('pressure after pop before late results', true, true),
  ]) {
    p18TestWidgets('detail lifetime: $scenario', (
      tester,
      fixtures,
      render,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final files = _Images();
      pixivCacheManager = files;
      if (!delayed) files.gate.complete();
      final translations = <CancelToken>[];
      final reply = Completer<Uint8List>();
      final translated = files.images['$p18ImageHost/art-3.png']!;
      final translatedKey = MemoryImage(translated);
      final translatedView = find.byWidgetPredicate(
        (w) => w is Image && w.image == translatedKey,
      );
      fixtures.overrides.add(
        mangaTranslationProvider.overrideWithValue((url, settings, token) {
          translations.add(token);
          return reply.future;
        }),
      );
      await const TranslationSettings(
        imageAppId: 'fake',
        imageKey: 'fake',
      ).save();
      await appContainer
          .read(userSettingProvider.notifier)
          .setPictureQuality(1);
      final work = Illusts.fromJson(
        p18Work(0)
          ..['image_urls'] = {
            'square_medium': _thumb,
            'medium': _thumb,
            'large': _large,
          },
      );
      final scroll = ScrollController(initialScrollOffset: 1200);
      addTearDown(scroll.dispose);
      final card = find.byType(IllustCard);
      final detail = find.byType(IllustLightingPage);
      final cover = find.byType(NullHero).first;
      final full = find.byWidgetPredicate(
        (w) => w is PixivImage && w.url == _large,
      );
      // Detail decodes at 360 logical pixels rounded up to 64px buckets.
      // Its 480px medium placeholder must not count as a completed load.
      final decoded = find.descendant(
        of: full,
        matching: find.byWidgetPredicate(
          (w) => w is RawImage && w.image != null && w.image!.width == 384,
        ),
      );

      Future<void> enter({bool wait = true}) async {
        await tester.tap(card.hitTestable());
        await render.frames(count: 12);
        expect(detail, findsOneWidget);
        expect(find.text('翻译本页'), findsOneWidget);
        if (wait) await render.waitFor(decoded);
      }

      Future<void> leave() async {
        final state = tester.state(detail);
        final entry = tester
            .widget<RawImage>(
              find.descendant(of: cover, matching: find.byType(RawImage)).first,
            )
            .image!;
        final handles = tester
            .renderObjectList<RenderImage>(
              find.descendant(of: cover, matching: find.byType(RawImage)),
            )
            .map((box) => box.image)
            .nonNulls
            .toList();
        expect(handles, isNotEmpty);
        Navigator.of(tester.element(detail)).pop();
        await render.frames(count: 16);
        expect(state.mounted, isFalse);
        expect(
          find.byType(IllustLightingPage, skipOffstage: false),
          findsNothing,
        );
        expect(entry.debugDisposed, isTrue);
        expect(handles.every((image) => image.debugDisposed), isTrue);
        expect(scroll.offset, 1200);
        expect(card.hitTestable(), findsOneWidget);
        await render.waitFor(
          find.descendant(
            of: card,
            matching: find.byWidgetPredicate(
              (w) => w is RawImage && w.image != null,
            ),
          ),
        );
        render.expectNoOverflowOrException();
      }

      try {
        await render.open(
          Scaffold(
            body: ListView.builder(
              controller: scroll,
              itemExtent: 300,
              itemCount: 40,
              itemBuilder: (_, i) => i == 4
                  ? Center(
                      child: SizedBox(
                        width: 160,
                        child: IllustCard(illusts: work),
                      ),
                    )
                  : const SizedBox(),
            ),
          ),
          size: const Size(360, 640),
        );
        await enter(wait: false);
        final provider = tester
            .widget<Image>(
              find.descendant(of: full, matching: find.byType(Image)).first,
            )
            .image;
        final key = await provider.obtainKey(ImageConfiguration.empty);
        ImageCacheStatus status() => imageCache.statusForKey(key);
        expect(files.largeReads, 1);
        if (!delayed) await render.waitFor(decoded);
        await tester.tap(find.text('翻译本页'));
        await render.frames(count: 6);
        expect(find.text('取消翻译'), findsOneWidget);
        expect(translations, hasLength(1));
        if (delayed) {
          expect(status().pending, isTrue);
          await leave();
          expect(translations.single.isCancelled, isTrue);
          // Pending work can still be tracked by Flutter's cache even though
          // the route and all its RenderImage handles are already gone.
          expect(status().pending, isTrue);
          if (abandon) {
            tester.binding.handleMemoryPressure();
            await render.frames(count: 3);
            expect(status().untracked, isTrue);
            files.gate.complete();
            reply.complete(translated);
            await render.frames(count: 20);
            expect(files.calls.where((url) => url == _large), hasLength(1));
            expect(files.largeReads, 1);
            expect(status().untracked, isTrue);
            expect(imageCache.statusForKey(translatedKey).untracked, isTrue);
            expect(translations, hasLength(1));
            expect(scroll.offset, 1200);
            expect(card.hitTestable(), findsOneWidget);
            expect(files.unmatched, isEmpty);
            render.expectNoOverflowOrException();
            print(
              'DETAIL_LIFETIME abandoned lateReads=${files.largeReads} offset=${scroll.offset} final=${status()}',
            );
            return;
          }
          await enter(wait: false);
          expect(files.largeReads, 1);
          reply.complete(translated);
          files.gate.complete();
          await render.waitFor(decoded);
          expect(find.text('翻译本页'), findsOneWidget);
          expect(translatedView, findsNothing);
          expect(imageCache.statusForKey(translatedKey).untracked, isTrue);
        } else {
          reply.complete(translated);
          await render.waitFor(find.text('查看原图'));
          final translatedFrame = find.descendant(
            of: translatedView,
            matching: find.byWidgetPredicate(
              (w) => w is RawImage && w.image != null,
            ),
          );
          await render.waitFor(translatedFrame);
          final translationHandle = tester
              .renderObject<RenderImage>(translatedFrame)
              .image!;
          expect(imageCache.statusForKey(translatedKey).live, isTrue);
          tester.binding.handleMemoryPressure();
          await render.frames(count: 5);
          expect(find.text('查看原图'), findsOneWidget);
          expect(status().live, isTrue);
          expect(files.largeReads, 1);
          await leave();
          expect(translations.single.isCancelled, isTrue);
          expect(status().live, isFalse);
          expect(status().keepAlive, isFalse);
          expect(translationHandle.debugDisposed, isTrue);
          expect(imageCache.statusForKey(translatedKey).untracked, isTrue);
          await enter();
          expect(files.largeReads, 2);
        }
        await leave();
        final expected = delayed ? 1 : 2;
        final thumbReads = files.thumbReads;
        for (var i = 0; i < 3; i++) {
          expect(status().pending, isFalse);
          expect(status().live, isFalse);
          expect(status().keepAlive, isTrue);
          await enter();
          expect(status().live, isTrue);
          await leave();
          expect(files.largeReads, expected);
          expect(files.thumbReads, thumbReads);
          expect(translatedView, findsNothing);
        }
        expect(translations, hasLength(1));
        expect(status().live, isFalse);
        tester.binding.handleMemoryPressure();
        await render.frames(count: 3);
        expect(status().untracked, isTrue);
        expect(files.unmatched, isEmpty);
        expect(fixtures.noNetwork.attempts, isEmpty);
        print(
          'DETAIL_LIFETIME delayed=$delayed warmReopens=3 largeReads=${files.largeReads} thumbReads=${files.thumbReads} offset=${scroll.offset} mockTranslations=${translations.length} final=${status()}',
        );
      } finally {
        if (!files.gate.isCompleted) files.gate.complete();
        if (!reply.isCompleted) reply.complete(translated);
        ImageActivity.instance.debugResetPressure();
      }
    });
  }
}
