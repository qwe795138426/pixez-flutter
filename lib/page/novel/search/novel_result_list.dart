import 'package:bot_toast/bot_toast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/component/novel_lighting_list.dart';
import 'package:pixez/page/novel/search/novel_search_page.dart';
import 'package:pixez/page/search/search_bar.dart'
    show ResultQueryButton, ResultToolbar;
import 'package:pixez/store/account_store.dart';

enum SearchDatePreset { none, day1, week1, month1, month6, year1, custom }

class NovelResultList extends ConsumerStatefulWidget {
  final String word;
  final VoidCallback? onEdit;
  final Key? resultsKey;

  const NovelResultList({
    super.key,
    required this.word,
    this.onEdit,
    this.resultsKey,
  });

  @override
  _NovelResultListState createState() => _NovelResultListState();
}

class _NovelResultListState extends ConsumerState<NovelResultList> {
  @override
  void initState() {
    futureGet = () => apiClient.getSearchNovel(widget.word);
    super.initState();
  }

  void _editNovel() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            Scaffold(body: NovelSearchPage(initialQuery: widget.word)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      child: Column(
        children: [
          ResultToolbar(
            query: ResultQueryButton(
              word: widget.word,
              onEdit: widget.onEdit ?? _editNovel,
            ),
            tools: [
              _buildDateRangeButton(),
              _buildStar(),
              IconButton(
                tooltip: I18n.of(context).filter,
                icon: const Icon(Icons.filter_alt_outlined),
                onPressed: () => _buildShowBottomSheet(context),
              ),
            ],
          ),
          Expanded(
            child: NovelLightingList(
              key: ValueKey((widget.resultsKey, futureGet)),
              // Binding already fetches the query; skip EasyRefresh's second fetch.
              isNested: true,
              futureGet: futureGet,
            ),
          ),
        ],
      ),
    );
  }

  List<int> starNum = [
    0,
    100,
    250,
    500,
    1000,
    5000,
    7500,
    10000,
    20000,
    30000,
    50000,
    100000,
  ];

  final sort = ["date_desc", "date_asc", "popular_desc"];
  static List<String> search_target = [
    "partial_match_for_tags",
    "exact_match_for_tags",
    "text",
    "keyword",
  ];
  String searchTarget = search_target[0];
  String selectSort = "date_desc";
  int selectStarNum = 0;

  String _getDatePresetLabel(BuildContext context, SearchDatePreset preset) {
    return switch (preset) {
      SearchDatePreset.none => I18n.of(context).date_preset_none,
      SearchDatePreset.day1 => I18n.of(context).date_preset_1day,
      SearchDatePreset.week1 => I18n.of(context).date_preset_1week,
      SearchDatePreset.month1 => I18n.of(context).date_preset_1month,
      SearchDatePreset.month6 => I18n.of(context).date_preset_6months,
      SearchDatePreset.year1 => I18n.of(context).date_preset_1year,
      SearchDatePreset.custom => I18n.of(context).date_preset_custom,
    };
  }

  Widget _buildDateRangeButton() {
    return PopupMenuButton<SearchDatePreset>(
      tooltip: I18n.of(context).date_preset_custom,
      icon: Icon(
        Icons.date_range,
        color: _dateTimeRange != null
            ? Theme.of(context).colorScheme.primary
            : null,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16.0)),
      ),
      onSelected: (preset) {
        if (preset == SearchDatePreset.custom) {
          _buildShowDateRange(context);
          return;
        }
        final now = DateTime.now();
        setState(() {
          _dateTimeRange = switch (preset) {
            SearchDatePreset.none => null,
            SearchDatePreset.day1 => DateTimeRange(
              start: now.subtract(const Duration(days: 1)),
              end: now,
            ),
            SearchDatePreset.week1 => DateTimeRange(
              start: now.subtract(const Duration(days: 7)),
              end: now,
            ),
            SearchDatePreset.month1 => DateTimeRange(
              start: now.subtract(const Duration(days: 30)),
              end: now,
            ),
            SearchDatePreset.month6 => DateTimeRange(
              start: now.subtract(const Duration(days: 180)),
              end: now,
            ),
            SearchDatePreset.year1 => DateTimeRange(
              start: now.subtract(const Duration(days: 365)),
              end: now,
            ),
            SearchDatePreset.custom => _dateTimeRange,
          };
        });
        _changeQueryParams();
      },
      itemBuilder: (context) {
        return SearchDatePreset.values.map((preset) {
          return PopupMenuItem<SearchDatePreset>(
            value: preset,
            child: Text(_getDatePresetLabel(context, preset)),
          );
        }).toList();
      },
    );
  }

  DateTimeRange? _dateTimeRange;

  Future _buildShowDateRange(BuildContext context) async {
    DateTimeRange? dateTimeRange = await showDateRangePicker(
      context: context,
      initialDateRange: _dateTimeRange,
      firstDate: DateTime.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch - (24 * 60 * 60 * 365 * 1000 * 8),
      ),
      lastDate: DateTime.now(),
    );
    if (dateTimeRange != null) {
      _dateTimeRange = dateTimeRange;
      setState(() {
        _changeQueryParams();
      });
    }
  }

  late FutureGet futureGet;
  var _starValue = 0;

  _changeQueryParams() {
    futureGet = () => apiClient.getSearchNovel(
      _starValue == 0 ? widget.word : '${widget.word} ${_starValue}users入り',
      search_target: searchTarget,
      sort: selectSort,
      start_date: _dateTimeRange?.start,
      end_date: _dateTimeRange?.end,
    );
  }

  void _buildShowBottomSheet(BuildContext context) {
    final t = I18n.of(context);
    final targets = [
      t.partial_match_for_tag,
      t.exact_match_for_tag,
      t.text,
      t.key_word,
    ];
    final sorts = [t.date_desc, t.date_asc, t.popular_desc];
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t.filter,
                        style: Theme.of(sheet).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(_changeQueryParams);
                        Navigator.of(sheet).pop();
                      },
                      child: Text(t.apply),
                    ),
                  ],
                ),
                for (final (i, label) in targets.indexed)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    title: Text(label),
                    selected: searchTarget == search_target[i],
                    trailing: searchTarget == search_target[i]
                        ? const Icon(Icons.check, size: 20)
                        : null,
                    onTap: () => update(() => searchTarget = search_target[i]),
                  ),
                const Divider(height: 24),
                for (final (i, label) in sorts.indexed)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    title: Text(label),
                    selected: selectSort == sort[i],
                    trailing: selectSort == sort[i]
                        ? const Icon(Icons.check, size: 20)
                        : null,
                    onTap: () {
                      final account = ref.read(accountStoreProvider).now;
                      if (account != null && i == 2 && account.isPremium == 0) {
                        BotToast.showText(text: 'not premium');
                        Navigator.of(sheet).pop();
                        return;
                      }
                      update(() => selectSort = sort[i]);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStar() {
    return PopupMenuButton(
      initialValue: _starValue,
      tooltip: I18n.of(context).total_bookmark,
      icon: const Icon(Icons.sort),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16.0)),
      ),
      itemBuilder: (context) {
        return starNum.map((int value) {
          if (value > 0) {
            return PopupMenuItem(
              value: value,
              child: Text("${value} users入り"),
              onTap: () {
                setState(() {
                  _starValue = value;
                  _changeQueryParams();
                });
              },
            );
          } else {
            return PopupMenuItem(
              value: value,
              child: Text("Default"),
              onTap: () {
                setState(() {
                  _starValue = value;
                  _changeQueryParams();
                });
              },
            );
          }
        }).toList();
      },
    );
  }
}
