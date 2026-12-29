import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';

enum SearchScope {
  artwork,
  novel,
  painter;

  static const key = 'search.scope';
  static SearchScope restore() => values.firstWhere(
    (s) => s.name == Prefer.getString(key),
    orElse: () => artwork,
  );
  static final current = ValueNotifier(restore());
  void select() {
    if (current.value == this) return;
    current.value = this;
    Prefer.setString(key, name);
  }

  String label(BuildContext context) {
    final t = I18n.of(context);
    return switch (this) {
      artwork => '${t.illust} · ${t.manga}',
      novel => t.novel,
      painter => t.painter,
    };
  }
}

class SearchTabs extends StatelessWidget implements PreferredSizeWidget {
  const SearchTabs({super.key, this.controller, this.onTap});
  final TabController? controller;
  final ValueChanged<int>? onTap;
  @override
  Size get preferredSize => const Size.fromHeight(48);
  @override
  Widget build(BuildContext context) {
    Widget bar() => TabBar(
      controller: controller,
      indicatorSize: TabBarIndicatorSize.label,
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      tabs: [
        for (final scope in SearchScope.values)
          Tab(
            child: Text(
              scope.label(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onTap: onTap ?? (i) => SearchScope.values[i].select(),
    );
    if (controller != null) return bar();
    return ValueListenableBuilder(
      valueListenable: SearchScope.current,
      builder: (_, scope, _) => DefaultTabController(
        key: ValueKey(scope),
        initialIndex: scope.index,
        length: SearchScope.values.length,
        child: bar(),
      ),
    );
  }
}
