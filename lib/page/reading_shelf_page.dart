import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/zoom/photo_zoom_page.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:pixez/translation/translation_cache_dialog.dart';
import 'package:pixez/translation/translation_service.dart';

class ReadingShelfPage extends ConsumerWidget {
  const ReadingShelfPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shelf = ReadingShelf(
      ref.watch(accountStoreProvider.select((s) => s.now?.userId)),
    );
    return _Shelf(key: ValueKey(shelf.user), shelf: shelf);
  }
}

class _Shelf extends ConsumerStatefulWidget {
  const _Shelf({required super.key, required this.shelf});
  final ReadingShelf shelf;

  @override
  ConsumerState<_Shelf> createState() => _ShelfState();
}

class _ShelfState extends ConsumerState<_Shelf> {
  ReadingShelf get shelf => widget.shelf;
  bool get current =>
      mounted && ref.read(accountStoreProvider).now?.userId == shelf.user;
  final search = TextEditingController();
  bool? manga;
  bool unfinished = false;
  bool managing = false;
  bool removing = false;
  final selected = <(bool, int)>{};

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void toggle(ReadingEntry item) => setState(() {
    managing = true;
    if (!selected.add(item.key)) selected.remove(item.key);
  });

  void filter(VoidCallback change) => setState(() {
    change();
    selected.clear();
  });

  Future<void> remove(Set<(bool, int)> keys) async {
    if (removing || keys.isEmpty || !current) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('移除 ${keys.length} 条记录？'),
        content: const Text('仅从当前账号的继续阅读中移除，不影响收藏和小说书签。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !current) return;
    setState(() => removing = true);
    try {
      await shelf.removeAll(keys);
    } catch (_) {
      if (current)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('移除失败，请重试')));
    } finally {
      if (mounted)
        setState(() {
          entries = shelf.read();
          removing = managing = false;
          selected.clear();
        });
    }
  }

  late List<ReadingEntry> entries = shelf.read();
  ReadingEntry? opening;

  Future<void> open(ReadingEntry item) async {
    if (!current || opening != null || managing || removing) return;
    // A snackbar retry can outlive a removal or a newer reading position.
    final latest = entries.where((entry) => entry.key == item.key).firstOrNull;
    if (latest == null) return;
    item = latest;
    setState(() => opening = item);
    try {
      final Widget reader;
      if (item.manga) {
        final response = await apiClient.getIllustDetail(item.id);
        final art = Illusts.fromJson(response.data['illust']);
        if (art.id != item.id ||
            art.type != 'manga' ||
            (art.pageCount == 1 &&
                art.metaSinglePage?.originalImageUrl == null) ||
            art.metaPages.any((p) => p.imageUrls == null) ||
            art.pageCount < 1 ||
            (art.pageCount > 1 && art.metaPages.length != art.pageCount))
          throw const FormatException();
        reader = PhotoZoomPage(
          illusts: art,
          index: item.page.clamp(0, art.pageCount - 1),
        );
      } else {
        reader = NovelViewerPage(id: item.id, resumeOffset: item.offset);
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent != true || !current)
        return;
      final owner = shelf.user;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Consumer(
            builder: (context, ref, _) {
              final user = ref.watch(
                accountStoreProvider.select((s) => s.now?.userId),
              );
              return user == owner
                  ? reader
                  : Scaffold(
                      appBar: AppBar(),
                      body: const ContentFeedback(message: '账号已切换，请重新打开'),
                    );
            },
          ),
        ),
      );
    } catch (_) {
      if (current)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('暂时无法打开作品'),
            action: SnackBarAction(label: '重试', onPressed: () => open(item)),
          ),
        );
    } finally {
      if (mounted)
        setState(() {
          opening = null;
          entries = shelf.read();
        });
    }
  }

  String when(int time) {
    final date = DateTime.fromMillisecondsSinceEpoch(time);
    final elapsed = DateTime.now().difference(date);
    if (elapsed.inMinutes < 1) return '刚刚';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} 分钟前';
    if (elapsed.inDays < 1) return '${elapsed.inHours} 小时前';
    return '${date.year}/${date.month}/${date.day}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = search.text.trim().toLowerCase();
    final visible = entries
        .where(
          (item) =>
              (manga == null || item.manga == manga) &&
              (!unfinished || item.progress < 1) &&
              (item.title.toLowerCase().contains(query) ||
                  item.id.toString().contains(query)),
        )
        .toList();
    final all =
        visible.isNotEmpty &&
        visible.every((item) => selected.contains(item.key));
    return Scaffold(
      appBar: AppBar(
        title: Text(managing ? '已选 ${selected.length}' : '继续阅读'),
        actions: [
          if (!managing && shelf.user != null)
            IconButton(
              tooltip: '翻译缓存',
              icon: const Icon(Icons.translate),
              onPressed: () =>
                  showTranslationCache(context, TranslationService.instance),
            ),
          if (managing) ...[
            IconButton(
              tooltip: all ? '取消全选当前结果' : '全选当前结果',
              icon: const Icon(Icons.select_all),
              onPressed: removing || visible.isEmpty
                  ? null
                  : () => setState(() {
                      final keys = visible.map((item) => item.key);
                      if (all) {
                        selected.removeAll(keys);
                      } else {
                        selected.addAll(keys);
                      }
                    }),
            ),
            IconButton(
              tooltip: '移除所选',
              icon: const Icon(Icons.delete_outline),
              onPressed: removing || selected.isEmpty
                  ? null
                  : () => remove({...selected}),
            ),
          ],
          if (entries.isNotEmpty)
            TextButton(
              onPressed: opening != null || removing
                  ? null
                  : () => setState(() {
                      managing = !managing;
                      selected.clear();
                    }),
              child: Text(managing ? '完成' : '管理'),
            ),
        ],
      ),
      body: SafeArea(
        child: entries.isEmpty
            ? const ContentFeedback(message: '暂无阅读记录')
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: TextField(
                      controller: search,
                      decoration: InputDecoration(
                        hintText: '查找标题或作品 ID',
                        filled: true,
                        fillColor: theme.colorScheme.surfaceContainerLow,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清空查找',
                                icon: const Icon(Icons.clear),
                                onPressed: () => filter(search.clear),
                              ),
                      ),
                      onChanged: (_) => setState(selected.clear),
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        for (final type in <bool?>[null, false, true])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                type == null
                                    ? '全部'
                                    : type
                                    ? '漫画'
                                    : '小说',
                              ),
                              selected: type == manga,
                              onSelected: (_) => filter(() => manga = type),
                            ),
                          ),
                        FilterChip(
                          label: const Text('未读完'),
                          selected: unfinished,
                          onSelected: (value) =>
                              filter(() => unfinished = value),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: visible.isEmpty
                        ? ContentFeedback(
                            message: '没有符合条件的阅读记录',
                            actionLabel: '重置筛选',
                            onAction: () => filter(() {
                              search.clear();
                              manga = null;
                              unfinished = false;
                            }),
                          )
                        : ListView.builder(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            itemCount: visible.length,
                            itemBuilder: (context, index) {
                              final item = visible[index];
                              final progress = item.manga
                                  ? '漫画 · ${item.page + 1}/${item.pages} 页'
                                  : '小说 · ${(item.progress * 100).round()}%';
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (index == 0)
                                    GallerySection(
                                      title:
                                          query.isEmpty &&
                                              manga == null &&
                                              !unfinished
                                          ? '最近阅读'
                                          : '筛选结果',
                                      trailing: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                        child: Text(
                                          '${visible.length}',
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                    ),
                                  if (index == 1 &&
                                      query.isEmpty &&
                                      manga == null &&
                                      !unfinished)
                                    const GallerySection(title: '更早'),
                                  InkWell(
                                    onTap: opening != null || removing
                                        ? null
                                        : managing
                                        ? () => toggle(item)
                                        : () => open(item),
                                    onLongPress: opening != null || removing
                                        ? null
                                        : () => toggle(item),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        12,
                                        8,
                                        12,
                                      ),
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            child: SizedBox(
                                              width: 64,
                                              height: 86,
                                              child: item.cover.isEmpty
                                                  ? const Icon(
                                                      Icons.menu_book_outlined,
                                                    )
                                                  : PixivImage(
                                                      item.cover,
                                                      fit: BoxFit.cover,
                                                      fade: false,
                                                    ),
                                            ),
                                          ),
                                          const SizedBox(width: 14),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.title,
                                                  style: theme
                                                      .textTheme
                                                      .titleMedium,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  progress,
                                                  style:
                                                      theme.textTheme.bodySmall,
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  when(item.time),
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                                const SizedBox(height: 12),
                                                LinearProgressIndicator(
                                                  value: item.progress,
                                                  minHeight: 3,
                                                  borderRadius:
                                                      BorderRadius.circular(2),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (managing)
                                            Checkbox(
                                              value: selected.contains(
                                                item.key,
                                              ),
                                              onChanged: removing
                                                  ? null
                                                  : (_) => toggle(item),
                                            )
                                          else if (opening == item)
                                            const Padding(
                                              padding: EdgeInsets.all(14),
                                              child: SizedBox.square(
                                                dimension: 20,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              ),
                                            )
                                          else
                                            IconButton(
                                              tooltip: '从继续阅读中移除',
                                              icon: const Icon(
                                                Icons.remove_circle_outline,
                                                size: 20,
                                              ),
                                              onPressed:
                                                  opening != null || removing
                                                  ? null
                                                  : () => remove({item.key}),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (index > 0)
                                    const Divider(
                                      height: 1,
                                      indent: 94,
                                      endIndent: 16,
                                    ),
                                ],
                              );
                            },
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}
