import 'package:dio/dio.dart';
import 'package:pixez/translation/niutrans_client.dart';
import 'package:pixez/translation/novel_progress.dart';
import 'package:pixez/translation/translation_service.dart';

import 'image_text.dart';

// Keep a stable row for blank lines and embedded content. Bound the size of
// unbroken prose too, so a single Text widget cannot span the entire book.
List<NovelSpansData> novelParagraphs(List<NovelSpansData> spans) => [
  for (final span in spans)
    if (span.type != NovelSpansType.normal)
      span
    else
      for (final line in span.text.split(RegExp(r'\r\n?|\n')))
        if (line.isEmpty)
          NovelSpansData(span.type, '')
        else
          for (final part in translationChunks(line))
            NovelSpansData(span.type, part),
];

typedef TranslateBatch = Future<String> Function(
  String,
  TranslationSettings,
  CancelToken,
);

/// The reader owns a one-chapter checkpoint even if the disk cache is full.
class NovelTranslation {
  NovelTranslation(this.request);
  final TranslateBatch request;
  final _completed = <String, String>{};
  String? _scope;
  int _attempts = 0;
  int _characters = 0;

  Future<List<NovelSpansData>> run(
    List<NovelSpansData> source,
    TranslationSettings settings,
    CancelToken token,
    void Function(List<NovelSpansData> rows, double progress) publish, {
    void Function(NovelProgress)? report,
  }) async {
    if (token.isCancelled) throw token.cancelError!;
    final scope = settings.textCacheScope;
    if (_scope != scope) {
      _completed.clear();
      _scope = scope;
      _attempts = _characters = 0;
    }
    final output = source.toList();
    final batches = <({int start, int end, String text})>[];
    var i = 0;
    while (i < source.length) {
      if (source[i].type != NovelSpansType.normal ||
          source[i].text.trim().isEmpty) {
        i++;
        continue;
      }
      // Batch adjacent paragraphs so that short lines don't cost one call each.
      final start = i;
      var chars = 0;
      while (i < source.length && source[i].type == NovelSpansType.normal) {
        final length = source[i].text.runes.length;
        if (i > start && chars + 1 + length > 1600) break;
        chars += length + (i > start ? 1 : 0);
        i++;
      }
      batches.add((
        start: start,
        end: i,
        text: source.getRange(start, i).map((row) => row.text).join('\n'),
      ));
    }

    var done = 0;
    void update() => report?.call((
      done: done,
      total: batches.length,
      attempts: _attempts,
      characters: _characters,
    ));
    if (token is NovelRequestToken) {
      token.onAttempt = (count) {
        if (token.isCancelled || _scope != scope) return;
        _attempts++;
        _characters += count;
        update();
      };
    }
    // Resume readers restore a checkpoint atomically so earlier translations
    // never flash back to source. Ordinary callers expect every batch event,
    // including hits, in row order.
    final restorePrefix = token is NovelRequestToken;
    void flushPrefix() {
      if (!restorePrefix && done > 0) return; // Already published per batch.
      update();
      if (done > 0) publish(output, done / batches.length);
    }

    var advanced = false;
    for (final part in batches) {
      if (token.isCancelled) throw token.cancelError!;
      final start = part.start;
      final rows = source.sublist(start, part.end);
      final batch = part.text;
      final saved = _completed[batch];
      if (saved == null) {
        if (advanced && token is NovelRequestToken && token.singleBatch) {
          token.paused = true;
          break;
        }
        if (!advanced) flushPrefix();
        advanced = true;
      }
      final translated = saved ?? await request(batch, settings, token);
      if (token.isCancelled) throw token.cancelError!;
      if (translated.trim().isEmpty)
        throw const TranslationFailure('未收到有效译文，请重试');
      _completed[batch] = translated;
      final lines = translated.split(RegExp(r'\r\n?|\n'));
      if (lines.length == rows.length) {
        for (var j = 0; j < rows.length; j++) {
          output[start + j] = NovelSpansData(NovelSpansType.normal, lines[j]);
        }
      } else {
        // Some providers collapse line breaks. Preserve all returned text and
        // approximate the original row boundaries without splitting surrogates.
        final text = lines.join(' ').runes.toList();
        var offset = 0;
        var weight = 0;
        final length = batch.length - rows.length + 1;
        for (var j = 0; j < rows.length; j++) {
          weight += rows[j].text.length;
          final end = (text.length * weight / length).round();
          output[start + j] = NovelSpansData(
            NovelSpansType.normal,
            String.fromCharCodes(text, offset, end),
          );
          offset = end;
        }
      }
      done++;
      if (advanced || !restorePrefix) {
        update();
        publish(output, done / batches.length);
      }
    }
    if (!advanced) flushPrefix();
    return output;
  }
}
