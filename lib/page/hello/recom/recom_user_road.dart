import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/hello/recom/recom_user_page.dart';
import 'package:pixez/page/hello/recom/recom_user_store.dart';

class RecomUserRoad extends ConsumerWidget {
  const RecomUserRoad({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(recomUserStoreProvider.select((s) => s.users));
    final label = I18n.of(context).painter;
    void open() =>
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const RecomUserPage()));
    if (users.isEmpty)
      return IconButton(
        tooltip: label,
        onPressed: open,
        icon: const Icon(Icons.people_outline_rounded),
      );
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: Gallery.radius,
        onTap: open,
        child: SizedBox(
          width: (16.0 + users.length * 32).clamp(Gallery.touch, 112.0),
          height: Gallery.touch,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            itemCount: users.length,
            separatorBuilder: (_, _) => const SizedBox(width: 4),
            itemBuilder: (_, i) => Center(
              child: CircleAvatar(
                radius: 14,
                backgroundImage: PixivProvider.url(
                  users[i].user.profileImageUrls.medium,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
