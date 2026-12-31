import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/page/about/languages.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/hello/setting/setting_search_page.dart';
import 'package:pixez/page/hello/setting/settings_list.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
  });

  for (final (locale, title, query) in const [
    (Locale('zh', 'CN'), '相关图片列数', '相关推荐 2列'),
    (Locale('zh', 'TW'), '相關圖像欄數', '相關圖像'),
    (Locale('en', 'US'), 'Related image columns', 'related columns'),
  ]) {
    testWidgets(
      'related columns: $locale searchable at 320dp with double text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 480);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearAllTestValues();
        });
        final prefs = await Prefer.getInstance();
        await prefs.clear();
        await prefs.setInt('cross_count', 4);
        await prefs.setInt('h_cross_count', 2);
        await prefs.setBool('cross_adapt', true);
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await container.read(userSettingProvider.notifier).init();
        // Search builds the whole destination, including language credits.
        final language = container.read(userSettingProvider).languageNum;
        for (final sponsor in Languages[language].sponsors) {
          final key = NetworkImage(sponsor.avatar);
          final image = (await tester.runAsync(
            () => createTestImage(width: 30, height: 30),
          ))!;
          imageCache.putIfAbsent(
            key,
            () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: image)),
            ),
          );
          addTearDown(() => imageCache.evict(key));
        }
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              home: const SettingSearchPage(signedIn: false, newVersion: false),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), query);
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('related-columns'));
        expect(
          find.descendant(of: find.byType(SettingHighlight), matching: row),
          findsOneWidget,
        );
        final choice = find.descendant(
          of: row,
          matching: find.byType(SettingSelectMenu),
        );
        final element = tester.element(row);
        expect(tester.widget<SettingSelectMenu>(choice).items, ['2', '3']);
        expect(tester.getSize(choice).shortestSide, greaterThanOrEqualTo(48));
        for (final (from, to) in [('3', '2'), ('2', '3')]) {
          final current = find.descendant(
            of: choice,
            matching: find.text(from),
          );
          await tester.tap(current.hitTestable());
          await tester.pumpAndSettle();
          await tester.tap(find.text(to).hitTestable());
          await tester.pumpAndSettle();
          expect(tester.element(row), same(element));
          expect(prefs.getInt('related_illustration_columns'), int.parse(to));
          expect(prefs.getInt('cross_count'), 4);
          expect(prefs.getInt('h_cross_count'), 2);
          expect(prefs.getBool('cross_adapt'), isTrue);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(query), findsOneWidget);
      },
    );
  }
}
