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
import 'dart:math';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/feed_filter.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/component/novel_bookmark_button.dart';
import 'package:pixez/page/novel/component/novel_lighting_store.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/page/user/bookmark/tag/user_bookmark_tag_page.dart';
import 'package:pixez/page/user/works/works_page.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

/// All four bookmark tabs share the same privacy, paging and search behavior.
class BookmarkPage extends ConsumerWidget {
  const BookmarkPage({
    super.key,
    required this.id,
    this.restrict = 'public',
    this.isNested = false,
    this.novel = false,
  });
  final int id;
  final String restrict;
  final bool isNested;
  final bool novel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(bookmarkSessionProvider);
    final account = ref.watch(
      accountStoreProvider.select((s) => s.now?.userId),
    );
    return _Bookmarks(
      key: ValueKey((session.snapshot.revision, account, id, novel, restrict)),
      page: this,
      own: account == '$id',
    );
  }
}

class _Bookmarks extends ConsumerStatefulWidget {
  const _Bookmarks({super.key, required this.page, required this.own});
  final BookmarkPage page;
  final bool own;
  @override
  ConsumerState<_Bookmarks> createState() => _BookmarksState();
}

class _BookmarksState extends ConsumerState<_Bookmarks> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  final _filter = FeedFilter();
  // Versions prevent a refresh started before a newer edit from undoing it.
  final _removed = <int, int>{};
  int _changeSerial = 0;
  late final StreamSubscription<BookmarkChange> _changes;
  StreamSubscription<String>? _top;
  late String _restrict = widget.own ? widget.page.restrict : 'public';
  String? _tag;
  String _type = '';
  bool _searching = false;
  bool _busy = true;
  bool _nextFailed = false;
  int _generation = 0;
  int? _loadingGeneration;
  String get _key => 'bookmarks_${identityHashCode(this)}_$_generation';
  bool get _novel => widget.page.novel;
  LightingStore get _artStore => ref.read(lightingStoreProvider(_key).notifier);
  NovelLightingStore get _novelStore =>
      ref.read(novelLightingStoreProvider(_key).notifier);
  String? get _next => _novel ? _novelStore.nextUrl : _artStore.nextUrl;

  @override
  void initState() {
    super.initState();
    if (!widget.page.isNested) {
      _top = ref.read(topStoreProvider).topStream.listen((event) {
        if (event == '302' && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    _changes = ref.read(bookmarkChangesProvider).stream.listen((change) {
      final session = ref.read(bookmarkSessionProvider);
      if (!widget.own ||
          !session.isCurrent((
            account: change.account,
            revision: change.session,
          )) ||
          change.account != '${widget.page.id}' ||
          change.novel != _novel) {
        return;
      }
      final outsideTag =
          _tag != null &&
          (_tag == '未分類'
              ? change.tags?.isNotEmpty == true
              : change.tags?.contains(_tag) != true);
      setState(() {
        if (change.restrict != _restrict || outsideTag) {
          _removed[change.id] = ++_changeSerial;
        } else {
          _removed.remove(change.id);
        }
      });
    });
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _changes.cancel();
    _top?.cancel();
    _scroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // Give a new filter its own provider. A slow previous request cannot replace
  // the selected visibility/tag or keep its request locked.
  void _select(String restrict, String? tag) {
    if (restrict == _restrict && tag == _tag) return;
    setState(() {
      _restrict = restrict;
      _tag = tag;
      _generation++;
      _removed.clear();
      _busy = true;
    });
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _generation == generation) _load();
    });
  }

  Future<void> _load({bool more = false}) async {
    if (!mounted || _loadingGeneration == _generation) return;
    final generation = _generation;
    _loadingGeneration = generation;
    final id = widget.page.id;
    final restrict = _restrict;
    final tag = _tag;
    final previousRemovals = more ? <int, int>{} : Map<int, int>.of(_removed);
    setState(() {
      _busy = true;
      _nextFailed = false;
    });
    bool failed = false;
    if (more) {
      failed = !await (_novel ? _novelStore.next() : _artStore.fetchNext());
    } else if (_novel) {
      await _novelStore.bind(
        () => apiClient.getUserBookmarkNovel(id, restrict),
      );
    } else {
      await _artStore.bind(
        ApiForceSource(
          futureGet: (_) => apiClient.getBookmarksIllust(id, restrict, tag),
        ),
      );
    }
    if (!mounted || generation != _generation) return;
    _loadingGeneration = null;
    final error = _novel
        ? ref.read(novelLightingStoreProvider(_key)).errorMessage
        : ref.read(lightingStoreProvider(_key)).errorMessage;
    setState(() {
      if (!more && error == null) {
        for (final entry in previousRemovals.entries) {
          if (_removed[entry.key] == entry.value) _removed.remove(entry.key);
        }
      }
      _busy = false;
      _nextFailed = failed;
    });
  }

  Future<void> _chooseTag() async {
    final result = await Navigator.of(context).push<Map<String, String?>>(
      MaterialPageRoute(
        builder: (_) =>
            UserBookmarkTagPage(currentTag: _tag, restrict: _restrict),
      ),
    );
    if (mounted && result != null) _select(result['restrict']!, result['tag']);
  }

  void _clearFilters() {
    setState(() {
      _search.clear();
      _searching = false;
      _type = '';
    });
    _select(_restrict, null);
  }

  Widget _toolbar(BuildContext context) {
    final t = I18n.of(context);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gallery.gap),
        child: Row(
          children: [
            IconButton(
              tooltip: _searching ? t.bookmarkExitSearch : t.search,
              icon: Icon(_searching ? Icons.close : Icons.search),
              onPressed: () => setState(() {
                _searching = !_searching;
                _search.clear();
              }),
            ),
            if (_searching)
              Expanded(
                child: TextField(
                  controller: _search,
                  focusNode: _searchFocus,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: t.bookmarkQueryHint,
                    hintMaxLines: 1,
                    isDense: true,
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: t.bookmarkClearQuery,
                            icon: const Icon(Icons.backspace_outlined),
                            onPressed: () {
                              setState(_search.clear);
                              _searchFocus.requestFocus();
                            },
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              )
            else
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (widget.own)
                        for (final restriction in ['public', 'private'])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              labelPadding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              avatar: MediaQuery.sizeOf(context).width < 400
                                  ? null
                                  : Icon(
                                      restriction == 'public'
                                          ? Icons.public
                                          : Icons.lock_outline,
                                      size: 16,
                                    ),
                              showCheckmark: false,
                              label: Text(
                                restriction == 'public' ? t.public : t.private,
                              ),
                              selected: _restrict == restriction,
                              onSelected: (_) => _select(restriction, _tag),
                            ),
                          ),
                      if (widget.own && !_novel)
                        ActionChip(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 6,
                          ),
                          avatar: const Icon(Icons.tag, size: 16),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 120),
                            child: Text(
                              _tag ?? t.tag,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onPressed: _chooseTag,
                        ),
                      if (_tag != null)
                        IconButton(
                          tooltip: t.clear,
                          icon: const Icon(Icons.close),
                          onPressed: () => _select(_restrict, null),
                        ),
                    ],
                  ),
                ),
              ),
            if (!_novel)
              PopupMenuButton<String>(
                tooltip: '作品类型',
                initialValue: _type,
                icon: Icon(
                  _type.isEmpty ? Icons.filter_list : Icons.filter_alt,
                ),
                onSelected: (type) => setState(() => _type = type),
                itemBuilder: (_) => [
                  for (final entry in {
                    '': t.all,
                    'illust': t.illust,
                    'manga': t.manga,
                  }.entries)
                    CheckedPopupMenuItem(
                      value: entry.key,
                      checked: _type == entry.key,
                      child: Text(entry.value),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final art = _novel ? null : ref.watch(lightingStoreProvider(_key));
    final books = _novel ? ref.watch(novelLightingStoreProvider(_key)) : null;
    final failed = (books?.errorMessage ?? art?.errorMessage) != null;
    final query = _search.text.trim().toLowerCase();
    final terms = query.isEmpty
        ? const <String>[]
        : query.split(RegExp(r'\s+'));
    bool matches(int id, String title, String author, Iterable<String> tags) {
      if (terms.isEmpty) return true;
      final tagText = tags.join(' ').toLowerCase();
      final text = '${'$id $title $author'.toLowerCase()} $tagText';
      // Every term must match; # limits a term to tag names/translations.
      // A bare # remains a literal search rather than matching every tag.
      return terms.every(
        (term) => term.startsWith('#') && term.length > 1
            ? tagText.contains(term.substring(1))
            : text.contains(term),
      );
    }

    final settings = ref.watch(userSettingProvider);
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final adapt = portrait ? settings.crossAdapt : settings.hCrossAdapt;
    final width = portrait
        ? settings.crossAdapterWidth
        : settings.hCrossAdapterWidth;
    final columns = adapt
        ? max(1, MediaQuery.sizeOf(context).width ~/ width.clamp(50, 2160))
        : portrait
        ? settings.crossCount
        : settings.hCrossCount;
    final seenImages = <int>{};
    final loadedImages = _filter.visible(
      ref,
      art?.iStores ?? const [],
      filter: (item) =>
          seenImages.add(item.id) && !_removed.containsKey(item.id),
    );
    ref.watch(muteStoreProvider);
    final seenNovels = <int>{};
    final loadedNovels = (books?.novels ?? const <Novel>[])
        .where(
          (item) =>
              seenNovels.add(item.id) &&
              !_removed.containsKey(item.id) &&
              !item.hateByUser(),
        )
        .toList();
    final images = loadedImages
        .where(
          (item) =>
              (_type.isEmpty || (_type == 'manga') == (item.type == 'manga')) &&
              matches(
                item.id,
                item.title,
                item.user.name,
                item.tags.map((t) => '${t.name} ${t.translatedName ?? ''}'),
              ),
        )
        .toList();
    final novels = loadedNovels
        .where(
          (item) => matches(
            item.id,
            item.title,
            item.user.name,
            item.tags.map((t) => '${t.name} ${t.translatedName ?? ''}'),
          ),
        )
        .toList();
    final loadedCount = _novel ? loadedNovels.length : loadedImages.length;
    final matchCount = _novel ? novels.length : images.length;
    final empty = images.isEmpty && novels.isEmpty;
    final prepared = query.isNotEmpty || _type.isNotEmpty;
    final filtered = prepared || _tag != null;
    final nested = widget.page.isNested;
    final hasMore = _next?.isNotEmpty == true;
    return RefreshIndicator(
      onRefresh: () async {
        if (!_busy) await _load();
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (event) {
          if (event.depth == 0 &&
              event.metrics.axis == Axis.vertical &&
              event.metrics.extentAfter < 300 &&
              hasMore &&
              !_busy &&
              !_nextFailed &&
              !prepared &&
              (event.scrollDelta ?? 0) > 0)
            _load(more: true);
          return false;
        },
        child: CustomScrollView(
          key: PageStorageKey((widget.page.id, _novel, _generation)),
          controller: nested ? null : _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (nested)
              SliverPinnedOverlapInjector(
                handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                  context,
                ),
              ),
            SliverPersistentHeader(
              pinned: true,
              delegate: SliverChipDelegate(
                SizedBox.expand(child: _toolbar(context)),
                height:
                    56 +
                    (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(
                      0,
                      64,
                    ),
              ),
            ),
            if (!failed && (!_busy || loadedCount > 0))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            '已加载可显示 $loadedCount 项 · 匹配 $matchCount 项 · ${_busy
                                ? '加载中'
                                : hasMore
                                ? '还有未加载页'
                                : '已到末页'}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                      if (filtered)
                        TextButton(
                          onPressed: _clearFilters,
                          child: const Text('清除筛选'),
                        ),
                    ],
                  ),
                ),
              ),
            if (failed || (empty && !_busy && !_nextFailed))
              SliverToBoxAdapter(
                child: ContentFeedback(
                  message: failed
                      ? null
                      : filtered
                      ? '已加载的收藏中没有匹配作品'
                      : '暂无可显示的收藏',
                  onRetry: failed ? _load : null,
                  onAction: !failed && filtered ? _clearFilters : null,
                ),
              ),
            if (_novel)
              SliverList.builder(
                itemCount: novels.length,
                itemBuilder: (context, index) => _novelTile(novels[index]),
              )
            else
              SliverWaterfallFlow(
                gridDelegate:
                    SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                    ),
                delegate: SliverChildBuilderDelegate(
                  (_, i) => KeyedSubtree(
                    key: ValueKey(images[i].id),
                    child: IllustCard(
                      illusts: images[i],
                      illustsList: images,
                      lightingStoreTag: _key,
                    ),
                  ),
                  childCount: images.length,
                ),
              ),
            if (_busy)
              const SliverToBoxAdapter(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(),
                  ),
                ),
              )
            else if (_nextFailed)
              SliverToBoxAdapter(
                child: ContentFeedback(onRetry: () => _load(more: true)),
              )
            else if (hasMore)
              SliverToBoxAdapter(
                child: TextButton(
                  onPressed: () => _load(more: true),
                  child: Text(filtered ? '继续查找下一页' : '加载更多'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _novelTile(Novel novel) => Card(
    key: ValueKey(novel.id),
    margin: const EdgeInsets.symmetric(
      horizontal: Gallery.gutter,
      vertical: Gallery.gap / 2,
    ),
    child: ListTile(
      contentPadding: const EdgeInsetsDirectional.only(
        start: 12,
        end: 4,
        top: 6,
        bottom: 6,
      ),
      onTap: () => Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => NovelViewerPage(id: novel.id, novel: novel),
        ),
      ),
      leading: novel.imageUrls.medium.isEmpty
          ? null
          : ClipRRect(
              borderRadius: Gallery.radius,
              child: PixivImage(
                novel.imageUrls.medium,
                width: 44,
                height: 56,
                fit: BoxFit.cover,
              ),
            ),
      title: Text(novel.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => NovelUsersPage(id: novel.user.id),
              ),
            ),
            child: Text(
              novel.user.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '${novel.textLength} 字 · ${novel.totalBookmarks} 收藏 · ${novel.tags.map((t) => t.name).join(' ')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      trailing: NovelBookmarkButton(novel: novel),
    ),
  );
}
