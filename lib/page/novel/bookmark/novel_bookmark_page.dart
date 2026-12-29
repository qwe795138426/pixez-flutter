// Copyright (C) 2020 perol_notsf. GPL-3.0-or-later.
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';
import 'package:pixez/store/account_store.dart';

class NovelBookmarkPage extends ConsumerWidget {
  const NovelBookmarkPage({super.key, this.id});
  final int? id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId =
        id ?? int.tryParse(ref.watch(accountStoreProvider).now?.userId ?? '');
    if (userId == null) return ContentFeedback(message: I18n.of(context).login);
    return BookmarkPage(id: userId, novel: true);
  }
}
