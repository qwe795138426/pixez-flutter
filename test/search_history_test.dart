import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide SearchBar;
import 'package:path/path.dart' as p;
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/tag_history_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('search history sqlite store', () {
    late Directory dir;
    late ProviderContainer container;

    setUp(() async {
      databaseFactory = databaseFactoryFfi;
      dir = await Directory.systemTemp.createTemp('pixez-history-');
      await databaseFactory.setDatabasesPath(dir.path);
      container = ProviderContainer();
    });

    tearDown(() async {
      try {
        await container
            .read(tagHistoryStoreProvider.notifier)
            .tagsPersistProvider
            .close();
      } catch (_) {}
      container.dispose();
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    TagHistoryStore store() => container.read(tagHistoryStoreProvider.notifier);

    Future<void> save(String name, int scope, {String translatedName = ''}) {
      return store().insert(
        TagsPersist(name: name, translatedName: translatedName),
        type: scope,
      );
    }

    Future<void> restart() async {
      await store().tagsPersistProvider.close();
      container.dispose();
      container = ProviderContainer();
    }

    Future<List<(String, int?)>> entries() async {
      await store().fetch();
      return container
          .read(tagHistoryStoreProvider)
          .tags
          .map((tag) => (tag.name, tag.type))
          .toList();
    }

    Future<TagsPersist> named(String name, int scope) async {
      return container
          .read(tagHistoryStoreProvider)
          .tags
          .firstWhere((tag) => tag.name == name && (tag.type ?? 0) == scope);
    }

    test(
      'history survives cold starts and deduplicates only within a scope',
      () async {
        await save('春 雨', 0);
        await save('春 雨', 1);
        await save('绘师', 2);
        await restart();
        await save(' 春 雨 ', 0);
        await Future.wait([save('新', 1), save('新', 1)]);
        await save('  ', 1);
        await restart();
        expect(await entries(), [('新', 1), ('春 雨', 0), ('绘师', 2), ('春 雨', 1)]);
        await store().deleteAll(type: 1);
        await restart();
        expect((await entries()).map((e) => e.$2), [0, 2]);
      },
    );

    test('legacy version 2 database migrates without losing records', () async {
      final legacy = await databaseFactory.openDatabase(
        p.join(dir.path, '${tableTag}.db'),
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
create table $tableTag (
  $columnId integer primary key autoincrement,
  $columnName text not null,
  $columnTranslatedName text not null,
  $columnType integer)
''');
          },
        ),
      );
      await legacy.insert(tableTag, {
        'name': '旧 插画',
        'translated_name': 'old illust',
        'type': 0,
      });
      await legacy.insert(tableTag, {
        'name': '旧 小说',
        'translated_name': '',
        'type': 1,
      });
      await legacy.insert(tableTag, {
        'name': '旧 无分区',
        'translated_name': '',
        'type': null,
      });
      await legacy.close();

      var all = await entries();
      expect(all, [('旧 无分区', null), ('旧 小说', 1), ('旧 插画', 0)]);
      expect(
        container
            .read(tagHistoryStoreProvider)
            .tags
            .every((tag) => !tag.pinned),
        isTrue,
      );

      final legacyNoScope = await named('旧 无分区', 0);
      await store().setPinned(legacyNoScope, true);
      await restart();
      await store().fetch();
      expect(container.read(tagHistoryStoreProvider).tags.first.name, '旧 无分区');
      expect(container.read(tagHistoryStoreProvider).tags.first.pinned, isTrue);

      // Searching a legacy null-scope record normalizes it to scope 0 while
      // keeping the pinned flag.
      await save('旧 无分区', 0);
      final normalized = await named('旧 无分区', 0);
      expect(normalized.pinned, isTrue);
      expect(normalized.type, 0);

      await store().deleteAll(type: 0);
      all = await entries();
      expect(all, [('旧 小说', 1)]);
    });

    test(
      'legacy version 1 database upgrades through both migrations',
      () async {
        final legacy = await databaseFactory.openDatabase(
          p.join(dir.path, '${tableTag}.db'),
          options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, version) async {
              await db.execute('''
create table $tableTag (
  $columnId integer primary key autoincrement,
  $columnName text not null,
  $columnTranslatedName text not null)
''');
            },
          ),
        );
        await legacy.insert(tableTag, {
          'name': '最早记录',
          'translated_name': 'oldest',
        });
        await legacy.close();

        await store().fetch();
        final tags = container.read(tagHistoryStoreProvider).tags;
        expect(tags.single.name, '最早记录');
        expect(tags.single.type, isNull);
        expect(tags.single.pinned, isFalse);

        await store().setPinned(tags.single, true);
        await restart();
        await store().fetch();
        expect(
          container.read(tagHistoryStoreProvider).tags.single.pinned,
          isTrue,
        );
        await store().deleteAll(type: 0);
        expect(await entries(), isEmpty);
      },
    );

    test(
      'pin and unpin survive restarts and re-searching keeps the pin',
      () async {
        await save('春 雨', 0);
        await save('夏 日', 0);
        await save('秋 风', 1);
        await store().fetch();
        expect(
          container.read(tagHistoryStoreProvider).tags.map((tag) => tag.name),
          ['秋 风', '夏 日', '春 雨'],
        );

        final spring = await named('春 雨', 0);
        await store().setPinned(spring, true);
        await store().fetch();
        expect(container.read(tagHistoryStoreProvider).tags.first.name, '春 雨');
        expect(
          container.read(tagHistoryStoreProvider).tags.first.pinned,
          isTrue,
        );

        await save('春 雨', 0);
        await restart();
        await store().fetch();
        var tags = container.read(tagHistoryStoreProvider).tags;
        expect(tags.first.name, '春 雨');
        expect(tags.first.pinned, isTrue);
        expect(tags.where((tag) => tag.name == '春 雨').length, 1);

        final springAgain = await named('春 雨', 0);
        await store().setPinned(springAgain, false);
        await store().fetch();
        tags = container.read(tagHistoryStoreProvider).tags;
        expect(tags.first.name, '春 雨');
        expect(tags.first.pinned, isFalse);
        expect(tags.map((tag) => tag.name), ['春 雨', '秋 风', '夏 日']);
      },
    );

    test(
      'multiple pins keep search recency within each group on reopen',
      () async {
        for (final name in ['old pin', 'older', 'new pin', 'newer']) {
          await save(name, 0);
        }
        await store().setPinned(await named('new pin', 0), true);
        await store().setPinned(await named('old pin', 0), true);
        await restart();
        expect(await entries(), [
          ('new pin', 0),
          ('old pin', 0),
          ('newer', 0),
          ('older', 0),
        ]);
        await save('old pin', 0);
        await store().setPinned(await named('new pin', 0), false);
        await restart();
        expect(await entries(), [
          ('old pin', 0),
          ('newer', 0),
          ('new pin', 0),
          ('older', 0),
        ]);
        expect(
          container.read(tagHistoryStoreProvider).tags.map((t) => t.pinned),
          [true, false, false, false],
        );
      },
    );

    test(
      'combined words can be renamed and merged inside their scope',
      () async {
        await save('春 雨', 0, translatedName: '旧译名');
        await save('夏 日', 0);
        await save('春 雨', 1);
        await store().fetch();

        final spring = await named('春 雨', 0);
        await store().setPinned(spring, true);
        await store().fetch();
        await store().rename(await named('春 雨', 0), '春 夜');
        await store().fetch();
        expect(
          container
              .read(tagHistoryStoreProvider)
              .tags
              .any((tag) => tag.name == '春 雨' && tag.type == 0),
          isFalse,
        );
        final night = await named('春 夜', 0);
        expect(night.pinned, isTrue);
        expect(night.translatedName, '');
        expect(await named('春 雨', 1), isNotNull);

        await restart();
        await store().fetch();
        expect(await named('春 夜', 0), isNotNull);

        // Renaming onto an existing same-scope query merges both records and
        // keeps the pinned state of either one.
        await store().rename(await named('春 夜', 0), ' 夏 日 ');
        await store().fetch();
        final scopeZero = container
            .read(tagHistoryStoreProvider)
            .tags
            .where((tag) => (tag.type ?? 0) == 0)
            .toList();
        expect(scopeZero.length, 1);
        expect(scopeZero.single.name, '夏 日');
        expect(scopeZero.single.pinned, isTrue);

        await store().rename(scopeZero.single, '   ');
        await store().fetch();
        expect(await named('夏 日', 0), isNotNull);
        expect(await named('春 雨', 1), isNotNull);
      },
    );

    test('scope clear and single delete leave other scopes intact', () async {
      await save('插画 置顶', 0);
      await save('插画 普通', 0);
      await save('小说 置顶', 1);
      await save('画师', 2);
      await store().fetch();
      await store().setPinned(await named('插画 置顶', 0), true);
      await store().setPinned(await named('小说 置顶', 1), true);

      await store().delete((await named('插画 普通', 0)).id!);
      await store().fetch();
      expect(container.read(tagHistoryStoreProvider).tags.length, 3);

      await store().deleteAll(type: 0);
      await restart();
      await store().fetch();
      var tags = container.read(tagHistoryStoreProvider).tags;
      expect(tags.map((tag) => tag.name), ['小说 置顶', '画师']);
      expect(tags.first.pinned, isTrue);

      await store().deleteAll(type: 1);
      await store().fetch();
      tags = container.read(tagHistoryStoreProvider).tags;
      expect(tags.map((tag) => tag.name), ['画师']);
    });

    test('json records without a pin flag stay compatible', () {
      final oldRecord = TagsPersist.fromJson({
        '_id': 1,
        'name': '旧 记录',
        'translated_name': 'old',
        'type': 1,
      });
      expect(oldRecord.pinned, isFalse);
      expect(oldRecord.type, 1);

      final pinnedRecord = TagsPersist.fromJson({
        '_id': 2,
        'name': '新 记录',
        'translated_name': '',
        'type': 0,
        'pinned': true,
      });
      expect(pinnedRecord.pinned, isTrue);
      expect(pinnedRecord.toJson()['pinned'], isTrue);

      final numeric = TagsPersist.fromJson({
        'name': '数字 置顶',
        'translated_name': '',
        'type': 0,
        'pinned': 1,
      });
      expect(numeric.pinned, isTrue);
    });
  });

  group('search history ui', () {
    late Directory dir;
    TagsPersistProvider? openedDb;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefer.init();
    });

    setUp(() async {
      SearchScope.artwork.select();
      databaseFactory = databaseFactoryFfiNoIsolate;
      dir = await Directory.systemTemp.createTemp('pixez-history-ui-');
      await databaseFactory.setDatabasesPath(dir.path);
      openedDb = null;
      final original = apiClient.httpClient;
      addTearDown(() => apiClient.httpClient = original);
      apiClient.httpClient = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              handler.resolve(
                Response(
                  requestOptions: request,
                  data: {
                    'tags': <Map<String, dynamic>>[],
                    'trend_tags': <Map<String, dynamic>>[],
                    'illusts': <Map<String, dynamic>>[],
                    'novels': <Map<String, dynamic>>[],
                    'user_previews': <Map<String, dynamic>>[],
                  },
                ),
              );
            },
          ),
        );
    });

    tearDown(() async {
      try {
        await openedDb?.close();
      } catch (_) {}
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    Future<void> seedHistory(
      WidgetTester tester,
      List<TagsPersist> tags,
    ) async {
      await tester.runAsync(() async {
        final seedContainer = ProviderContainer();
        final seedStore = seedContainer.read(tagHistoryStoreProvider.notifier);
        for (final tag in tags) {
          await seedStore.insert(tag, type: tag.type);
        }
        await seedStore.tagsPersistProvider.close();
        seedContainer.dispose();
      });
    }

    Future<void> waitDb(WidgetTester tester) async {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pumpApp(WidgetTester tester, Widget home) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: BotToastInit(),
            localizationsDelegates: const [AppLocalizations.delegate],
            home: home,
          ),
        ),
      );
      await waitDb(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      openedDb = container
          .read(tagHistoryStoreProvider.notifier)
          .tagsPersistProvider;
    }

    Finder historyChip(String name) => find.widgetWithText(ActionChip, name);

    TagHistoryState historyState(WidgetTester tester) {
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      return container.read(tagHistoryStoreProvider);
    }

    testWidgets(
      'home history filters, pins, edits combined words and keeps them after restart',
      (tester) async {
        await seedHistory(tester, [
          TagsPersist(name: 'alpha beta', translatedName: 'first pair'),
          TagsPersist(name: 'gamma', translatedName: ''),
          TagsPersist(name: 'novel one', translatedName: '')..type = 1,
        ]);
        await pumpApp(tester, const Scaffold(body: SearchPage()));
        expect(historyChip('alpha beta'), findsOneWidget);
        expect(historyChip('gamma'), findsOneWidget);
        expect(historyChip('novel one'), findsNothing);

        await tester.tap(find.byKey(const Key('search-history-filter-toggle')));
        await waitDb(tester);
        final filterField = find.byKey(
          const Key('search-history-filter-field'),
        );
        await tester.enterText(filterField, 'beta');
        await waitDb(tester);
        expect(historyChip('alpha beta'), findsOneWidget);
        expect(historyChip('gamma'), findsNothing);

        await tester.enterText(filterField, 'first');
        await waitDb(tester);
        expect(historyChip('alpha beta'), findsOneWidget);

        await tester.enterText(filterField, 'zzz');
        await waitDb(tester);
        expect(find.text('No matching history'), findsOneWidget);
        await tester.tap(find.byTooltip('Clear filter'));
        await waitDb(tester);
        expect(historyChip('gamma'), findsOneWidget);
        await tester.tap(find.byKey(const Key('search-history-filter-toggle')));
        await waitDb(tester);

        // Pin the older combined word; it moves above gamma.
        await tester.longPress(historyChip('alpha beta'));
        await waitDb(tester);
        expect(find.text('Pin'), findsOneWidget);
        expect(find.text('Edit'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);
        await tester.tap(find.text('Pin'));
        await waitDb(tester);
        var tags = historyState(tester).tags;
        expect(tags.first.name, 'alpha beta');
        expect(tags.first.pinned, isTrue);
        expect(find.byIcon(Icons.push_pin), findsOneWidget);

        // Restart with a fresh provider container and the same SQLite file.
        await tester.pumpWidget(const SizedBox());
        await waitDb(tester);
        await pumpApp(tester, const Scaffold(body: SearchPage()));
        tags = historyState(tester).tags;
        expect(tags.first.name, 'alpha beta');
        expect(tags.first.pinned, isTrue);

        // Unpin it; the normal recency order comes back.
        await tester.longPress(historyChip('alpha beta'));
        await waitDb(tester);
        expect(find.text('Unpin'), findsOneWidget);
        await tester.tap(find.text('Unpin'));
        await waitDb(tester);
        tags = historyState(tester).tags;
        expect(tags.firstWhere((tag) => (tag.type ?? 0) == 0).name, 'gamma');
        expect(tags.first.pinned, isFalse);

        // Edit a combined query and reuse the edited text as a search.
        await tester.longPress(historyChip('alpha beta'));
        await waitDb(tester);
        await tester.tap(find.text('Edit'));
        await waitDb(tester);
        await tester.enterText(
          find.byKey(const Key('history-edit-field')),
          'alpha delta',
        );
        await tester.tap(find.text('Save'));
        await waitDb(tester);
        expect(historyChip('alpha delta'), findsOneWidget);
        expect(historyChip('alpha beta'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await waitDb(tester);
        await pumpApp(tester, const Scaffold(body: SearchPage()));
        expect(historyChip('alpha delta'), findsOneWidget);
        await tester.tap(historyChip('alpha delta'));
        await waitDb(tester);
        expect(
          tester.widget<ResultPage>(find.byType(ResultPage)).word,
          'alpha delta',
        );
        expect(
          historyState(tester).tags
              .where((tag) => tag.name == 'alpha delta')
              .length,
          1,
        );

        await tester.pageBack();
        await waitDb(tester);
        await tester.longPress(historyChip('gamma'));
        await waitDb(tester);
        await tester.tap(find.text('Delete'));
        await waitDb(tester);
        expect(find.text('Delete?'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await waitDb(tester);
        expect(historyChip('gamma'), findsNothing);
        expect(
          historyState(tester).tags.any((tag) => tag.name == 'gamma'),
          isFalse,
        );
      },
    );

    testWidgets(
      'direct input history filters beyond twelve items and reuses edited words',
      (tester) async {
        await seedHistory(tester, [
          for (var i = 1; i <= 14; i++)
            TagsPersist(
              name: 'word ${i.toString().padLeft(2, '0')}',
              translatedName: '',
            ),
          TagsPersist(name: 'alpha beta', translatedName: ''),
        ]);
        await pumpApp(tester, const SearchSuggestionPage());
        expect(historyChip('alpha beta'), findsOneWidget);
        expect(historyChip('word 14'), findsOneWidget);
        // Older entries beyond the twelve-item preview are still reachable by
        // filtering.
        expect(historyChip('word 01'), findsNothing);

        await tester.tap(
          find.byKey(const Key('suggestion-history-filter-toggle')),
        );
        await waitDb(tester);
        final filterField = find.byKey(
          const Key('suggestion-history-filter-field'),
        );
        await tester.enterText(filterField, 'word 01');
        await waitDb(tester);
        expect(historyChip('word 01'), findsOneWidget);
        expect(historyChip('word 14'), findsNothing);

        await tester.longPress(historyChip('word 01'));
        await waitDb(tester);
        await tester.tap(find.text('Pin'));
        await waitDb(tester);
        expect(historyState(tester).tags.first.name, 'word 01');
        expect(historyState(tester).tags.first.pinned, isTrue);

        await tester.tap(find.byTooltip('Clear filter'));
        await waitDb(tester);
        expect(historyChip('word 01'), findsOneWidget);
        expect(find.byIcon(Icons.push_pin), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('suggestion-history-filter-toggle')),
        );
        await waitDb(tester);

        await tester.longPress(historyChip('word 01'));
        await waitDb(tester);
        await tester.tap(find.text('Unpin'));
        await waitDb(tester);
        expect(historyState(tester).tags.first.pinned, isFalse);

        await tester.longPress(historyChip('alpha beta'));
        await waitDb(tester);
        await tester.tap(find.text('Edit'));
        await waitDb(tester);
        await tester.enterText(
          find.byKey(const Key('history-edit-field')),
          'alpha delta',
        );
        await tester.tap(find.text('Save'));
        await waitDb(tester);
        expect(historyChip('alpha delta'), findsOneWidget);
        expect(historyChip('alpha beta'), findsNothing);

        await tester.tap(historyChip('alpha delta'));
        await waitDb(tester);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'alpha delta ',
        );
        await tester.tap(find.byTooltip('Search'));
        await waitDb(tester);
        expect(
          tester.widget<ResultPage>(find.byType(ResultPage)).word,
          'alpha delta',
        );
        expect(
          historyState(tester).tags
              .where((tag) => tag.name == 'alpha delta')
              .length,
          1,
        );
      },
    );

    for (final direct in [false, true]) {
      testWidgets(
        '${direct ? 'input' : 'home'}: cancel history edit leaves the query intact',
        (tester) async {
          await seedHistory(tester, [
            TagsPersist(name: 'alpha beta', translatedName: 'first pair'),
          ]);
          await pumpApp(
            tester,
            direct
                ? const SearchSuggestionPage()
                : const Scaffold(body: SearchPage()),
          );
          await tester.longPress(historyChip('alpha beta'));
          await waitDb(tester);
          await tester.tap(find.text('Edit'));
          await waitDb(tester);
          await tester.enterText(
            find.byKey(const Key('history-edit-field')),
            'discard me',
          );
          await tester.tap(find.text('Cancel'));
          await waitDb(tester);
          expect(find.byType(ResultPage), findsNothing);
          expect(historyChip('alpha beta'), findsOneWidget);
          expect(historyState(tester).tags.single.name, 'alpha beta');
          expect(historyState(tester).tags.single.translatedName, 'first pair');
        },
      );
    }

    testWidgets('clearing one scope keeps pinned history in other scopes', (
      tester,
    ) async {
      await seedHistory(tester, [
        TagsPersist(name: 'art pinned', translatedName: ''),
        TagsPersist(name: 'art plain', translatedName: ''),
        TagsPersist(name: 'novel pinned', translatedName: '')..type = 1,
        TagsPersist(name: 'painter', translatedName: '')..type = 2,
      ]);
      await pumpApp(tester, const Scaffold(body: SearchPage()));

      await tester.longPress(historyChip('art pinned'));
      await waitDb(tester);
      await tester.tap(find.text('Pin'));
      await waitDb(tester);

      await tester.tap(find.byType(Tab).at(SearchScope.novel.index));
      await waitDb(tester);
      expect(historyChip('novel pinned'), findsOneWidget);
      await tester.longPress(historyChip('novel pinned'));
      await waitDb(tester);
      await tester.tap(find.text('Pin'));
      await waitDb(tester);

      await tester.tap(find.byType(Tab).at(SearchScope.artwork.index));
      await waitDb(tester);
      await tester.longPress(historyChip('art plain'));
      await waitDb(tester);
      await tester.tap(find.text('Delete'));
      await waitDb(tester);
      await tester.tap(find.text('OK'));
      await waitDb(tester);
      expect(historyChip('art plain'), findsNothing);

      await tester.tap(find.text('Clear search history'));
      await waitDb(tester);
      expect(find.text('Clean history?'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await waitDb(tester);
      expect(historyChip('art pinned'), findsNothing);

      final tags = historyState(tester).tags;
      expect(tags.any((tag) => (tag.type ?? 0) == 0), isFalse);
      final novel = tags.firstWhere((tag) => tag.name == 'novel pinned');
      expect(novel.pinned, isTrue);
      expect(tags.any((tag) => tag.name == 'painter'), isTrue);

      await tester.tap(find.byType(Tab).at(SearchScope.novel.index));
      await waitDb(tester);
      expect(historyChip('novel pinned'), findsOneWidget);
      expect(find.byIcon(Icons.push_pin), findsOneWidget);
    });
  });
}
