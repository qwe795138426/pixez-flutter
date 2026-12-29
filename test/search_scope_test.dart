import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('scope can be chosen before typing and survives reopening', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({SearchScope.key: 'unknown'});
    await Prefer.init();
    expect(SearchScope.current.value, SearchScope.artwork);
    Widget app() => MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Scaffold(appBar: AppBar(bottom: const SearchTabs())),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byType(Tab), findsNWidgets(3));
    for (final scope in [
      SearchScope.novel,
      SearchScope.painter,
      SearchScope.artwork,
    ]) {
      await tester.tap(find.byType(Tab).at(scope.index));
      await tester.pumpAndSettle();
      expect(SearchScope.current.value, scope);
      expect(SearchScope.restore(), scope);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(
        DefaultTabController.of(tester.element(find.byType(TabBar))).index,
        scope.index,
      );
    }
  });
}
