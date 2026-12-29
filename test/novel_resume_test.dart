import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/novel/viewer/image_text.dart';
import 'package:pixez/page/novel/viewer/novel_paragraphs.dart';
import 'package:pixez/translation/novel_progress.dart';
import 'package:pixez/translation/translation_service.dart';

void main() {
  const config = TranslationSettings(textKey: 'fake');
  final image = NovelSpansData(NovelSpansType.uploadedImage, 'fixture');
  NovelSpansData line(String text) =>
      NovelSpansData(NovelSpansType.normal, text);

  test(
    'resume keeps a full prefix and pauses at the next missing batch',
    () async {
      final source = [
        line('a'),
        image,
        line('𠮷b'),
        image,
        line('c'),
        image,
        line('d'),
      ];
      final starts = <String>[];
      final snapshots = <String>[];
      final reports = <NovelProgress>[];
      final translator = NovelTranslation((text, settings, token) async {
        starts.add(text);
        (token as NovelRequestToken).onAttempt!(text.runes.length);
        if (starts.length == 3) throw const TranslationFailure('timeout');
        return text.toUpperCase();
      });
      Future<List<NovelSpansData>> run(NovelRequestToken token) =>
          translator.run(source, config, token, (rows, fraction) {
            expect(rows[1], same(image));
            snapshots.add(
              rows.where((r) => r != image).map((r) => r.text).join(),
            );
          }, report: reports.add);
      await expectLater(
        run(NovelRequestToken()),
        throwsA(isA<TranslationFailure>()),
      );
      expect(snapshots.last, 'A𠮷Bcd');
      expect(reports.last, (done: 2, total: 4, attempts: 3, characters: 4));
      snapshots.clear();
      final one = NovelRequestToken(singleBatch: true);
      await run(one);
      expect(one.paused, isTrue);
      expect(snapshots, ['A𠮷Bcd', 'A𠮷BCd']);
      expect(reports.last, (done: 3, total: 4, attempts: 4, characters: 5));
      final last = NovelRequestToken(singleBatch: true);
      await run(last);
      expect(last.paused, isFalse);
      await run(NovelRequestToken());
      expect(starts, ['a', '𠮷b', 'c', 'c', 'd']);
      expect(reports.last, (done: 4, total: 4, attempts: 5, characters: 6));
      expect(snapshots.last, 'A𠮷BCD');
    },
  );

  test(
    'duplicate batches, blank rows and memory hits do not add attempts',
    () async {
      final source = [line('  '), image, line('a'), image, line('a')];
      final translator = NovelTranslation((text, _, token) async {
        (token as NovelRequestToken).onAttempt!(text.runes.length);
        return 'A';
      });
      for (final settings in [
        config,
        config,
        const TranslationSettings(textKey: 'other'),
      ]) {
        final reports = <NovelProgress>[];
        final result = await translator.run(
          source,
          settings,
          NovelRequestToken(),
          (_, _) {},
          report: reports.add,
        );
        expect(result.first.text, '  ');
        expect(result.last.text, 'A');
        expect(reports.last, (done: 2, total: 2, attempts: 1, characters: 1));
      }
      final reports = <NovelProgress>[];
      await translator.run(
        [image, line(' ')],
        config,
        NovelRequestToken(),
        (_, _) {},
        report: reports.add,
      );
      expect(reports.single, (done: 0, total: 0, attempts: 0, characters: 0));
    },
  );

  test(
    'cached batches stream in order but a reader restores one complete prefix',
    () async {
      final source = [line('a'), image, line('b'), image, line('c')];
      final requests = <String>[];
      final translator = NovelTranslation((text, _, token) async {
        requests.add(text);
        if (token is NovelRequestToken) token.onAttempt!(text.runes.length);
        return text.toUpperCase();
      });
      final frames = <(String, double)>[];
      final reports = <NovelProgress>[];
      Future<void> run(CancelToken token) async {
        frames.clear();
        reports.clear();
        await translator.run(source, config, token, (rows, fraction) {
          expect(rows[1], same(image));
          expect(rows[3], same(image));
          frames.add((rows[0].text + rows[2].text + rows[4].text, fraction));
        }, report: reports.add);
      }

      await run(NovelRequestToken());
      await run(CancelToken());
      expect(frames, [('Abc', 1 / 3), ('ABc', 2 / 3), ('ABC', 1.0)]);
      await run(NovelRequestToken(singleBatch: true));
      expect(frames, [('ABC', 1.0)]);
      expect(reports.single, (done: 3, total: 3, attempts: 3, characters: 3));
      expect(requests, ['a', 'b', 'c']);

      source[4] = line('d');
      await run(CancelToken());
      expect(frames, [('Abd', 1 / 3), ('ABd', 2 / 3), ('ABD', 1.0)]);
      expect(requests, ['a', 'b', 'c', 'd']);
    },
  );

  test('cancelled late reply cannot overwrite a new checkpoint', () async {
    final lateReply = Completer<String>();
    final calls = <String>[];
    final translator = NovelTranslation((text, _, token) async {
      calls.add(text);
      return calls.length == 1 ? await lateReply.future : 'current';
    });
    final old = NovelRequestToken();
    final pending = translator.run(
      [line('x')],
      config,
      old,
      (_, _) => fail('late publication'),
    );
    old.cancel();
    Future<String> current() async => (await translator.run(
      [line('x')],
      config,
      NovelRequestToken(),
      (_, _) {},
    )).single.text;
    expect(await current(), 'current');
    lateReply.complete('stale');
    await expectLater(pending, throwsA(isA<DioException>()));
    expect(await current(), 'current');
    expect(calls, ['x', 'x']);
  });
}
