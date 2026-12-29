import 'package:dio/dio.dart';
import 'package:pixez/translation/niutrans_client.dart';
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

  Future<List<NovelSpansData>> run(
    List<NovelSpansData> source,
    TranslationSettings settings,
    CancelToken token,
    void Function(List<NovelSpansData> rows, double progress) publish,
  ) async {
    final scope = settings.textCacheScope;
    if (_scope != scope) {
      _completed.clear();
      _scope = scope;
    }
    final output = source.toList();
    final total = source.fold<int>(
      0,
      (n, row) => n + (row.type == NovelSpansType.normal ? row.text.length : 0),
    );
    var done = 0;
    var i = 0;
    while (i < source.length) {
      if (token.isCancelled) throw token.cancelError!;
      if (source[i].type != NovelSpansType.normal ||
          source[i].text.trim().isEmpty) {
        if (source[i].type == NovelSpansType.normal)
          done += source[i].text.length;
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
        done += source[i++].text.length;
      }
      final rows = source.sublist(start, i);
      final batch = rows.map((row) => row.text).join('\n');
      final translated =
          _completed[batch] ?? await request(batch, settings, token);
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
      publish(output, done / total);
    }
    return output;
  }
}
