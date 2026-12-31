import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/about/about_page.dart';
import 'package:pixez/page/account/edit/account_edit_page.dart';
import 'package:pixez/page/account/select/account_select_page.dart';
import 'package:pixez/page/hello/setting/copy_text_page.dart';
import 'package:pixez/page/hello/setting/data_export_page.dart';
import 'package:pixez/page/hello/setting/setting_quality_page.dart';
import 'package:pixez/page/hello/setting/translation_settings_page.dart';
import 'package:pixez/page/network/network_page.dart';
import 'package:pixez/page/platform/platform_page.dart';
import 'package:pixez/page/shield/shield_page.dart';
import 'package:pixez/page/task/job_page.dart';
import 'package:pixez/page/theme/theme_page.dart';

class SettingSearchPage extends StatefulWidget {
  const SettingSearchPage({
    super.key,
    required this.signedIn,
    required this.newVersion,
  });

  final bool signedIn;
  final bool newVersion;

  @override
  State<SettingSearchPage> createState() => _SettingSearchPageState();
}

typedef _SearchEntry = ({
  String label,
  String group,
  String aliases,
  WidgetBuilder build,
});

class _SettingSearchPageState extends State<SettingSearchPage> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = I18n.of(context);
    final rawQuery = _query.text.trim().toLowerCase();
    final terms = rawQuery.isEmpty
        ? const <String>[]
        : rawQuery.split(RegExp(r'\s+'));
    final entries = <_SearchEntry>[];

    void add(
      String label,
      WidgetBuilder build, {
      String aliases = '',
      String? group,
    }) {
      final section = group ?? t.setting;
      final text = '$label $section $aliases'.toLowerCase();
      if (terms.every(text.contains)) {
        entries.add((
          label: label,
          group: section,
          aliases: aliases,
          build: build,
        ));
      }
    }

    add(
      t.theme,
      (_) => ThemePage(),
      aliases: '颜色 外观 夜间 深色 AMOLED',
      group: t.appearanceGroup,
    );
    add(
      t.quality_setting,
      (_) => const SettingQualityPage(),
      aliases: '偏好 画质 显示 操作 隐私',
      group: t.readingGroup,
    );
    add(
      t.network,
      (_) => NetworkPage(automaticallyImplyLeading: true),
      aliases: '网络模式 代理 proxy DNS ECH',
      group: t.readingGroup,
    );
    add(
      t.share_info_format,
      (_) => CopyTextPage(),
      aliases: '复制 分享 文件名',
      group: t.readingGroup,
    );
    if (Platform.isAndroid ||
        Theme.of(context).platform == TargetPlatform.android)
      add(
        t.platform_special_setting,
        (_) => PlatformPage(),
        aliases: 'Android 系统',
        group: t.readingGroup,
      );
    add(
      t.shielding_settings,
      (_) => ShieldPage(),
      aliases: '屏蔽 黑名单',
      group: t.readingGroup,
    );
    add(
      t.task_progress,
      (_) => JobPage(),
      aliases: '下载任务',
      group: t.readingGroup,
    );
    if (widget.signedIn) {
      add(
        t.account_message,
        (_) => AccountEditPage(),
        aliases: '账号 账户 资料',
        group: t.account,
      );
      add(
        t.account_change,
        (_) => AccountSelectPage(),
        aliases: '账户 登录 用户',
        group: t.account,
      );
    }
    add(
      t.about,
      (_) => AboutPage(newVersion: widget.newVersion),
      aliases: '版本 更新 公告',
      group: t.about,
    );

    final quality = <String, String>{
      'language': 'Language · 语言',
      'feed': t.feed_preview_quality,
      'illust': t.illustration_detail_page_quality,
      'manga': t.manga_detail_page_quality,
      'zoom': t.large_preview_zoom_quality,
      'welcome': t.welcome_page,
      'layout': t.layout_mode,
      'portrait': '${t.crosscount} · ${t.portraitMode}',
      'landscape': '${t.crosscount} · ${t.landscapeMode}',
      'related-columns': t.related_image_columns,
      'downloads': t.max_download_task_running_count,
      'widget': t.appwidget_recommend_type,
      'screen': t.special_shaped_screen,
      'confirm': t.long_press_save_confirm,
      'adult': t.adultFilter,
      'back': t.return_again_to_exit,
      'swipe': t.swipe_to_switch_artworks,
      if (Platform.isAndroid || Platform.isIOS) ...{
        'haptic': t.haptic_feedback,
        'privacy': Platform.isIOS ? t.recent_screen_mask : t.secure_window,
      },
      if (!Platform.isIOS) 'sauce': t.open_saucenao_using_webview,
      'skip': t.illust_detail_save_skip_confirm,
      'ai': t.show_feed_ai_badge,
      if (!Constants.isGooglePlay && !Platform.isIOS)
        'update': t.ignore_current_version_update,
      'follow': t.follow_after_star,
      'private': t.private_like_by_default,
      'download': t.automatically_download_when_bookmarking,
      'star': t.automatically_bookmark_when_downloading,
      'tags': t.automatically_tag_when_bookmarking,
    };
    for (final entry in quality.entries) {
      add(
        entry.value,
        (_) => SettingQualityPage(target: entry.key),
        aliases: switch (entry.key) {
          'adult' => 'R18 R-18',
          'manga' => '漫画画质',
          'illust' => '插画画质',
          'feed' => '预览画质',
          'private' => '私密收藏 非公开收藏',
          'zoom' => '大图 原图 画质',
          'layout' => 'V:H V:V H:H 横屏 竖屏',
          'related-columns' => '${t.about_picture} 相关推荐 相关图片 两列 二列 三列 2列 3列',
          _ => '',
        },
        group: t.quality_setting,
      );
    }

    final android =
        Platform.isAndroid ||
        Theme.of(context).platform == TargetPlatform.android;
    if (android) {
      add(
        t.readerTranslation,
        (_) => const TranslationSettingsPage(),
        aliases: '小说 漫画 翻译服务 API',
        group: t.translationGroup,
      );
      final translationEntries = {
        'novel-provider': (t.novelProvider, '服务商 provider 小牛 Azure DeepL'),
        'textKey': (t.textApiKey, '凭据 密钥 key'),
        'textApi': (t.novelApi, '接口 Pro Flash 旧版'),
        'textAppId': (t.textAppId, '凭据 小牛'),
        'azure-region': (t.azureRegion, 'Azure region japaneast'),
        'test': (t.testTextApi, '测试 连接'),
        'autoNovel': (t.autoNovelTranslation, '自动翻译 小说'),
        'appId': (t.imageAppId, '凭据 图片 漫画'),
        'imageKey': (t.imageKeyLabel, '凭据 图片 漫画 key'),
        'autoManga': (t.autoMangaTranslation, '自动翻译 漫画'),
        'clear-credentials': (t.removeCredentials, '删除 密钥 确认'),
        'cache': (t.translatedCache, '缓存 译文 清理'),
      };
      for (final entry in translationEntries.entries) {
        add(
          entry.value.$1,
          (_) => TranslationSettingsPage(target: entry.key),
          aliases: entry.value.$2,
          group: t.translationGroup,
        );
      }
    }

    add(
      t.app_data,
      (_) => const DataExportPage(),
      aliases: '导入 导出 本地数据',
      group: t.dataGroup,
    );
    for (final label in [
      t.search_history,
      t.bookmark_tag,
      t.illust_history,
      t.novel_history,
      t.mute_data,
      t.clear_all_cache,
    ]) {
      add(
        label,
        (_) => DataExportPage(target: label),
        aliases: label == t.clear_all_cache
            ? '图片 译文 清理缓存 清除 cache'
            : '${t.import_title} ${t.export} 导入 导出',
        group: t.app_data,
      );
    }

    void clear() {
      if (_query.text.isEmpty) return;
      setState(_query.clear);
    }

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          controller: _query,
          onChanged: (_) => setState(() {}),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: t.settingsSearch,
            border: InputBorder.none,
            suffixIcon: _query.text.isEmpty
                ? null
                : IconButton(
                    tooltip: t.clear,
                    icon: const Icon(Icons.clear),
                    onPressed: clear,
                  ),
          ),
        ),
      ),
      body: entries.isEmpty
          ? ContentFeedback(message: t.noMatchingSettings, onAction: clear)
          : ListView.separated(
              key: ValueKey(_query.text),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              itemCount: entries.length,
              separatorBuilder: (_, _) => const Divider(indent: 16),
              itemBuilder: (_, index) {
                final entry = entries[index];
                return ListTile(
                  key: ValueKey('setting-result-$index-${entry.label}'),
                  title: Text(entry.label),
                  subtitle: Text(entry.group),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    Navigator.of(context)
                        .push<void>(MaterialPageRoute(builder: entry.build));
                  },
                );
              },
            ),
    );
  }
}
