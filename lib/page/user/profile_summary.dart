import 'package:pixez/component/gallery.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/page/follow/follow_list.dart';
import 'package:pixez/page/reading_shelf_page.dart';

class ProfileSummary extends StatelessWidget {
  const ProfileSummary({
    super.key,
    required this.detail,
    required this.novel,
    required this.onSwitch,
    required this.onBookmarks,
  });
  final UserDetail detail;
  final bool novel;
  final VoidCallback onSwitch;
  final VoidCallback onBookmarks;

  @override
  Widget build(BuildContext context) {
    final t = I18n.of(context);
    final profile = detail.profile;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                detail.user.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            SelectableText(
              'ID ${detail.user.id}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Text(
          '${t.illust} ${profile.total_illusts}  ·  ${t.manga} ${profile.total_manga}  ·  ${t.novel} ${profile.total_novels}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: Gallery.gap / 2),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.people_outline, size: 18),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => Scaffold(
                      appBar: AppBar(title: Text(t.followed)),
                      body: FollowList(id: detail.user.id, isNovel: novel),
                    ),
                  ),
                ),
                label: Text('${t.follow} ${profile.total_follow_users}'),
              ),
              const SizedBox(width: Gallery.gap),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.bookmark_border, size: 18),
                onPressed: onBookmarks,
                label: Text(
                  novel
                      ? t.bookmark
                      : '${t.public} ${t.bookmark} ${profile.total_illust_bookmarks_public}',
                ),
              ),
              const SizedBox(width: Gallery.gap),
              OutlinedButton.icon(
                icon: Icon(
                  novel ? Icons.image_outlined : Icons.auto_stories_outlined,
                  size: 18,
                ),
                onPressed: onSwitch,
                label: Text(novel ? t.illust_page : t.novel_page),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ContinueReadingButton extends StatelessWidget {
  const ContinueReadingButton({super.key});
  @override
  Widget build(BuildContext context) => FilledButton.tonalIcon(
    icon: const Icon(Icons.menu_book_outlined),
    label: const Text('继续阅读'),
    onPressed: () =>
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const ReadingShelfPage())),
  );
}
