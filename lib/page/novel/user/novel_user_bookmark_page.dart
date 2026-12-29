// Copyright (C) 2020 perol_notsf. GPL-3.0-or-later.
import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';

class NovelUserBookmarkPage extends StatelessWidget {
  const NovelUserBookmarkPage({super.key, required this.id, required this.tag});
  final int id;
  final String tag;

  @override
  Widget build(BuildContext context) =>
      BookmarkPage(key: ValueKey(tag), id: id, novel: true, isNested: true);
}
