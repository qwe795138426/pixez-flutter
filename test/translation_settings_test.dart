import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/hello/setting/translation_settings_page.dart';
import 'package:pixez/translation/translation_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Cache extends Fake implements TranslationService {
  @override
  final ValueNotifier<int> session = ValueNotifier(0);
  @override
  String? cacheOwner = 'test-A';
  int count = 1;
  bool readError = false, clearError = false;
  final clears = <TranslationKind>[];
  int testCalls = 0;

  @override
  Future<String> testText(
    TranslationSettings settings,
    CancelToken token,
  ) async {
    testCalls++;
    return '假译文';
  }

  @override
  Future<TranslationCacheSize> cacheSize(TranslationKind kind) async {
    if (readError) throw StateError('fake-secret');
    return kind == TranslationKind.novel
        ? (count: count, bytes: count * 5)
        : (count: 0, bytes: 0);
  }

  @override
  Future<void> clearCache(TranslationKind kind) async {
    clears.add(kind);
    if (clearError) throw StateError('fake-secret');
    count = 0;
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<void> openSettings(WidgetTester tester, [_Cache? cache]) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: Colors.black,
        ),
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        TranslationSettingsPage(cacheService: cache),
                  ),
                ),
                child: const Text('open-settings'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
  }

  Future<void> chooseProvider(WidgetTester tester, String label) async {
    await tester.tap(find.byKey(const ValueKey('novel-provider')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'translation controls remain accessible at 320px with double text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearAllTestValues();
      });
      await openSettings(tester);
      for (final key in [
        'novel-provider',
        'autoNovel',
        'autoManga',
        'test',
        'clear-credentials',
        'cache',
      ]) {
        final control = find.byKey(ValueKey(key));
        await tester.scrollUntilVisible(
          control,
          160,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(control.hitTestable(), findsOneWidget, reason: key);
        expect(
          tester.getSize(control).height,
          greaterThanOrEqualTo(48),
          reason: key,
        );
      }
    },
  );

  testWidgets('switching provider swaps credential fields and saves it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await openSettings(tester);
    expect(find.text('阅读翻译'), findsOneWidget);
    expect(find.text('文本翻译 API Key'), findsOneWidget);

    await chooseProvider(tester, 'DeepL API Free');
    expect(find.text('小牛翻译'), findsNothing);
    expect(find.text('DeepL API Free API Key'), findsOneWidget);

    await tester.enterText(
      find.ancestor(
        of: find.text('DeepL API Free API Key'),
        matching: find.byType(TextField),
      ),
      'deepl-key',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = await TranslationSettings.load();
    expect(saved.novelProvider, NovelTranslator.deepLFree);
    expect(saved.selectedTextKey, 'deepl-key');
    expect(saved.configured(TranslationKind.novel), isTrue);
  });

  testWidgets('Azure shows the region field and keeps other provider keys', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await openSettings(tester);
    await chooseProvider(tester, 'Azure Translator');
    expect(find.text('Azure 区域（全局资源可留空）'), findsOneWidget);
    expect(find.text('小牛翻译'), findsNothing);

    await tester.enterText(
      find.ancestor(
        of: find.text('Azure Translator API Key'),
        matching: find.byType(TextField),
      ),
      'azure-key',
    );
    await tester.enterText(
      find.ancestor(
        of: find.text('Azure 区域（全局资源可留空）'),
        matching: find.byType(TextField),
      ),
      'japaneast',
    );

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final azure = await TranslationSettings.load();
    expect(azure.novelProvider, NovelTranslator.azure);
    expect(azure.azureRegion, 'japaneast');
    expect(azure.selectedTextKey, 'azure-key');

    // The DeepL key stays available after switching back to Azure.
    await openSettings(tester);
    await chooseProvider(tester, 'DeepL API Free');
    expect(find.text('DeepL API Free API Key'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final switched = await TranslationSettings.load();
    expect(switched.novelProvider, NovelTranslator.deepLFree);
    expect(switched.providerKeys[NovelTranslator.azure], 'azure-key');
    expect(switched.azureRegion, 'japaneast');
  });

  testWidgets('saving an empty form clears stored credentials', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await const TranslationSettings(
      novelProvider: NovelTranslator.deepLFree,
      providerKeys: {NovelTranslator.deepLFree: 'old-key'},
    ).save();
    expect(
      (await TranslationSettings.load()).configured(TranslationKind.novel),
      isTrue,
    );

    await openSettings(tester);
    await chooseProvider(tester, '小牛翻译');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final empty = await TranslationSettings.load();
    expect(empty.novelProvider, NovelTranslator.niuTrans);
    expect(empty.selectedTextKey, isEmpty);
    expect(empty.configured(TranslationKind.novel), isFalse);
  });

  testWidgets('text testing uses only the injected fake service', (
    tester,
  ) async {
    await const TranslationSettings(textKey: 'fake-secret').save();
    final service = _Cache();
    tester.view.physicalSize = const Size(1080, 3600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await openSettings(tester, service);
    await tester.ensureVisible(find.byKey(const ValueKey('test')));
    await tester.tap(find.byKey(const ValueKey('test')));
    await tester.pumpAndSettle();
    expect(service.testCalls, 1);
    expect(find.textContaining('假译文'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('textKey')))
          .obscureText,
      isTrue,
    );
  });

  testWidgets(
    'clearing credentials requires confirmation and persists empty state',
    (tester) async {
      await const TranslationSettings(
        novelProvider: NovelTranslator.deepLFree,
        providerKeys: {NovelTranslator.deepLFree: 'old-secret'},
      ).save();
      tester.view.physicalSize = const Size(1080, 3600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await openSettings(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('clear-credentials')),
      );
      await tester.tap(find.byKey(const ValueKey('clear-credentials')));
      await tester.pumpAndSettle();
      expect(find.text('清空翻译凭据？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect((await TranslationSettings.load()).selectedTextKey, 'old-secret');

      await tester.tap(find.byKey(const ValueKey('clear-credentials')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认清空'));
      await tester.pumpAndSettle();
      expect((await TranslationSettings.load()).selectedTextKey, isEmpty);
      expect(find.text('翻译凭据已清空'), findsOneWidget);
      expect(find.text('old-secret'), findsNothing);
    },
  );

  testWidgets(
    'settings: cache retry, cancel, selective clear feedback and empty state',
    (tester) async {
      final cache = _Cache()..readError = true;
      await openSettings(tester, cache);
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('翻译缓存'));
      expect(find.textContaining('fake-secret'), findsNothing);
      cache.readError = false;
      await tap(find.text('读取失败，点击重试'));
      expect(find.text('1 批 · 5 B'), findsOneWidget);
      await tap(find.byTooltip('清理小说译文'));
      await tap(find.text('取消'));
      expect(cache.clears, isEmpty);
      cache.clearError = true;
      await tap(find.byTooltip('清理小说译文'));
      await tap(find.text('确认清理'));
      expect(find.text('清理未完成，请重试'), findsOneWidget);
      cache.clearError = false;
      await tap(find.byTooltip('清理小说译文'));
      await tap(find.text('确认清理'));
      expect(cache.clears, [TranslationKind.novel, TranslationKind.novel]);
      expect(find.text('已清理当前账号的小说译文缓存'), findsOneWidget);
      expect(find.text('当前账号暂无翻译缓存'), findsOneWidget);
      await tap(find.text('关闭'));
      expect(find.text('阅读翻译'), findsOneWidget);
    },
  );

  testWidgets(
    'settings: pending confirmation cannot clear after account switch',
    (tester) async {
      final cache = _Cache();
      await openSettings(tester, cache);
      await tester.tap(find.byTooltip('翻译缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清理小说译文'));
      await tester.pumpAndSettle();
      cache.cacheOwner = 'test-B';
      cache.session.value++;
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();
      expect(find.text('账号已切换，请重新打开'), findsOneWidget);
      expect(cache.clears, isEmpty);
    },
  );
}
