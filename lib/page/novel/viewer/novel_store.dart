/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:html/parser.dart';
import 'package:dio/dio.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/models/novel_viewer_persist.dart';
import 'package:pixez/models/novel_web_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/history/novel_history_store.dart';
import 'package:pixez/page/novel/viewer/image_text.dart';
import 'package:flutter/widgets.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:pixez/page/novel/viewer/novel_paragraphs.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'novel_store.freezed.dart';
part 'novel_store.g.dart';

@freezed
abstract class NovelState with _$NovelState {
  const factory NovelState({
    Novel? novel,
    NovelWebResponse? novelTextResponse,
    String? errorMessage,
    @Default(false) bool positionBooked,
    @Default(0.0) double bookedOffset,
    @Default([]) List<NovelSpansData> spans,
  }) = _NovelState;
}

@riverpod
class NovelStore extends _$NovelStore {
  final NovelViewerPersistProvider _novelViewerPersistProvider =
      NovelViewerPersistProvider();

  int _revision = 0;
  String? _owner;
  String? get owner => _owner;
  NovelPosition? position;

  @override
  NovelState build(int id, Novel? novel) {
    _revision++;
    _owner = ref.watch(accountStoreProvider.select((s) => s.now?.userId));
    position = null;
    return NovelState(novel: novel);
  }

  // Serialize across provider disposal and immediate reopen, including clears.
  static Future<void> _writes = Future.value();

  Future<void> bookPosition(double offset, {int? row, double within = 0}) =>
      _writePosition(NovelPosition(offset, row: row, within: within));
  Future<void> deleteBookPosition() => _writePosition(null);

  Future<void> _writePosition(NovelPosition? value) {
    final owner = _owner;
    if (owner == null || owner.isEmpty) return Future.value();
    final novelId = id;
    position = value;
    return _writes = _writes
        .then((_) async {
          await _novelViewerPersistProvider.open();
          await _novelViewerPersistProvider.savePosition(owner, novelId, value);
          if (ref.mounted && _owner == owner && position == value) {
            state = state.copyWith(
              positionBooked: value != null,
              bookedOffset: value?.offset ?? 0,
            );
          }
        })
        .catchError((Object error) {
          LPrinter.d('Reading position: $error');
        });
  }

  // A popped route is still mounted while its exit animation plays. Invalidate
  // just this fetch (not a newer reader's fetch) as soon as the route closes.
  VoidCallback startReading([Future<NovelWebResponse?>? preview]) {
    unawaited(preview == null ? fetch() : _fetch(preview));
    final revision = _revision;
    return () {
      if (revision == _revision) _revision++;
    };
  }

  Future<void> fetch() => _fetch(null);

  Future<void> _fetch(Future<NovelWebResponse?>? preview) async {
    final revision = ++_revision;
    bool current() => ref.mounted && revision == _revision;
    state = state.copyWith(errorMessage: null, bookedOffset: 0.0);
    try {
      await fetchOffset();
      if (!current()) return;
      final cached = await preview;
      if (!current()) return;
      final novelTextResponse = cached ?? await loadNovelBody(id);
      if (!current()) return;
      final spans = await compute(buildSpans, novelTextResponse);
      if (!current()) return;
      var book = state.novel;
      if (book == null) {
        Response detailResponse = await apiClient.getNovelDetail(id);
        if (!current()) return;
        book = Novel.fromJson(detailResponse.data['novel']);
        if (book.id != id) throw const FormatException('Unexpected novel');
      }
      state = state.copyWith(
        novel: book,
        novelTextResponse: novelTextResponse,
        spans: spans,
      );
      ref.read(novelHistoryStoreProvider.notifier).insert(book);
    } catch (e) {
      if (!current()) return;
      state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> fetchOffset() async {
    final owner = _owner;
    if (owner == null || owner.isEmpty) return;
    final revision = _revision;
    final before = position;
    NovelPosition? result;
    try {
      await _writes;
      await _novelViewerPersistProvider.open();
      result = await _novelViewerPersistProvider.position(owner, id);
    } catch (_) {
      // The account shelf can still restore progress if SQLite is unavailable.
    }
    if (!ref.mounted ||
        revision != _revision ||
        owner != _owner ||
        before != position)
      return;
    if (result == null) {
      final legacy = ReadingShelf(owner)
          .read()
          .where((item) => item.key == (false, id))
          .firstOrNull;
      if (legacy != null) result = NovelPosition(legacy.offset);
    }
    position = result;
    state = state.copyWith(
      positionBooked: result != null,
      bookedOffset: result?.offset ?? 0,
    );
  }
}

Future<NovelWebResponse> loadNovelBody(
  int id, {
  CancelToken? cancelToken,
}) async {
  final response = await apiClient.webviewNovel(id, cancelToken: cancelToken);
  if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
  final json = parseNovelJsonFromHtml(response.data);
  if (json == null) throw const FormatException('Missing novel data');
  final body = NovelWebResponse.fromJson(jsonDecode(json));
  if (body.id != '$id') throw const FormatException('Unexpected novel');
  return body;
}

class ComputeSpan {
  final BuildContext context;
  final NovelWebResponse webResponse;

  ComputeSpan(this.context, this.webResponse);
}

Future<List<NovelSpansData>> buildSpans(NovelWebResponse webResponse) {
  return Future.value(
    novelParagraphs(NovelSpansGenerator().buildSpans(webResponse)),
  );
}

String? parseNovelJsonFromHtml(String html) {
  final document = parse(html);
  for (final scriptElement in document.querySelectorAll('script')) {
    final scriptContent = scriptElement.innerHtml;
    final novelIndex = scriptContent.indexOf('novel:');
    if (novelIndex == -1) {
      continue;
    }
    final objectStart = scriptContent.indexOf('{', novelIndex);
    if (objectStart == -1) {
      continue;
    }
    return _readBalancedJsonObject(scriptContent, objectStart);
  }
  return null;
}

String? _readBalancedJsonObject(String source, int start) {
  var depth = 0;
  var inString = false;
  var escaped = false;

  for (var i = start; i < source.length; i++) {
    final char = source[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (char == '\\') {
        escaped = true;
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }

    if (char == '"') {
      inString = true;
    } else if (char == '{') {
      depth++;
    } else if (char == '}') {
      depth--;
      if (depth == 0) {
        return source.substring(start, i + 1);
      }
    }
  }
  return null;
}
