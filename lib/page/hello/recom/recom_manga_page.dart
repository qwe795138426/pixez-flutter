import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/lighting/feed_filter.dart';
import 'package:pixez/lighting/gallery_columns.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

class RecomMangaPage extends ConsumerStatefulWidget {
  const RecomMangaPage({super.key, this.scrollController});
  final ScrollController? scrollController;
  @override
  ConsumerState<RecomMangaPage> createState() => _RecomMangaPageState();
}

class _RecomMangaPageState extends ConsumerState<RecomMangaPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  late final _tag = '${identityHashCode(this)}';
  final _refresh = EasyRefreshController(
    controlFinishLoad: true,
    controlFinishRefresh: true,
  );
  final _filter = FeedFilter();
  bool _started = false;
  LightingStore get _store => ref.read(lightingStoreProvider(_tag).notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      _started = true;
      _store.easyRefreshController = _refresh;
      _store.bind(ApiSource(futureGet: () => apiClient.getMangaRecommend()));
    });
  }

  @override
  void dispose() {
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(lightingStoreProvider(_tag));
    final works = _filter.visible(ref, state.iStores);
    final settings = ref.watch(userSettingProvider);
    return LayoutBuilder(
      builder: (context, box) => EasyRefresh.builder(
        controller: _refresh,
        header: PixezDefault.header(context),
        footer: PixezDefault.footer(context, preload: true),
        onLoad: () => _store.fetchNext(),
        onRefresh: () => _store.fetch(),
        childBuilder: (context, physics) => CustomScrollView(
          physics: physics,
          controller: widget.scrollController,
          scrollCacheExtent: ScrollCacheExtent.pixels(
            PixezDefault.feedExtent(context),
          ),
          slivers: [
            if (works.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: !_started || state.refreshing
                    ? const ContentLoading()
                    : ContentFeedback(
                        onRetry: state.errorMessage == null
                            ? null
                            : () => _store.fetch(),
                      ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  MediaQuery.paddingOf(context).bottom + Gallery.gap,
                ),
                sliver: SliverWaterfallFlow(
                  gridDelegate:
                      SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
                        crossAxisCount: galleryColumns(
                          settings,
                          MediaQuery.orientationOf(context),
                          box.maxWidth - 24,
                        ),
                      ),
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => IllustCard(
                      illusts: works[i],
                      illustsList: works,
                      lightingStoreTag: _tag,
                    ),
                    childCount: works.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
