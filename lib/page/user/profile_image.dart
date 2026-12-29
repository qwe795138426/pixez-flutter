import 'package:bot_toast/bot_toast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/document_plugin.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/store/save_store.dart';

class ProfileBackground extends StatelessWidget {
  const ProfileBackground({super.key, required this.url, required this.userId});
  final String url;
  final int userId;

  @override
  Widget build(BuildContext context) => InkWell(
    onLongPress: () => _preview(context, url, I18n.of(context).save, () async {
      final bytes = await PixivProvider.bytes(url);
      if (await DocumentPlugin.save(bytes, '${userId}_bg.jpg') == false) {
        throw StateError('Background save failed');
      }
    }),
    child: PixivImage(url),
  );
}

Future<void> previewAvatar(BuildContext context, User user, SaveStore store) {
  final url = user.profileImageUrls.medium;
  return _preview(context, url, I18n.of(context).save_painter_avatar, () async {
    final name = user.name.toLegal();
    final path = Uri.tryParse(url)?.path ?? '';
    final extension = path.split('/').last.split('.');
    final suffix = extension.length > 1 && extension.last.isNotEmpty
        ? extension.last
        : 'jpg';
    final bytes = await PixivProvider.bytes(url);
    await store.saveToGalleryWithUser(
      bytes,
      name,
      user.id,
      0,
      '${name}_${user.id}.$suffix',
    );
  });
}

Future<void> _preview(
  BuildContext context,
  String url,
  String title,
  Future<void> Function() save,
) async {
  final strings = I18n.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: PixivImage(url, fit: BoxFit.cover),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(strings.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(strings.ok),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  try {
    await save();
    BotToast.showText(text: strings.saved);
  } catch (_) {
    BotToast.showText(text: strings.failed);
  }
}
