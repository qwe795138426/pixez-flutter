import 'package:bot_toast/bot_toast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/page/history/history_store.dart';
import 'package:pixez/page/novel/history/novel_history_store.dart';
import 'package:pixez/store/book_tag_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/tag_history_store.dart';
import 'package:pixez/translation/translation_service.dart';
import 'package:pixez/page/hello/setting/settings_list.dart';

class DataExportPage extends ConsumerWidget {
  const DataExportPage({super.key, this.target});
  final String? target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: Text(I18n.of(context).app_data)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: Gallery.gutter),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const GallerySection(title: '导入与导出'),
            _buildAppDataList(context, ref),
            const SizedBox(height: Gallery.gutter),
            const GallerySection(title: '缓存'),
            _row(
              I18n.of(context).clear_all_cache,
              _actionRow(
                context,
                title: I18n.of(context).clear_all_cache,
                subtitle: '浏览图片和本地译文',
                icon: Icons.cleaning_services_outlined,
                onTap: () => _showClearCacheDialog(context),
                destructive: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppDataList(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        _buildAppDataListTile(
          context,
          ref,
          I18n.of(context).search_history,
          Icons.search,
          () async {
            try {
              await ref
                  .read(tagHistoryStoreProvider.notifier)
                  .exportData(context);
            } catch (_) {}
          },
          () async {
            try {
              await ref.read(tagHistoryStoreProvider.notifier).importData();
            } catch (error) {
              BotToast.showText(text: error.toString());
            }
          },
        ),
        _buildAppDataListTile(
          context,
          ref,
          I18n.of(context).bookmark_tag,
          Icons.star_outline,
          () async {
            try {
              await ref.read(bookTagStoreProvider.notifier).exportData(context);
            } catch (_) {}
          },
          () async {
            try {
              await ref.read(bookTagStoreProvider.notifier).importData();
            } catch (error) {
              BotToast.showText(text: error.toString());
            }
          },
        ),
        _buildAppDataListTile(
          context,
          ref,
          I18n.of(context).illust_history,
          Icons.photo_library_outlined,
          () async {
            try {
              await ref.read(historyProvider.notifier).fetch();
              await ref.read(historyProvider.notifier).exportData(context);
            } catch (_) {}
          },
          () async {
            try {
              await ref.read(historyProvider.notifier).fetch();
              await ref.read(historyProvider.notifier).importData();
            } catch (error) {
              BotToast.showText(text: error.toString());
            }
          },
        ),
        _buildAppDataListTile(
          context,
          ref,
          I18n.of(context).novel_history,
          Icons.menu_book_outlined,
          () async {
            try {
              await ref.read(novelHistoryStoreProvider.notifier).fetch();
              await ref
                  .read(novelHistoryStoreProvider.notifier)
                  .exportData(context);
            } catch (_) {}
          },
          () async {
            try {
              await ref.read(novelHistoryStoreProvider.notifier).fetch();
              await ref.read(novelHistoryStoreProvider.notifier).importData();
            } catch (error) {
              BotToast.showText(text: error.toString());
            }
          },
        ),
        _buildAppDataListTile(
          context,
          ref,
          I18n.of(context).mute_data,
          Icons.block_outlined,
          () async {
            try {
              await ref.read(muteStoreProvider.notifier).export(context);
            } catch (_) {}
          },
          () async {
            try {
              await ref.read(muteStoreProvider.notifier).importFile();
            } catch (error) {
              BotToast.showText(text: error.toString());
            }
          },
        ),
      ],
    );
  }

  Widget _buildAppDataListTile(
    BuildContext context,
    WidgetRef ref,
    String title,
    IconData icon,
    Future<void> Function() onExport,
    Future<void> Function() onImport,
  ) => _row(
    title,
    Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon),
          const SizedBox(width: 12),
          Expanded(child: Text(title)),
          const SizedBox(width: 4),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: onImport,
                child: Text(I18n.of(context).import_title),
              ),
              TextButton(
                onPressed: onExport,
                child: Text(I18n.of(context).export),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _actionRow(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
    bool destructive = false,
  }) => ListTile(
    leading: Icon(
      icon,
      color: destructive ? Theme.of(context).colorScheme.error : null,
    ),
    title: Text(
      title,
      style: destructive
          ? TextStyle(color: Theme.of(context).colorScheme.error)
          : null,
    ),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );

  Widget _row(String label, Widget child) {
    final keyed = KeyedSubtree(key: ValueKey(label), child: child);
    return target == label ? SettingHighlight(child: keyed) : keyed;
  }

  Future<void> _showClearCacheDialog(BuildContext context) async {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    var images = true;
    var translations = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(zh ? '清理缓存' : 'Clear cache'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(zh ? '浏览图片' : 'Viewed images'),
                value: images,
                onChanged: (value) => update(() => images = value ?? false),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(zh ? '小说和漫画译文' : 'Translations'),
                subtitle: Text(
                  zh ? '再次翻译可能消耗额度' : 'Translating again may use quota',
                ),
                value: translations,
                onChanged: (value) =>
                    update(() => translations = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(I18n.of(context).cancel),
            ),
            FilledButton(
              onPressed: images || translations
                  ? () => Navigator.pop(dialog, true)
                  : null,
              child: Text(I18n.of(context).ok),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      if (images) {
        await PixivCacheManager.instance.emptyCache();
        PaintingBinding.instance.imageCache.clear();
      }
      if (translations) {
        await TranslationService.instance.clearCachedTranslations();
      }
      if (context.mounted) BotToast.showText(text: I18n.of(context).successed);
    } catch (_) {
      if (context.mounted) BotToast.showText(text: I18n.of(context).failed);
    }
  }
}
