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
import 'package:pixez/component/gallery_tab_view.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/follow/follow_list.dart';
import 'package:pixez/page/hello/new/illust/new_illust_page.dart';
import 'package:pixez/page/preview/preview_page.dart';
import 'package:pixez/page/user/bookmark/bookmark_page.dart';
import 'package:pixez/page/watchlist/watchlist.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/utils/haptic_util.dart';

class NewPage extends ConsumerStatefulWidget {
  final String newRestrict, bookRestrict, painterRestrict;

  const NewPage({
    Key? key,
    this.newRestrict = "public",
    this.bookRestrict = "public",
    this.painterRestrict = "public",
  }) : super(key: key);

  @override
  _NewPageState createState() => _NewPageState();
}

class _NewPageState extends ConsumerState<NewPage>
    with AutomaticKeepAliveClientMixin {
  TabController? _tabs;
  final _watch = ScrollController();
  final _following = ScrollController();
  late final StreamSubscription<String> _top;

  void _reselect(int i) {
    if (i < 2) {
      ref.read(topStoreProvider).setTop('${301 + i}');
    } else {
      Gallery.scrollToStart(context, i == 2 ? _watch : _following);
    }
  }

  @override
  void initState() {
    super.initState();
    _top = ref.read(topStoreProvider).topStream.listen((event) {
      if (event == '300' &&
          _tabs != null &&
          TickerMode.valuesOf(context).enabled)
        _reselect(_tabs!.index);
    });
  }

  @override
  void dispose() {
    _top.cancel();
    _watch.dispose();
    _following.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final account = ref.watch(accountStoreProvider).now;
    if (account != null) {
      final id = int.parse(account.userId);
      final strings = I18n.of(context);
      return DefaultTabController(
        length: 4,
        animationDuration: Gallery.motion(context, Gallery.turn),
        child: Builder(
          builder: (context) {
            final tabs = _tabs = DefaultTabController.of(context);
            return Column(
              children: [
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: ListenableBuilder(
                            listenable: tabs,
                            builder: (context, _) {
                              // TabBar calls animateTo *before* onTap. Compare with the index
                              // presented to the user, not the newly assigned controller index.
                              final selected = tabs.index;
                              return TabBar(
                                controller: tabs,
                                isScrollable: true,
                                tabAlignment: TabAlignment.start,
                                onTap: (i) {
                                  HapticUtil.selectionClick();
                                  if (selected == i) _reselect(i);
                                },
                                tabs: [
                                  for (final label in [
                                    strings.news,
                                    strings.bookmark,
                                    strings.watchlist,
                                    strings.news_follow_title,
                                  ])
                                    Tab(text: label),
                                ],
                              );
                            },
                          ),
                        ),
                        IconButton(
                          tooltip: account.name,
                          icon: CircleAvatar(
                            radius: 15,
                            backgroundImage: PixivProvider.url(
                              account.userImage,
                            ),
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => UsersPage(id: id),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(),
                Expanded(
                  child: GalleryTabView(
                    controller: tabs,
                    children: [
                      const NewIllustPage(),
                      BookmarkPage(
                        isNested: false,
                        id: id,
                        restrict: widget.bookRestrict,
                      ),
                      WatchlistPage(scrollController: _watch),
                      FollowList(id: id, scrollController: _following),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }
    _tabs = null;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: TabBar(
            onTap: (i) {
              HapticUtil.selectionClick();
            },
            tabs: [
              Tab(
                child: Text(
                  '${I18n.of(context).follow}${I18n.of(context).news}',
                ),
              ),
              Tab(
                child: Text(
                  '${I18n.of(context).personal}${I18n.of(context).bookmark}',
                ),
              ),
              Tab(
                child: Text(
                  '${I18n.of(context).follow}${I18n.of(context).painter}',
                ),
              ),
            ],
          ),
        ),
        body: TabBarView(
          children: <Widget>[LoginInFirst(), LoginInFirst(), LoginInFirst()],
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
