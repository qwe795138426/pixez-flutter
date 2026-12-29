import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart';
import 'package:image/image.dart' as img;
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter/services.dart';
import 'package:pixez_document/pixez_document.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/page/user/profile_image.dart';
import 'package:pixez/models/illust.dart' show Illusts;
import 'package:pixez/page/novel/component/novel_bookmark_button.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/star_icon.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/er/updater.dart';
import 'package:pixez/models/account.dart' show AccountPersist;
import 'package:pixez/models/board_info.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/hello/setting/data_export_page.dart';
import 'package:pixez/page/hello/setting/setting_page.dart';
import 'package:pixez/page/hello/setting/settings_list.dart';
import 'package:pixez/page/hello/setting/translation_settings_page.dart';
import 'package:pixez/page/novel/bookmark/novel_bookmark_page.dart';
import 'package:pixez/models/novel_recom_response.dart' show Novel;
import 'package:pixez/models/novel_web_response.dart';
import 'package:pixez/page/novel/viewer/novel_store.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/novel/viewer/paragraph_view.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/reading_shelf_page.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/page/user/profile_summary.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Account extends Fake implements AccountPersist {
  _Account([this.userId = '42']);
  @override
  String userId;
  @override
  String userImage = 'https://example.invalid/avatar';
  @override
  String name = 'Reader';
  @override
  String mailAddress = '';
}

class _Accounts extends AccountStore {
  @override
  AccountState build() => AccountState(now: _Account());

  void switchTo(String id) => state = AccountState(now: _Account(id));
}

class _Mute extends MuteStore {
  @override
  Future<void> fetchBanUserIds() async {}
}

class _Chapter extends NovelStore {
  int attempts = 0;
  @override
  Future<void> fetch() async {
    attempts++;
    if (attempts == 1) {
      state = const NovelState(errorMessage: 'sensitive fake request');
      return;
    }
    final novel = Novel.fromJson(work(id, 'Chapter $id', type: 'novel'));
    final web = NovelWebResponse.fromJson({
      'id': '$id',
      'title': novel.title,
      'userId': '42',
      'coverUrl': '',
      'tags': [],
      'caption': '',
      'cdate': '',
      'rating': {'like': 1, 'bookmark': 1, 'view': 1},
      'text': List.generate(64, (i) => 'Row $i').join('\n'),
    });
    state = NovelState(
      novel: novel,
      novelTextResponse: web,
      spans: attempts == 2 ? [] : await buildSpans(web),
    );
  }

  @override
  Future<void> bookPosition(
    double offset, {
    int? row,
    double within = 0,
  }) async {}
}

class _Cache extends Fake implements CacheManager {
  _Cache({this.images = false});
  final bool images;
  static Uint8List bytes(String url) => img.encodePng(
    img.Image(width: url.endsWith('avatar') ? 17 : 23, height: 8),
  );
  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    return MemoryFileSystem().file('image')..writeAsBytesSync(bytes(url));
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) async* {
    if (images)
      yield FileInfo(
        await getSingleFile(url),
        FileSource.Cache,
        DateTime(2040),
        url,
      );
  }
}

const user = {
  'id': 42,
  'name': 'Writer',
  'account': 'writer',
  'profile_image_urls': {'medium': 'https://example.invalid/avatar'},
  'comment': 'hello',
  'is_followed': false,
};
final profile = {
  'user': user,
  'profile': {
    'total_follow_users': 7,
    'total_mypixiv_users': 0,
    'total_illusts': 12,
    'total_manga': 2,
    'total_novels': 3,
    'total_illust_bookmarks_public': 45,
    'total_illust_series': 0,
    'total_novel_series': 0,
    'is_premium': false,
    'is_using_custom_profile_image': false,
  },
  'profile_publicity': {
    'gender': '',
    'region': '',
    'birth_day': '',
    'birth_year': '',
    'job': '',
    'pawoo': false,
  },
  'workspace': {
    for (final key
        in 'pc monitor tool scanner tablet mouse printer desktop music desk chair comment'
            .split(' '))
      key: '',
  },
};
Map<String, dynamic> work(int id, String title, {String type = 'illust'}) => {
  'id': id,
  'title': title,
  'caption': '',
  'user': user,
  'type': type,
  'image_urls': {
    'square_medium': '',
    'medium': type == 'novel' ? '' : 'https://example.invalid/$id.png',
    'large': '',
  },
  'is_bookmarked': true,
  'visible': true,
  'is_muted': false,
  'is_mypixiv_only': false,
  'is_x_restricted': false,
  'tags': [
    {
      'name': '猫$id',
      'translated_name': 'cat$id',
      'added_by_uploaded_user': false,
    },
  ],
  'tools': [],
  'page_count': 1,
  'total_bookmarks': 1,
  'create_date': '2025-01-01',
  'total_view': 1,
  'total_comments': 0,
  'text_length': 200,
  'width': 200,
  'height': 200,
  'meta_pages': [],
  'sanity_level': 2,
  'x_restrict': 0,
  'restrict': 0,
  'illust_ai_type': 1,
  'novel_ai_type': 1,
  'is_original': true,
  'series': <String, dynamic>{},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    prefs = await SharedPreferences.getInstance();
    Updater.result = Result.no;
    BoardInfo.boardDataLoaded = true;
    pixivCacheManager = _Cache();
  });
  late List<RequestOptions> calls;
  late FutureOr<Map<String, dynamic>?> Function(RequestOptions request)
  response;
  setUp(() async {
    await prefs.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
    calls = [];
    final old = apiClient.httpClient;
    addTearDown(() => apiClient.httpClient = old);
    apiClient.httpClient = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            calls.add(request);
            final data = await response(request);
            if (data == null) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  message: 'sensitive fake request',
                ),
              );
            } else {
              handler.resolve(Response(requestOptions: request, data: data));
            }
          },
        ),
      );
    response = (r) => {'illusts': [], 'novels': []};
  });

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    double height = 600,
    bool settle = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(320, height);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountStoreProvider.overrideWith(_Accounts.new),
          muteStoreProvider.overrideWith(_Mute.new),
          novelStoreProvider(9, null).overrideWith(_Chapter.new),
          novelTranslationProvider.overrideWithValue(null),
          userSettingProvider.overrideWith(() => UserSetting()..prefs = prefs),
        ],
        child: MaterialApp(
          builder: BotToastInit(),
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: Colors.black,
            platform: TargetPlatform.android,
          ),
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(body: page),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'narrow reader retries failure and empty payload in the same chapter without shrinking text',
    (tester) async {
      await open(tester, const NovelViewerPage(id: 9), height: 480);
      expect(find.textContaining('sensitive'), findsNothing);
      await tap(tester, find.text('Retry'));
      expect(find.text('暂无小说正文'), findsOneWidget);
      await tap(tester, find.text('Retry'));
      expect(find.byType(ContentFeedback), findsNothing);
      expect(
        tester.widget<NovelViewerPage>(find.byType(NovelViewerPage)).id,
        9,
      );
      expect(
        tester.getSize(find.byType(ParagraphView)).height,
        greaterThan(390),
      );
      await tester.drag(find.byType(ParagraphView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.textContaining('Row ', findRichText: true), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('stale private results cannot replace a newer public filter', (
    tester,
  ) async {
    final delayed = Completer<Map<String, dynamic>>();
    response = (r) => r.queryParameters['restrict'] == 'private'
        ? delayed.future
        : {
            'novels': [work(1, 'Public story', type: 'novel')],
          };
    await open(tester, const NovelBookmarkPage());
    await tester.tap(find.text('Private'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls.last.queryParameters['restrict'], 'private');
    await tap(tester, find.text('Public'));
    delayed.complete({
      'novels': [work(2, 'Hidden story', type: 'novel')],
    });
    await tester.pumpAndSettle();
    expect(find.text('Public story'), findsOneWidget);
    expect(find.text('Hidden story'), findsNothing);
  });

  testWidgets(
    'own profile retry, shelf, nested bookmarks and novel page use the selected user',
    (tester) async {
      var failed = true;
      response = (r) {
        if (r.path.contains('user/detail')) return failed ? null : profile;
        return {'illusts': [], 'novels': []};
      };
      await open(tester, const SettingPage());
      await tap(tester, find.text('My profile'));
      expect(find.byType(UsersPage), findsOneWidget);
      expect(find.textContaining('sensitive'), findsNothing);
      failed = false;
      await tap(tester, find.text('Retry'));
      expect(find.byType(ProfileSummary), findsOneWidget);
      expect(find.textContaining('Manga 2'), findsOneWidget);
      expect(find.text('暂无可显示的作品'), findsOneWidget);
      await tap(tester, find.text('继续阅读'));
      expect(find.byType(ReadingShelfPage), findsOneWidget);
      expect(find.text('暂无阅读记录'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Collections 45'));
      await tap(tester, find.textContaining('Collections 45'));
      expect(find.byType(BookmarkPage), findsOneWidget);
      expect(find.text('暂无可显示的收藏'), findsOneWidget);
      expect(calls.last.queryParameters['user_id'], 42);
      await tester.drag(
        find.byType(NestedScrollView).first,
        const Offset(0, 350),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Novel page'));
      await tap(tester, find.text('Novel page'));
      expect(tester.widget<NovelUsersPage>(find.byType(NovelUsersPage)).id, 42);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search settings jumps to the real switch, translation and cache rows at 320px',
    (tester) async {
      await open(tester, const SettingPage(), height: 480);
      await tap(tester, find.byTooltip('Search settings'));
      Future<void> query(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tester.pumpAndSettle();
      }

      await query('zz-missing');
      expect(find.text('No matching settings'), findsOneWidget);
      await tap(tester, find.text('Clear'));
      await query('私密收藏');
      await tap(tester, find.text('Private like by default'));
      final tile = find.descendant(
        of: find.byType(SettingHighlight),
        matching: find.byKey(const ValueKey('private')),
      );
      expect(tile, findsOneWidget);
      expect(tester.getCenter(tile).dy, inInclusiveRange(56, 479));
      final before = tester.widget<SwitchListTile>(tile).value;
      await tap(tester, tile);
      expect(tester.widget<SwitchListTile>(tile).value, !before);
      expect(prefs.getBool(UserSetting.DEFAULT_PRIVATE_LIKE_KEY), !before);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('私密收藏'), findsOneWidget);
      await query('漫画 自动翻译');
      FlutterSecureStorage.setMockInitialValues({
        'niutrans_credentials_v1': '{',
      });
      await tap(tester, find.text('Translate manga on open'));
      expect(find.text('Could not load translation settings'), findsOneWidget);
      FlutterSecureStorage.setMockInitialValues({});
      await tap(tester, find.text('Retry'));
      expect(find.byType(TranslationSettingsPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('autoManga')).hitTestable(),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await query('清理缓存');
      await tap(tester, find.text('Clear all cache'));
      expect(find.byType(DataExportPage), findsOneWidget);
      expect(find.text('Clear all cache').hitTestable(), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'bookmark edit waits for detail retry and removes a moved artwork',
    (tester) async {
      var fail = true;
      response = (r) {
        if (r.path.contains('bookmark/detail'))
          return fail
              ? null
              : {
                  'bookmark_detail': {
                    'restrict': 'public',
                    'is_bookmarked': true,
                    'tags': [
                      {'name': 'sky', 'is_registered': true},
                    ],
                  },
                };
        if (r.path.contains('bookmark/add')) return {};
        return {
          'illusts': [work(4, 'Sky')..remove('series')],
        };
      };
      await open(tester, const BookmarkPage(id: 42));
      await tester.longPress(find.byType(StarIcon));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.textContaining('sensitive'), findsNothing);
      fail = false;
      await tap(tester, find.text('Retry'));
      expect(find.text('sky'), findsOneWidget);
      await tap(tester, find.byType(Switch));
      await tap(tester, find.byIcon(Icons.check));
      expect(calls.last.data, containsPair('restrict', 'private'));
      expect(calls.last.data, containsPair('tags[]', 'sky'));
      expect(find.byType(IllustCard), findsNothing);
    },
  );

  testWidgets(
    'artwork private tag, query and manga filter survive failure and unbookmark',
    (tester) async {
      var fail = true;
      response = (r) {
        if (r.path.contains('bookmark-tags'))
          return {
            'bookmark_tags': [
              {'name': 'sky', 'count': 2},
            ],
          };
        if (r.path.contains('delete')) return {};
        if (r.queryParameters['tag'] != 'sky') return {'illusts': []};
        if (fail) return null;
        return {
          'illusts': [
            work(1, 'Morning')..remove('series'),
            work(2, 'Moon', type: 'manga')..remove('series'),
          ],
        };
      };
      await open(tester, const BookmarkPage(id: 42));
      await tap(tester, find.text('Private'));
      await tester.ensureVisible(find.text('Tag'));
      await tap(tester, find.widgetWithText(ActionChip, 'Tag'));
      expect(calls.last.queryParameters['restrict'], 'private');
      await tester.enterText(find.byType(TextField), 'sk');
      await tester.pumpAndSettle();
      await tap(tester, find.text('sky'));
      expect(find.textContaining('sensitive'), findsNothing);
      fail = false;
      await tap(tester, find.text('Retry'));
      expect(calls.last.queryParameters, containsPair('tag', 'sky'));
      expect(calls.last.queryParameters, containsPair('restrict', 'private'));
      expect(find.byType(IllustCard), findsNWidgets(2));
      await tap(tester, find.byTooltip('作品类型'));
      await tap(
        tester,
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Manga'),
      );
      expect(tester.widget<IllustCard>(find.byType(IllustCard)).illusts.id, 2);
      await tap(tester, find.byTooltip('Search'));
      await tester.enterText(find.byType(TextField), 'CAT2');
      await tester.pumpAndSettle();
      expect(tester.widget<IllustCard>(find.byType(IllustCard)).illusts.id, 2);
      await tap(tester, find.byType(StarIcon));
      expect(calls.last.path, contains('bookmark/delete'));
      expect(find.byType(IllustCard), findsNothing);
      await tap(tester, find.text('Clear'));
      expect(calls.last.queryParameters['restrict'], 'private');
      expect(calls.last.queryParameters['tag'], isNull);
    },
  );

  for (final type in ['illust', 'manga', 'novel']) {
    testWidgets(
      '$type bookmark search combines fields and tag terms, clears text without exiting',
      (tester) async {
        const tags = [
          {
            'name': '夜空',
            'translated_name': 'Night Sky',
            'added_by_uploaded_user': false,
          },
          {
            'name': '花',
            'translated_name': null,
            'added_by_uploaded_user': false,
          },
        ];
        final items = [
          work(101, 'Moonlit Garden', type: type)..['tags'] = tags,
          work(102, 'Moonlit Garden Night Sky', type: type)..['tags'] = [],
          work(103, 'Other Garden', type: type)..['tags'] = tags,
        ];
        if (type != 'novel') {
          for (final item in items) {
            item.remove('series');
          }
        }
        response = (_) => {type == 'novel' ? 'novels' : 'illusts': items};
        await open(
          tester,
          BookmarkPage(id: 42, restrict: 'private', novel: type == 'novel'),
        );
        final requests = calls.length;
        await tap(tester, find.byTooltip('Search'));
        expect(find.byTooltip('Exit search'), findsOneWidget);
        expect(find.byTooltip('Clear search text'), findsNothing);
        final focus = tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode;

        Future<void> search(String text, int count, {int? only}) async {
          await tester.enterText(find.byType(TextField), text);
          await tester.pumpAndSettle();
          expect(
            find.textContaining('已加载可显示 3 项 · 匹配 $count 项 · 已到末页'),
            findsOneWidget,
          );
          if (only != null) {
            expect(find.byKey(ValueKey(only)), findsOneWidget);
          }
          expect(calls.length, requests);
        }

        await search('mOoNLit', 2);
        await search('WRITER', 3);
        await search('夜空', 2);
        await search('NIGHT', 3);
        await search('101', 1, only: 101);
        await search('  101\tSKY  WRITER　moonLIT 夜空  ', 1, only: 101);
        await search('moonlit #nIgHt #花', 1, only: 101);
        await search('#夜 #SKY', 2);
        await search('#moonlit', 0);
        await search('#writer', 0);
        await search('#101', 0);
        await search('moonlit writer #missing', 0);
        await search('  \t　 ', 3);
        await search('#', 0);

        await tap(tester, find.byTooltip('Clear search text'));
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        expect(focus.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.byTooltip('Clear search text'), findsNothing);
        expect(find.byTooltip('Exit search'), findsOneWidget);
        expect(find.textContaining('已加载可显示 3 项 · 匹配 3 项'), findsOneWidget);
        await search('101', 1, only: 101);
        await tap(tester, find.byTooltip('Exit search'));
        expect(find.byType(TextField), findsNothing);
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Private'))
              .selected,
          isTrue,
        );
        expect(find.textContaining('已加载可显示 3 项 · 匹配 3 项'), findsOneWidget);
        await tap(tester, find.byTooltip('Search'));
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        expect(focus.hasFocus, isTrue);
        expect(calls.length, requests);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'combined artwork search pages locally and text clear preserves private tag and manga filters',
    (tester) async {
      response = (r) {
        if (r.path.contains('bookmark-tags')) {
          return {
            'bookmark_tags': [
              {'name': 'sky', 'count': 3},
            ],
          };
        }
        if (r.path.contains('next')) {
          return {
            'illusts': [
              work(2, 'Moon tale', type: 'manga')..remove('series'),
              work(3, 'Moon sequel', type: 'manga')..remove('series'),
            ],
          };
        }
        return {
          'illusts': [
            work(1, 'Moon drawing')..remove('series'),
            work(2, 'Moon tale', type: 'manga')..remove('series'),
          ],
          'next_url': '/next?restrict=private&tag=sky',
        };
      };
      await open(tester, const BookmarkPage(id: 42));
      await tap(tester, find.text('Private'));
      await tester.ensureVisible(find.text('Tag'));
      await tap(tester, find.widgetWithText(ActionChip, 'Tag'));
      await tap(tester, find.text('sky'));
      expect(calls.last.queryParameters, containsPair('restrict', 'private'));
      expect(calls.last.queryParameters, containsPair('tag', 'sky'));
      await tap(tester, find.byTooltip('作品类型'));
      await tap(
        tester,
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Manga'),
      );
      await tap(tester, find.byTooltip('Search'));
      const query = 'WRITER moon #CAT3 3';
      final requests = calls.length;
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('已加载可显示 2 项 · 匹配 0 项 · 还有未加载页'),
        findsOneWidget,
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(calls.length, requests);
      await tester.ensureVisible(find.text('继续查找下一页'));
      await tap(tester, find.text('继续查找下一页'));
      expect(calls.length, requests + 1);
      expect(find.textContaining('已加载可显示 3 项 · 匹配 1 项 · 已到末页'), findsOneWidget);
      expect(tester.widget<IllustCard>(find.byType(IllustCard)).illusts.id, 3);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        query,
      );

      await tap(tester, find.byTooltip('Clear search text'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byTooltip('Exit search'), findsOneWidget);
      expect(find.byTooltip('Clear search text'), findsNothing);
      expect(find.textContaining('已加载可显示 3 项 · 匹配 2 项 · 已到末页'), findsOneWidget);
      expect(
        tester
            .widgetList<IllustCard>(find.byType(IllustCard))
            .map((card) => card.illusts.id),
        unorderedEquals([2, 3]),
      );
      expect(calls.length, requests + 1);
      await tap(tester, find.byTooltip('Exit search'));
      expect(find.byType(TextField), findsNothing);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Private'))
            .selected,
        isTrue,
      );
      expect(find.widgetWithText(ActionChip, 'sky'), findsOneWidget);
      await tap(tester, find.byTooltip('作品类型'));
      expect(
        tester
            .widget<CheckedPopupMenuItem<String>>(
              find.widgetWithText(CheckedPopupMenuItem<String>, 'Manga'),
            )
            .checked,
        isTrue,
      );
      expect(calls.length, requests + 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'novel search continues paging, failed removal stays, success removes from current result',
    (tester) async {
      var failed = true;
      response = (r) {
        if (r.path.contains('delete')) return failed ? null : {};
        if (r.path.contains('next'))
          return {
            'novels': [work(2, 'Winter', type: 'novel')],
          };
        return {
          'novels': [work(1, 'Autumn', type: 'novel')],
          'next_url': '/next',
        };
      };
      await open(tester, const NovelBookmarkPage());
      await tap(tester, find.text('Private'));
      expect(find.text('Autumn'), findsOneWidget);
      await tap(tester, find.byTooltip('Search'));
      await tester.enterText(find.byType(TextField), 'WIN WRITER #CAT2 2');
      await tester.pumpAndSettle();
      expect(find.text('Autumn'), findsNothing);
      await tap(tester, find.text('继续查找下一页'));
      expect(find.text('Winter'), findsOneWidget);
      await tap(tester, find.byTooltip('取消收藏'));
      expect(find.text('Winter'), findsOneWidget);
      expect(find.text('收藏操作失败，请重试'), findsOneWidget);
      failed = false;
      await tap(tester, find.byTooltip('取消收藏'));
      expect(find.text('Winter'), findsNothing);
      expect(find.text('WIN WRITER #CAT2 2'), findsOneWidget);
      expect(find.byType(ContentFeedback), findsOneWidget);
      await tap(tester, find.text('Clear'));
      expect(find.text('Autumn'), findsOneWidget);
      expect(find.text('Winter'), findsNothing);
      expect(calls.where((r) => r.path.contains('delete')).length, 2);
    },
  );

  testWidgets(
    'profile shortcuts remain reachable and switch both profile types',
    (tester) async {
      response = (r) => r.path.contains('user/detail')
          ? profile
          : {'illusts': [], 'novels': []};
      await open(tester, const UsersPage(id: 42));
      await tester.drag(
        find.byType(NestedScrollView).first,
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('打开收藏'));
      expect(find.byType(BookmarkPage), findsOneWidget);
      expect(calls.last.queryParameters['user_id'], 42);
      await tap(tester, find.byTooltip('切换到小说主页'));
      expect(tester.widget<NovelUsersPage>(find.byType(NovelUsersPage)).id, 42);
      await tap(tester, find.byTooltip('打开收藏'));
      expect(
        tester.widget<BookmarkPage>(find.byType(BookmarkPage)).novel,
        isTrue,
      );
      await tap(tester, find.byTooltip('切换到插画主页'));
      expect(find.byType(UsersPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'artwork search reports loaded range, retries paging and deduplicates overlap',
    (tester) async {
      var failNext = true;
      response = (r) {
        if (r.path.contains('next')) {
          if (failNext) return null;
          return {
            'illusts': [
              work(2, 'Second')..remove('series'),
              work(3, 'Match on next page')..remove('series'),
            ],
          };
        }
        return {
          'illusts': [
            work(1, 'First')..remove('series'),
            work(2, 'Second')..remove('series'),
          ],
          'next_url': '/next',
        };
      };
      await open(tester, const BookmarkPage(id: 42));
      expect(
        find.textContaining('已加载可显示 2 项 · 匹配 2 项 · 还有未加载页'),
        findsOneWidget,
      );
      await tap(tester, find.byTooltip('Search'));
      await tester.enterText(find.byType(TextField), 'match');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('已加载可显示 2 项 · 匹配 0 项 · 还有未加载页'),
        findsOneWidget,
      );
      await tap(tester, find.text('继续查找下一页'));
      expect(find.text('Retry'), findsOneWidget);
      failNext = false;
      await tap(tester, find.text('Retry'));
      expect(find.textContaining('已加载可显示 3 项 · 匹配 1 项 · 已到末页'), findsOneWidget);
      expect(tester.widget<IllustCard>(find.byType(IllustCard)).illusts.id, 3);
      await tap(tester, find.text('清除筛选'));
      expect(find.byType(IllustCard), findsNWidgets(3));
      expect(calls.where((r) => r.path.contains('next')).length, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'refresh cannot undo a newer bookmark change for the same artwork',
    (tester) async {
      final pendingRefresh = Completer<Map<String, dynamic>>();
      var fetches = 0;
      response = (r) {
        if (r.path.contains('delete')) return {};
        fetches++;
        return fetches == 1
            ? {
                'illusts': [work(4, 'Sky')..remove('series')],
              }
            : pendingRefresh.future;
      };
      await open(tester, const BookmarkPage(id: 42));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BookmarkPage)),
      );
      await tap(tester, find.byType(StarIcon));
      expect(find.byType(IllustCard), findsNothing);
      final refreshing = tester
          .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
          .show();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 10));
      expect(fetches, 2);
      final session = container.read(bookmarkSessionProvider).snapshot;
      final changes = container.read(bookmarkChangesProvider);
      changes.add((
        account: '42',
        session: session.revision,
        novel: false,
        id: 4,
        restrict: 'public',
        tags: null,
      ));
      changes.add((
        account: '42',
        session: session.revision,
        novel: false,
        id: 4,
        restrict: null,
        tags: null,
      ));
      await tester.pump();
      pendingRefresh.complete({
        'illusts': [work(4, 'Sky')..remove('series')],
      });
      await tester.pumpAndSettle();
      await refreshing;
      expect(find.byType(IllustCard), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'novel paging guards repeated taps and counts unique loaded results',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      response = (r) => r.path.contains('next')
          ? pending.future
          : {
              'novels': [work(1, 'First', type: 'novel')],
              'next_url': '/next',
            };
      await open(tester, const NovelBookmarkPage());
      await tap(tester, find.byTooltip('Search'));
      await tester.enterText(find.byType(TextField), 'target');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('已加载可显示 1 项 · 匹配 0 项 · 还有未加载页'),
        findsOneWidget,
      );
      final next = tester.widget<TextButton>(
        find.widgetWithText(TextButton, '继续查找下一页'),
      );
      next.onPressed!();
      next.onPressed!();
      await tester.pump(const Duration(milliseconds: 10));
      expect(calls.where((r) => r.path.contains('next')).length, 1);
      pending.complete({
        'novels': [
          work(1, 'First', type: 'novel'),
          work(2, 'Target story', type: 'novel'),
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('Target story'), findsOneWidget);
      expect(find.textContaining('已加载可显示 2 项 · 匹配 1 项 · 已到末页'), findsOneWidget);
      await tap(tester, find.text('清除筛选'));
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Target story'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'novel removal is guarded while pending and discarded after switching away and back',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      response = (r) {
        if (r.path.contains('delete')) return pending.future;
        final id = r.queryParameters['user_id'] == 42 ? 1 : 2;
        return {
          'novels': [work(id, 'Story $id', type: 'novel')],
        };
      };
      await open(tester, const NovelBookmarkPage());
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BookmarkPage)),
      );
      await tester.tap(find.byTooltip('取消收藏'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final button = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == '取消收藏',
        ),
      );
      expect(button.onPressed, isNull);
      await tester.longPress(find.byTooltip('取消收藏'));
      await tester.pump();
      expect(calls.where((r) => r.path.contains('delete')).length, 1);
      (container.read(accountStoreProvider.notifier) as _Accounts).switchTo(
        '43',
      );
      await tester.pumpAndSettle();
      expect(find.text('Story 2'), findsOneWidget);
      (container.read(accountStoreProvider.notifier) as _Accounts).switchTo(
        '42',
      );
      await tester.pumpAndSettle();
      expect(find.text('Story 1'), findsOneWidget);
      pending.complete({});
      await tester.pumpAndSettle();
      expect(find.text('Story 1'), findsOneWidget);
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      expect(calls.where((r) => r.path.contains('delete')).length, 1);
    },
  );

  testWidgets(
    'artwork editing can be cancelled and cannot confirm after account switch',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      var detailRequests = 0;
      response = (r) {
        if (r.path.contains('bookmark/detail')) {
          detailRequests++;
          return detailRequests == 1
              ? {
                  'bookmark_detail': {
                    'restrict': 'public',
                    'is_bookmarked': true,
                    'tags': <dynamic>[],
                  },
                }
              : pending.future;
        }
        return {
          'illusts': [work(4, 'Sky')..remove('series')],
        };
      };
      await open(tester, const BookmarkPage(id: 42));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BookmarkPage)),
      );
      await tester.longPress(find.byType(StarIcon));
      await tester.pumpAndSettle();
      await tap(tester, find.byType(Switch));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(calls.where((r) => r.path.contains('bookmark/add')), isEmpty);
      await tester.longPress(find.byType(StarIcon));
      await tester.pump();
      (container.read(accountStoreProvider.notifier) as _Accounts).switchTo(
        '43',
      );
      await tester.pumpAndSettle();
      expect(find.text('账号已切换，请重新打开收藏编辑'), findsOneWidget);
      pending.complete({
        'bookmark_detail': {
          'restrict': 'public',
          'is_bookmarked': true,
          'tags': [
            {'name': 'old tag', 'is_registered': true},
          ],
        },
      });
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.text('old tag'), findsNothing);
      await tap(tester, find.text('Cancel'));
      expect(calls.where((r) => r.path.contains('bookmark/add')), isEmpty);
    },
  );

  testWidgets(
    'profile reloads on account switch and ignores the previous response',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      var details = 0;
      response = (r) {
        if (!r.path.contains('user/detail'))
          return {'illusts': [], 'novels': []};
        details++;
        if (details == 1) return pending.future;
        return {
          ...profile,
          'user': {...user, 'name': 'New account result'},
        };
      };
      await open(tester, const UsersPage(id: 42), settle: false);
      await tester.pump(const Duration(milliseconds: 50));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(UsersPage)),
      );
      expect(details, 1);
      (container.read(accountStoreProvider.notifier) as _Accounts).switchTo(
        '43',
      );
      await tester.pumpAndSettle();
      expect(find.text('New account result'), findsWidgets);
      pending.complete({
        ...profile,
        'user': {...user, 'name': 'Stale result'},
      });
      await tester.pumpAndSettle();
      expect(find.text('Stale result'), findsNothing);
      expect(find.text('New account result'), findsWidgets);
      expect(details, 2);
    },
  );

  for (final novel in [false, true]) {
    testWidgets(
      '${novel ? 'novel' : 'artwork'} profile previews, cancels and saves the selected avatar and background',
      (tester) async {
        const bg = 'https://example.invalid/bg.jpg';
        pixivCacheManager = _Cache(images: true);
        addTearDown(() => pixivCacheManager = _Cache());
        imageCache.clear();
        imageCache.clearLiveImages();
        Future<void> frames() async {
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
          }
        }

        final saves = <List>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              const BasicMessageChannel(
                'dev.flutter.pigeon.pixez_document.DocumentApi.save',
                DocumentApi.pigeonChannelCodec,
              ),
              (message) async {
                saves.add(message as List);
                return [true];
              },
            );
        response = (r) => r.path.contains('user/detail')
            ? {
                ...profile,
                'profile': <String, dynamic>{
                  ...profile['profile'] as Map<String, dynamic>,
                  'background_image_url': bg,
                },
              }
            : {'illusts': [], 'novels': []};
        await open(
          tester,
          novel ? const NovelUsersPage(id: 42) : UsersPage(id: 42),
          height: 900,
          settle: false,
        );
        await frames();
        for (final avatar in [false, true]) {
          final url = avatar ? 'https://example.invalid/avatar' : bg;
          final before = saves.length;
          for (final confirm in [false, true]) {
            if (avatar) {
              await tester.tap(find.byType(PainterAvatar));
            } else {
              await tester.longPress(find.byType(ProfileBackground));
            }
            await frames();
            final image = find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(PixivImage),
            );
            expect(tester.widget<PixivImage>(image).url, url);
            expect(
              tester
                  .widgetList<RawImage>(
                    find.descendant(of: image, matching: find.byType(RawImage)),
                  )
                  .map((i) => i.image?.width),
              contains(avatar ? 17 : 23),
            );
            await tester.tap(find.text(confirm ? 'OK' : 'Cancel'));
            await frames();
            expect(saves.length, before + (confirm ? 1 : 0));
          }
          expect(saves.last.first, _Cache.bytes(url));
          expect(
            saves.last[1],
            endsWith(avatar ? 'Writer_42.jpg' : '42_bg.jpg'),
          );
        }
        await tester.pump(const Duration(seconds: 5));
        await frames();
      },
    );
  }

  for (final bookmarked in [false, true]) {
    testWidgets(
      'idle novel long press requires confirmation (bookmarked: $bookmarked)',
      (tester) async {
        final novel = Novel.fromJson(work(51, 'Chosen story', type: 'novel'))
          ..isBookmarked = bookmarked;
        await open(tester, NovelBookmarkButton(novel: novel));
        for (final confirm in [false, true]) {
          await tester.longPress(find.byType(NovelBookmarkButton));
          await tester.pumpAndSettle();
          expect(find.text('Chosen story'), findsOneWidget);
          expect(calls, isEmpty);
          await tap(
            tester,
            find.text(
              !confirm
                  ? 'Cancel'
                  : bookmarked
                  ? '取消收藏'
                  : '私密收藏',
            ),
          );
          expect(novel.isBookmarked, confirm ? !bookmarked : bookmarked);
          if (!confirm) expect(calls, isEmpty);
        }
        expect(
          calls.single.path,
          endsWith(bookmarked ? 'bookmark/delete' : 'bookmark/add'),
        );
        expect(calls.single.data, containsPair('novel_id', 51));
        if (!bookmarked)
          expect(calls.single.data, containsPair('restrict', 'private'));
      },
    );
  }

  testWidgets(
    'independent novel buttons sync external removal, re-add and list removal',
    (tester) async {
      final external = Novel.fromJson(work(12, 'External', type: 'novel'));
      response = (r) => r.method == 'POST'
          ? {}
          : {
              'novels': [work(12, 'In list', type: 'novel')],
            };
      await open(
        tester,
        Column(
          children: [
            NovelBookmarkButton(novel: external),
            const Expanded(child: NovelBookmarkPage()),
          ],
        ),
      );
      expect(find.byIcon(Icons.bookmark), findsNWidgets(2));
      expect(
        identical(
          external,
          tester
              .widget<NovelBookmarkButton>(
                find.byType(NovelBookmarkButton).last,
              )
              .novel,
        ),
        isFalse,
      );
      await tap(tester, find.byIcon(Icons.bookmark).first);
      expect(find.text('In list'), findsNothing);
      await tap(tester, find.byIcon(Icons.bookmark_border));
      expect(find.text('In list'), findsOneWidget);
      expect(find.byIcon(Icons.bookmark), findsNWidgets(2));
      await tap(tester, find.byIcon(Icons.bookmark).last);
      expect(find.text('In list'), findsNothing);
      expect(external.isBookmarked, isFalse);
      expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
      expect(
        calls
            .where((r) => r.method == 'POST')
            .map((r) => r.path.split('/').last),
        ['delete', 'add', 'delete'],
      );
    },
  );

  for (final tag in [null, 'sky', 'Unclassified']) {
    testWidgets(
      'artwork external removal and re-add respect loaded tag membership (tag: $tag)',
      (tester) async {
        response = (r) {
          if (r.method == 'POST') return {};
          if (r.path.contains('bookmark-tags'))
            return {
              'bookmark_tags': [
                {'name': 'sky', 'count': 1},
              ],
            };
          return {
            'illusts': [work(4, 'In list')..remove('series')],
          };
        };
        await open(tester, const BookmarkPage(id: 42));
        if (tag != null) {
          await tester.ensureVisible(find.text('Tag'));
          await tap(tester, find.widgetWithText(ActionChip, 'Tag'));
          await tap(tester, find.text(tag));
        }
        final listed = tester
            .widget<IllustCard>(find.byType(IllustCard))
            .illusts;
        final other = Illusts.fromJson(work(4, 'External')..remove('series'));
        final key = illustStoreProvider(4, other);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(BookmarkPage)),
        );
        final subscription = container.listen(key, (_, _) {});
        addTearDown(subscription.close);
        Future<void> external({bool force = false}) async {
          final pending = container
              .read(key.notifier)
              .star(force: force, tags: force ? ['sky'] : null);
          await tester.pumpAndSettle();
          await pending;
        }

        await external();
        expect(listed.isBookmarked, isFalse);
        expect(find.byType(StarIcon), findsNothing);
        await external();
        expect(calls.last.data.containsKey('tags[]'), isFalse);
        if (tag == 'sky') {
          expect(find.byType(StarIcon), findsNothing);
          await external(force: true);
        }
        expect(tester.widget<StarIcon>(find.byType(StarIcon)).state, 2);
        expect(listed.isBookmarked, isTrue);
        await tap(tester, find.byType(StarIcon));
        expect(find.byType(StarIcon), findsNothing);
        expect(container.read(key).state, 0);
        expect(other.isBookmarked, isFalse);
        expect(
          calls
              .where((r) => r.method == 'POST')
              .map((r) => r.path.split('/').last),
          ['delete', 'add', if (tag == 'sky') 'add', 'delete'],
        );
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('novel confirmation cannot remove under a different session', (
    tester,
  ) async {
    final novel = Novel.fromJson(work(17, 'Old choice', type: 'novel'));
    await open(tester, NovelBookmarkButton(novel: novel));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NovelBookmarkButton)),
    );
    await tester.longPress(find.byType(NovelBookmarkButton));
    await tester.pumpAndSettle();
    final accounts = container.read(accountStoreProvider.notifier) as _Accounts;
    accounts.switchTo('43');
    accounts.switchTo('42');
    await tester.pumpAndSettle();
    await tap(tester, find.text('取消收藏'));
    expect(calls, isEmpty);
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
    await tap(tester, find.byIcon(Icons.bookmark_border));
    expect(calls.single.path, endsWith('bookmark/add'));
  });
}
