import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The backup's local row IDs are not portable between installations.
Future<void> mergeHistory(
  Database db,
  String table,
  String key,
  List<Map<String, dynamic>> rows,
) async {
  final incoming = <int, Map<String, dynamic>>{};
  for (final row in rows) {
    final id = row[key] as int;
    if (id <= 0) throw const FormatException('Invalid work ID');
    final previous = incoming[id];
    if (previous == null || (previous['time'] as int) < (row['time'] as int)) {
      incoming[id] = Map.of(row)..remove('id');
    }
  }
  if (incoming.isEmpty) return;
  await db.transaction((txn) async {
    final existing = await txn.query(table, columns: ['id', key, 'time']);
    final local = {for (final row in existing) row[key]: row};
    final batch = txn.batch();
    for (final entry in incoming.entries) {
      final row = local[entry.key];
      if (row == null) {
        batch.insert(table, entry.value);
      } else if ((row['time'] as int) < (entry.value['time'] as int)) {
        batch.update(
          table,
          entry.value,
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }
    await batch.commit(noResult: true);
  });
}
