import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/er/pixiv_image_source.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart' show AccountPersist, AccountProvider;
import 'package:pixez/models/illust.dart' show Illusts;
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/novel/viewer/image_text.dart';
import 'package:pixez/page/user/profile_image.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez_document/pixez_document.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'personal_ui_test.dart' show profile, user, work;

class _Account extends Fake implements AccountPersist {
  _Account(this.userId);
  @override
  final String userId;
}

class _Accounts extends Fake implements AccountProvider {
  @override
  Future<void> open() async {}
  @override
  Future<List<AccountPersist>> getAllAccount() async => [
    _Account('42'),
    _Account('43'),
  ];
}

class _Mute extends MuteStore {
  @override
  Future<void> fetchBanUserIds() async {}
}

class _Files implements FileSystem {
  final fs = MemoryFileSystem();
  @override
  Future<File> createFile(String name) async => fs.file(name);
}

class _Tasks extends Fake implements TaskPersistProvider {
  @override
  Future<TaskPersist?> getAccount(String id) async {
    for (final task in _rows.values) {
      if (task.url == id) return task;
    }
    return null;
  }

  @override
  Future<TaskPersist?> getTask(int id) async => _rows[id];
  @override
  Future<TaskPersist> insert(TaskPersist task) async {
    final id = _rows.length + 1;
    _rows[id] = task..id = id;
    return task;
  }

  final _rows = <int, TaskPersist>{};
}

const _host = 'https://i.pximg.net';
const _mirror = 'https://example.invalid/prefix';
Uint8List _png(int width) => img.encodePng(img.Image(width: width, height: 16));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];
  final saves = <Uint8List>[];
  late UserSetting settings;
  late AccountStore accounts;
  late CacheManager cache;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    settings = appContainer.read(userSettingProvider.notifier)
      ..prefs = await Prefer.getInstance()
      ..rebuildImageTransport = () async {};
    accounts = appContainer.read(accountStoreProvider.notifier)
      ..accountProvider = _Accounts();
    await accounts.fetch();
  });

  setUp(() async {
    await accounts.select(0);
    await settings.setPictureSource('i.pximg.net');
    calls.clear();
    saves.clear();
    imageCache.clear();
    imageCache.clearLiveImages();
    final dio = Dio()
      ..interceptors.addAll([
        PixivImageSourceInterceptor(
          networkMode: () => appContainer.read(userSettingProvider).networkMode,
          pictureSource: () =>
              appContainer.read(userSettingProvider).pictureSource,
        ),
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(
              options.headers.containsKey(PixivImageSourceInterceptor.resolved),
              isFalse,
            );
            calls.add(options.uri.toString());
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: options,
                statusCode: 200,
                headers: Headers.fromMap({
                  'content-type': ['image/png'],
                }),
                data: ResponseBody.fromBytes(_png(30 + calls.length), 200),
              ),
            );
          },
        ),
      ]);
    pixivCacheManager = cache = CacheManager(
      Config(
        'scoped-images',
        repo: NonStoringObjectProvider(),
        fileSystem: _Files(),
        fileService: ImageFileService(dio),
      ),
    );
    addTearDown(cache.dispose);
    for (final method in ['save', 'exist']) {
      binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel(
          'dev.flutter.pigeon.pixez_document.DocumentApi.$method',
          DocumentApi.pigeonChannelCodec,
        ),
        (message) async {
          if (method == 'save') saves.add((message as List).first as Uint8List);
          return [method == 'save'];
        },
      );
    }
  });

  // setUp starts the serialized settings queue outside FakeAsync. Keep its
  // continuations on the real event loop across widget tests and teardown.
  Future<void> switchSource(WidgetTester tester, String source) async {
    final stage = source == _mirror ? 'mirror' : 'original';
    debugPrint('image_entry_cache: switching to $stage');
    final switched = await tester.runAsync(() async {
      await settings.setPictureSource(source);
      return true;
    });
    expect(switched, isTrue, reason: 'setPictureSource failed: $stage');
    expect(appContainer.read(userSettingProvider).pictureSource, source);
    debugPrint('image_entry_cache: switched to $stage');
  }

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
    }
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [muteStoreProvider.overrideWith(_Mute.new)],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(body: page),
        ),
      ),
    );
    await frames(tester);
  }

  void displayed(WidgetTester tester, Finder parent, int width) {
    final images = tester.widgetList<RawImage>(
      find.descendant(of: parent, matching: find.byType(RawImage)),
    );
    expect(images.map((e) => e.image?.width), contains(width));
  }

  Future<void> seed(WidgetTester tester, String url) async {
    await tester.runAsync(() async {
      await cache.putFile(url, _png(5));
      await cache.putFile(url.replaceFirst(_host, _mirror), _png(6));
    });
  }

  for (final novel in [false, true]) {
    testWidgets(
      '${novel ? 'novel' : 'illustration'} profile displays, previews and saves scoped background and avatar',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(420, 900);
        addTearDown(tester.view.reset);
        const background = '$_host/bg.jpg';
        const avatar = '$_host/avatar.jpg';
        await seed(tester, background);
        await seed(tester, avatar);
        final old = apiClient.httpClient;
        addTearDown(() => apiClient.httpClient = old);
        apiClient.httpClient = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                handler.resolve(
                  Response(
                    requestOptions: options,
                    data: options.path.contains('user/detail')
                        ? {
                            ...profile,
                            'profile': <String, dynamic>{
                              ...profile['profile'] as Map<String, dynamic>,
                              'background_image_url': background,
                            },
                            'user': {
                              ...user,
                              'profile_image_urls': {'medium': avatar},
                            },
                          }
                        : {'illusts': [], 'novels': []},
                  ),
                );
              },
            ),
          );
        await open(
          tester,
          novel ? const NovelUsersPage(id: 42) : UsersPage(id: 42),
        );
        Future<void> verify(String host, int total) async {
          expect(calls.length, total);
          for (final isAvatar in [false, true]) {
            final target = find.byType(
              isAvatar ? PainterAvatar : ProfileBackground,
            );
            final url = isAvatar ? '$host/avatar.jpg' : '$host/bg.jpg';
            final width = 31 + calls.lastIndexOf(url);
            expect(calls.lastIndexOf(url), greaterThanOrEqualTo(total - 2));
            displayed(tester, target, width);
            if (isAvatar) {
              await tester.tap(target);
            } else {
              await tester.longPress(target);
            }
            await frames(tester);
            displayed(tester, find.byType(AlertDialog), width);
            await tester.tap(find.text('OK'));
            await frames(tester);
            expect(saves.last, _png(width));
            expect(calls.length, total);
          }
        }

        await verify(_host, 2);
        await accounts.select(1);
        await frames(tester);
        await verify(_host, 4);
        await switchSource(tester, _mirror);
        await frames(tester);
        await verify(_mirror, 6);
        expect(saves.length, 6);
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }

  testWidgets(
    'uploaded novel image long press saves exactly the visible bytes after account and source changes',
    (tester) async {
      const url = '$_host/novel/inline.jpg?rev=2';
      await seed(tester, url);
      await open(
        tester,
        Center(
          child: SizedBox(width: 220, child: UploadedImageSpan(url).child),
        ),
      );
      Future<void> verify(int width) async {
        displayed(tester, find.byType(PixivImage), width);
        await tester.longPress(find.byType(PixivImage));
        await frames(tester);
        await tester.tap(find.text('Save'));
        await frames(tester);
        expect(saves.last, _png(width));
      }

      await verify(31);
      await accounts.select(1);
      await frames(tester);
      await verify(32);
      await switchSource(tester, _mirror);
      await frames(tester);
      await verify(33);
      await switchSource(tester, 'i.pximg.net');
      await accounts.select(0);
      await frames(tester);
      await verify(31);
      expect(saves.length, 4);
      expect(calls, [url, url, '$_mirror/novel/inline.jpg?rev=2']);
    },
  );

  testWidgets(
    'original save queue retains creator and resolved source through waits, reads and writes',
    (tester) async {
      const url = '$_host/original/p0.png?v=1';
      const other = '$_host/original/p1.png?v=1';
      for (final path in [url, other]) {
        await seed(tester, path);
      }
      final fetcher = appContainer.read(fetcherProvider)
        ..taskPersistProvider = _Tasks();
      addTearDown(fetcher.queue.clear);
      final store = appContainer.read(saveStoreProvider);
      Illusts art(String path) => Illusts.fromJson({
        ...work(1, 'test'),
        'series': null,
        'meta_single_page': {'original_image_url': path},
      });
      Future<void> show(String path, int width) async {
        await open(tester, Center(child: PixivImage(path)));
        displayed(tester, find.byType(PixivImage), width);
      }

      await show('$_host/preview/p0.png?v=1', 31);
      await show(url, 32);
      final saving = store.saveImage(art(url));
      await accounts.select(1);
      await saving;
      await show(url, 33);
      await store.saveImage(art(url));
      await switchSource(tester, _mirror);
      await frames(tester);
      await store.saveImage(art(url));
      await Future.wait([
        store.saveImage(art(other)),
        store.saveImage(art(other)),
      ]);
      expect(fetcher.queue, hasLength(4));
      expect(fetcher.queue.map((t) => t.rowId), [1, 2, 3, 4]);
      expect((fetcher.taskPersistProvider as _Tasks)._rows, hasLength(4));
      expect((await fetcher.existingTask(fetcher.queue[2].image))?.id, 3);
      await switchSource(tester, 'i.pximg.net');
      await accounts.select(0);
      await frames(tester);
      for (final task in fetcher.queue) {
        final bytes = await tester.runAsync(
          () => downloadOriginal(task.image, cache, (_, _) {}),
        );
        await store.saveToGallery(bytes!, task.illusts, task.fileName);
      }
      expect(saves, [_png(32), _png(33), _png(34), _png(35)]);
      fetcher.cancelRow(2);
      expect(fetcher.queue.map((t) => t.rowId), [1, 3, 4]);
      await accounts.select(1);
      await switchSource(tester, _mirror);
      await show(other, 35);
      expect(calls, [
        '$_host/preview/p0.png?v=1',
        url,
        url,
        '$_mirror/original/p0.png?v=1',
        '$_mirror/original/p1.png?v=1',
      ]);
    },
  );
}
