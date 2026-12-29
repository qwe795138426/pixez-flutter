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

import 'package:json_annotation/json_annotation.dart';
import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

part 'tags.g.dart';

@JsonSerializable()
class AutoWords {
  List<Tags> tags;

  AutoWords({required this.tags});

  factory AutoWords.fromJson(Map<String, dynamic> json) =>
      _$AutoWordsFromJson(json);

  Map<String, dynamic> toJson() => _$AutoWordsToJson(this);
}

@JsonSerializable()
class Tags {
  String name;
  String? translated_name;

  Tags({required this.name, this.translated_name});

  factory Tags.fromJson(Map<String, dynamic> json) => _$TagsFromJson(json);

  Map<String, dynamic> toJson() => _$TagsToJson(this);
}

@JsonSerializable()
class TagsPersist {
  @JsonKey(name: '_id')
  int? id;
  String name;
  @JsonKey(name: 'translated_name')
  String translatedName;
  int? type = 0;

  @JsonKey(includeFromJson: false, includeToJson: false)
  bool pinned;

  TagsPersist({
    this.id,
    required this.name,
    required this.translatedName,
    this.pinned = false,
  });

  factory TagsPersist.fromJson(Map<String, dynamic> json) {
    final tag = _$TagsPersistFromJson(json);
    final pinned = json['pinned'];
    tag.pinned = pinned == true || pinned == 1 || pinned == '1';
    return tag;
  }

  Map<String, dynamic> toJson() => {
    ..._$TagsPersistToJson(this),
    'pinned': pinned,
  };
}

final String tableTag = 'tag';
final String columnId = '_id';
final String columnName = 'name';
final String columnTranslatedName = 'translated_name';
final String columnType = 'type';
final String columnPinned = 'pinned';
const int _tagDbVersion = 3;

class TagsPersistProvider {
  late Database db;

  static final List<String> _columns = [
    columnId,
    columnName,
    columnTranslatedName,
    columnType,
    columnPinned,
  ];

  bool _readPinned(Map<String, dynamic> row) {
    final value = row[columnPinned];
    return value == 1 || value == true || value == '1';
  }

  Map<String, dynamic> _toDbMap(TagsPersist tag, {bool includeId = false}) {
    final map = tag.toJson();
    if (!includeId) map.remove(columnId);
    map[columnType] = tag.type ?? 0;
    // sqflite only binds primitive SQL types, never Dart bools.
    map[columnPinned] = tag.pinned ? 1 : 0;
    return map;
  }

  TagsPersist _fromRow(Map<String, dynamic> row) {
    final tag = TagsPersist.fromJson(row);
    tag.pinned = _readPinned(row);
    return tag;
  }

  Future open() async {
    String databasesPath = (await getDatabasesPath());
    String path = join(databasesPath, '${tableTag}.db');
    db = await openDatabase(
      path,
      version: _tagDbVersion,
      onCreate: (Database db, int version) async {
        await db.execute('''
create table $tableTag ( 
  $columnId integer primary key autoincrement, 
  $columnName text not null,
  $columnTranslatedName text not null,
  $columnType integer,
  $columnPinned integer not null default 0)
''');
      },
      onUpgrade: (db, oldVer, newVer) async {
        var batch = db.batch();
        if (oldVer < 2) {
          _updateTableCompanyV1toV2(batch);
        }
        if (oldVer < 3) {
          _updateTableV2toV3(batch);
        }
        await batch.commit();
      },
    );
  }

  void _updateTableCompanyV1toV2(Batch batch) {
    batch.execute('ALTER TABLE $tableTag ADD $columnType integer');
  }

  void _updateTableV2toV3(Batch batch) {
    batch.execute(
      'ALTER TABLE $tableTag ADD $columnPinned integer not null default 0',
    );
  }

  Future<TagsPersist> insert(TagsPersist tag) async {
    // A search can start before the history page has loaded its snapshot.
    final scope = tag.type ?? 0;
    tag.id = await db.transaction((txn) async {
      final existing = await txn.query(
        tableTag,
        columns: [columnPinned],
        where: '$columnName = ? AND COALESCE($columnType, 0) = ?',
        whereArgs: [tag.name, scope],
      );
      if (existing.any(_readPinned)) {
        // Searching a pinned word again must keep it pinned.
        tag.pinned = true;
      }
      await txn.delete(
        tableTag,
        where: '$columnName = ? AND COALESCE($columnType, 0) = ?',
        whereArgs: [tag.name, scope],
      );
      return txn.insert(tableTag, _toDbMap(tag));
    });
    return tag;
  }

  Future<void> insertAll(List<TagsPersist> tags) async {
    await db.transaction((txn) async {
      for (var tag in tags) {
        await txn.insert(
          tableTag,
          _toDbMap(tag),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<TagsPersist?> getTodo(int id) async {
    List<Map<String, dynamic>> maps = await db.query(
      tableTag,
      columns: _columns,
      where: '$columnId = ?',
      whereArgs: [id],
    );
    if (maps.length > 0) {
      return _fromRow(maps.first);
    }
    return null;
  }

  Future<List<TagsPersist>> getAllAccount() async {
    List<TagsPersist> result = [];
    List<Map<String, dynamic>> maps = await db.query(
      tableTag,
      columns: _columns,
      orderBy: 'COALESCE($columnPinned, 0) DESC, $columnId DESC',
    );

    if (maps.length > 0) {
      maps.forEach((f) {
        result.add(_fromRow(f));
      });
    }
    return result;
  }

  Future<int> delete(int id) async {
    return await db.delete(tableTag, where: '$columnId = ?', whereArgs: [id]);
  }

  Future<int> deleteAll({int type = 0}) async {
    return db.delete(
      tableTag,
      where: type == 0
          ? '$columnType = ? OR $columnType IS NULL'
          : '$columnType = ?',
      whereArgs: [type],
    );
  }

  Future<int> setPinned(int id, bool pinned) async {
    return db.update(
      tableTag,
      {columnPinned: pinned ? 1 : 0},
      where: '$columnId = ?',
      whereArgs: [id],
    );
  }

  Future<TagsPersist?> rename(TagsPersist tag, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || tag.id == null) return null;
    return db.transaction((txn) async {
      final rows = await txn.query(
        tableTag,
        columns: _columns,
        where: '$columnId = ?',
        whereArgs: [tag.id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final current = _fromRow(rows.first);
      if (current.name == trimmed) return current;
      final scope = current.type ?? 0;
      final duplicates = await txn.query(
        tableTag,
        columns: [columnId, columnPinned],
        where:
            '$columnName = ? AND COALESCE($columnType, 0) = ? AND $columnId != ?',
        whereArgs: [trimmed, scope, current.id],
      );
      var pinned = current.pinned;
      for (final row in duplicates) {
        pinned = pinned || _readPinned(row);
        await txn.delete(
          tableTag,
          where: '$columnId = ?',
          whereArgs: [row[columnId]],
        );
      }
      await txn.update(
        tableTag,
        {
          columnName: trimmed,
          columnTranslatedName: '',
          columnPinned: pinned ? 1 : 0,
        },
        where: '$columnId = ?',
        whereArgs: [current.id],
      );
      return TagsPersist(
        id: current.id,
        name: trimmed,
        translatedName: '',
        pinned: pinned,
      )..type = current.type;
    });
  }

  Future<int> update(TagsPersist todo) async {
    return await db.update(
      tableTag,
      _toDbMap(todo),
      where: '$columnId = ?',
      whereArgs: [todo.id],
    );
  }

  Future close() async => db.close();
}
