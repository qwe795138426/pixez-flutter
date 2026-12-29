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

import 'package:material_ui/material_ui.dart' hide SearchBar;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/saucenao/sauce_nao_modal.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/search/search_bar.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/page/search/trend_tags_store.dart';
import 'package:pixez/page/webview/saucenao_webview_page.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/store/tag_history_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({Key? key}) : super(key: key);

  @override
  _SearchPageState createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage>
    with AutomaticKeepAliveClientMixin {
  late StreamSubscription<String> _topSubscription;
  final TextEditingController _historyFilter = TextEditingController();
  bool _historyFilterVisible = false;
  String _historyQuery = '';

  @override
  void initState() {
    super.initState();
    ref.read(tagHistoryStoreProvider.notifier).fetch();
    ref.read(trendTagsStoreProvider.notifier).fetch();
    _topSubscription = ref.read(topStoreProvider).topStream.listen((event) {
      if (event == "400") {
        _openSearch();
      }
    });
  }

  void _openSearch() {
    if (!mounted) return;
    Navigator.push(
      context,
      PageRouteBuilder(pageBuilder: (_, __, ___) => SearchSuggestionPage()),
    );
  }

  @override
  void dispose() {
    _topSubscription.cancel();
    _historyFilter.dispose();
    super.dispose();
  }

  bool _tagExpand = false;

  void _toggleHistoryFilter() {
    setState(() {
      _historyFilterVisible = !_historyFilterVisible;
      if (!_historyFilterVisible) {
        _historyFilter.clear();
        _historyQuery = '';
      }
    });
  }

  void _clearHistoryFilter() {
    _historyFilter.clear();
    setState(() => _historyQuery = '');
  }

  List<TagsPersist> _visibleHistory(List<TagsPersist> tags, String query) {
    final keyword = query.trim().toLowerCase();
    final matched = keyword.isEmpty
        ? tags
        : tags
              .where(
                (tag) =>
                    tag.name.toLowerCase().contains(keyword) ||
                    tag.translatedName.toLowerCase().contains(keyword),
              )
              .toList();
    final pinned = matched.where((tag) => tag.pinned).toList();
    final rest = matched.where((tag) => !tag.pinned).toList();
    return [...pinned, ...rest];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final trend = ref.watch(trendTagsStoreProvider);
    final history = ref.watch(tagHistoryStoreProvider);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          SearchBar(
            onSaucenao: () {
              if (ref.read(userSettingProvider).useSaunceNaoWebview) {
                Leader.push(context, SauncenaoWebview());
              } else {
                SauceNaoModal.show(context);
              }
            },
          ),
          const SearchTabs(),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: SearchScope.current,
              builder: (context, scope, _) => LayoutBuilder(
                builder: (context, box) =>
                    _buildContent(context, box, history, trend, scope),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    BoxConstraints snapshot,
    TagHistoryState tagHistoryState,
    TrendTagsState trendTagsState,
    SearchScope scope,
  ) {
    final scopeTags = tagHistoryState.tags
        .where((tag) => (tag.type ?? 0) == scope.index)
        .toList();
    final query = _historyQuery.trim();
    final targetTags = _visibleHistory(scopeTags, query);
    final hasHistory = scopeTags.isNotEmpty;
    final rowCount = max(2, (snapshot.maxWidth / 180).floor());
    return RefreshIndicator(
      onRefresh: () {
        return ref.read(trendTagsStoreProvider.notifier).fetch();
      },
      child: CustomScrollView(
        key: PageStorageKey(scope),
        slivers: [
          SliverToBoxAdapter(
            child: Builder(
              builder: (context) {
                if (hasHistory)
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16.0, 0, 8.0, 0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            I18n.of(context).history,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          key: const Key('search-history-filter-toggle'),
                          tooltip: _historyText(
                            context,
                            zh: '筛选历史',
                            en: 'Filter history',
                          ),
                          icon: Icon(
                            _historyFilterVisible
                                ? Icons.filter_list_off
                                : Icons.filter_list,
                            size: 20,
                          ),
                          onPressed: _toggleHistoryFilter,
                        ),
                      ],
                    ),
                  );
                else
                  return Container();
              },
            ),
          ),
          if (hasHistory && _historyFilterVisible)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 8.0),
                child: TextField(
                  key: const Key('search-history-filter-field'),
                  controller: _historyFilter,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: _historyText(
                      context,
                      zh: '筛选搜索历史',
                      en: 'Filter search history',
                    ),
                    suffixIcon: _historyQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: _historyText(
                              context,
                              zh: '清除筛选',
                              en: 'Clear filter',
                            ),
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: _clearHistoryFilter,
                          ),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (value) => setState(() => _historyQuery = value),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Builder(
                builder: (BuildContext context) {
                  if (hasHistory && targetTags.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16.0,
                        vertical: 8.0,
                      ),
                      child: Text(
                        _historyText(
                          context,
                          zh: '没有匹配的历史记录',
                          en: 'No matching history',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    );
                  }
                  if (targetTags.isNotEmpty) {
                    final limited =
                        query.isEmpty && !_tagExpand && targetTags.length > 20;
                    final resultTags = limited
                        ? targetTags.sublist(0, 12)
                        : targetTags;
                    if (targetTags.length > 20 && query.isEmpty) {
                      return Padding(
                        padding: EdgeInsets.zero,
                        child: Wrap(
                          children: [
                            for (var f in resultTags)
                              buildActionChip(f, context),
                            ActionChip(
                              label: AnimatedSwitcher(
                                duration: Gallery.motion(
                                  context,
                                  const Duration(milliseconds: 240),
                                ),
                                transitionBuilder: (child, anim) {
                                  return ScaleTransition(
                                    child: child,
                                    scale: anim,
                                  );
                                },
                                child: Icon(
                                  !_tagExpand
                                      ? Icons.expand_more
                                      : Icons.expand_less,
                                ),
                              ),
                              padding: EdgeInsets.all(0.0),
                              onPressed: () {
                                setState(() {
                                  _tagExpand = !_tagExpand;
                                });
                              },
                            ),
                          ],
                          runSpacing: 0.0,
                          spacing: 8.0,
                        ),
                      );
                    }
                    return Padding(
                      padding: EdgeInsets.zero,
                      child: Wrap(
                        children: [
                          for (var f in targetTags) buildActionChip(f, context),
                        ],
                        runSpacing: 0.0,
                        spacing: 8.0,
                      ),
                    );
                  }
                  return Container();
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Builder(
              builder: (context) {
                if (hasHistory)
                  return InkWell(
                    onTap: () {
                      HapticUtil.heavy();
                      showDialog(
                        context: context,
                        builder: (context) {
                          return AlertDialog(
                            title: Text(I18n.of(context).clean_history),
                            actions: [
                              TextButton(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                },
                                child: Text(I18n.of(context).cancel),
                              ),
                              TextButton(
                                onPressed: () {
                                  ref
                                      .read(tagHistoryStoreProvider.notifier)
                                      .deleteAll(type: scope.index);
                                  if (_historyFilterVisible ||
                                      _historyQuery.isNotEmpty) {
                                    _historyFilter.clear();
                                    _historyQuery = '';
                                  }
                                  Navigator.of(context).pop();
                                },
                                child: Text(I18n.of(context).ok),
                              ),
                            ],
                          );
                        },
                      );
                    },
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Icon(
                              Icons.delete_outline,
                              size: 18.0,
                              color: Theme.of(context)
                                  .textTheme
                                  .bodySmall!
                                  .color,
                            ),
                            Text(
                              I18n.of(context).clear_search_tag_history,
                              style: Theme.of(context).textTheme.bodyMedium!
                                  .copyWith(
                                    color: Theme.of(context)
                                        .textTheme
                                        .bodySmall!
                                        .color,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                return Container();
              },
            ),
          ),
          SliverToBoxAdapter(
            child: GallerySection(title: I18n.of(context).recommand_tag),
          ),
          if (trendTagsState.visibleTrendTags.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final tags = trendTagsState.visibleTrendTags;
                  return SearchTrendTile(
                    url: tags[index].illust.imageUrls.squareMedium,
                    label: tags[index].tag,
                    translation: tags[index].translatedName,
                    onTap: () =>
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                ResultPage(word: tags[index].tag, scope: scope),
                          ),
                        ),
                    onLongPress: () =>
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                IllustLightingPage(id: tags[index].illust.id),
                          ),
                        ),
                  );
                }, childCount: trendTagsState.visibleTrendTags.length),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: rowCount,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 16,
                  mainAxisExtent:
                      (snapshot.maxWidth - 32 - (rowCount - 1) * 12) /
                          rowCount +
                      MediaQuery.textScalerOf(context).scale(40) +
                      8,
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Container(height: MediaQuery.paddingOf(context).bottom + 24),
          ),
        ],
      ),
    );
  }

  Widget buildActionChip(TagsPersist f, BuildContext context) {
    return GestureDetector(
      onLongPress: () {
        HapticUtil.heavy();
        _showHistoryActions(f);
      },
      child: ActionChip(
        avatar: f.pinned ? const Icon(Icons.push_pin, size: 16) : null,
        padding: EdgeInsets.all(0.0),
        label: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width - 100,
          ),
          child: Text(
            f.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(fontWeight: f.pinned ? FontWeight.w600 : null),
          ),
        ),
        onPressed: () {
          Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute(
              builder: (context) => ResultPage(
                word: f.name,
                translatedName: f.translatedName,
                scope: SearchScope.current.value,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showHistoryActions(TagsPersist tag) async {
    if (!mounted) return;
    final action = await showDialog<_HistoryAction>(
      context: context,
      builder: (context) {
        final t = I18n.of(context);
        return AlertDialog(
          title: Text(tag.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          contentPadding: const EdgeInsets.symmetric(vertical: 8.0),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  tag.pinned ? Icons.push_pin_outlined : Icons.push_pin,
                ),
                title: Text(
                  tag.pinned
                      ? _historyText(context, zh: '取消置顶', en: 'Unpin')
                      : _historyText(context, zh: '置顶', en: 'Pin'),
                ),
                onTap: () =>
                    Navigator.of(context).pop(_HistoryAction.togglePin),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(_historyText(context, zh: '编辑', en: 'Edit')),
                onTap: () => Navigator.of(context).pop(_HistoryAction.edit),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(t.delete),
                onTap: () => Navigator.of(context).pop(_HistoryAction.delete),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(t.cancel),
            ),
          ],
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _HistoryAction.togglePin:
        await ref
            .read(tagHistoryStoreProvider.notifier)
            .setPinned(tag, !tag.pinned);
      case _HistoryAction.edit:
        await _editHistory(tag);
      case _HistoryAction.delete:
        await _confirmDeleteHistory(tag);
    }
  }

  Future<void> _editHistory(TagsPersist tag) async {
    if (!mounted) return;
    var value = tag.name;
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        final t = I18n.of(context);
        return AlertDialog(
          title: Text(_historyText(context, zh: '编辑搜索词', en: 'Edit search')),
          content: TextFormField(
            key: const Key('history-edit-field'),
            initialValue: tag.name,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: _historyText(
                context,
                zh: '输入新的搜索词',
                en: 'Enter a new search query',
              ),
            ),
            onChanged: (text) => value = text,
            onFieldSubmitted: (text) => Navigator.of(context).pop(text),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(t.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(value),
              child: Text(t.save),
            ),
          ],
        );
      },
    );
    if (!mounted || result == null) return;
    await ref.read(tagHistoryStoreProvider.notifier).rename(tag, result);
  }

  Future<void> _confirmDeleteHistory(TagsPersist tag) async {
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('${I18n.of(context).delete}?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(I18n.of(context).ok),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(I18n.of(context).cancel),
            ),
          ],
        );
      },
    );
    if (confirmed == true && tag.id != null && mounted) {
      await ref.read(tagHistoryStoreProvider.notifier).delete(tag.id!);
    }
  }

  @override
  bool get wantKeepAlive => true;
}

enum _HistoryAction { togglePin, edit, delete }

String _historyText(
  BuildContext context, {
  required String zh,
  required String en,
}) {
  return Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
}
