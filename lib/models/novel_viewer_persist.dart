/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful, but WITHOUT ANY
 *  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 *  FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with
 *  this program. If not, see <http://www.gnu.org/licenses/>.
 */

import 'package:json_annotation/json_annotation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path/path.dart';

part 'novel_viewer_persist.g.dart';

@JsonSerializable()
class NovelViewerPersist {
  int? id;
  @JsonKey(name: 'novel_id')
  int novelId;
  double offset;

  NovelViewerPersist({this.id, required this.novelId, required this.offset});

  factory NovelViewerPersist.fromJson(Map<String, dynamic> json) =>
      _$NovelViewerPersistFromJson(json);

  Map<String, dynamic> toJson() => _$NovelViewerPersistToJson(this);
}

final String tableNovelViewerPersist = 'NovelViewerPersist';
final String cid = "id";
final String cNovel_id = "novel_id";
final String cOffset = "offset";
final String cBook = "book";

/// Row zero is the header. A null row is an older pixel-only bookmark.
class NovelPosition {
  final double offset;
  final int? row;
  final double within;

  const NovelPosition(this.offset, {this.row, this.within = 0});
}

class NovelViewerPersistProvider {
  late Database db;

  Future open() async {
    String databasesPath = (await getDatabasesPath());
    String path = join(databasesPath, 'NovelViewerPersist.db');
    db = await openDatabase(
      path,
      version: 2,
      onUpgrade: (db, old, version) => _createPositions(db),
      onCreate: (Database db, int version) async {
        await _createPositions(db);
        await db.execute('''
create table $tableNovelViewerPersist ( 
  $cid integer primary key autoincrement, 
  $cNovel_id integer not null,
  $cOffset REAL NOT NULL
  )
''');
      },
    );
  }

  // v1 records contain no owner. Keep that table intact and never assign it
  // to the first account that happens to open the book after upgrading.
  static Future<void> _createPositions(Database db) => db.execute('''
    CREATE TABLE reading_positions (
      owner TEXT NOT NULL, novel_id INTEGER NOT NULL, offset REAL NOT NULL,
      paragraph INTEGER, within REAL NOT NULL, PRIMARY KEY(owner, novel_id)
    )
  ''');

  Future<NovelPosition?> position(String owner, int novelId) async {
    final rows = await db.query(
      'reading_positions',
      where: 'owner = ? AND novel_id = ?',
      whereArgs: [owner, novelId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final offset = row['offset'];
    if (offset is! num || !offset.isFinite || offset < 0) return null;
    final index = row['paragraph'];
    final within = row['within'];
    return NovelPosition(
      offset.toDouble(),
      row: index is int && index >= 0 ? index : null,
      within: within is num && within >= 0 && within <= 1
          ? within.toDouble()
          : 0,
    );
  }

  Future<void> savePosition(
    String owner,
    int novelId,
    NovelPosition? value,
  ) async {
    if (value == null) {
      await db.delete(
        'reading_positions',
        where: 'owner = ? AND novel_id = ?',
        whereArgs: [owner, novelId],
      );
      return;
    }
    await db.insert('reading_positions', {
      'owner': owner,
      'novel_id': novelId,
      'offset': value.offset,
      'paragraph': value.row,
      'within': value.within,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<NovelViewerPersist> insert(NovelViewerPersist todo) async {
    final result = await getNovelPersistById(todo.novelId);
    if (result != null) {
      todo.id = result.id;
    }
    todo.id = await db.insert(
      tableNovelViewerPersist,
      todo.toJson(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return todo;
  }

  Future<NovelViewerPersist?> getNovelPersistById(int Novel_id) async {
    List<Map<String, dynamic>> maps = await db.query(
      tableNovelViewerPersist,
      columns: [cid, cNovel_id, cOffset],
      where: '$cNovel_id = ?',
      whereArgs: [Novel_id],
    );
    if (maps.length > 0) {
      return NovelViewerPersist.fromJson(maps.first);
    }
    return null;
  }

  Future<List<NovelViewerPersist>> getAll() async {
    List<NovelViewerPersist> result = [];
    List<Map<String, dynamic>> maps = await db.query(
      tableNovelViewerPersist,
      columns: [cid, cNovel_id, cOffset],
    );

    if (maps.length > 0) {
      maps.forEach((f) {
        result.add(NovelViewerPersist.fromJson(f));
      });
    }
    return result;
  }

  Future<int> delete(int id) async {
    return await db.delete(
      tableNovelViewerPersist,
      where: '$cNovel_id = ?',
      whereArgs: [id],
    );
  }

  Future<int> update(NovelViewerPersist todo) async {
    return await db.update(
      tableNovelViewerPersist,
      todo.toJson(),
      where: '$cid = ?',
      whereArgs: [todo.id],
    );
  }

  Future close() async => db.close();

  Future deleteAll() async {
    return await db.delete(tableNovelViewerPersist);
  }
}
