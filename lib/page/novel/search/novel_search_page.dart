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

import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/page/search/search_bar.dart' show SearchTrendTile;
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/models/trend_tags.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/search/novel_result_page.dart';
import 'package:pixez/page/novel/series/novel_series_page.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/store/tag_history_store.dart';

class NovelSearchPage extends ConsumerStatefulWidget {
  final String? initialQuery;

  const NovelSearchPage({Key? key, this.initialQuery}) : super(key: key);

  @override
  _NovelSearchPageState createState() => _NovelSearchPageState();
}

class _NovelSearchPageState extends ConsumerState<NovelSearchPage> {
  late TextEditingController _textEditingController;
  List<TrendTags> _tags = [];
  final _historyFilter = TextEditingController();
  bool _filterVisible = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(tagHistoryStoreProvider.notifier).fetch();
    });
    _textEditingController = TextEditingController(
      text: widget.initialQuery ?? '',
    );
    fetch();
  }

  fetch() async {
    try {
      Response response = await apiClient.getNovelTrendTags();
      TrendingTag trendingTag = TrendingTag.fromJson(response.data);
      if (!mounted) return;
      setState(() {
        _tags = trendingTag.trend_tags;
      });
    } catch (e) {
      LPrinter.d(e);
    }
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    _historyFilter.dispose();
    super.dispose();
  }

  int? _id;

  void _submit() async {
    final word = _textEditingController.text.trim();
    if (word.isEmpty || _submitting) return;
    _submitting = true;
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => NovelResultPage(word: word)));
    if (mounted) _submitting = false;
  }

  @override
  Widget build(BuildContext context) {
    final tagHistory = ref.watch(tagHistoryStoreProvider);
    final query = _historyFilter.text.trim().toLowerCase();
    final history = tagHistory.tags
        .where(
          (tag) =>
              tag.type == SearchScope.novel.index &&
              (tag.name.toLowerCase().contains(query) ||
                  tag.translatedName.toLowerCase().contains(query)),
        )
        .toList();
    return Container(
      child: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            title: TextField(
              cursorColor: Theme.of(context).iconTheme.color,
              style: Theme.of(context).textTheme.titleMedium!
                  .copyWith(color: Theme.of(context).iconTheme.color),
              controller: _textEditingController,
              decoration: InputDecoration(
                hintText: I18n.of(context).search_word_hint,
                border: InputBorder.none,
              ),
              onChanged: (v) {
                final i = int.tryParse(v);
                if (i == null) {
                  setState(() {
                    _id = null;
                  });
                } else {
                  setState(() {
                    _id = i;
                  });
                }
              },
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
            ),
            actions: [
              IconButton(
                tooltip: I18n.of(context).search,
                icon: Icon(Icons.search),
                onPressed: _submit,
              ),
            ],
          ),
          if (_id != null)
            SliverList(
              delegate: SliverChildListDelegate([
                InkWell(
                  onTap: () {
                    Leader.push(context, NovelViewerPage(id: _id!));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("$_id"),
                        Text(
                          "Novel Id",
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(height: 1),
                InkWell(
                  onTap: () {
                    Leader.push(context, NovelSeriesPage(_id!));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("$_id"),
                        Text(
                          "Series Id",
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(height: 1),
                InkWell(
                  onTap: () {
                    Leader.push(context, NovelUsersPage(id: _id!));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8.0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("$_id"),
                        Text(
                          "Author Id",
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ]),
            ),
          SliverToBoxAdapter(
            child: GallerySection(
              title: I18n.of(context).history,
              trailing: IconButton(
                key: const Key('novel-history-filter-toggle'),
                tooltip: _historyText(
                  context,
                  zh: '筛选历史',
                  en: 'Filter history',
                ),
                icon: Icon(
                  _filterVisible ? Icons.filter_list_off : Icons.filter_list,
                ),
                onPressed: () => setState(() {
                  _filterVisible = !_filterVisible;
                  if (!_filterVisible) _historyFilter.clear();
                }),
              ),
            ),
          ),
          if (_filterVisible)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  key: const Key('novel-history-filter-field'),
                  controller: _historyFilter,
                  autofocus: true,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: _historyText(
                      context,
                      zh: '筛选搜索历史',
                      en: 'Filter search history',
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Wrap(
                children: [
                  if (query.isNotEmpty && history.isEmpty)
                    Text(
                      _historyText(
                        context,
                        zh: '没有匹配的历史记录',
                        en: 'No matching history',
                      ),
                    ),
                  for (var f in history) buildActionChip(f, context),
                ],
                runSpacing: 0.0,
                spacing: 8.0,
              ),
            ),
          ),
          if (tagHistory.tags.any((tag) => tag.type == SearchScope.novel.index))
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextButton.icon(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  label: Text(
                    I18n.of(context).clear_search_tag_history,
                    textAlign: TextAlign.center,
                  ),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        title: Text(I18n.of(dialog).clean_history),
                        content: Text(SearchScope.novel.label(dialog)),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: Text(I18n.of(dialog).cancel),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(dialog, true),
                            child: Text(I18n.of(dialog).ok),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true && mounted) {
                      await ref
                          .read(tagHistoryStoreProvider.notifier)
                          .deleteAll(type: SearchScope.novel.index);
                    }
                  },
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: GallerySection(title: I18n.of(context).recommand_tag),
          ),
          if (_tags.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final tag = _tags[index];
                  return _buildTagItem(context, tag);
                }, childCount: _tags.length),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: MediaQuery.sizeOf(context).width < 520
                      ? 2
                      : 3,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 12,
                  mainAxisExtent:
                      160 + MediaQuery.textScalerOf(context).scale(40),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTagItem(BuildContext context, TrendTags tag) => SearchTrendTile(
    url: tag.illust.imageUrls.squareMedium,
    label: tag.tag,
    translation: tag.translatedName,
    onLongPress: () =>
        Leader.push(context, IllustLightingPage(id: tag.illust.id)),
    onTap: () => Leader.push(context, NovelResultPage(word: tag.tag)),
  );

  Widget buildActionChip(TagsPersist f, BuildContext context) {
    return InkWell(
      onLongPress: () => _showHistoryActions(f),
      onTap: () {
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            builder: (context) =>
                NovelResultPage(word: f.name, translatedName: f.translatedName),
          ),
        );
      },
      child: Chip(
        padding: EdgeInsets.all(0.0),
        avatar: f.pinned ? const Icon(Icons.push_pin, size: 16) : null,
        label: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width - 100,
          ),
          child: Text(
            f.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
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
}

enum _HistoryAction { togglePin, edit, delete }

String _historyText(
  BuildContext context, {
  required String zh,
  required String en,
}) {
  return Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
}
