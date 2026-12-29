import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/translation/translation_service.dart';

/// A deliberately explicit cache destination. It always asks for scope and
/// confirmation before clearing anything.
class AppCachePage extends StatefulWidget {
  const AppCachePage({super.key});

  @override
  State<AppCachePage> createState() => _AppCachePageState();
}

class _AppCachePageState extends State<AppCachePage> {
  bool _clearing = false;

  Future<void> _showClearDialog() async {
    var images = true;
    var translations = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(I18n.of(context).clear_all_cache),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('浏览图片'),
                value: images,
                onChanged: (value) => update(() => images = value ?? false),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('小说和漫画译文'),
                subtitle: const Text('再次翻译可能消耗额度'),
                value: translations,
                onChanged: (value) =>
                    update(() => translations = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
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
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      if (images) {
        await PixivCacheManager.instance.emptyCache();
        PaintingBinding.instance.imageCache.clear();
      }
      if (translations) {
        await TranslationService.instance.clearCachedTranslations();
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(I18n.of(context).successed)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(I18n.of(context).failed)));
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(I18n.of(context).app_data)),
    body: ListView(
      padding: const EdgeInsets.only(bottom: Gallery.gutter),
      children: [
        const GallerySection(title: '缓存'),
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: Text(I18n.of(context).clear_all_cache),
          subtitle: const Text('浏览图片和本地译文'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _clearing ? null : _showClearDialog,
        ),
        if (_clearing) const LinearProgressIndicator(minHeight: 2),
      ],
    ),
  );
}
