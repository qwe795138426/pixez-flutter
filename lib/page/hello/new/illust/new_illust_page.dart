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

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_page.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/store/top_store.dart';

class NewIllustPage extends ConsumerStatefulWidget {
  final String restrict;

  const NewIllustPage({Key? key, this.restrict = "all"}) : super(key: key);

  @override
  _NewIllustPageState createState() => _NewIllustPageState();
}

class _NewIllustPageState extends ConsumerState<NewIllustPage> {
  late String _restrict = widget.restrict;
  late ApiForceSource _source = _request(_restrict);
  late final StreamSubscription<String> _top;
  final _scroll = ScrollController();

  ApiForceSource _request(String restrict) => ApiForceSource(
    futureGet: (force) => apiClient.getFollowIllusts(restrict, force: force),
    glanceKey: 'follow_illust',
  );

  @override
  void initState() {
    super.initState();
    _top = ref.read(topStoreProvider).topStream.listen((event) {
      if (event == '301' && TickerMode.valuesOf(context).enabled)
        Gallery.scrollToStart(context, _scroll);
    });
  }

  @override
  void dispose() {
    _top.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = I18n.of(context);
    return Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: Gallery.gutter,
              vertical: 2,
            ),
            child: Row(
              spacing: Gallery.gap,
              children: [
                for (final (id, label) in [
                  ('all', s.all),
                  ('public', s.public),
                  ('private', s.private),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _restrict == id,
                    onSelected: (_) {
                      if (id != _restrict)
                        setState(() {
                          _restrict = id;
                          _source = _request(id);
                        });
                    },
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: LightingList(
            key: ValueKey(_restrict),
            source: _source,
            scrollController: _scroll,
            portal: 'new',
          ),
        ),
      ],
    );
  }
}
