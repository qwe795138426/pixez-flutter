/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later
 * version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more
 * details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/page/hello/recom/recom_manga_page.dart';
import 'package:pixez/page/novel/novel_rail.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/new_version_chip.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/updater.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/models/board_info.dart';
import 'package:pixez/models/glance_illust_persist.dart';
import 'package:pixez/page/about/about_page.dart';
import 'package:pixez/page/account/edit/account_edit_page.dart';
import 'package:pixez/page/account/select/account_select_page.dart';
import 'package:pixez/page/board/board_page.dart';
import 'package:pixez/page/book/tag/book_tag_page.dart';
import 'package:pixez/page/hello/setting/data_export_page.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/hello/setting/setting_search_page.dart';
import 'package:pixez/page/hello/setting/translation_settings_page.dart';
import 'package:pixez/page/history/history_page.dart';
import 'package:pixez/page/login/login_page.dart';
import 'package:pixez/page/novel/history/novel_history_page.dart';
import 'package:pixez/page/shield/shield_page.dart';
import 'package:pixez/page/task/job_page.dart';
import 'package:pixez/page/theme/theme_page.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/user_setting.dart';

class SettingPage extends ConsumerStatefulWidget {
  const SettingPage({Key? key}) : super(key: key);

  @override
  _SettingPageState createState() => _SettingPageState();
}

class _SettingPageState extends ConsumerState<SettingPage> {
  bool hideEmail = true;
  bool _needBoardSection = false;
  List<BoardInfo> _boardList = [];

  @override
  void initState() {
    super.initState();
    initMethod();
    fetchBoard();
  }

  bool _effectiveHasNewVersion(UserSettingState userSetting) =>
      Updater.result == Result.yes &&
      Updater.latestVersion != userSetting.ignoreUpdateVersion;

  Future<void> initMethod() async {
    if (Constants.isGooglePlay || Platform.isIOS) return;
    if (Updater.result != Result.timeout) return;
    await Updater.check();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final userSetting = ref.watch(userSettingProvider);
    final accountStore = ref.watch(accountStoreProvider);
    final effectiveHasNewVersion = _effectiveHasNewVersion(userSetting);
    final labels = I18n.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(labels.setting),
        actions: [
          IconButton(
            tooltip: labels.settingsSearch,
            constraints: const BoxConstraints(
              minWidth: Gallery.touch,
              minHeight: Gallery.touch,
            ),
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SettingSearchPage(
                  signedIn: accountStore.now != null,
                  newVersion: effectiveHasNewVersion,
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: Gallery.gutter),
          children: [
            if (accountStore.now case final account?) ...[
              GallerySection(title: labels.account),
              _accountTile(context, account),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(labels.myProfile),
                subtitle: Text('ID ${account.userId}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        UsersPage(id: int.tryParse(account.userId) ?? 0),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: Text(labels.account_message),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => AccountEditPage())),
              ),
            ],
            GallerySection(title: labels.appearanceGroup),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: Text(labels.theme),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Leader.push(context, ThemePage()),
            ),
            GallerySection(title: labels.readingGroup),
            ListTile(
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: Text(labels.manga),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Leader.push(context, RecomMangaPage()),
            ),
            ListTile(
              leading: const Icon(Icons.auto_stories_outlined),
              title: Text(labels.novel),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).pushReplacement(MaterialPageRoute(builder: (_) => NovelRail())),
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: Text(labels.quality_setting),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingQualityPage()),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: Text(labels.history_record),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      Constants.type == 0 ? HistoryPage() : NovelHistory(),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_outline),
              title: Text(labels.favorited_tag),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Leader.pushWithScaffold(context, BookTagPage()),
            ),
            ListTile(
              leading: const Icon(Icons.block_outlined),
              title: Text(labels.shielding_settings),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Leader.push(context, ShieldPage()),
            ),
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: Text(labels.task_progress),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Leader.push(context, JobPage()),
            ),
            if (Platform.isAndroid) ...[
              GallerySection(title: labels.translationGroup),
              ListTile(
                leading: const Icon(Icons.translate_outlined),
                title: Text(labels.readerTranslation),
                subtitle: Text(labels.readerTranslationHint),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    Leader.push(context, const TranslationSettingsPage()),
              ),
            ],
            GallerySection(title: labels.dataGroup),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: Text(labels.app_data),
              subtitle: Text(labels.dataGroupHint),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Leader.push(context, const DataExportPage()),
            ),
            GallerySection(title: labels.about),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(labels.about),
              trailing: effectiveHasNewVersion
                  ? NewVersionChip()
                  : const Icon(Icons.chevron_right),
              onTap: () => Leader.push(
                context,
                AboutPage(newVersion: effectiveHasNewVersion),
              ),
            ),
            if (_needBoardSection)
              ListTile(
                leading: const Icon(Icons.article_outlined),
                title: Text(labels.bulletin_board),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    Leader.push(context, BoardPage(boardList: _boardList)),
              ),
            if (accountStore.now != null)
              ListTile(
                leading: const Icon(Icons.logout),
                iconColor: Theme.of(context).colorScheme.error,
                textColor: Theme.of(context).colorScheme.error,
                title: Text(labels.logout),
                onTap: () => _showLogoutDialog(context),
              )
            else
              ListTile(
                leading: const Icon(Icons.login),
                title: Text(labels.login),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Leader.push(context, LoginPage()),
              ),
          ],
        ),
      ),
    );
  }

  Widget _accountTile(BuildContext context, AccountPersist account) {
    final email = account.mailAddress;
    return ListTile(
      leading: PainterAvatar(
        url: account.userImage,
        id: int.tryParse(account.userId) ?? 0,
      ),
      title: Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ID ${account.userId}'),
          if (email.isNotEmpty)
            Row(
              children: [
                Flexible(
                  child: Text(
                    hideEmail ? account.hiddenEmail() : email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => hideEmail = !hideEmail),
                  child: Text(
                    hideEmail ? I18n.of(context).reveal : I18n.of(context).hide,
                  ),
                ),
              ],
            ),
        ],
      ),
      trailing: const Icon(Icons.swap_horiz),
      onTap: () => Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute(builder: (_) => AccountSelectPage())),
    );
  }

  Future<void> _showLogoutDialog(BuildContext context) async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(I18n.of(context).logout),
        actions: <Widget>[
          TextButton(
            child: Text(I18n.of(context).cancel),
            onPressed: () => Navigator.of(context).pop('CANCEL'),
          ),
          TextButton(
            child: Text(I18n.of(context).ok),
            onPressed: () => Navigator.of(context).pop('OK'),
          ),
        ],
      ),
    );
    if (result == 'OK' && mounted) {
      await ref.read(accountStoreProvider.notifier).deleteAll();
    }
  }

  Future<void> cleanGlanceData() async {
    final provider = GlanceIllustPersistProvider();
    await provider.open();
    await provider.deleteAll();
    await provider.close();
  }

  Future<void> fetchBoard() async {
    try {
      if (BoardInfo.boardDataLoaded) {
        if (!mounted) return;
        setState(() {
          _boardList = BoardInfo.boardList;
          _needBoardSection = _boardList.isNotEmpty;
        });
        return;
      }
      final list = await BoardInfo.load();
      if (!mounted) return;
      setState(() {
        BoardInfo.boardDataLoaded = true;
        _boardList = list;
        _needBoardSection = _boardList.isNotEmpty;
      });
    } catch (_) {
      // Settings must remain usable when the optional bulletin is unavailable.
    }
  }
}
