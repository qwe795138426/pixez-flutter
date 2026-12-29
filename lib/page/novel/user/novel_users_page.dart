import 'package:bot_toast/bot_toast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pixez/component/null_hero.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/page/user/profile_image.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/page/user/profile_summary.dart';
import 'package:pixez/page/novel/user/novel_user_bookmark_page.dart';
import 'package:pixez/page/novel/user/novel_user_work_page.dart';
import 'package:pixez/page/report/report_items_page.dart';
import 'package:pixez/page/user/detail/user_detail.dart';
import 'package:pixez/page/user/user_store.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:share_plus/share_plus.dart';

class NovelUsersPage extends ConsumerStatefulWidget {
  final int id;
  final String? heroTag;

  const NovelUsersPage({Key? key, required this.id, this.heroTag})
    : super(key: key);

  @override
  ConsumerState<NovelUsersPage> createState() => _NovelUsersPageState();
}

class _NovelUsersPageState extends ConsumerState<NovelUsersPage>
    with TickerProviderStateMixin {
  late TabController _tabController;
  late final String _workTag = '${identityHashCode(this)}work';
  late final String _bookMarkTag = '${identityHashCode(this)}bookmark';
  late ScrollController _scrollController;
  UserState _userState = const UserState();

  @override
  void initState() {
    _tabController = TabController(length: 3, vsync: this);
    _scrollController = ScrollController();
    super.initState();
    Future.microtask(() {
      ref.read(userStoreProvider(widget.id, null).notifier).firstFetch();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountStoreProvider.select((s) => s.now?.userId), (old, now) {
      if (old != now) {
        Future.microtask(() {
          if (mounted) {
            ref.read(userStoreProvider(widget.id, null).notifier).firstFetch();
          }
        });
      }
    });
    _userState = ref.watch(userStoreProvider(widget.id, null));
    if (_userState.userDetail == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _userState.errorMessage == null
            ? const Center(child: CircularProgressIndicator())
            : ContentFeedback(
                message: _userState.errorMessage == '404' ? '未找到该用户' : null,
                onRetry: () => ref
                    .read(userStoreProvider(widget.id, null).notifier)
                    .firstFetch(),
              ),
      );
    }
    return Scaffold(
      body: NestedScrollView(
        controller: _scrollController,
        headerSliverBuilder: (BuildContext context, bool? innerBoxIsScrolled) {
          return _HeaderSlivers(innerBoxIsScrolled, context);
        },
        body: TabBarView(
          controller: _tabController,
          children: [
            NovelUserWorkPage(id: widget.id, tag: _workTag),
            NovelUserBookmarkPage(id: widget.id, tag: _bookMarkTag),
            UserDetailPage(
              key: PageStorageKey('NovelTab2'),
              userDetail: _userState.userDetail,
              isNewNested: true,
              isNovel: true,
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _HeaderSlivers(bool? innerBoxIsScrolled, BuildContext context) {
    return [
      SliverOverlapAbsorber(
        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        sliver: SliverAppBar(
          pinned: true,
          elevation: 0.0,
          forceElevated: innerBoxIsScrolled ?? false,
          expandedHeight: 350 + MediaQuery.textScalerOf(context).scale(48) - 48,
          actions: <Widget>[
            IconButton(
              tooltip: '打开收藏',
              icon: const Icon(Icons.bookmarks_outlined),
              onPressed: () => _tabController.animateTo(1),
            ),
            IconButton(
              tooltip: '切换到插画主页',
              icon: const Icon(Icons.image_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => UsersPage(id: widget.id)),
              ),
            ),
            Builder(
              builder: (context) {
                return IconButton(
                  tooltip: I18n.of(context).share,
                  icon: Icon(Icons.share),
                  onPressed: () {
                    final box = context.findRenderObject() as RenderBox?;
                    final pos = box != null
                        ? box.localToGlobal(Offset.zero) & box.size
                        : null;
                    final link = "https://www.pixiv.net/users/${widget.id}";
                    SharePlus.instance.share(
                      ShareParams(text: link, sharePositionOrigin: pos),
                    );
                  },
                );
              },
            ),
            _buildPopMenu(context),
          ],
          flexibleSpace: FlexibleSpaceBar(
            collapseMode: CollapseMode.pin,
            background: Container(
              color: Theme.of(context).cardColor,
              child: Stack(
                children: <Widget>[
                  _buildBackground(context),
                  _buildFakeBg(context),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _buildHeader(context),
                        Container(
                          color: Theme.of(context).cardColor,
                          child: Column(
                            children: <Widget>[
                              _buildNameFollow(context),
                              _buildComment(context),
                              Tab(text: " "),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          bottom: ColoredTabBar(
            Theme.of(context).cardColor,
            TabBar(
              controller: _tabController,
              onTap: (index) {
                HapticUtil.selectionClick();
                if (_tabController.index == index &&
                    _scrollController.hasClients) {
                  _scrollController.animateTo(
                    0,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                  );
                }
              },
              indicatorSize: TabBarIndicatorSize.label,
              tabs: [
                Tab(text: I18n.of(context).works),
                Tab(text: I18n.of(context).bookmark),
                Tab(text: I18n.of(context).user_page_info_title),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildBackground(BuildContext context) {
    return Container(
      width: MediaQuery.of(context).size.width,
      height: MediaQuery.of(context).padding.top + 160,
      child: _userState.userDetail != null
          ? _userState.userDetail!.profile.background_image_url != null
                ? ProfileBackground(
                    url: _userState.userDetail!.profile.background_image_url!,
                    userId: widget.id,
                  )
                : Container(color: Theme.of(context).colorScheme.secondary)
          : Container(),
    );
  }

  PopupMenuButton<int> _buildPopMenu(BuildContext context) {
    return PopupMenuButton<int>(
      onSelected: (index) async {
        switch (index) {
          case 0:
            ref
                .read(userStoreProvider(widget.id, null).notifier)
                .follow(needPrivate: true);
            break;
          case 1:
            {
              final result = await showDialog(
                context: context,
                builder: (context) {
                  return AlertDialog(
                    title: Text('${I18n.of(context).block_user}?'),
                    actions: <Widget>[
                      TextButton(
                        child: Text("OK"),
                        onPressed: () {
                          Navigator.of(context).pop("OK");
                        },
                      ),
                      TextButton(
                        child: Text("CANCEL"),
                        onPressed: () {
                          Navigator.of(context).pop();
                        },
                      ),
                    ],
                  );
                },
              );
              if (result == "OK") {
                await ref
                    .read(muteStoreProvider.notifier)
                    .insertBanUserId(
                      widget.id.toString(),
                      _userState.userDetail!.user.name,
                    );
                Navigator.of(context).pop();
              }
            }
            break;
          case 2:
            {
              Clipboard.setData(
                ClipboardData(
                  text:
                      'painter:${_userState.userDetail?.user.name ?? ''}\npid:${widget.id}',
                ),
              );
              BotToast.showText(text: I18n.of(context).copied_to_clipboard);
              break;
            }
          case 3:
            {
              Reporter.show(
                context,
                () async => await ref
                    .read(muteStoreProvider.notifier)
                    .insertBanUserId(
                      widget.id.toString(),
                      _userState.userDetail!.user.name,
                    ),
              );
              break;
            }
          case 4:
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (BuildContext context) {
                  return UsersPage(id: widget.id);
                },
              ),
            );
          default:
        }
      },
      itemBuilder: (context) {
        return [
          PopupMenuItem<int>(
            value: 1,
            child: Text(I18n.of(context).block_user),
          ),
          PopupMenuItem<int>(
            value: 2,
            child: Text(I18n.of(context).copymessage),
          ),
          PopupMenuItem<int>(value: 3, child: Text(I18n.of(context).report)),
          PopupMenuItem<int>(
            value: 4,
            child: Text(I18n.of(context).illust_page),
          ),
        ];
      },
    );
  }

  Widget _buildFakeNameFollow(BuildContext context) {
    return Container(
      width: MediaQuery.of(context).size.width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _userState.user?.name ?? "",
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              _userState.userDetail == null
                  ? ""
                  : '${_userState.userDetail!.profile.total_follow_users} ${I18n.of(context).follow}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNameFollow(BuildContext context) {
    return Container(
      color: Theme.of(context).cardColor,
      width: MediaQuery.of(context).size.width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            ProfileSummary(
              detail: _userState.userDetail!,
              novel: true,
              onBookmarks: () => _tabController.animateTo(1),
              onSwitch: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => UsersPage(id: widget.id)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComment(BuildContext context) {
    return Container(
      color: Theme.of(context).cardColor,
      width: MediaQuery.of(context).size.width,
      height: 60,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0, horizontal: 16.0),
        child: SelectionContainer.disabled(
          child: SingleChildScrollView(
            child: Text(
              _userState.userDetail == null
                  ? ""
                  : '${_userState.userDetail!.user.comment}',
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Stack(
      children: <Widget>[
        Container(
          padding: EdgeInsets.only(top: 25),
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 55.0,
            child: Container(color: Theme.of(context).cardColor),
          ),
        ),
        Align(
          child: _buildAvatarFollow(context),
          alignment: Alignment.bottomCenter,
        ),
      ],
    );
  }

  Widget _buildAvatarFollow(BuildContext context) {
    final account = ref.watch(accountStoreProvider).now;
    return Container(
      child: Row(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 0.0,
            ),
            child: _userState.user != null
                ? NullHero(
                    tag:
                        _userState.user!.profileImageUrls.medium +
                        widget.heroTag.toString(),
                    child: PainterAvatar(
                      url: _userState.user!.profileImageUrls.medium,
                      size: Size(80, 80),
                      onTap: () => previewAvatar(
                        context,
                        _userState.user!,
                        ref.read(saveStoreProvider),
                      ),
                      id: _userState.user!.id,
                    ),
                  )
                : Container(width: 80, height: 80),
          ),
          Container(
            child: _userState.userDetail == null
                ? Container(
                    padding: const EdgeInsets.only(right: 16.0, bottom: 4.0),
                    child: CircularProgressIndicator(
                      color: Theme.of(context).colorScheme.secondary,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(right: 16.0, bottom: 4.0),
                    child: account?.userId == '${widget.id}'
                        ? const ContinueReadingButton()
                        : _userState.isFollow
                        ? MaterialButton(
                            textColor: Colors.white,
                            padding: EdgeInsets.symmetric(
                              horizontal: 20.0,
                              vertical: 0,
                            ),
                            color: Theme.of(context).colorScheme.secondary,
                            onPressed: () {
                              if (account != null) {
                                if (int.parse(account.userId) != widget.id) {
                                  ref
                                      .read(
                                        userStoreProvider(
                                          widget.id,
                                          null,
                                        ).notifier,
                                      )
                                      .follow(needPrivate: false);
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Who is the most beautiful person in the world?',
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                            child: Text(I18n.of(context).followed),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(20),
                              ),
                            ),
                          )
                        : OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18.0),
                              ),
                              side: BorderSide(),
                              padding: EdgeInsets.symmetric(
                                horizontal: 20.0,
                                vertical: 0,
                              ),
                            ),
                            onPressed: () {
                              if (account != null) {
                                if (int.parse(account.userId) != widget.id) {
                                  ref
                                      .read(
                                        userStoreProvider(
                                          widget.id,
                                          null,
                                        ).notifier,
                                      )
                                      .follow(needPrivate: false);
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Who is the most beautiful person in the world?',
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                            child: Text(
                              I18n.of(context).follow,
                              style: TextStyle(
                                color: Theme.of(context)
                                    .textTheme
                                    .bodyLarge!
                                    .color,
                              ),
                            ),
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFakeBg(BuildContext context) {
    return Align(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(height: 55, color: Theme.of(context).cardColor),
          Container(
            color: Theme.of(context).cardColor,
            child: Column(
              children: <Widget>[
                _buildFakeNameFollow(context),
                Container(height: 60),
                Tab(text: " "),
              ],
            ),
          ),
        ],
      ),
      alignment: Alignment.bottomCenter,
    );
  }
}
