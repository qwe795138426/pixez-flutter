import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:file/file.dart' show File;
import 'package:file/memory.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:pixez/component/pixiv_image.dart' as sharedImages;
import 'package:pixez/fluent/component/painter_avatar.dart';
import 'package:pixez/fluent/component/pixiv_image.dart' as images;
import 'package:pixez/fluent/page/user/users_page.dart';
import 'package:pixez/models/illust.dart' show User;
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/page/user/user_store.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez_document/pixez_document.dart';

import 'personal_ui_test.dart' show profile;

const avatarUrl = 'https://example.invalid/avatar';

class _User extends UserStore {
  @override
  UserState build(int id, User? user) {
    final detail = UserDetail.fromJson({
      ...profile,
      'profile': {
        ...profile['profile'] as Map<String, dynamic>,
        'background_image_url': 'https://fixture.invalid/banner.jpg',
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

class _Settings extends UserSetting {
  @override
  UserSettingState build() => const UserSettingState(
    singleFolder: true,
    isClearOldFormatFile: true,
    saveMode: 2,
  );

  void changeAfterConfirmation() {
    state = state.copyWith(
      singleFolder: false,
      isClearOldFormatFile: false,
      saveMode: 1,
    );
  }
}

class _Images extends Fake implements CacheManager {
  final bytes = img.encodeJpg(img.Image(width: 24, height: 16));
  final fs = MemoryFileSystem();
  final transfer = Completer<File>();
  final saveReads = <String>[];

  FileInfo file(String url) => FileInfo(
    fs.file('/preview.jpg')..writeAsBytesSync(bytes),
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
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) {
    saveReads.add(url);
    return transfer.future;
  }

  void finish({bool empty = false}) {
    transfer.complete(
      fs.file('/saved-avatar.jpg')..writeAsBytesSync(empty ? <int>[] : bytes),
    );
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.pixez_document.DocumentApi.save',
    DocumentApi.pigeonChannelCodec,
  );
  for (final outcome in ['success', 'false', 'null', 'error', 'empty', 'cancel']) {
    testWidgets('Fluent avatar: $outcome after leaving the route', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1160, 900);
      addTearDown(tester.view.reset);
      final cache = _Images();
      images.pixivCacheManager = cache;
      sharedImages.pixivCacheManager = cache;
      addTearDown(() {
        images.pixivCacheManager = null;
        sharedImages.pixivCacheManager = null;
        imageCache.clear();
        imageCache.clearLiveImages();
      });

      final calls = <List<Object?>>[];
      final nativeReply = Completer<List<Object?>>();
      binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
        channel,
        (message) async {
          calls.add(message as List<Object?>);
          return nativeReply.future;
        },
      );
      addTearDown(() => binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(channel, null));

      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userStoreProvider(42, null).overrideWith(_User.new),
            muteStoreProvider.overrideWith(_Mute.new),
            userSettingProvider.overrideWith(_Settings.new),
          ],
          child: FluentApp(
            navigatorKey: nav,
            theme: FluentThemeData.light().copyWith(
              visualDensity: VisualDensity.compact,
            ),
            builder: BotToastInit(),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              FluentLocalizations.delegate,
            ],
            home: const SizedBox(),
          ),
        ),
      );
      Future<void> frames() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 65));
        }
      }

      nav.currentState!.push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => const UsersPage(id: 42),
        ),
      );
      await frames();
      final settings = ProviderScope.containerOf(
        tester.element(find.byType(UsersPage)),
      ).read(userSettingProvider.notifier) as _Settings;
      await tester.tap(find.byType(PainterAvatar).first);
      await frames();
      expect(find.text('Save painter avatar'), findsOneWidget);
      expect(cache.saveReads, isEmpty);
      if (outcome == 'cancel') {
        await tester.tap(find.text('Cancel'));
      } else {
        await tester.tap(find.text('OK'));
      }
      await frames();
      expect(find.text('Save painter avatar'), findsNothing);
      expect(
        cache.saveReads,
        outcome == 'cancel' ? isEmpty : equals([avatarUrl]),
      );
      expect(calls, isEmpty);

      // Change settings and dispose the actual page, while the confirmed cache
      // request is still pending. The native write must keep the old options.
      settings.changeAfterConfirmation();
      nav.currentState!.pop();
      await frames();
      expect(find.byType(UsersPage), findsNothing);
      if (outcome == 'cancel') {
        expect(calls, isEmpty);
        return;
      }
      cache.finish(empty: outcome == 'empty');
      await frames();
      if (outcome == 'empty') {
        expect(calls, isEmpty);
      } else {
        expect(calls.single, [cache.bytes, 'Writer_42/Writer_42.jpg', 2, true]);
        expect(find.text('Complete'), findsNothing);
        nativeReply.complete(switch (outcome) {
          'success' => [true],
          'false' => [false],
          'null' => [null],
          _ => ['IO', 'synthetic failure', null],
        });
        await frames();
      }
      expect(
        find.text('Complete'),
        outcome == 'success' ? findsOneWidget : findsNothing,
      );
      if (outcome != 'success') expect(find.text('Failed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
      await frames();
    });
  }
}
