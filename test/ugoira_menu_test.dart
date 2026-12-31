import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/fluent/page/picture/ugoira_loader.dart' as desktop;
import 'package:pixez/models/illust.dart' show Illusts;
import 'package:pixez/models/ugoira_metadata_response.dart';
import 'package:pixez/page/picture/ugoira_loader.dart';
import 'package:pixez/page/picture/ugoira_store.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

import 'support/personal_18_fixtures.dart' show p18Work;

class _FrameFile extends Fake implements File {
  @override
  Future<Uint8List> readAsBytes() async =>
      img.encodePng(img.Image(width: 4, height: 4));
}

class _Playing extends UgoiraStore {
  final calls = <String>[];

  @override
  UgoiraState build(int id) => UgoiraState(
    status: UgoiraStatus.play,
    drawPool: [_FrameFile()],
    ugoiraMetadataResponse: UgoiraMetadataResponse(
      ugoiraMetadata: UgoiraMetadata(
        zipUrls: ZipUrls(medium: 'https://fixture.invalid/frames.zip'),
        frames: [Frame(file: 'a.png', delay: 80)],
      ),
    ),
  );

  @override
  Future<void> encodeGif(Illusts illusts) async =>
      calls.add('gif:${illusts.id}');
  @override
  Future<void> export(Illusts illusts) async => calls.add('zip:${illusts.id}');
}

void main() {
  for (final desktopUI in [false, true]) {
    for (final (locale, gif, zip, generic) in const [
      (Locale('zh', 'CN'), '保存为 GIF', '导出图片序列（ZIP）', '导出'),
      (Locale('zh', 'TW'), '儲存為 GIF', '匯出圖片序列（ZIP）', '匯出'),
      (
        Locale('en', 'US'),
        'Save as GIF',
        'Export image sequence (ZIP)',
        'Export',
      ),
    ]) {
      testWidgets(
        'ugoira ${desktopUI ? "Fluent" : "Material"} $locale: accessible independent formats',
        (tester) async {
          final art = Illusts.fromJson(p18Work(0)..['type'] = 'ugoira');
          final store = _Playing();
          final loader = SizedBox(
            width: 120,
            height: 150,
            child: desktopUI
                ? desktop.UgoiraLoader(id: art.id, illusts: art)
                : UgoiraLoader(id: art.id, illusts: art),
          );
          final delegates = [
            AppLocalizations.delegate,
            if (desktopUI) fluent.FluentLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ];
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                ugoiraStoreProvider(art.id).overrideWith(() => store),
              ],
              child: desktopUI
                  ? fluent.FluentApp(
                      locale: locale,
                      supportedLocales: AppLocalizations.supportedLocales,
                      localizationsDelegates: delegates,
                      home: Center(child: loader),
                    )
                  : MaterialApp(
                      locale: locale,
                      supportedLocales: AppLocalizations.supportedLocales,
                      localizationsDelegates: delegates,
                      home: Scaffold(body: Center(child: loader)),
                    ),
            ),
          );
          // Wait for the actual playback surface to become hit-testable.
          final frame = find.descendant(
            of: find.byWidget(loader),
            matching: find.byType(RawImage),
          );
          for (var i = 0; i < 50 && frame.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
          expect(frame, findsOneWidget);
          final strings = AppLocalizations.of(tester.element(frame))!;
          expect(strings.export, generic);
          Future<void> open() async {
            if (desktopUI) {
              await tester.tap(
                frame,
                buttons: kSecondaryMouseButton,
                kind: ui.PointerDeviceKind.mouse,
              );
            } else {
              await tester.longPress(frame);
            }
            await tester.pumpAndSettle();
            expect(find.text(strings.encode_message), findsOneWidget);
          }

          await open();
          final actions = tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .where([gif, zip, strings.encode, generic].contains);
          expect(actions, [gif, zip]);
          for (final label in [gif, zip]) {
            final item = find.text(label);
            expect(item, findsOneWidget);
            final data = tester.getSemantics(item).getSemanticsData();
            expect(data.label, label);
            expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
          }
          expect(find.text(strings.encode), findsNothing);
          expect(find.text(generic), findsNothing);
          if (desktopUI) {
            await tester.tapAt(const Offset(8, 8));
          } else {
            await tester.tap(find.text(strings.cancel));
          }
          await tester.pumpAndSettle();
          expect(find.text(zip), findsNothing);
          expect(store.calls, isEmpty);
          await open();
          await tester.tap(find.text(zip));
          await tester.pumpAndSettle();
          expect(store.calls, ['zip:${art.id}']);
          await open();
          await tester.tap(find.text(gif));
          await tester.pumpAndSettle();
          expect(store.calls, ['zip:${art.id}', 'gif:${art.id}']);
        },
      );
    }
  }
}
