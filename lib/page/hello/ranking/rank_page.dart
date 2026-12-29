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

import 'package:flutter/foundation.dart' show defaultTargetPlatform, setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/gallery_tab_view.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/hello/ranking/ranking_mode/rank_mode_page.dart';
import 'package:pixez/page/hello/ranking/rank_store.dart';
import 'package:pixez/store/fullscreen_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';

class RankPage extends ConsumerStatefulWidget {
  const RankPage({super.key});
  @override
  ConsumerState<RankPage> createState() => _RankPageState();
}

class _RankPageState extends ConsumerState<RankPage>
    with AutomaticKeepAliveClientMixin {
  DateTime? _date;
  String? _preferredMode;
  late final StreamSubscription<String> _top;
  TabController? _tabs;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      if (!mounted) return;
      await ref.read(rankStoreProvider.notifier).init();
      if (mounted) setState(() => _ready = true);
    });
    _top = ref.read(topStoreProvider).topStream.listen((event) {
      if (event == '200' &&
          _tabs != null &&
          TickerMode.valuesOf(context).enabled) {
        ref.read(topStoreProvider).setTop('${201 + _tabs!.index}');
      }
    });
  }

  @override
  void dispose() {
    _top.cancel();
    super.dispose();
  }

  @override
  bool get wantKeepAlive => true;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(2007, 8),
      lastDate: now,
      locale: ref.read(userSettingProvider).locale,
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final rank = ref.watch(rankStoreProvider);
    final all = ref.read(rankStoreProvider.notifier).intialModeList;
    final strings = I18n.of(context);
    final labels = strings.mode_list.split(' ');
    String label(String mode) => labels[all.indexOf(mode)].replaceAll('_', ' ');
    final modes = rank.modeList.where(all.contains).toList();
    if (!_ready) return const SizedBox.expand();
    Future<void> save(Set<String> selected) async {
      if (modes.isNotEmpty && _tabs != null)
        _preferredMode = modes[_tabs!.index];
      final store = ref.read(rankStoreProvider.notifier);
      await store.saveChange({
        for (final (i, mode) in all.indexed) i: selected.contains(mode),
      });
      if (mounted) store.setInChoice(false);
    }

    if (rank.inChoice || modes.isEmpty) {
      _tabs = null;
      return SafeArea(
        bottom: false,
        child: _RankChoices(
          modes: all,
          label: label,
          initial: modes,
          onSave: save,
        ),
      );
    }
    final full = ref.watch(fullScreenStoreProvider);
    final date = _date;
    final dateLabel = date == null
        ? strings.galleryLatestRanking
        : MaterialLocalizations.of(context).formatShortDate(date);
    final query = date == null ? null : date.toIso8601String().split('T').first;
    return DefaultTabController(
      key: ValueKey(modes.join(',')),
      length: modes.length,
      initialIndex: modes
          .indexOf(_preferredMode ?? '')
          .clamp(0, modes.length - 1),
      animationDuration: Gallery.motion(context, Gallery.turn),
      child: Builder(
        builder: (context) {
          final tabs = _tabs = DefaultTabController.of(context);
          return Column(
            children: [
              GalleryVisibility(
                visible: !full,
                axis: Axis.vertical,
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          16,
                          0,
                          4,
                          0,
                        ),
                        child: Row(
                          children: [
                            if (MediaQuery.sizeOf(context).width >= 360 &&
                                MediaQuery.textScalerOf(context).scale(16) < 25)
                              Text(
                                strings.rank,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(
                                  onPressed: _pickDate,
                                  icon: const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 16,
                                  ),
                                  label: Text(
                                    dateLabel,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                            if (date != null)
                              IconButton(
                                tooltip: strings.galleryLatestRanking,
                                icon: const Icon(Icons.event_repeat_outlined),
                                onPressed: () => setState(() => _date = null),
                              ),
                            IconButton(
                              tooltip: strings.choice_you_like,
                              icon: const Icon(Icons.tune_rounded),
                              onPressed: () async {
                                final selected =
                                    await showModalBottomSheet<Set<String>>(
                                      context: context,
                                      isScrollControlled: true,
                                      useSafeArea: true,
                                      constraints: BoxConstraints(
                                        maxHeight:
                                            MediaQuery.sizeOf(context).height *
                                            .75,
                                        maxWidth: 560,
                                      ),
                                      builder: (sheet) => SafeArea(
                                        top: false,
                                        child: _RankChoices(
                                          modes: all,
                                          label: label,
                                          initial: modes,
                                          onCancel: () => Navigator.pop(sheet),
                                          onSave: (value) async =>
                                              Navigator.pop(sheet, value),
                                        ),
                                      ),
                                    );
                                if (mounted &&
                                    selected != null &&
                                    !setEquals(selected, modes.toSet()))
                                  await save(selected);
                              },
                            ),
                            if (defaultTargetPlatform == TargetPlatform.android)
                              IconButton(
                                tooltip: strings.galleryEnterFullscreen,
                                icon: const Icon(Icons.open_in_full_rounded),
                                onPressed: () => ref
                                    .read(fullScreenStoreProvider.notifier)
                                    .toggle(),
                              ),
                          ],
                        ),
                      ),
                      TabBar(
                        controller: tabs,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        onTap: (_) => HapticUtil.selectionClick(),
                        tabs: [
                          for (final mode in modes) Tab(text: label(mode)),
                        ],
                      ),
                      const Divider(),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: GalleryTabView(
                  key: ValueKey(query),
                  controller: tabs,
                  children: [
                    for (final (i, mode) in modes.indexed)
                      RankModePage(
                        key: ValueKey((mode, query)),
                        date: query,
                        mode: mode,
                        index: i,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Both the initial picker and the editor can scroll. Editing is a draft over
/// the ranked works: cancelling it must not refetch a mode or reset its offset.
class _RankChoices extends StatefulWidget {
  const _RankChoices({
    required this.modes,
    required this.label,
    required this.initial,
    required this.onSave,
    this.onCancel,
  });
  final List<String> modes, initial;
  final String Function(String) label;
  final Future<void> Function(Set<String>) onSave;
  final VoidCallback? onCancel;
  @override
  State<_RankChoices> createState() => _RankChoicesState();
}

class _RankChoicesState extends State<_RankChoices> {
  late final _chosen = widget.initial.toSet();
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final s = I18n.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    s.choice_you_like,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              if (widget.onCancel != null)
                IconButton(
                  tooltip: s.cancel,
                  onPressed: widget.onCancel,
                  icon: const Icon(Icons.close_rounded),
                ),
              IconButton(
                tooltip: s.save,
                icon: const Icon(Icons.check_rounded),
                onPressed: busy || _chosen.isEmpty
                    ? null
                    : () async {
                        setState(() => busy = true);
                        try {
                          await widget.onSave(_chosen);
                        } finally {
                          if (mounted) setState(() => busy = false);
                        }
                      },
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(Gallery.gutter),
            children: [
              Wrap(
                spacing: Gallery.gap,
                runSpacing: 4,
                children: [
                  for (final mode in widget.modes)
                    FilterChip(
                      label: Text(widget.label(mode)),
                      selected: _chosen.contains(mode),
                      onSelected: (v) => setState(() {
                        if (v) {
                          _chosen.add(mode);
                        } else {
                          _chosen.remove(mode);
                        }
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
