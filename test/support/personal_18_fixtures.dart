// Offline fixtures for the REAL Android Material pages. Never use a live account.
import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/er/updater.dart';
import 'package:pixez/models/account.dart' show AccountPersist, AccountProvider;
import 'package:pixez/models/board_info.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/models/novel_viewer_persist.dart';
import 'package:pixez/page/novel/viewer/novel_store.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez_deep_link/pixez_deep_link.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const p18ImageHost = 'https://p18-fixture.invalid';
const p18UserId = 180042;
const p18NovelId = 180201;
const p18Titles = ['池畔微光', '风经过的午后', '远山来信', '花园里的蓝', '静静的河岸', '雨后小径'];

Map<String, dynamic> p18User() => {
  'id': p18UserId,
  'name': '青岚 · 离线画室',
  'account': 'offline-gallery',
  'profile_image_urls': {'medium': '$p18ImageHost/avatar.png'},
  'comment': '画下光停留的地方。\n这里的作品与资料均为离线测试数据。',
  'is_followed': false,
};

Map<String, dynamic> p18Work(int index, {bool novel = false}) {
  final id = novel ? p18NovelId : 180101 + index;
  final image = '$p18ImageHost/art-${index % 6}.png';
  return {
    'id': id,
    'title': novel ? '沿着河岸慢慢走' : p18Titles[index % 6],
    'caption': '光落在水面上，风把树影轻轻推远。<br>原创离线样本，不含个人内容。',
    'user': p18User(),
    'type': novel ? 'novel' : 'illust',
    'image_urls': {'square_medium': image, 'medium': image, 'large': image},
    'meta_single_page': {'original_image_url': image},
    'meta_pages': [],
    'is_bookmarked': index.isEven,
    'visible': true,
    'is_muted': false,
    'is_mypixiv_only': false,
    'is_x_restricted': false,
    'tags': [
      for (final tag in ['原创', '风景', '光与水'])
        {'name': tag, 'translated_name': tag, 'added_by_uploaded_user': true},
    ],
    'tools': ['watercolor'],
    'page_count': 1,
    'total_bookmarks': 128 + index * 13,
    'create_date': '2026-12-01T09:30:00+09:00',
    'total_view': 2048,
    'total_comments': 0,
    'text_length': 4800,
    'width': 480,
    'height': [600, 400, 540, 480, 640, 400][index % 6],
    'sanity_level': 2,
    'x_restrict': 0,
    'restrict': 0,
    'illust_ai_type': 1,
    'novel_ai_type': 1,
    'is_original': true,
    if (novel) 'series': <String, dynamic>{},
  };
}

Map<String, dynamic> p18Profile() => {
  'user': p18User(),
  'profile': {
    'total_follow_users': 28,
    'total_mypixiv_users': 0,
    'total_illusts': 36,
    'total_manga': 4,
    'total_novels': 12,
    'total_illust_bookmarks_public': 128,
    'total_illust_series': 0,
    'total_novel_series': 0,
    'background_image_url': '$p18ImageHost/art-1.png',
    'is_premium': false,
    'is_using_custom_profile_image': true,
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

Map<String, dynamic> p18NovelBody() => {
  'id': '$p18NovelId',
  'title': '沿着河岸慢慢走',
  'userId': '$p18UserId',
  'coverUrl': '$p18ImageHost/art-1.png',
  'tags': [],
  'caption': '',
  'cdate': '2026-12-01',
  'rating': {'like': 128, 'bookmark': 64, 'view': 2048},
  'text': [
    '第一章　风从水面上来',
    '',
    '清晨的河岸还很安静。远处的树影映在水里，像一封尚未展开的信。她把脚步放慢，听见风从桥下穿过。',
    '',
    '「今天不必赶路。」她想。',
    '',
    for (var i = 0; i < 24; i++) ...[
      '沿着石阶往前，花园渐渐亮了起来。雨后的叶子留下细小的水珠，天空透过枝叶，落成深浅不同的蓝。每一次停留，都能看见一点新的颜色。',
      '',
    ],
  ].join('\n'),
};

class P18Account extends Fake implements AccountPersist {
  @override
  String userId = '$p18UserId';
  @override
  String userImage = '$p18ImageHost/avatar.png';
  @override
  String name = '青岚 · 离线画室';
  @override
  String mailAddress = 'offline@example.invalid';
}

class P18AccountRepository extends Fake implements AccountProvider {
  @override
  Future<void> open() async {}
  @override
  Future<List<AccountPersist>> getAllAccount() async => [P18Account()];
}

class P18Accounts extends AccountStore {
  @override
  AccountState build() =>
      AccountState(now: P18Account(), accounts: [P18Account()]);
  @override
  Future<void> fetch() async {}
}

/// Only the startup IO is replaced; setters still persist into mock preferences.
class P18Settings extends UserSetting {
  P18Settings(this.preferences, this.brightness, {this.amoled = false});
  final SharedPreferences preferences;
  final Brightness brightness;
  final bool amoled;
  @override
  UserSettingState build() {
    prefs = preferences;
    return UserSettingState(
      themeInitState: 1,
      locale: const Locale('zh', 'CN'),
      themeMode: brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      seedColor: const Color(0xff768d81),
      useDynamicColor: false,
      isAMOLED: amoled,
    );
  }

  @override
  Future<void> askInit() async {}
  @override
  Future<void> init() async {}
}

/// Keep real body fetch / HTML parsing / paragraph building. Replace only the
/// process-global write queue (whose Future belongs to the previous test clock)
/// with test-local persistence using the same production SQLite repository.
class P18NovelStore extends NovelStore {
  final positions = NovelViewerPersistProvider();
  @override
  Future<void> fetchOffset() async {
    await positions.open();
    position = await positions.position(owner!, id);
  }

  @override
  Future<void> bookPosition(
    double offset, {
    int? row,
    double within = 0,
  }) async {
    await positions.open();
    position = NovelPosition(offset, row: row, within: within);
    await positions.savePosition(owner!, id, position);
  }
}

/// New domains can add an EXACT route without modifying the shared fixtures.
/// Return null to reject; no default empty response and no network adapter.
typedef P18Route = Object? Function(RequestOptions request);

class P18OfflineNetwork implements HttpClientAdapter {
  final calls = <String>[];
  final unmatched = <String>[];
  final List<P18Route> routes = [];
  Object? respond(RequestOptions request) {
    final uri = request.uri;
    final path = uri.path;
    if (uri.scheme != 'https' ||
        uri.origin != 'https://p18-api.invalid' ||
        uri.userInfo.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      return null;
    }
    for (final route in routes) {
      final response = route(request);
      if (response != null) return response;
    }
    if (request.method != 'GET' || request.data != null) return null;
    // Match the complete query as well as the path: a wrong account, filter,
    // page or work ID must not silently receive an unrelated fixture.
    final query = uri.queryParametersAll;
    bool matches(Map<String, String> expected) =>
        query.length == expected.length &&
        expected.entries.every(
          (entry) =>
              query[entry.key]?.length == 1 &&
              query[entry.key]!.single == entry.value,
        );
    final illustId = query['illust_id']?.singleOrNull;
    final knownIllust = const {
      '180101',
      '180102',
      '180103',
      '180104',
      '180105',
      '180106',
    }.contains(illustId);
    final expected = switch (path) {
      '/v1/novel/recommended' => {
        'filter': 'for_android',
        'include_privacy_policy': 'true',
        'include_ranking_novels': 'true',
      },
      '/v1/illust/recommended' || '/v1/manga/recommended' => {
        'filter': 'for_ios',
        'include_ranking_label': 'true',
      },
      '/v1/user/illusts' => {
        'filter': 'for_android',
        'user_id': '$p18UserId',
        'type': 'illust',
      },
      '/v1/user/bookmarks/illust' || '/v1/user/bookmark-tags/illust' => {
        'user_id': '$p18UserId',
        'restrict': 'public',
      },
      '/v1/illust/detail' || '/v2/illust/related' when knownIllust => {
        'filter': 'for_android',
        'illust_id': illustId!,
      },
      '/v1/spotlight/articles' => {'filter': 'for_android', 'category': 'all'},
      '/v1/user/recommended' ||
      '/v1/trending-tags/illust' => {'filter': 'for_android'},
      '/v1/user/detail' => {'filter': 'for_android', 'user_id': '$p18UserId'},
      '/v2/novel/detail' => {'novel_id': '$p18NovelId'},
      '/webview/v2/novel' => {'id': '$p18NovelId'},
      _ => null,
    };
    if (expected == null || !matches(expected)) return null;
    switch (path) {
      case '/v1/novel/recommended':
        return {'novels': [], 'ranking_novels': [], 'next_url': null};
      case '/v1/illust/recommended':
      case '/v1/manga/recommended':
      case '/v1/user/illusts':
      case '/v1/user/bookmarks/illust':
        return {'illusts': List.generate(6, p18Work), 'next_url': null};
      case '/v2/illust/related':
        return {'illusts': [], 'next_url': null};
      case '/v1/spotlight/articles':
        return {'spotlight_articles': [], 'next_url': null};
      case '/v1/user/recommended':
        return {'user_previews': [], 'next_url': null};
      case '/v1/trending-tags/illust':
        return {
          'trend_tags': [
            for (var i = 0; i < 6; i++)
              {
                'tag': ['风景', '水彩', '原创', '花园', '日常', '蓝色'][i],
                'translated_name': '',
                'illust': {
                  'id': 180101 + i,
                  'image_urls': p18Work(i)['image_urls'],
                },
              },
          ],
        };
      case '/v1/user/detail':
        if ('${request.queryParameters['user_id']}' == '$p18UserId')
          return p18Profile();
      case '/v1/illust/detail':
        final id = int.tryParse('${request.queryParameters['illust_id']}');
        if (id != null && id >= 180101 && id <= 180106)
          return {'illust': p18Work(id - 180101)};
      case '/v1/user/bookmark-tags/illust':
        return {
          'bookmark_tags': [
            {'name': '风景', 'count': 6},
          ],
          'next_url': null,
        };
      case '/v2/novel/detail':
        if ('${request.queryParameters['novel_id']}' == '$p18NovelId')
          return {'novel': p18Work(1, novel: true)};
      case '/webview/v2/novel':
        if ('${request.queryParameters['id']}' == '$p18NovelId')
          return '<html><script>window.fixture = {novel: ${jsonEncode(p18NovelBody())}};</script></html>';
    }
    return null;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = '${options.method} ${options.uri}';
    calls.add(key);
    final response = respond(options);
    if (options.uri.host != 'p18-api.invalid' || response == null) {
      unmatched.add(key);
      throw StateError('Unmatched offline request: $key');
    }
    return ResponseBody.fromString(
      response is String ? response : jsonEncode(response),
      200,
      headers: {
        Headers.contentTypeHeader: [
          response is String ? 'text/html' : 'application/json',
        ],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class P18NoNetwork extends io.HttpOverrides {
  final attempts = <String>[];
  @override
  io.HttpClient createHttpClient(io.SecurityContext? context) {
    attempts.add('Unexpected dart:io HttpClient');
    throw StateError('Offline rendering forbids all real network clients');
  }
}

/// Authored test-only landscape images, varied aspect ratios, no external assets.
Uint8List p18Image(int index) {
  final h = [600, 400, 540, 480, 640, 400][index % 6];
  final palettes = [
    [0xffdce4dc, 0xffa4bbb1, 0xff708e85, 0xffb5c8c9],
    [0xffe5ded0, 0xffb9c5ae, 0xff73886e, 0xffa5b9bc],
    [0xffdee2e9, 0xffb0b6c9, 0xff838da3, 0xffbecbce],
    [0xffe4ddda, 0xffb7bdaf, 0xff7c9482, 0xffb7c4c3],
    [0xffdae2dc, 0xff9db4a9, 0xff698d82, 0xffabc2c5],
    [0xffe5e0d7, 0xffc4baa3, 0xff8b927d, 0xffbbc8c6],
  ][index % 6];
  img.Color rgb(int value) =>
      img.ColorRgb8((value >> 16) & 255, (value >> 8) & 255, value & 255);
  final image = img.Image(width: 480, height: h);
  img.fill(image, color: rgb(palettes[0]));
  img.fillCircle(
    image,
    x: 360 - index * 18,
    y: h ~/ 5,
    radius: 36,
    color: rgb(0xfff7ecd4),
  );
  img.fillPolygon(
    image,
    vertices: [
      img.Point(0, h * .5),
      img.Point(150, h * .25),
      img.Point(360, h * .54),
      img.Point(480, h * .34),
      img.Point(480, h),
      img.Point(0, h),
    ],
    color: rgb(palettes[1]),
  );
  img.fillPolygon(
    image,
    vertices: [
      img.Point(0, h * .65),
      img.Point(260, h * .43),
      img.Point(480, h * .6),
      img.Point(480, h),
      img.Point(0, h),
    ],
    color: rgb(palettes[2]),
  );
  img.fillPolygon(
    image,
    vertices: [
      img.Point(0, h * .74),
      img.Point(480, h * .66),
      img.Point(480, h),
      img.Point(0, h),
    ],
    color: rgb(palettes[3]),
  );
  for (var i = 0; i < 12; i++) {
    final y = (h * .76 + i * h * .018).round();
    img.drawLine(
      image,
      x1: (i * 61 + 15) % 330,
      y1: y,
      x2: (i * 61 + 15) % 330 + 75,
      y2: y,
      color: rgb(palettes[0]),
      thickness: 2,
    );
  }
  return img.encodePng(image);
}

class P18Images extends Fake implements CacheManager {
  final fs = MemoryFileSystem();
  final calls = <String>[];
  final unmatched = <String>[];
  final Map<String, Uint8List> images = {
    for (var i = 0; i < 6; i++) '$p18ImageHost/art-$i.png': p18Image(i),
    '$p18ImageHost/avatar.png': p18Image(3),
  };
  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    calls.add(url);
    final bytes = images[url];
    if (bytes == null) {
      unmatched.add(url);
      throw StateError('Unmatched offline image: $url');
    }
    return fs.file('/${Uri.parse(url).pathSegments.last}')
      ..writeAsBytesSync(bytes);
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) async* {
    yield FileInfo(
      await getSingleFile(url, key: key, headers: headers),
      FileSource.Cache,
      DateTime(2040),
      url,
    );
  }

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;
}

/// Real SQLite, isolated under one owned temp directory. All handles are closed.
class P18Databases {
  P18Databases(this.directory);
  final io.Directory directory;
  final DatabaseFactory factory = createDatabaseFactoryFfi(noIsolate: true);
  final paths = <String>{};
  final closedPaths = <String>{};
  void inventory() {
    if (!directory.existsSync()) return;
    paths.addAll(
      directory
          .listSync()
          .whereType<io.File>()
          .where((file) => file.path.endsWith('.db'))
          .map((file) => file.path),
    );
  }

  Future<void> close() async {
    inventory();
    for (final path in paths) {
      // Re-opening with singleInstance returns the existing production handle.
      final db = await factory.openDatabase(path);
      if (db.isOpen) await db.close();
      expect(db.isOpen, isFalse);
      closedPaths.add(path);
    }
  }
}

class P18Fixtures {
  static Future<void> initialize() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    // The production cache is deliberately never initialized in a widget test.
    pixivCacheManager = P18Images();
  }

  final overrides = <Override>[];
  final network = P18OfflineNetwork();
  final images = P18Images();
  final noNetwork = P18NoNetwork();
  late SharedPreferences preferences;
  late P18Databases databases;
  late Dio _oldApi;
  late CacheManager? _oldImages;
  late DatabaseFactory _oldDatabases;
  io.HttpOverrides? _oldHttp;
  late Result _oldUpdater;
  late bool _oldBoardLoaded;
  late SharedPreferencesAsyncPlatform? _oldAsyncPreferences;
  final platformCalls = <String>[];
  final unmatchedPlatform = <String>[];
  final _channels = <String>[];

  Future<void> setUp() async {
    preferences = await Prefer.getInstance();
    await preferences.clear();
    await preferences.setBool('guide_enable', true);
    await preferences.setBool('reader.autoSave', false);
    await preferences.setBool('reader.preload', false);
    SearchScope.current.value = SearchScope.artwork;
    _oldAsyncPreferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
    _oldApi = apiClient.httpClient;
    apiClient.httpClient = Dio(BaseOptions(baseUrl: 'https://p18-api.invalid'))
      ..httpClientAdapter = network;
    _oldImages = pixivCacheManager;
    pixivCacheManager = images;
    imageCache.clear();
    imageCache.clearLiveImages();
    _oldDatabases = databaseFactory;
    databases = P18Databases(
      await io.Directory.systemTemp.createTemp('pixez-p18-fixture-'),
    );
    await databases.factory.setDatabasesPath(databases.directory.path);
    databaseFactory = databases.factory;
    _oldHttp = io.HttpOverrides.current;
    io.HttpOverrides.global = noNetwork;
    _oldUpdater = Updater.result;
    Updater.result = Result.no;
    _oldBoardLoaded = BoardInfo.boardDataLoaded;
    BoardInfo.boardDataLoaded = true;
    _mockPlatform();
    // Non-widget image/network helpers use the production global container.
    // Do not carry its synthetic account or preference notifier across cases.
    appContainer.invalidate(accountStoreProvider);
    appContainer.invalidate(userSettingProvider);
    final accounts = appContainer.read(accountStoreProvider.notifier);
    accounts.accountProvider = P18AccountRepository();
    await accounts.fetch();
    appContainer.read(userSettingProvider.notifier).prefs = preferences;
    final history = TagsPersistProvider();
    await history.open();
    for (final title in ['风景', '光与水', '静物', '水彩练习', '旅途']) {
      await history.insert(
        TagsPersist(name: title, translatedName: '')..type = 0,
      );
    }
  }

  ProviderContainer container(Brightness brightness, {bool amoled = false}) =>
      ProviderContainer(
        overrides: [
          ...overrides,
          accountStoreProvider.overrideWith(P18Accounts.new),
          novelStoreProvider(p18NovelId, null).overrideWith(P18NovelStore.new),
          userSettingProvider.overrideWith(
            () => P18Settings(preferences, brightness, amoled: amoled),
          ),
        ],
      );

  void _mockPlatform() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    void method(String name, Map<String, Object?> responses) {
      _channels.add(name);
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        platformCalls.add('$name/${call.method}');
        if (!responses.containsKey(call.method)) {
          unmatchedPlatform.add('$name/${call.method}');
          throw StateError('Unmatched platform fixture: $name/${call.method}');
        }
        return responses[call.method];
      });
    }

    method('receive_sharing_intent/messages', {'getInitialMedia': null});
    method('receive_sharing_intent/events-media', {
      'listen': null,
      'cancel': null,
    });
    method('deep_links/events', {'listen': null, 'cancel': null});
    method('plugins.flutter.io/path_provider', {
      'getTemporaryDirectory': databases.directory.path,
      'getApplicationSupportDirectory': databases.directory.path,
      'getApplicationDocumentsDirectory': databases.directory.path,
    });
    method('io.material.plugins/dynamic_color', {
      'getCorePalette': null,
      'getAccentColor': null,
    });
    final channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.pixez_deep_link.DeepLinkApi.getLatestLink',
      DeepLinkApi.pigeonChannelCodec,
    );
    messenger.setMockDecodedMessageHandler(channel, (message) async {
      platformCalls.add(channel.name);
      return [null];
    });
    _channels.add(channel.name);
  }

  void expectOffline() {
    databases.inventory();
    expect(
      network.unmatched,
      isEmpty,
      reason: 'Unmatched API requests must fail, even when caught by the page',
    );
    expect(
      images.unmatched,
      isEmpty,
      reason: 'Images may never fall back to CDN',
    );
    expect(
      noNetwork.attempts,
      isEmpty,
      reason: 'No new real HTTP client is allowed',
    );
    expect(unmatchedPlatform, isEmpty);
    expect(
      databases.paths.every(
        (path) => path.startsWith(databases.directory.path),
      ),
      isTrue,
    );
  }

  Map<String, Object?> get audit => {
    'apiRequests': network.calls,
    'imageRequests': images.calls,
    'platformCalls': platformCalls,
    'unmatchedApi': network.unmatched,
    'unmatchedImages': images.unmatched,
    'unmatchedPlatform': unmatchedPlatform,
    'realHttpAttempts': noNetwork.attempts,
    'databaseFiles': databases.paths
        .map((path) => path.split('/').last)
        .toList(),
    'closedDatabaseFiles': databases.closedPaths
        .map((path) => path.split('/').last)
        .toList(),
    'temporaryDirectoryRemoved': !databases.directory.existsSync(),
    'storage': 'mock preferences + mock secure storage + owned temporary SQLite + memory images',
  };

  Future<void> dispose() async {
    appContainer.invalidate(accountStoreProvider);
    appContainer.invalidate(userSettingProvider);
    for (final channel in _channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(channel, null);
    }
    apiClient.httpClient.close(force: true);
    apiClient.httpClient = _oldApi;
    pixivCacheManager = _oldImages;
    imageCache.clear();
    imageCache.clearLiveImages();
    await databases.close();
    databaseFactory = _oldDatabases;
    await databases.directory.delete(recursive: true);
    io.HttpOverrides.global = _oldHttp;
    Updater.result = _oldUpdater;
    BoardInfo.boardDataLoaded = _oldBoardLoaded;
    SharedPreferencesAsyncPlatform.instance = _oldAsyncPreferences;
  }
}
