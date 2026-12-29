import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/hello/setting/data_export_page.dart';
import 'package:pixez/page/hello/setting/setting_page.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/hello/setting/setting_search_page.dart';
import 'package:pixez/page/hello/setting/settings_list.dart';
import 'package:pixez/page/hello/setting/translation_settings_page.dart';
import 'package:pixez/models/board_info.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _SignedOutAccounts extends AccountStore {
  @override
  AccountState build() => const AccountState();
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    BoardInfo.boardDataLoaded = true;
    BoardInfo.boardList = [];
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(320, 480),
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountStoreProvider.overrideWith(_SignedOutAccounts.new),
          userSettingProvider.overrideWith(() => UserSetting()..prefs = prefs),
        ],
        child: MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: Colors.black,
            useMaterial3: true,
            platform: TargetPlatform.android,
          ),
          localizationsDelegates: const [AppLocalizations.delegate],
          home: const SettingPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('settings search reaches a real switch and preserves the query', (
    tester,
  ) async {
    await open(tester, textScale: 2);
    final search = find.byTooltip('Search settings');
    expect(search, findsOneWidget);
    expect(tester.getSize(search).shortestSide, greaterThanOrEqualTo(48));

    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(find.byType(SettingSearchPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), '私密收藏');
    await tester.pumpAndSettle();
    expect(find.text('Private like by default'), findsOneWidget);

    await tester.tap(find.text('Private like by default'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingQualityPage), findsOneWidget);
    final target = find.byKey(const ValueKey('private'));
    expect(find.byType(SettingHighlight), findsOneWidget);
    expect(target.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(target).dy, inInclusiveRange(48, 479));
    final before = tester.widget<SwitchListTile>(target).value;
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(target).value, !before);
    expect(prefs.getBool(UserSetting.DEFAULT_PRIVATE_LIKE_KEY), !before);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('私密收藏'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '清理缓存');
    await tester.pumpAndSettle();
    expect(find.text('Clear all cache'), findsOneWidget);
    await tester.tap(find.text('Clear all cache'));
    await tester.pumpAndSettle();
    expect(find.byType(DataExportPage), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('failed translation settings retry keeps the target row', (
    tester,
  ) async {
    await open(tester, textScale: 2);
    await tester.tap(find.byTooltip('Search settings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '漫画 自动翻译');
    await tester.pumpAndSettle();
    expect(find.text('Translate manga on open'), findsOneWidget);

    FlutterSecureStorage.setMockInitialValues({
      'niutrans_credentials_v1': '{malformed',
    });
    await tester.tap(find.text('Translate manga on open'));
    await tester.pumpAndSettle();
    expect(find.byType(TranslationSettingsPage), findsOneWidget);
    expect(find.text('Could not load translation settings'), findsOneWidget);

    FlutterSecureStorage.setMockInitialValues({});
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('autoManga')), findsOneWidget);
    expect(find.byType(SettingHighlight), findsOneWidget);
    expect(
      find.byKey(const ValueKey('autoManga')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets(
    'settings home remains operable on a narrow large-text viewport',
    (tester) async {
      await open(tester, size: const Size(320, 480), textScale: 2);
      expect(find.byType(ListTile), findsWidgets);
      expect(find.byTooltip('Search settings').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView).first, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(find.text('Clear all cache'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
