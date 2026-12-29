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
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/lighting/gallery_columns.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/lighting/feed_filter.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/models/illust.dart';

import 'package:pixez/store/user_setting.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

class WaterFallLoading extends StatelessWidget {
  const WaterFallLoading({super.key});
  @override
  Widget build(BuildContext context) => const ContentLoading();
}

class LightingList extends ConsumerStatefulWidget {
  final LightSource source;
  final Widget? header;
  final bool? isNested;
  final ScrollController? scrollController;
  final String? portal;
  final bool? ai;
  final bool Function(Illusts)? filter;

  const LightingList({
    Key? key,
    required this.source,
    this.header,
    this.isNested,
    this.scrollController,
    this.portal,
    this.ai,
    this.filter,
  }) : super(key: key);

  @override
  ConsumerState<LightingList> createState() => _LightingListState();
}

class _LightingListState extends ConsumerState<LightingList> {
  late final String _tag = '${identityHashCode(this)}';
  late bool _isNested;
  late ScrollController _scrollController;
  final _filter = FeedFilter();
  bool _started = false;

  LightingStore get _store => ref.read(lightingStoreProvider(_tag).notifier);
  LightingState get _storeState => ref.read(lightingStoreProvider(_tag));

  @override
  void didUpdateWidget(LightingList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _updateSource();
    }
  }

  _updateSource() async {
    await _store.update(widget.source);
    if (mounted &&
        !_isNested &&
        _storeState.errorMessage == null &&
        _storeState.iStores.isNotEmpty &&
        _scrollController.hasClients) {
      _scrollController.position.jumpTo(0.0);
    }
  }

  @override
  void initState() {
    _isNested = widget.isNested ?? false;
    _scrollController = widget.scrollController ?? ScrollController();
    _refreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    super.initState();
    _store.easyRefreshController = _refreshController;
    Future.microtask(() {
      if (!mounted) return;
      _started = true;
      _store.bind(widget.source, portal: widget.portal);
    });
  }

  @override
  void dispose() {
    if (widget.scrollController == null) {
      _scrollController.dispose();
    }
    _refreshController.dispose();
    super.dispose();
  }

  late final EasyRefreshController _refreshController;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(lightingStoreProvider(_tag));
    final settings = ref.watch(userSettingProvider);
    final works = _filter.visible(
      ref,
      state.iStores,
      ai: widget.ai ?? false,
      filter: widget.filter,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final columns = galleryColumns(
          settings,
          MediaQuery.orientationOf(context),
          box.maxWidth - 24,
        );
        return NotificationListener<ScrollNotification>(
          onNotification: (_) => true,
          child: EasyRefresh.builder(
            controller: _refreshController,
            scrollController: _scrollController,
            header: PixezDefault.header(context),
            footer: PixezDefault.footer(
              context,
              position: IndicatorPosition.locator,
              preload: true,
            ),
            onRefresh: () => _store.fetch(force: true),
            onLoad: () => _store.fetchNext(),
            childBuilder: (context, physics) => CustomScrollView(
              scrollCacheExtent: ScrollCacheExtent.pixels(
                PixezDefault.feedExtent(context),
              ),
              controller: _isNested ? null : _scrollController,
              physics: physics,
              slivers: [
                if (widget.header case final header?)
                  SliverToBoxAdapter(child: header),
                if (state.errorMessage != null || works.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: !_started || state.refreshing
                        ? const WaterFallLoading()
                        : ContentFeedback(
                            message: state.errorMessage != null
                                ? _buildErrorText(context, state)
                                : null,
                            onRetry: state.errorMessage != null
                                ? () => _store.fetch(force: true)
                                : null,
                          ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      MediaQuery.paddingOf(context).bottom + Gallery.gap,
                    ),
                    sliver: SliverWaterfallFlow(
                      gridDelegate:
                          SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                          ),
                      delegate: SliverChildBuilderDelegate(
                        (_, index) => IllustCard(
                          illusts: works[index],
                          lightingStoreTag: _tag,
                          illustsList: works,
                        ),
                        childCount: works.length,
                      ),
                    ),
                  ),
                const FooterLocator.sliver(),
              ],
            ),
          ),
        );
      },
    );
  }

  String _buildErrorText(BuildContext context, LightingState state) {
    final errorMessage = state.errorMessage;
    final message = errorMessage?.contains("400") == true
        ? '${I18n.of(context).error_400_hint}\n $errorMessage'
        : '$errorMessage';
    return '(${Constants.tagName}) $message';
  }
}
