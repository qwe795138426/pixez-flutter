import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/store/account_store.dart';

class ReadingEntry {
  final int id, time, pages, page;
  final String title, cover;
  final double progress, offset;
  bool get manga => pages > 0;
  (bool, int) get key => (manga, id);

  ReadingEntry({
    required this.id,
    required this.title,
    required this.cover,
    required this.progress,
    this.page = 0,
    this.pages = 0,
    this.offset = 0,
    int? time,
  }) : time = time ?? DateTime.now().millisecondsSinceEpoch;

  String encode() => jsonEncode({
    'id': id,
    'title': title,
    'cover': cover,
    'progress': progress,
    'page': page,
    'pages': pages,
    'time': time,
    'offset': offset,
  });
  factory ReadingEntry.decode(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final id = map['id'] as int;
    final pages = map['pages'] as int;
    final page = map['page'] as int;
    final offset = (map['offset'] as num?)?.toDouble() ?? 0.0;
    final progress = (map['progress'] as num).toDouble();
    final time = map['time'] as int;
    if (id <= 0 ||
        pages < 0 ||
        page < 0 ||
        (pages == 0 ? page != 0 : page >= pages) ||
        !offset.isFinite ||
        offset < 0 ||
        !progress.isFinite ||
        progress < 0 ||
        progress > 1 ||
        time < 0 ||
        time > 8640000000000000) {
      throw const FormatException('Invalid reading entry');
    }
    return ReadingEntry(
      id: id,
      title: map['title'],
      cover: map['cover'],
      progress: progress,
      page: page,
      pages: pages,
      time: time,
      offset: offset,
    );
  }
}

class ReadingShelf {
  final String? user;
  ReadingShelf(String? user)
    : user = user == null || user.trim().isEmpty ? null : user;
  factory ReadingShelf.current() =>
      ReadingShelf(appContainer.read(accountStoreProvider).now?.userId);
  String get _key => 'reading.shelf.$user';
  List<ReadingEntry> read() {
    final entries = <ReadingEntry>[];
    if (user == null) return entries;
    for (final raw in Prefer.getStringList(_key) ?? const <String>[]) {
      try {
        entries.add(ReadingEntry.decode(raw));
      } catch (_) {
        continue;
      }
    }
    return entries;
  }

  Future<void> update((bool, int) key, [ReadingEntry? entry]) =>
      _replace({key}, entry);

  Future<void> removeAll(Set<(bool, int)> keys) => _replace(keys, null);

  Future<void> _replace(Set<(bool, int)> keys, ReadingEntry? entry) async {
    if (user == null || keys.isEmpty) return;
    final list = read()..removeWhere((e) => keys.contains(e.key));
    if (entry != null) list.insert(0, entry);
    final previous = Prefer.getStringList(_key) ?? const <String>[];
    final next = list.take(40).map((e) => e.encode()).toList();
    try {
      if (await Prefer.setStringList(_key, next)) return;
      throw StateError('Reading shelf was not persisted');
    } catch (_) {
      // Legacy preferences update their in-memory copy before the platform
      // acknowledges the write. Do not undo a newer progress update.
      if (listEquals(Prefer.getStringList(_key), next)) {
        try {
          await Prefer.setStringList(_key, previous);
        } catch (_) {
          // The cache was restored synchronously even if storage is offline.
        }
      }
      if (entry == null) rethrow; // Surface failed removals to the shelf UI.
    }
  }

  Future<void> save(ReadingEntry entry) => update(entry.key, entry);
  void manga(Illusts? art, int page, {double within = 0}) {
    if (art == null || art.type != 'manga' || page < 0 || page >= art.pageCount)
      return;
    save(
      ReadingEntry(
        id: art.id,
        title: art.title,
        cover: art.imageUrls.medium,
        page: page,
        offset: within,
        pages: art.pageCount,
        progress: (page + 1) / art.pageCount,
      ),
    );
  }
}
