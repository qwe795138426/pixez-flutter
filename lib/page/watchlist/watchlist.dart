import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/gallery.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/watchlist_manga_model.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/series/illust_series_page.dart';
import 'package:pixez/page/watchlist/watchlist_notifier.dart';

class WatchlistPage extends ConsumerStatefulWidget {
  const WatchlistPage({super.key, this.scrollController});
  final ScrollController? scrollController;

  @override
  ConsumerState<WatchlistPage> createState() => _State();
}

class _State extends ConsumerState<WatchlistPage> {
  bool _started = false;
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      _started = true;
      ref.read(watchlistStoreProvider.notifier).fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(watchlistStoreProvider.notifier);
    final state = ref.watch(watchlistStoreProvider);
    final mangaSeries = state.mangaSeries;
    return EasyRefresh.builder(
      controller: store.controller,
      header: PixezDefault.header(context),
      footer: PixezDefault.footer(context),
      onRefresh: store.fetch,
      onLoad: store.loadMore,
      childBuilder: (context, physics) {
        return CustomScrollView(
          controller: widget.scrollController,
          physics: physics,
          slivers: [
            if (mangaSeries.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: !_started || state.isLoading
                    ? const ContentLoading()
                    : ContentFeedback(
                        onRetry: state.errorMessage == null
                            ? null
                            : store.fetch,
                      ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  return MangaSeriesItem(data: mangaSeries[index]);
                }, childCount: mangaSeries.length),
              ),
          ],
        );
      },
    );
  }
}

class MangaSeriesItem extends StatelessWidget {
  final MangaSeriesModel data;
  const MangaSeriesItem({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => Leader.push(context, IllustSeriesPage(id: data.id)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Gallery.gutter,
          12,
          Gallery.gutter,
          0,
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: Gallery.radius,
                  child: SizedBox(
                    width: 76,
                    height: 100,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (data.url case final url? when url.isNotEmpty)
                          PixivImage(url, fit: BoxFit.cover)
                        else
                          ColoredBox(
                            color: theme.colorScheme.surfaceContainer,
                            child: const Icon(
                              Icons.collections_bookmark_outlined,
                            ),
                          ),
                        PositionedDirectional(
                          top: 4,
                          end: 4,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.all(
                                Radius.circular(6),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              child: Text(
                                '×${data.publishedContentCount}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(data.title, style: theme.textTheme.titleMedium),
                      if (data.user?.name case final name?)
                        Text(name, style: theme.textTheme.bodyMedium),
                      if (data.lastPublishedContentDatetime case final date?)
                        Text(
                          date.toShortTime(),
                          style: theme.textTheme.bodySmall,
                        ),
                      TextButton.icon(
                        onPressed: () => Leader.push(
                          context,
                          IllustLightingPage(id: data.latestContentId),
                        ),
                        icon: const Icon(Icons.auto_stories_outlined, size: 18),
                        label: Text(I18n.of(context).view_latest),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(),
          ],
        ),
      ),
    );
  }
}
