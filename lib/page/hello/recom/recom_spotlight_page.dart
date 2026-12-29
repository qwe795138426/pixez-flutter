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

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/gallery_tab_view.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/component/spotlight_card.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/feed_filter.dart';
import 'package:pixez/lighting/gallery_columns.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/hello/recom/recom_manga_page.dart';
import 'package:pixez/page/hello/recom/recom_user_road.dart';
import 'package:pixez/page/hello/recom/recom_user_store.dart';
import 'package:pixez/page/hello/recom/spotlight_store.dart';
import 'package:pixez/page/novel/recom/novel_recom_page.dart';
import 'package:pixez/page/reading_shelf_page.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/page/spotlight/spotlight_page.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

class RecomSpolightPage extends ConsumerStatefulWidget {
  const RecomSpolightPage({super.key});
  @override
  ConsumerState<RecomSpolightPage> createState() => _DiscoveryState();
}

class _DiscoveryState extends ConsumerState<RecomSpolightPage>
    with AutomaticKeepAliveClientMixin {
  static const key = 'discovery.tab';
  late final _initial = (Prefer.getInt(key) ?? 0).clamp(0, 2);
  final scroll = List.generate(3, (_) => ScrollController());
  TabController? _tabs;
  late final StreamSubscription<String> _top;
  int? _saved;

  @override
  void initState() {
    super.initState();
    _top = ref.read(topStoreProvider).topStream.listen((event) {
      final tabs = _tabs;
      if (event == '100' &&
          tabs != null &&
          TickerMode.valuesOf(context).enabled) {
        Gallery.scrollToStart(context, scroll[tabs.index]);
      }
    });
  }

  void _remember() {
    final tabs = _tabs!;
    if (tabs.indexIsChanging || _saved == tabs.index) return;
    _saved = tabs.index;
    Prefer.setInt(key, tabs.index);
  }

  @override
  void dispose() {
    _tabs?.removeListener(_remember);
    _top.cancel();
    for (final controller in scroll) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final strings = I18n.of(context);
    return DefaultTabController(
      length: 3,
      initialIndex: _initial,
      animationDuration: Gallery.motion(context, Gallery.turn),
      child: Builder(
        builder: (context) {
          final tabs = DefaultTabController.of(context);
          if (!identical(tabs, _tabs)) {
            _tabs?.removeListener(_remember);
            _tabs = tabs..addListener(_remember);
          }
          return SafeArea(
            bottom: false,
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final names = [
                      strings.illust,
                      strings.manga,
                      strings.novel,
                    ];
                    double cell = Gallery.touch;
                    for (final name in names) {
                      final painter = TextPainter(
                        text: TextSpan(
                          text: name,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                        maxLines: 1,
                      )..layout();
                      cell = math.max(cell, painter.width + 12);
                      painter.dispose();
                    }
                    final width = box.maxWidth - Gallery.gutter;
                    final group = cell * names.length;
                    final wrap =
                        group > math.min(width - Gallery.touch * 2, 384);
                    final categories = TabBar(
                      controller: tabs,
                      isScrollable: group > width,
                      tabAlignment: group > width
                          ? TabAlignment.start
                          : TabAlignment.fill,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      tabs: [for (final name in names) Tab(text: name)],
                    );
                    final actions = [
                      ValueListenableBuilder(
                        valueListenable: SearchScope.current,
                        builder: (context, scope, _) => IconButton(
                          tooltip:
                              '${strings.search} · ${scope.label(context)}',
                          icon: const Icon(Icons.search_rounded),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SearchSuggestionPage(),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: strings.galleryReadingShelf,
                        icon: const Icon(Icons.auto_stories_outlined),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const ReadingShelfPage(),
                          ),
                        ),
                      ),
                    ];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              if (wrap)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      start: 8,
                                    ),
                                    child: Text(
                                      strings.recommend,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                  ),
                                )
                              else
                                Expanded(
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 384,
                                      ),
                                      child: categories,
                                    ),
                                  ),
                                ),
                              ...actions,
                            ],
                          ),
                          if (wrap) categories,
                        ],
                      ),
                    );
                  },
                ),
                const Divider(),
                Expanded(
                  child: GalleryTabView(
                    controller: tabs,
                    children: [
                      _ArtFeed(scrollController: scroll[0]),
                      RecomMangaPage(scrollController: scroll[1]),
                      NovelRecomPage(scrollController: scroll[2]),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ArtFeed extends ConsumerStatefulWidget {
  const _ArtFeed({required this.scrollController});
  final ScrollController scrollController;
  @override
  ConsumerState<_ArtFeed> createState() => _ArtFeedState();
}

class _ArtFeedState extends ConsumerState<_ArtFeed>
    with AutomaticKeepAliveClientMixin {
  late final String _tag = '${identityHashCode(this)}';
  late final _source = ApiForceSource(
    futureGet: (_) => apiClient.getRecommend(),
    glanceKey: 'recom',
  );
  final _filter = FeedFilter();
  bool _started = false;
  final _refresh = EasyRefreshController(
    controlFinishLoad: true,
    controlFinishRefresh: true,
  );
  LightingStore get _store => ref.read(lightingStoreProvider(_tag).notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      _started = true;
      _store.easyRefreshController = _refresh;
      _fetch();
    });
  }

  Future<void> _fetch() async {
    // Editorial and painter previews must not delay the first picture.
    unawaited(ref.read(spotlightStoreProvider.notifier).fetch());
    unawaited(ref.read(recomUserStoreProvider.notifier).fetch());
    await _store.bind(_source);
  }

  @override
  void dispose() {
    _refresh.dispose();
    super.dispose();
  }

  @override
  bool get wantKeepAlive => true;

  void _showArticles() =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => SpotLightPage()));

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(lightingStoreProvider(_tag));
    final works = _filter.visible(ref, state.iStores);
    final settings = ref.watch(userSettingProvider);
    final articles = ref.watch(
      spotlightStoreProvider.select((s) => s.articles),
    );
    final strings = I18n.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final columns = galleryColumns(
          settings,
          MediaQuery.orientationOf(context),
          box.maxWidth - 24,
        );
        final lead = articles.isEmpty
            ? works.length
            : math.min(works.length, columns * 2);
        return EasyRefresh.builder(
          controller: _refresh,
          callLoadOverOffset: Platform.isIOS ? 2 : 5,
          header: PixezDefault.header(context),
          footer: PixezDefault.footer(context, preload: true),
          onRefresh: _fetch,
          onLoad: () => _store.fetchNext(),
          childBuilder: (context, physics) => CustomScrollView(
            controller: widget.scrollController,
            physics: physics,
            scrollCacheExtent: ScrollCacheExtent.pixels(
              PixezDefault.feedExtent(context),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: GallerySection(
                  title: strings.recommend_for_you,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (articles.isEmpty)
                        IconButton(
                          tooltip: strings.spotlight,
                          onPressed: _showArticles,
                          icon: const Icon(Icons.view_carousel_outlined),
                        ),
                      const RecomUserRoad(),
                    ],
                  ),
                ),
              ),
              if (lead > 0) _works(works, columns, 0, lead),
              if (articles.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: GallerySection(
                    title: strings.spotlight,
                    trailing: IconButton(
                      tooltip: strings.more,
                      onPressed: _showArticles,
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: math.max(
                      76,
                      MediaQuery.textScalerOf(context).scale(14) * 3.0 + 16,
                    ),
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: articles.length,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemBuilder: (context, i) => SizedBox(
                        width: box.maxWidth.clamp(170, 290).toDouble() * .9,
                        child: SpotlightCard(
                          spotlight: articles[i],
                          compact: true,
                          heroTag: 'spotlight_image_${articles[i].hashCode}',
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (lead < works.length)
                _works(works, columns, lead, works.length - lead),
              if (works.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: !_started || state.refreshing
                      ? const ContentLoading()
                      : ContentFeedback(
                          message: state.errorMessage?.contains('400') == true
                              ? strings.error_400_hint
                              : null,
                          onRetry: state.errorMessage == null ? null : _fetch,
                        ),
                ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: MediaQuery.paddingOf(context).bottom + Gallery.gap,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _works(List<Illusts> works, int columns, int start, int count) =>
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverWaterfallFlow(
          gridDelegate: SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
          ),
          delegate: SliverChildBuilderDelegate(
            (_, i) => IllustCard(
              illusts: works[start + i],
              lightingStoreTag: _tag,
              illustsList: works,
            ),
            childCount: count,
          ),
        ),
      );
}
