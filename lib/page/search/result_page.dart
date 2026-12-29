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

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/page/novel/search/novel_result_list.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/page/search/result/painter/search_result_painter_page.dart';
import 'package:pixez/page/search/result_illust_list.dart';
import 'package:pixez/page/search/search_bar.dart' show ResultQueryButton;
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/page/search/suggest/suggestion_store.dart';
import 'package:pixez/store/tag_history_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/utils/haptic_util.dart';

class ResultPage extends ConsumerStatefulWidget {
  final String word;
  final SearchScope scope;
  final String translatedName;

  const ResultPage({
    Key? key,
    required this.word,
    this.scope = SearchScope.artwork,
    this.translatedName = '',
  }) : super(key: key);

  @override
  _ResultPageState createState() => _ResultPageState();
}

class _ResultPageState extends ConsumerState<ResultPage>
    with SingleTickerProviderStateMixin {
  late final TabController tabs;
  late int index;
  late String _word;
  late Widget _results;
  bool _editing = false;

  void _sync() {
    if (tabs.indexIsChanging || tabs.index == index) return;
    index = tabs.index;
    SearchScope.values[index].select();
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    index = widget.scope.index;
    tabs = TabController(
      length: SearchScope.values.length,
      initialIndex: index,
      vsync: this,
    )..addListener(_sync);
    _commit(widget.word, translatedName: widget.translatedName);
  }

  void _edit() => setState(() => _editing = true);
  void _cancel() => setState(() => _editing = false);

  void _commit(String word, {String translatedName = ''}) {
    _editing = false;
    _word = word;
    // Refresh only the feeds. Their parents own the current filter settings.
    _results = TabBarView(
      controller: tabs,
      children: [
        ResultIllustList(word: word, onEdit: _edit, resultsKey: UniqueKey()),
        NovelResultList(word: word, onEdit: _edit, resultsKey: UniqueKey()),
        Column(
          children: [
            ResultQueryButton(word: word, onEdit: _edit),
            Expanded(
              child: SearchResultPainterPage(key: UniqueKey(), word: word),
            ),
          ],
        ),
      ],
    );
    ref
        .read(tagHistoryStoreProvider.notifier)
        .insert(
          TagsPersist(name: word, translatedName: translatedName),
          type: tabs.index,
        );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _editing) _cancel();
      },
      child: Stack(
        children: [
          Visibility(
            visible: !_editing,
            maintainState: true,
            child: _buildResults(),
          ),
          if (_editing)
            ProviderScope(
              overrides: [
                suggestionStoreProvider.overrideWith(SuggestionStore.new),
              ],
              child: SearchSuggestionPage(
                preword: _word,
                scope: SearchScope.values[tabs.index],
                onCancel: _cancel,
                onSearch: (word) => setState(() => _commit(word)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildResults() {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: SearchTabs(
          controller: tabs,
          onTap: (i) {
            HapticUtil.selectionClick();
            if (i == 0 && i == index && !tabs.indexIsChanging)
              ref.read(topStoreProvider).setTop('401');
            SearchScope.values[i].select();
          },
        ),
      ),
      body: _results,
    );
  }
}
