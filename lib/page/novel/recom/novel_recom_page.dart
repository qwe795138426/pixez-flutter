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

import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/exts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/novel/history/novel_history_page.dart';
import 'package:pixez/page/novel/new/novel_new_page.dart';
import 'package:pixez/page/novel/rank/novel_rank_page.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/component/novel_bookmark_button.dart';
import 'package:pixez/page/novel/component/novel_lighting_store.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';

class NovelRecomPage extends ConsumerStatefulWidget {
  const NovelRecomPage({super.key, this.scrollController});
  final ScrollController? scrollController;
  @override
  _NovelRecomPageState createState() => _NovelRecomPageState();
}

class _NovelRecomPageState extends ConsumerState<NovelRecomPage>
    with AutomaticKeepAliveClientMixin {
  late final String _tag = '${identityHashCode(this)}';
  late EasyRefreshController _easyRefreshController;
  bool _initialLoad = true;

  @override
  void initState() {
    _easyRefreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    super.initState();
    Future.microtask(() async {
      if (!mounted) return;
      await ref
          .read(novelLightingStoreProvider(_tag).notifier)
          .bind(
            () => apiClient.getNovelRecommended(),
            controller: _easyRefreshController,
          );
      if (mounted) setState(() => _initialLoad = false);
    });
  }

  @override
  void dispose() {
    _easyRefreshController.dispose();
    super.dispose();
  }

  Widget _buildFirstRow(BuildContext context) {
    final strings = I18n.of(context);
    return GallerySection(
      title: strings.recommend,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: strings.rank,
            icon: const Icon(Icons.leaderboard_outlined),
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => NovelRankPage())),
          ),
          IconButton(
            tooltip: strings.news,
            icon: const Icon(Icons.dynamic_feed_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => Scaffold(body: NovelNewPage())),
            ),
          ),
          IconButton(
            tooltip: strings.history_record,
            icon: const Icon(Icons.history),
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => NovelHistory())),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(novelLightingStoreProvider(_tag));
    ref.watch(muteStoreProvider);
    final novels = state.novels.where((n) => !n.hateByUser()).toList();
    return EasyRefresh.builder(
      header: PixezDefault.header(context),
      footer: PixezDefault.footer(context),
      onRefresh: () =>
          ref.read(novelLightingStoreProvider(_tag).notifier).fetch(),
      onLoad: () => ref.read(novelLightingStoreProvider(_tag).notifier).next(),
      controller: _easyRefreshController,
      callRefreshOverOffset: 10,
      childBuilder: (context, physics) {
        return CustomScrollView(
          physics: physics,
          controller: widget.scrollController,
          slivers: [
            SliverToBoxAdapter(child: _buildFirstRow(context)),
            if (novels.isNotEmpty)
              SliverList.builder(
                itemCount: novels.length,
                itemBuilder: (_, i) => _buildItem(context, novels[i]),
              )
            else
              SliverFillRemaining(
                hasScrollBody: false,
                child: _initialLoad
                    ? const ContentLoading()
                    : ContentFeedback(
                        onRetry: state.errorMessage == null
                            ? null
                            : () => ref
                                  .read(
                                    novelLightingStoreProvider(_tag).notifier,
                                  )
                                  .fetch(),
                      ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
            ),
          ],
        );
      },
    );
  }

  Widget _buildItem(BuildContext context, Novel novel) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: () {
        HapticUtil.selectionClick();
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            builder: (_) => NovelViewerPage(id: novel.id, novel: novel),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gallery.gutter, 12, 8, 0),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: Gallery.radius,
                  child: SizedBox(
                    width: 64,
                    height: 88,
                    child: PixivImage(
                      novel.imageUrls.medium,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        novel.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                      InkWell(
                        onTap: () =>
                            Navigator.of(context, rootNavigator: true).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    NovelUsersPage(id: novel.user.id),
                              ),
                            ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: Gallery.touch,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              novel.user.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          for (final (icon, value) in [
                            (Icons.subject_rounded, novel.textLength),
                            (
                              Icons.favorite_outline_rounded,
                              novel.totalBookmarks,
                            ),
                          ])
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 16, color: muted),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text('$value', style: text.bodySmall),
                                ),
                              ],
                            ),
                        ],
                      ),
                      if (novel.tags.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            novel.tags.map((tag) => '#${tag.name}').join('  '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
                NovelBookmarkButton(novel: novel),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(),
          ],
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
