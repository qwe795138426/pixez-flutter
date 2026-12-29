import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pixez/page/novel/viewer/reader_paper.dart';
import 'package:pixez/page/novel/viewer/novel_store.dart';
import 'package:pixez/translation/reader_translation.dart';
import 'package:pixez/translation/translation_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _User extends Fake implements AccountPersist {
  _User(this.userId);
  @override
  final String userId;
}

class _Accounts extends AccountStore {
  @override
  AccountState build() => AccountState(now: _User('a'));
  void switchTo(String? id) =>
      state = AccountState(now: id == null ? null : _User(id));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
  });
  test(
    'reading positions survive reopening and clearing wins over pending saves',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dir = await Directory.systemTemp.createTemp('pixez-reader');
      await databaseFactory.setDatabasesPath(dir.path);
      addTearDown(() async {
        await dir.delete(recursive: true);
      });
      final accounts = _Accounts();
      final container = ProviderContainer(
        overrides: [accountStoreProvider.overrideWith(() => accounts)],
      );
      addTearDown(container.dispose);
      final provider = novelStoreProvider(42, null);
      final sub = container.listen(provider, (_, _) {});
      addTearDown(sub.close);
      final store = container.read(provider.notifier);
      await Future.wait([store.bookPosition(32), store.bookPosition(417.5)]);
      container.invalidate(provider);
      final reopened = container.read(provider.notifier);
      await reopened.fetchOffset();
      expect(container.read(provider).bookedOffset, 417.5);
      await Future.wait([
        reopened.bookPosition(500),
        reopened.deleteBookPosition(),
      ]);
      container.invalidate(provider);
      await container.read(provider.notifier).fetchOffset();
      expect(container.read(provider).positionBooked, isFalse);
    },
  );

  test('upgrade quarantines unknown v1 owners and isolates shelf and new positions on switch', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('pixez-upgrade');
    await databaseFactory.setDatabasesPath(dir.path);
    final path = '${dir.path}/NovelViewerPersist.db';
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE NovelViewerPersist (id INTEGER PRIMARY KEY, novel_id INTEGER, offset REAL)',
        );
        await db.execute('INSERT INTO NovelViewerPersist VALUES (1, 42, 999)');
      },
    );
    await db.close();
    final accounts = _Accounts();
    final container = ProviderContainer(
      overrides: [accountStoreProvider.overrideWith(() => accounts)],
    );
    addTearDown(() async {
      container.dispose();
      final db = await openDatabase(path);
      await db.close();
      await dir.delete(recursive: true);
    });
    final provider = novelStoreProvider(42, null);
    container.listen(provider, (_, _) {});
    final shelf = ReadingShelf('a');
    await shelf.save(
      ReadingEntry(id: 42, title: '', cover: '', progress: .2, offset: 112),
    );
    Future<void> switchUser(String? user, double? expected) async {
      accounts.switchTo(user);
      final store = container.read(provider.notifier);
      await store.fetchOffset();
      expect(store.position?.offset, expected);
    }

    await switchUser('a', 112);
    final saving = container
        .read(provider.notifier)
        .bookPosition(345, row: 33, within: .4);
    await switchUser('b', null);
    await saving;
    await container.read(provider.notifier).bookPosition(678, row: 54);
    await switchUser('a', 345);
    expect(container.read(provider.notifier).position!.row, 33);
    expect(container.read(provider.notifier).position!.within, .4);
    await switchUser(null, null);
    await container.read(provider.notifier).bookPosition(9999);
    await switchUser('b', 678);
    await container.read(provider.notifier).deleteBookPosition();
    await switchUser('a', 345);
    await switchUser('b', null);
    expect(
      (await (await openDatabase(path)).query('NovelViewerPersist'))
          .single['offset'],
      999,
    );
  });

  testWidgets('switching back to translation reuses only the current page', (
    tester,
  ) async {
    var requests = 0;
    final reader = ReaderTranslation<int>(
      TranslationKind.manga,
      (_, _) async => ++requests,
    );
    addTearDown(reader.dispose);
    reader.toggle();
    await tester.pump(const Duration(milliseconds: 1));
    expect(reader.result, 1);
    reader.toggle();
    expect(reader.result, isNull);
    reader.toggle();
    expect(reader.result, 1);
    expect(requests, 1);
    reader.reload();
    expect(reader.hasTranslation, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reader.result, 2);
  });

  test('paper colors keep readable contrast across app themes', () {
    for (final base in [ThemeData.light(), ThemeData.dark()]) {
      expect(readerTheme(base, 0), same(base));
      for (final i in [1, 2, 3]) {
        final theme = readerTheme(base, i);
        final a = theme.textTheme.bodyLarge!.color!.computeLuminance() + .05;
        final b = theme.scaffoldBackgroundColor.computeLuminance() + .05;
        expect(a > b ? a / b : b / a, greaterThan(7));
      }
    }
  });
}
