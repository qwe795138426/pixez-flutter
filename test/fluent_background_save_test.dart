import 'package:bot_toast/bot_toast.dart';
import 'package:file/memory.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:pixez/fluent/component/context_menu.dart' as menus;
import 'package:pixez/fluent/component/pixiv_image.dart' as images;
import 'package:pixez/fluent/page/user/users_page.dart';
import 'package:pixez/models/illust.dart' show User;
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/page/user/user_store.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez_document/pixez_document.dart';

import 'personal_ui_test.dart' show profile;

const background = 'https://fixture.invalid/banner.jpg';

class _User extends UserStore {
  @override
  UserState build(int id, User? user) {
    final detail = UserDetail.fromJson({
      ...profile,
      'profile': {
        ...profile['profile'] as Map<String, dynamic>,
        'background_image_url': background,
      },
    });
    return UserState(user: detail.user, userDetail: detail);
  }

  @override
  Future<void> firstFetch() async {}
}

class _Mute extends MuteStore {
  @override
  Future<void> fetchBanUserIds() async {}
}

class _Images extends Fake implements CacheManager {
  final bytes = img.encodeJpg(img.Image(width: 24, height: 16));
  final fs = MemoryFileSystem();
  int downloads = 0;
  FileInfo file(String url) => FileInfo(
    fs.file('/synthetic.jpg')..writeAsBytesSync(bytes),
    FileSource.Cache,
    DateTime(2040),
    url,
  );
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) async* {
    yield file(url);
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    expect(url, background);
    downloads++;
    return file(url);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  for (final outcome in [
    'false',
    'exception',
    'success',
    'cancel',
    'alternate',
  ]) {
    testWidgets(
      'Fluent background: $outcome is reported, explicit retry reuses bytes',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1160, 900);
        addTearDown(tester.view.reset);
        final cache = _Images();
        images.pixivCacheManager = cache;
        addTearDown(() {
          images.pixivCacheManager = null;
          imageCache.clear();
          imageCache.clearLiveImages();
        });
        final calls = <List<Object?>>[];
        binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
          BasicMessageChannel(
            'dev.flutter.pigeon.pixez_document.DocumentApi.save',
            DocumentApi.pigeonChannelCodec,
          ),
          (message) async {
            calls.add(message as List<Object?>);
            if (calls.length == 1 && outcome == 'exception')
              return ['IO', 'synthetic', null];
            return [outcome == 'success' || calls.length > 1];
          },
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userStoreProvider(42, null).overrideWith(_User.new),
              muteStoreProvider.overrideWith(_Mute.new),
            ],
            child: FluentApp(
              theme: FluentThemeData.light().copyWith(
                visualDensity: VisualDensity.compact,
              ),
              builder: BotToastInit(),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                FluentLocalizations.delegate,
              ],
              home: const UsersPage(id: 42),
            ),
          ),
        );
        Future<void> frames() async {
          for (var i = 0; i < 7; i++) {
            await tester.pump(const Duration(milliseconds: 65));
          }
        }

        await frames();
        final menu = find.byWidgetPredicate(
          (w) => w is menus.ContextMenu && w.items.length == 2,
        );
        final save = tester
            .widget<menus.ContextMenu>(menu)
            .items
            .whereType<MenuFlyoutItem>()
            .singleWhere((item) => (item.text as Text).data == 'Save');
        save.onPressed!();
        if (outcome == 'alternate') save.onPressed!();
        await frames();
        expect(calls.single[1], '42_bg.jpg');
        expect(calls.single[0], cache.bytes);
        if (outcome != 'success') {
          expect(find.text('Saved'), findsNothing);
          expect(find.textContaining('Failed'), findsOneWidget);
          if (outcome == 'cancel') {
            await tester.tap(find.text('Cancel'));
            await frames();
            expect(calls, hasLength(1));
            expect(cache.downloads, 1);
            expect(find.text('Saved'), findsNothing);
            return;
          }
          if (outcome == 'alternate') {
            await tester.tap(find.textContaining('Save: 42_bg_'));
          } else {
            await tester.tap(find.text('Retry'));
          }
          await frames();
          expect(calls, hasLength(2));
          expect(
            calls.last[1],
            outcome == 'alternate'
                ? matches(r'^42_bg_\d+\.jpg$')
                : equals('42_bg.jpg'),
          );
          expect(calls.last[0], cache.bytes);
        }
        expect(find.text('Saved'), findsOneWidget);
        expect(cache.downloads, 1);
        await tester.pump(const Duration(seconds: 3));
        await frames();
      },
    );
  }
}
