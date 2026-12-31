import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pixez/component/selectable_html.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/selection_horizontal_scroll.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/picture/user_follow_button.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/series/illust_series_page.dart';
import 'package:pixez/page/user/user_store.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/store/book_tag_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez_text_processing/pixez_text_processing.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:share_plus/share_plus.dart';

class IllustDetailContent extends ConsumerStatefulWidget {
  // Let the final two-column row scroll above the 56dp bookmark button.
  static const relatedGridClearance = SliverToBoxAdapter(
    child: SafeArea(
      top: false,
      child: SizedBox(height: 56 + kFloatingActionButtonMargin),
    ),
  );

  final Illusts illusts;
  final VoidCallback loadAbout;
  const IllustDetailContent({
    super.key,
    required this.illusts,
    required this.loadAbout,
  });

  @override
  ConsumerState<IllustDetailContent> createState() =>
      _IllustDetailContentState();
}

class _IllustDetailContentState extends ConsumerState<IllustDetailContent> {
  late FocusNode _focusNode;
  String _selectedText = "";

  @override
  void initState() {
    _focusNode = FocusNode();
    super.initState();
    supportTranslateCheck();
    widget.loadAbout();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final illusts = widget.illusts;
    final illustStoreState = ref.watch(
      illustStoreProvider(illusts.id, illusts),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildInfoArea(context, illusts),
        _buildNameAvatar(context, illusts),
        _buildTagArea(context, illusts),
        _buildMetrics(context, illusts),
        _buildCaptionArea(illusts, illustStoreState),
        _buildCommentTextArea(context, illusts),
        const Divider(height: 24),
        GallerySection(title: I18n.of(context).about_picture),
      ],
    );
  }

  Widget _buildInfoArea(BuildContext context, Illusts data) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: 8.0),
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: SelectionArea(
              child: Text(
                data.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          if (data.series != null)
            GestureDetector(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => IllustSeriesPage(id: data.series!.id),
                  ),
                );
              },
              behavior: HitTestBehavior.opaque,
              child: Container(
                margin: EdgeInsets.only(left: 0, bottom: 0),
                alignment: Alignment.centerLeft,
                child: Text(
                  '${data.series?.title ?? ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildMetrics(BuildContext context, Illusts data) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _metric(Icons.visibility_outlined, data.totalView.toString()),
              _metric(Icons.favorite_border, data.totalBookmarks.toString()),
              _metric(Icons.schedule, data.createDate.toShortTime()),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: colorText(
                      '${I18n.of(context).illust_id} ${data.id}',
                      context,
                    ),
                  ),
                  IconButton(
                    tooltip:
                        '${I18n.of(context).copy} ${I18n.of(context).illust_id}',
                    icon: const Icon(Icons.copy, size: 16),
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    onPressed: () async {
                      final t = I18n.of(context);
                      var message = t.copied_to_clipboard;
                      try {
                        await Clipboard.setData(
                          ClipboardData(text: data.id.toString()),
                        );
                      } on PlatformException {
                        message = t.failed;
                      }
                      if (!context.mounted || widget.illusts.id != data.id)
                        return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          duration: const Duration(seconds: 1),
                          content: Text(message),
                        ),
                      );
                    },
                  ),
                ],
              ),
              colorText('${data.width} × ${data.height}', context),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(IconData icon, String value) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            value,
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  Widget colorText(String text, BuildContext context) {
    return SelectionArea(
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  Padding _buildTagArea(BuildContext context, Illusts data) {
    return Padding(
      padding: const EdgeInsets.only(left: 16.0, right: 16.0, top: 8.0),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 6,
        children: [
          if (data.illustAIType == 2)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: const BorderRadius.all(Radius.circular(8)),
              ),
              child: RichText(
                textAlign: TextAlign.start,
                text: TextSpan(
                  text: "${I18n.of(context).ai_generated}",
                  children: [
                    TextSpan(
                      text: " ",
                      style: Theme.of(context).textTheme.titleSmall!
                          .copyWith(fontSize: 12),
                    ),
                  ],
                  style: Theme.of(context).textTheme.titleSmall!
                      .copyWith(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
          for (var f in data.tags) buildRow(context, f),
        ],
      ),
    );
  }

  Widget _buildCaptionArea(Illusts data, IllustStoreState illustStoreState) {
    final caption = data.caption.isEmpty
        ? illustStoreState.illusts?.caption ?? ""
        : data.caption;
    if (caption.isEmpty && illustStoreState.captionFetchError == true) {
      return Container(
        margin: EdgeInsets.only(top: 4),
        child: Container(
          child: Center(
            child: InkWell(
              onTap: () {
                ref
                    .read(
                      illustStoreProvider(
                        widget.illusts.id,
                        widget.illusts,
                      ).notifier,
                    )
                    .fetch();
              },
              child: Icon(Icons.refresh),
            ),
          ),
        ),
      );
    }
    if (caption.isEmpty && illustStoreState.captionFetching == true) {
      return Container(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: CircularProgressIndicator(),
          ),
        ),
      );
    }
    if (caption.isEmpty) {
      return Container(height: 1);
    }
    return Container(
      margin: EdgeInsets.only(top: 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
        child: Container(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Container(
              width: double.infinity,
              child: SelectionArea(
                focusNode: _focusNode,
                onSelectionChanged: (value) {
                  _selectedText = value?.plainText ?? "";
                },
                contextMenuBuilder: (context, selectableRegionState) {
                  return _buildSelectionMenu(selectableRegionState, context);
                },
                child: SelectionHorizontalScroll(
                  child: SelectableHtml(data: caption.isEmpty ? "~" : caption),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool supportTranslate = false;

  AdaptiveTextSelectionToolbar _buildSelectionMenu(
    SelectableRegionState editableTextState,
    BuildContext context,
  ) {
    final List<ContextMenuButtonItem> buttonItems =
        editableTextState.contextMenuButtonItems;
    if (supportTranslate) {
      buttonItems.insert(
        buttonItems.length,
        ContextMenuButtonItem(
          label: I18n.of(context).translate,
          onPressed: () async {
            final selectionText = _selectedText;
            if (Platform.isIOS) {
              final box = context.findRenderObject() as RenderBox?;
              final pos = box != null
                  ? box.localToGlobal(Offset.zero) & box.size
                  : null;
              SharePlus.instance.share(
                ShareParams(text: selectionText, sharePositionOrigin: pos),
              );
              return;
            }
            await SupportorPlugin.start(selectionText);
            ContextMenuController.removeAny();
          },
        ),
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }

  Widget _buildCommentTextArea(BuildContext context, Illusts data) {
    return Center(
      child: Padding(
        padding: EdgeInsets.only(left: 16.0, right: 16.0),
        child: InkWell(
          onTap: () {
            Leader.push(context, CommentPage(id: data.id));
          },
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    Icons.comment,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  SizedBox(width: 4),
                  Text(
                    '${I18n.of(context).view_comment}${data.commentCountText}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future _longPressTag(BuildContext context, Tags f) async {
    switch (await showDialog(
      context: context,
      builder: (BuildContext context) {
        return SimpleDialog(
          title: RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: "${f.name}",
                  style: Theme.of(context).textTheme.bodyLarge!
                      .copyWith(color: Theme.of(context).colorScheme.primary),
                ),
                if (f.translatedName != null)
                  TextSpan(
                    text: "\n${"${f.translatedName}"}",
                    style: Theme.of(context).textTheme.bodyLarge!,
                  ),
              ],
            ),
          ),
          children: <Widget>[
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 0);
              },
              child: Text(I18n.of(context).ban),
            ),
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 1);
              },
              child: Text(I18n.of(context).bookmark),
            ),
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 2);
              },
              child: Text(I18n.of(context).copy),
            ),
          ],
        );
      },
    )) {
      case 0:
        {
          ref
              .read(muteStoreProvider.notifier)
              .insertBanTag(
                BanTagPersist(
                  name: f.name,
                  translateName: f.translatedName ?? "",
                ),
              );
        }
        break;
      case 1:
        {
          ref.read(bookTagStoreProvider.notifier).bookTag(f.name);
        }
        break;
      case 2:
        {
          HapticUtil.light();
          await Clipboard.setData(ClipboardData(text: f.name));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: Duration(seconds: 1),
              content: Text(I18n.of(context).copied_to_clipboard),
            ),
          );
        }
    }
  }

  Widget buildRow(BuildContext context, Tags f) {
    return GestureDetector(
      onLongPress: () async {
        HapticUtil.heavy();
        await _longPressTag(context, f);
      },
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) {
              return ResultPage(
                word: f.name,
                translatedName: f.translatedName ?? "",
              );
            },
          ),
        );
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: const BorderRadius.all(Radius.circular(12.5)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            RichText(
              textAlign: TextAlign.start,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              text: TextSpan(
                text: "#${f.name}",
                children: [
                  TextSpan(
                    text: " ",
                    style: Theme.of(context).textTheme.titleSmall!
                        .copyWith(fontSize: 12),
                  ),
                  if (f.translatedName != null)
                    TextSpan(
                      text: "${f.translatedName}",
                      style: Theme.of(context).textTheme.titleSmall!
                          .copyWith(fontSize: 12),
                    ),
                ],
                style: Theme.of(context).textTheme.titleSmall!.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: Theme.of(context).textTheme.bodySmall?.fontSize,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _push2UserPage(
    BuildContext context,
    Illusts illust,
    UserStoreProvider userProvider,
  ) async {
    await Leader.push(
      context,
      UsersPage(id: illust.user.id, heroTag: this.hashCode.toString()),
    );
    illust.user.isFollowed = ref.read(userProvider).isFollow;
  }

  Widget _buildNameAvatar(BuildContext context, Illusts illust) {
    // Same key as UsersPage uses so follow state stays in sync across pages.
    final userProvider = userStoreProvider(illust.user.id, null);
    final userState = ref.watch(userProvider);
    Future<void> open() => _push2UserPage(context, illust, userProvider);
    final avatar = Hero(
      tag: illust.user.profileImageUrls.medium + hashCode.toString(),
      child: PainterAvatar(
        url: illust.user.profileImageUrls.medium,
        id: illust.user.id,
        size: const Size(32, 32),
        onTap: open,
      ),
    );
    final name = Expanded(
      child: Hero(
        tag: illust.user.name + hashCode.toString(),
        child: SelectionArea(
          child: Text(
            illust.user.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
    );
    final follow = UserFollowButton(
      id: illust.user.id,
      followed: userState.user == null
          ? (illust.user.isFollowed ?? false)
          : userState.isFollow,
      onPressed: () =>
          ref.read(userProvider.notifier).follow(source: illust.user),
      onConfirm: (follow, restrict) => ref
          .read(userProvider.notifier)
          .followWithRestrict(follow, restrict, source: illust.user),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Gallery.gutter,
        vertical: 8,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Reserve the longer label even when not following, so toggling
          // follow cannot shift the author or push the action off-screen.
          final t = I18n.of(context);
          final label = TextPainter(
            text: TextSpan(
              text: '${t.follow}\n${t.followed}',
              style: DefaultTextStyle.of(context).style
                  .copyWith(fontSize: 14, fontWeight: FontWeight.w400),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final narrow = box.maxWidth < 120 + 30 + label.width;
          label.dispose();
          final author = InkWell(
            onTap: open,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Gallery.touch),
              child: Row(children: [avatar, const SizedBox(width: 8), name]),
            ),
          );
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [author, const SizedBox(height: 4), follow],
            );
          }
          return Row(
            children: [
              Expanded(child: author),
              const SizedBox(width: 8),
              follow,
            ],
          );
        },
      ),
    );
  }

  Future<void> supportTranslateCheck() async {
    if (!Platform.isAndroid) return;
    bool results = await SupportorPlugin.processText();
    if (mounted) {
      setState(() {
        supportTranslate = results;
      });
    }
  }
}
