import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart' show AccountPersist, AccountProvider;
import 'package:pixez/models/novel_recom_response.dart' show Novel;
import 'package:pixez/models/novel_web_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/viewer/novel_store.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/novel/viewer/paragraph_view.dart';
import 'package:pixez/page/reading_shelf_page.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'personal_ui_test.dart' show work;

class _OfflineStore extends InMemorySharedPreferencesStore {
  _OfflineStore() : super.empty();
  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

class _User extends Fake implements AccountPersist {
  _User(this.userId);
  @override
  final String userId;
}

class _Accounts extends Fake implements AccountProvider {
  @override
  Future<void> open() async {}
  @override
  Future<List<AccountPersist>> getAllAccount() async => [
    _User('A'),
    _User('B'),
  ];
}

class _Cache extends Fake implements CacheManager {
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) => const Stream.empty();
}

class _Book extends NovelStore {
  @override
  Future<void> bookPosition(
    double offset, {
    int? row,
    double within = 0,
  }) async {}
  @override
  Future<void> fetch() async {
    final body = NovelWebResponse.fromJson({
      'id': '$id',
      'title': 'Book $id',
      'userId': '1',
      'coverUrl': '',
      'tags': [],
      'caption': '',
      'cdate': '',
      'rating': {'like': 1, 'bookmark': 1, 'view': 1},
      'text': List.generate(100, (i) => 'line $i').join('\n'),
    });
    state = NovelState(
      novel: Novel.fromJson(work(id, 'Book $id', type: 'novel')),
      novelTextResponse: body,
      spans: await buildSpans(body),
    );
  }
}

ReadingEntry comic() => ReadingEntry(
  id: 7,
  title: 'Comic',
  cover: '',
  pages: 3,
  page: 1,
  offset: .28,
  progress: 2 / 3,
);

List<int> mockManga([Future<void>? wait]) {
  final request = <int>[];
  final old = apiClient.httpClient;
  addTearDown(() => apiClient.httpClient = old);
  apiClient.httpClient = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) async {
          request.add(r.queryParameters['illust_id'] as int);
          await wait;
          h.resolve(
            Response(
              requestOptions: r,
              data: {
                'illust': {
                  ...work(7, 'Comic', type: 'manga'),
                  'series': null,
                  'image_urls': {
                    'medium': '',
                    'large': '',
                    'square_medium': '',
                  },
                  'page_count': 3,
                  'meta_pages': List.generate(
                    3,
                    (i) => {
                      'image_urls': {
                        'original': 'https://example.invalid/$i',
                        'large': 'https://example.invalid/$i',
                        'medium': '',
                        'square_medium': '',
                      },
                    },
                  ),
                },
              },
            ),
          );
        },
      ),
    );
  return request;
}

ReadingEntry novel(int id) => ReadingEntry(
  id: id,
  title: 'Book $id',
  cover: '',
  progress: 0.35,
  offset: 314.5,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final accounts = appContainer.read(accountStoreProvider.notifier);
  final a = ReadingShelf('A'), b = ReadingShelf('B');
  const app = MaterialApp(
    localizationsDelegates: [AppLocalizations.delegate],
    home: ReadingShelfPage(),
  );
  Future<void> showShelf(WidgetTester tester) => tester.pumpWidget(
    UncontrolledProviderScope(container: appContainer, child: app),
  );
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    accounts.accountProvider = _Accounts();
    await accounts.fetch();
    pixivCacheManager = _Cache();
  });
  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
    await (await Prefer.getInstance()).clear();
    await accounts.select(0);
  });
  testWidgets('false persistence result keeps removal visible and retryable', (
    tester,
  ) async {
    await a.save(novel(7));
    await showShelf(tester);
    final store = SharedPreferencesStorePlatform.instance;
    addTearDown(() => SharedPreferencesStorePlatform.instance = store);
    SharedPreferencesStorePlatform.instance = _OfflineStore();
    await tap(tester, find.byTooltip('从继续阅读中移除'));
    await tap(tester, find.text('移除'));
    expect(find.text('移除失败，请重试'), findsOneWidget);
    expect(find.text('Book 7'), findsOneWidget);
    expect(a.read().single.id, 7);
    SharedPreferencesStorePlatform.instance = store;
    await (await Prefer.getInstance()).reload();
    expect(a.read().single.id, 7);
    await tap(tester, find.byTooltip('从继续阅读中移除'));
    await tap(tester, find.text('移除'));
    expect(a.read(), isEmpty);
  });

  test(
    'novels and manga with the same ID stay separate across reads and removal',
    () async {
      final shelf = ReadingShelf('a');
      await shelf.save(novel(7));
      await shelf.save(
        ReadingEntry(
          id: 7,
          title: 'Manga',
          cover: '',
          progress: .5,
          page: 4,
          pages: 10,
        ),
      );
      final list = ReadingShelf('a').read();
      expect(list.first.page, 4);
      expect(list.last.offset, 314.5);
      expect(ReadingShelf('b').read(), isEmpty);
      await shelf.update((true, 7));
      expect(shelf.read().single.key, (false, 7));
    },
  );
  test(
    'recent list caps at forty and moves revisited works to the top',
    () async {
      final shelf = ReadingShelf('c');
      for (int i = 1; i <= 41; i++) {
        await shelf.save(novel(i));
      }
      await shelf.save(novel(3));
      final list = shelf.read();
      expect(list.length, 40);
      expect(list.first.id, 3);
      expect(list.map((e) => e.id).toSet(), {for (int i = 2; i <= 41; i++) i});
    },
  );
  test('invalid pages and offsets cannot break valid shelf entries', () async {
    await Prefer.setStringList('reading.shelf.invalid', [
      ReadingEntry(
        id: 3,
        title: 'Bad',
        cover: '',
        progress: .9,
        page: 5,
        pages: 5,
      ).encode(),
      ReadingEntry(
        id: 4,
        title: 'Bad',
        cover: '',
        progress: .2,
        offset: -1,
      ).encode(),
      novel(5).encode(),
    ]);
    expect(ReadingShelf('invalid').read().single.id, 5);
  });
  test(
    'logged out and invalid data do not leak or hide other records',
    () async {
      await ReadingShelf(null).save(novel(1));
      expect(ReadingShelf(null).read(), isEmpty);
      await Prefer.setStringList('reading.shelf.d', ['{', novel(8).encode()]);
      expect(ReadingShelf('d').read().single.id, 8);
    },
  );
  test(
    'legacy records without offset and account-bound concurrent writes',
    () async {
      final old = jsonDecode(novel(8).encode()) as Map<String, dynamic>
        ..remove('offset');
      await Prefer.setStringList('reading.shelf.A', [jsonEncode(old)]);
      final pinned = ReadingShelf.current();
      await Future.wait([
        pinned.save(comic()),
        accounts.select(1),
        pinned.save(novel(7)),
        b.save(novel(1)),
      ]);
      expect(a.read().last.offset, 0);
      expect(a.read().map((e) => e.key), [(false, 7), (true, 7), (false, 8)]);
      expect(ReadingShelf.current().read().single.id, 1);
      await ReadingShelf(' ').save(novel(2));
      expect(ReadingShelf(' ').read(), isEmpty);
    },
  );
  testWidgets(
    'query, clear, type, unfinished and filtered bulk removal never delete hidden selections',
    (tester) async {
      await a.save(novel(1));
      await a.save(novel(7));
      await a.save(ReadingEntry(id: 5, title: 'Last', cover: '', progress: 1));
      await a.save(comic());
      await showShelf(tester);
      Future<void> click(Finder f) => tap(tester, f);
      await tester.enterText(find.byType(TextField), '7');
      await tester.pumpAndSettle();
      expect(find.text('Book 1'), findsNothing);
      expect(find.text('Comic'), findsOneWidget);
      await click(find.text('漫画'));
      expect(find.text('Book 7'), findsNothing);
      await click(find.text('管理'));
      await click(find.byTooltip('全选当前结果'));
      await click(find.text('小说'));
      expect(find.text('已选 0'), findsOneWidget);
      await click(find.byTooltip('清空查找'));
      await click(find.text('未读完'));
      expect(find.text('Last'), findsNothing);
      await tester.enterText(find.byType(TextField), ' bOoK ');
      await tester.pumpAndSettle();
      await click(find.byTooltip('全选当前结果'));
      expect(find.text('已选 2'), findsOneWidget);
      await click(find.byTooltip('移除所选'));
      await click(find.text('取消'));
      expect(a.read().length, 4);
      await click(find.byTooltip('移除所选'));
      await click(find.text('移除'));
      expect(a.read().map((e) => e.title), ['Comic', 'Last']);
      expect(find.text('没有符合条件的阅读记录'), findsOneWidget);
      await click(find.text('重置筛选'));
      expect(find.text('Comic'), findsOneWidget);
      expect(find.text('Last'), findsOneWidget);
    },
  );
  testWidgets(
    'single removal cancels, ignores an old confirmation after switch, and empties only the active shelf',
    (tester) async {
      await a.save(novel(7));
      await b.save(novel(7));
      await showShelf(tester);
      final remove = find.byTooltip('从继续阅读中移除');
      await tap(tester, remove);
      await tap(tester, find.text('取消'));
      expect(a.read(), hasLength(1));
      await tap(tester, remove);
      await accounts.select(1);
      await tester.pumpAndSettle();
      await tap(tester, find.text('移除'));
      expect(a.read(), hasLength(1));
      expect(b.read(), hasLength(1));
      await tap(tester, remove);
      await tap(tester, find.text('移除'));
      expect(find.text('暂无阅读记录'), findsOneWidget);
      expect(b.read(), isEmpty);
      expect(a.read(), hasLength(1));
    },
  );
  testWidgets(
    'late manga detail after switching cannot open or write to the next account',
    (tester) async {
      final wait = Completer<void>();
      final requested = mockManga(wait.future);
      await a.save(comic());
      await b.save(novel(8));
      await showShelf(tester);
      await tester.tap(find.text('Comic'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(requested, [7]);
      await accounts.select(1);
      await tester.pump();
      wait.complete();
      await tester.pumpAndSettle();
      expect(find.byType(PhotoZoomPage), findsNothing);
      expect(find.text('Book 8'), findsOneWidget);
      expect(b.read().single.id, 8);
      expect(a.read().single.offset, .28);
    },
  );
  testWidgets(
    'shelf opens real manga page at saved index and refreshes recency on return',
    (tester) async {
      mockManga();
      await a.save(comic());
      await a.save(novel(7));
      await showShelf(tester);
      await tester.tap(find.text('Comic'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(tester.widget<PhotoZoomPage>(find.byType(PhotoZoomPage)).index, 1);
      expect(find.text('2/3'), findsOneWidget);
      expect(a.read().first.offset, .28);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Comic')).dy,
        lessThan(tester.getTopLeft(find.text('Book 7')).dy),
      );
    },
  );
  testWidgets('shelf opens real novel paragraph view at the legacy offset', (
    tester,
  ) async {
    await a.save(novel(7));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountStoreProvider.overrideWith(_LocalAccounts.new),
          novelStoreProvider(7, null).overrideWith(_Book.new),
        ],
        child: app,
      ),
    );
    await tap(tester, find.text('Book 7'));
    expect(tester.widget<NovelViewerPage>(find.byType(NovelViewerPage)).id, 7);
    expect(
      tester.widget<ParagraphView>(find.byType(ParagraphView)).initial.offset,
      closeTo(314.5, .1),
    );
    expect(a.read().single.offset, closeTo(314.5, .1));
    tester
        .state<ParagraphViewState>(find.byType(ParagraphView))
        .jump(60, within: .25);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final updated = a.read().single.offset;
    expect(updated, greaterThan(314.5));
    await tap(tester, find.text('Book 7'));
    expect(
      tester.widget<NovelViewerPage>(find.byType(NovelViewerPage)).resumeOffset,
      updated,
    );
  });
}

class _LocalAccounts extends AccountStore {
  @override
  AccountState build() => AccountState(now: _User('A'));
}
