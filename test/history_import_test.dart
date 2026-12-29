import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/models/history_import.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'history merges by work ID, keeps latest, and rolls back failed imports',
    () async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);
      await db.execute(
        'CREATE TABLE history (id INTEGER PRIMARY KEY, work INTEGER NOT NULL, time INTEGER NOT NULL, title TEXT NOT NULL)',
      );
      Map<String, dynamic> item(int work, int time) => {
        'id': 1,
        'work': work,
        'time': time,
        'title': 'work',
      };
      await db.insert('history', item(1, 50));
      await mergeHistory(db, 'history', 'work', [
        item(1, 10),
        item(2, 30),
        item(2, 20),
      ]);
      final before = await db.query('history', orderBy: 'work');
      expect(before.map((r) => r['time']), [50, 30]);
      await expectLater(
        mergeHistory(db, 'history', 'work', [
          item(1, 60),
          item(3, 10)..remove('title'),
        ]),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.query('history', orderBy: 'work'), before);
    },
  );
}
