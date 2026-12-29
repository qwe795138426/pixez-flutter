/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */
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
