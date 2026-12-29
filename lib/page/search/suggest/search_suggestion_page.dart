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

import 'package:bot_toast/bot_toast.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/store/tag_history_store.dart';
import 'package:pixez/page/novel/series/novel_series_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/saucenao/sauce_store.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/search/suggest/suggestion_store.dart';
import 'package:pixez/page/soup/soup_page.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class SearchSuggestionPage extends ConsumerStatefulWidget {
  final String? preword;
  final SearchScope? scope;
  final VoidCallback? onCancel;
  final ValueChanged<String>? onSearch;

  const SearchSuggestionPage({
    super.key,
    this.preword,
    this.scope,
    this.onCancel,
    this.onSearch,
  });

  @override
  _SearchSuggestionPageState createState() => _SearchSuggestionPageState();
}

class _SearchSuggestionPageState extends ConsumerState<SearchSuggestionPage> {
  static final _words = RegExp(r'\S+');
  late final _filter = TextEditingController(text: widget.preword);
  final _historyFilter = TextEditingController();
  bool _historyFilterVisible = false;
  String _historyQuery = '';
  late TextEditingValue _previousValue;
  final focusNode = FocusNode();
  Timer? _debounce;
  bool _loading = false;
  bool _failed = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(tagHistoryStoreProvider.notifier).fetch());
    _previousValue = _filter.value;
    _filter.addListener(_syncSelection);
  }

  void _syncSelection() {
    final previous = _previousValue;
    final current = _filter.value;
    _previousValue = current;
    // Text edits go through onChange; moving within a word keeps its results.
    if (previous.text == current.text &&
        previous.selection != current.selection &&
        _wordAt(previous)?.start != _wordAt(current)?.start) {
      _suggest();
    }
  }

  RegExpMatch? _wordAt(TextEditingValue value) {
    final selection = value.selection;
    final offset = selection.isValid
        ? selection.extentOffset
        : value.text.length;
    for (final match in _words.allMatches(value.text)) {
      if (offset >= match.start && offset <= match.end) return match;
    }
    return null;
  }

  void _complete(String tag, Timer? request) {
    if (!mounted || request == null || request != _debounce) return;
    final match = _wordAt(_filter.value);
    if (match == null) return;
    final text = _filter.text;
    final suffix = match.end == text.length ? ' ' : '';
    _filter.value = TextEditingValue(
      text: text.replaceRange(match.start, match.end, '$tag$suffix'),
      selection: TextSelection.collapsed(offset: match.start + tag.length + 1),
    );
    _resetSuggestions();
    focusNode.requestFocus();
  }

  void _resetSuggestions() {
    _debounce?.cancel();
    _debounce = null;
    ref.read(suggestionStoreProvider.notifier).clear();
    setState(() {
      _loading = false;
      _failed = false;
    });
  }

  void _suggest() {
    _resetSuggestions();
    final word = _filter.text.trim();
    final token = _wordAt(_filter.value)?.group(0);
    if (token == null ||
        word.startsWith('https://') ||
        (word.length > 5 && int.tryParse(word) != null))
      return;
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 250), () async {
      setState(() => _loading = true);
      await ref.read(suggestionStoreProvider.notifier).fetch(token);
      if (!mounted || _debounce != timer) return;
      setState(() {
        _loading = false;
        _failed = ref.read(suggestionStoreProvider).autoWords == null;
      });
    });
    _debounce = timer;
  }

  void _submit() async {
    if (_submitting) return;
    final word = _filter.text.trim();
    if (word.isEmpty) {
      focusNode.requestFocus();
      return;
    }
    _submitting = true;
    _resetSuggestions();
    focusNode.unfocus();
    if (widget.onSearch != null) {
      widget.onSearch!(word);
      return;
    }
    final scope = widget.scope ?? SearchScope.current.value;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => ResultPage(word: word, scope: scope),
      ),
    );
    if (mounted) _submitting = false;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    focusNode.dispose();
    _filter.dispose();
    _historyFilter.dispose();
    super.dispose();
  }

  void _toggleHistoryFilter() {
    setState(() {
      _historyFilterVisible = !_historyFilterVisible;
      if (!_historyFilterVisible) {
        _historyFilter.clear();
        _historyQuery = '';
      }
    });
    if (!_historyFilterVisible) focusNode.requestFocus();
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

  Future<void> _findImage() async {
    await ref.read(sauceStoreProvider.notifier).findImage(context: context);
    if (!mounted) return;
    final results = ref.read(sauceStoreProvider).results;
    if (results.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => PageView(
            children: results
                .map((element) => IllustLightingPage(id: element))
                .toList(),
          ),
        ),
      );
    } else {
      BotToast.showText(text: I18n.ofContext().no_result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(tagHistoryStoreProvider);
    final suggestionState = ref.watch(suggestionStoreProvider);
    final request = _debounce;
    final tagGroup = _words.allMatches(_filter.text).toList();
    final t = I18n.of(context);
    final id = int.tryParse(_filter.text.trim());
    return Scaffold(
      appBar: _buildAppBar(context),
      body: Container(
        child: Column(
          children: [
            Container(height: 1, color: Theme.of(context).dividerColor),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  if (tagGroup.length > 1)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Wrap(
                          spacing: 10,
                          children: [
                            if (tagGroup.length > 1)
                              for (final match in tagGroup)
                                ActionChip(
                                  label: Text(match.group(0)!),
                                  onPressed: () {
                                    _filter.selection = TextSelection.collapsed(
                                      offset: match.end,
                                    );
                                    focusNode.requestFocus();
                                    if (_debounce == null) _suggest();
                                  },
                                ),
                          ],
                        ),
                      ),
                    ),
                  if (tagGroup.isEmpty)
                    SliverToBoxAdapter(
                      child: ValueListenableBuilder(
                        valueListenable: SearchScope.current,
                        builder: (context, current, _) {
                          final scope = widget.scope ?? current;
                          final scopeTags = history.tags
                              .where((tag) => (tag.type ?? 0) == scope.index)
                              .toList();
                          if (scopeTags.isEmpty) return const SizedBox.shrink();
                          final query = _historyQuery.trim();
                          final matched = _visibleHistory(scopeTags, query);
                          final visible = query.isEmpty
                              ? matched.take(12).toList()
                              : matched;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        t.history,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall,
                                      ),
                                    ),
                                    IconButton(
                                      key: const Key(
                                        'suggestion-history-filter-toggle',
                                      ),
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
                                if (_historyFilterVisible)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: TextField(
                                      key: const Key(
                                        'suggestion-history-filter-field',
                                      ),
                                      controller: _historyFilter,
                                      autofocus: true,
                                      textInputAction: TextInputAction.search,
                                      decoration: InputDecoration(
                                        isDense: true,
                                        prefixIcon: const Icon(
                                          Icons.search,
                                          size: 18,
                                        ),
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
                                                icon: const Icon(
                                                  Icons.close,
                                                  size: 18,
                                                ),
                                                onPressed: _clearHistoryFilter,
                                              ),
                                        border: const OutlineInputBorder(),
                                      ),
                                      onChanged: (value) =>
                                          setState(() => _historyQuery = value),
                                    ),
                                  ),
                                if (visible.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                    child: Text(
                                      _historyText(
                                        context,
                                        zh: '没有匹配的历史记录',
                                        en: 'No matching history',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  )
                                else
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      for (final tag in visible)
                                        GestureDetector(
                                          onLongPress: () {
                                            HapticUtil.heavy();
                                            _showHistoryActions(tag);
                                          },
                                          child: ActionChip(
                                            avatar: Icon(
                                              tag.pinned
                                                  ? Icons.push_pin
                                                  : Icons.history,
                                              size: 18,
                                            ),
                                            label: Text(
                                              tag.name,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: tag.pinned
                                                    ? FontWeight.w600
                                                    : null,
                                              ),
                                            ),
                                            onPressed: () {
                                              _filter.value = TextEditingValue(
                                                text: '${tag.name} ',
                                                selection:
                                                    TextSelection.collapsed(
                                                      offset:
                                                          tag.name.length + 1,
                                                    ),
                                              );
                                              _resetSuggestions();
                                              focusNode.requestFocus();
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  if (id != null && id > 0)
                    SliverToBoxAdapter(
                      child: ValueListenableBuilder(
                        valueListenable: SearchScope.current,
                        builder: (context, current, _) {
                          final scope = widget.scope ?? current;
                          Widget link(String label, WidgetBuilder builder) =>
                              ListTile(
                                title: Text('$label  $id'),
                                trailing: const Icon(Icons.arrow_forward),
                                onTap: () => Navigator.of(context)
                                    .push(MaterialPageRoute(builder: builder)),
                              );
                          return Column(
                            children: [
                              if (scope == SearchScope.novel) ...[
                                link(
                                  '${t.novel} ID',
                                  (_) => NovelViewerPage(id: id),
                                ),
                                link(
                                  Localizations.localeOf(context)
                                              .languageCode ==
                                          'zh'
                                      ? '小说系列 ID'
                                      : 'Novel series ID',
                                  (_) => NovelSeriesPage(id),
                                ),
                              ],
                              if (scope == SearchScope.artwork) ...[
                                link(
                                  t.illust_id,
                                  (_) => IllustLightingPage(id: id),
                                ),
                                if (id < 10000)
                                  link(
                                    'Pixivision ID',
                                    (_) => SoupPage(
                                      url:
                                          'https://www.pixivision.net/zh/a/$id',
                                      spotlight: null,
                                    ),
                                  ),
                              ],
                              if (scope == SearchScope.painter)
                                link(t.painter_id, (_) => UsersPage(id: id)),
                            ],
                          );
                        },
                      ),
                    ),
                  if (_loading)
                    SliverToBoxAdapter(
                      child: LinearProgressIndicator(
                        semanticsLabel: t.footer_loading,
                      ),
                    )
                  else if (_failed)
                    SliverToBoxAdapter(
                      child: TextButton(
                        onPressed: _suggest,
                        child: Text(t.loading_failed_retry_message),
                      ),
                    )
                  else if (suggestionState.autoWords?.tags.isEmpty == true)
                    SliverToBoxAdapter(
                      child: Center(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(t.no_result),
                        ),
                      ),
                    ),
                  if (suggestionState.autoWords != null &&
                      suggestionState.autoWords!.tags.isNotEmpty)
                    SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final tags = suggestionState.autoWords!.tags;
                        return GestureDetector(
                          onLongPress: () {
                            HapticUtil.heavy();
                            Clipboard.setData(
                              ClipboardData(text: tags[index].name),
                            );
                            BotToast.showText(
                              text: I18n.of(context).copied_to_clipboard,
                            );
                          },
                          child: ListTile(
                            onTap: () => _complete(tags[index].name, request),
                            trailing: const Icon(Icons.north_west),
                            title: Text(tags[index].name),
                            leading: const Icon(Icons.search),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 4,
                            ),
                            subtitle:
                                tags[index].translated_name?.isNotEmpty == true
                                ? Text(tags[index].translated_name!)
                                : null,
                          ),
                        );
                      }, childCount: suggestionState.autoWords!.tags.length),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  AppBar _buildAppBar(BuildContext context) {
    final t = I18n.of(context);
    return AppBar(
      leading: IconButton(
        tooltip: t.cancel,
        icon: const Icon(Icons.arrow_back),
        onPressed: widget.onCancel ?? () => Navigator.of(context).maybePop(),
      ),
      title: Text(widget.scope?.label(context) ?? t.search),
      actions: [
        IconButton(
          tooltip: MaterialLocalizations.of(context).pasteButtonLabel,
          icon: const Icon(Icons.paste),
          onPressed: () async {
            try {
              final data = await Clipboard.getData('text/plain');
              if (mounted && data?.text?.isNotEmpty == true) {
                _filter.text = data!.text!;
                onChange(data.text!);
                focusNode.requestFocus();
              }
            } catch (_) {}
          },
        ),
        IconButton(
          tooltip: t.upload_picture,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          onPressed: _findImage,
        ),
        const SizedBox(width: 8),
      ],
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(widget.scope == null ? 116 : 68),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                key: const Key('search-draft'),
                controller: _filter,
                focusNode: focusNode,
                textInputAction: TextInputAction.search,
                autofocus: true,
                style: Theme.of(context).textTheme.bodyLarge,
                onTap: _suggest,
                onChanged: onChange,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
                  hintText: t.search_word_or_paste_link,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: t.clear,
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _filter.clear();
                          _resetSuggestions();
                          focusNode.requestFocus();
                        },
                      ),
                      IconButton(
                        tooltip: t.search,
                        icon: const Icon(Icons.search),
                        onPressed: _submit,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.scope == null) const SearchTabs(),
          ],
        ),
      ),
    );
  }

  void onChange(String query) {
    final word = query.trim();
    if (word.startsWith('https://')) {
      final uri = Uri.tryParse(word);
      if (uri != null && uri.host.isNotEmpty) {
        _resetSuggestions();
        Leader.pushWithUri(context, uri);
        _filter.clear();
        return;
      }
    }
    _suggest();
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
