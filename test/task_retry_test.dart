import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/fluent/page/task/job_page.dart' as desktop;
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/page/task/job_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

TaskPersist sample(int status) => TaskPersist(
  userName: 'Studio',
  title: 'Shapes',
  url: 'https://media.invalid/square.png',
  userId: 7,
  illustId: 8,
  fileName: 'square.png',
  status: status,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late TaskPersistProvider tasks;
  late Fetcher fetcher;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = createDatabaseFactoryFfi(noIsolate: true);
    temp = await Directory.systemTemp.createTemp('task-retry-');
    await databaseFactory.setDatabasesPath(temp.path);
    tasks = TaskPersistProvider();
    await tasks.open();
    await tasks.db.execute('CREATE TABLE audit (op TEXT)');
    for (final op in ['DELETE', 'INSERT', 'UPDATE']) {
      await tasks.db.execute(
        "CREATE TRIGGER log_$op AFTER $op ON task BEGIN INSERT INTO audit VALUES ('$op'); END",
      );
    }
  });
  tearDownAll(() async {
    await tasks.db.close();
    await temp.delete(recursive: true);
  });
  setUp(() async {
    fetcher = Fetcher()..taskPersistProvider = tasks;
    await tasks.deleteAll();
  });
  tearDown(() => fetcher.stop());

  Future<TaskPersist> open(WidgetTester tester, int status) async {
    final row = await tasks.insert(sample(status));
    await tasks.db.delete('audit');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [fetcherProvider.overrideWithValue(fetcher)],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: const [AppLocalizations.delegate],
          home: JobPage(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Shapes'), findsOneWidget);
    return row;
  }

  for (final status in [2, 3, 0]) {
    testWidgets(
      'task page: double retry status $status queues the original row once',
      (tester) async {
        final row = await open(tester, status);
        final retry = find.byIcon(Icons.refresh);
        await tester.tap(retry);
        await tester.tap(retry);
        await tester.pump();
        final events = await tasks.db.query('audit');
        final rows = await tasks.getAllAccount();
        expect(
          (
            events.map((e) => e['op']).join(','),
            rows.single.status,
            fetcher.queue.length,
          ),
          ('UPDATE', 0, 1),
        );
        expect(fetcher.queue.single.rowId, row.id);
        expect(rows.single.id, row.id);
        expect(rows.single.fileName, row.fileName);
        expect(find.text('Shapes'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }

  testWidgets('Fluent: retry a completed row through the refresh button', (
    tester,
  ) async {
    final row = await tasks.insert(sample(2));
    await tasks.db.delete('audit');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [fetcherProvider.overrideWithValue(fetcher)],
        child: fluent.FluentApp(
          builder: BotToastInit(),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            fluent.FluentLocalizations.delegate,
          ],
          home: desktop.JobPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(fluent.FluentIcons.refresh));
    await tester.pump();
    expect(fetcher.queue.single.rowId, row.id);
    expect((await tasks.db.query('audit')).single['op'], 'UPDATE');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('task page: retry cannot cancel a live queue entry', (
    tester,
  ) async {
    final row = await open(tester, 0);
    await fetcher.save(
      PixivImageScope.current().request(row.url),
      row.toIllusts(),
      row.fileName,
      rowId: row.id!,
    );
    final first = fetcher.queue.single;
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    expect(first.cancelled, isFalse);
    expect(fetcher.queue.single, same(first));
    expect(await tasks.db.query('audit'), isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });
}
