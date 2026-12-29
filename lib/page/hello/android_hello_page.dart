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
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/page/hello/gallery_deck.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/constants.dart';
import 'package:pixez_deep_link/pixez_deep_link.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/hello/new/new_page.dart';
import 'package:pixez/page/hello/ranking/rank_page.dart';
import 'package:pixez/page/hello/recom/recom_spotlight_page.dart';
import 'package:pixez/page/hello/setting/setting_page.dart';
import 'package:pixez/page/login/login_page.dart';
import 'package:pixez/page/saucenao/saucenao_page.dart';
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/page/webview/saucenao_webview_page.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/fullscreen_store.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

class AndroidHelloPage extends ConsumerStatefulWidget {
  const AndroidHelloPage({Key? key}) : super(key: key);

  @override
  _AndroidHelloPageState createState() => _AndroidHelloPageState();
}

class _AndroidHelloPageState extends ConsumerState<AndroidHelloPage> {
  late int index;
  Timer? _exitWindow;
  bool _canExit = false;

  void toggleFullscreen() {
    ref.read(fullScreenStoreProvider.notifier).toggle();
  }

  @override
  Widget build(BuildContext context) {
    final accountState = ref.watch(accountStoreProvider);
    final platform = defaultTargetPlatform;
    if (accountState.now != null &&
        (platform == TargetPlatform.iOS ||
            platform == TargetPlatform.android)) {
      return _buildScaffold(context);
    }
    if (accountState.now == null && accountState.fetching) {
      return const Scaffold(body: ContentLoading());
    }
    return LoginPage();
  }

  Widget _buildScaffold(BuildContext context) {
    final fullscreen = ref.watch(fullScreenStoreProvider);
    final askBeforeExit = ref.watch(
      userSettingProvider.select((s) => s.isReturnAgainToExit),
    );
    final strings = I18n.of(context);
    final destinations = [
      (strings.home, Icons.collections_outlined, Icons.collections),
      (strings.rank, Icons.leaderboard_outlined, Icons.leaderboard),
      (strings.quick_view, Icons.dynamic_feed_outlined, Icons.dynamic_feed),
      (strings.search, Icons.search_rounded, Icons.search_rounded),
      (strings.more, Icons.tune_outlined, Icons.tune_rounded),
    ];
    final account = ref.watch(accountStoreProvider).now!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth > constraints.maxHeight;
        return PopScope(
          canPop: !askBeforeExit || _canExit,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop || !askBeforeExit || _canExit) return;
            setState(() => _canExit = true);
            _exitWindow?.cancel();
            _exitWindow = Timer(const Duration(seconds: 2), () {
              if (mounted) setState(() => _canExit = false);
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 1),
                content: Text(strings.return_again_to_exit),
              ),
            );
          },
          child: Scaffold(
            body: Row(
              children: [
                if (wide)
                  GalleryVisibility(
                    visible: !fullscreen,
                    axis: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NavigationRail(
                          scrollable: true,
                          labelType: constraints.maxHeight < 480
                              ? NavigationRailLabelType.selected
                              : NavigationRailLabelType.all,
                          selectedIndex: index,
                          onDestinationSelected: _select,
                          trailing: IconButton(
                            tooltip: account.name,
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    UsersPage(id: int.parse(account.userId)),
                              ),
                            ),
                            icon: CircleAvatar(
                              radius: 16,
                              backgroundImage: PixivProvider.url(
                                account.userImage,
                              ),
                            ),
                          ),
                          destinations: [
                            for (final (label, icon, selected) in destinations)
                              NavigationRailDestination(
                                icon: Icon(icon),
                                selectedIcon: Icon(selected),
                                label: Text(label),
                              ),
                          ],
                        ),
                        const VerticalDivider(width: 1),
                      ],
                    ),
                  ),
                Expanded(
                  key: const ValueKey('gallery-viewport'),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      GalleryDeck(
                        key: ValueKey(account.userId),
                        index: index,
                        itemBuilder: _destination,
                      ),
                      PositionedDirectional(
                        end: Gallery.gutter,
                        bottom: Gallery.gutter,
                        child: SafeArea(
                          top: false,
                          left: false,
                          child: AnimatedToggleFullscreenFAB(
                            isFullscreen: fullscreen,
                            toggleFullscreen: toggleFullscreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            bottomNavigationBar: wide
                ? null
                : GalleryVisibility(
                    visible: !fullscreen,
                    axis: Axis.vertical,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Divider(),
                        NavigationBar(
                          height: 68,
                          animationDuration: Gallery.motion(
                            context,
                            Gallery.controls,
                          ),
                          labelBehavior:
                              MediaQuery.textScalerOf(context).scale(12) > 16 ||
                                  constraints.maxWidth < 350
                              ? NavigationDestinationLabelBehavior
                                    .onlyShowSelected
                              : NavigationDestinationLabelBehavior.alwaysShow,
                          selectedIndex: index,
                          onDestinationSelected: _select,
                          destinations: [
                            for (final (label, icon, selected) in destinations)
                              NavigationDestination(
                                icon: Icon(icon),
                                selectedIcon: Icon(selected),
                                label: label,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _destination(BuildContext _, int index) => switch (index) {
    0 => const RecomSpolightPage(),
    1 => RankPage(),
    2 => const NewPage(),
    3 => const SearchPage(),
    _ => const SettingPage(),
  };

  void _select(int target) {
    HapticUtil.selectionClick();
    if (target == index) {
      ref.read(topStoreProvider).setTop('${target + 1}00');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => index = target);
  }

  late StreamSubscription _intentDataStreamSubscription;
  late final StreamSubscription<SaveStream> _saveSubscription;
  late final SaveStore _saveStore;
  bool hasNewVersion = false;

  @override
  void initState() {
    ref.read(fetcherProvider).context = context;
    Constants.type = 0;
    index = ref.read(userSettingProvider).materialWelcomePageIndex.clamp(0, 4);
    super.initState();
    _saveStore = ref.read(saveStoreProvider);
    _saveStore.ctx = context;
    _saveSubscription = _saveStore.saveStream.listen(_saveStore.listenBehavior);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) initPermission(context);
    });
    _intentDataStreamSubscription = ReceiveSharingIntent.instance
        .getMediaStream()
        .listen(
          (List<SharedMediaFile> value) {
            for (var i in value) {
              if (i.type == SharedMediaType.text) {
                _showChromeLink(i.path);
                continue;
              }
              if (i.type == SharedMediaType.image) {
                if (ref.read(userSettingProvider).useSaunceNaoWebview) {
                  Leader.push(context, SauncenaoWebview(path: i.path));
                } else {
                  Leader.push(context, SauceNaoPage(path: i.path));
                }
              }
            }
          },
          onError: (err) {
            print("getIntentDataStream error: $err");
          },
        );
    ReceiveSharingIntent.instance.getInitialMedia().then((
      List<SharedMediaFile> value,
    ) {
      if (!mounted) return;
      for (var i in value) {
        if (i.type == SharedMediaType.text) {
          _showChromeLink(i.path);
          continue;
        }
        if (i.type == SharedMediaType.image) {
          if (ref.read(userSettingProvider).useSaunceNaoWebview) {
            Leader.push(context, SauncenaoWebview(path: i.path));
          } else {
            Leader.push(context, SauceNaoPage(path: i.path));
          }
        }
      }
    });
    initPlatform();
  }

  VoidCallback? _LinkCloser = null;

  _showChromeLink(String link) {
    final numId = int.tryParse(link);
    if (numId != null) {
      Leader.push(context, SearchSuggestionPage(preword: link));
      return;
    }
    Uri? uri = Uri.tryParse(link);
    if (uri == null) return;
    if (uri.scheme == "pixiv") {
      if (uri.host.contains("account")) return;
    }
    _LinkCloser = BotToast.showCustomText(
      onlyOne: true,
      duration: Duration(seconds: 4),
      toastBuilder: (textCancel) => Align(
        alignment: Alignment(0, 0.8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0),
          child: Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            child: InkWell(
              onTap: () {
                if (_LinkCloser != null) _LinkCloser!();
                var uri = Uri.tryParse(link);
                if (uri != null) {
                  Leader.pushWithUri(context, uri);
                }
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.0,
                        vertical: 8.0,
                      ),
                      child: Text(link),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8.0),
                    child: IconButton(
                      icon: Icon(Icons.copy),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: link));
                        if (_LinkCloser != null) {
                          _LinkCloser!();
                        }
                      },
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8.0),
                    child: Icon(Icons.link_rounded),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  StreamSubscription? _sub;

  initPlatform() async {
    try {
      String? initLastLink = await DeepLinkPlugin.getLatestLink();
      if (!mounted) return;
      Uri? initialLink = initLastLink != null
          ? Uri.tryParse(initLastLink)
          : null;
      if (initialLink != null) Leader.pushWithUri(context, initialLink);
      _sub = DeepLinkPlugin.uriLinkStream.listen((Uri? link) {
        if (mounted && link != null) Leader.pushWithUri(context, link);
      }, onError: (Object _) {});
    } catch (e) {
      print(e);
    }
  }

  initPermission(BuildContext context) async {
    try {
      if (Platform.isAndroid && ref.read(userSettingProvider).saveMode != 1) {
        final info = await DeviceInfoPlugin().androidInfo;
        if (Constants.isGooglePlay && info.version.sdkInt >= 33) {
          return;
        }
        Permission permission = (info.version.sdkInt >= 33)
            ? Permission.photos
            : Permission.storage;
        var granted = await permission.status;
        if (!granted.isGranted) {
          var b = await permission.request();
          if (!b.isGranted) {
            if (context.mounted) _showPermissionDenied(context);
            return;
          }
        }
      }
    } catch (e) {}
  }

  _showPermissionDenied(BuildContext context) async {
    if (Prefer.getBool("storage_permission_denied") == true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(I18n.of(context).storage_permission_denied),
        action: SnackBarAction(
          label: I18n.of(context).dont_show_again,
          onPressed: () {
            Prefer.setBool("storage_permission_denied", true);
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _intentDataStreamSubscription.cancel();
    _exitWindow?.cancel();
    _sub?.cancel();
    _saveSubscription.cancel();
    if (identical(_saveStore.ctx, context)) _saveStore.ctx = null;
    super.dispose();
  }
}

/// Not a route hero: the upload action and artwork images have separate lives.
class AnimatedToggleFullscreenFAB extends StatelessWidget {
  const AnimatedToggleFullscreenFAB({
    super.key,
    required this.isFullscreen,
    required this.toggleFullscreen,
  });
  final bool isFullscreen;
  final Function toggleFullscreen;

  @override
  Widget build(BuildContext context) => GalleryVisibility(
    visible: isFullscreen,
    child: FloatingActionButton(
      heroTag: null,
      elevation: 0,
      tooltip: I18n.of(context).galleryExitFullscreen,
      backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
      onPressed: () => toggleFullscreen(),
      child: const Icon(Icons.close_fullscreen_rounded),
    ),
  );
}
