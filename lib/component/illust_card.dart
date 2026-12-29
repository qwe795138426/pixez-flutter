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

import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/star_icon.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/er/illust_cacher.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/picture/picture_list_page.dart';
import 'package:pixez/page/picture/tag_for_illust_page.dart';
import 'package:pixez/page/series/illust_series_page.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';

class IllustCard extends ConsumerStatefulWidget {
  final Illusts illusts;
  final List<Illusts>? illustsList;
  final bool needToBan;

  /// Tag of the feed's [lightingStoreProvider] instance, used by
  /// [PictureListPage] to load the next page. Null when the card is shown
  /// outside a lighting feed (no "next page" support).
  final String? lightingStoreTag;

  IllustCard({
    required this.illusts,
    this.lightingStoreTag,
    this.illustsList,
    this.needToBan = false,
  });

  @override
  ConsumerState<IllustCard> createState() => _IllustCardState();
}

class _IllustCardState extends ConsumerState<IllustCard> {
  late String tag;
  bool _pressed = false;

  IllustStoreProvider get _illustStoreProvider =>
      illustStoreProvider(widget.illusts.id, widget.illusts);

  @override
  void initState() {
    tag = this.hashCode.toString();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final userSetting = ref.watch(userSettingProvider);
    final obscured =
        userSetting.hIsNotAllow &&
        widget.illusts.tags.any((t) => t.name.startsWith('R-18'));
    return _tile(context, userSetting, obscured: obscured);
  }

  _onLongPressSave() async {
    HapticUtil.heavy();
    final userSetting = ref.read(userSettingProvider);
    if (userSetting.longPressSaveConfirm) {
      final result = await showDialog(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: Text(I18n.of(context).save),
            content: Text(widget.illusts.title),
            actions: <Widget>[
              TextButton(
                child: Text(I18n.of(context).cancel),
                onPressed: () {
                  Navigator.of(context).pop(false);
                },
              ),
              TextButton(
                child: Text(I18n.of(context).ok),
                onPressed: () {
                  Navigator.of(context).pop(true);
                },
              ),
            ],
          );
        },
      );
      if (result != true || !mounted) {
        return;
      }
    }
    ref.read(saveStoreProvider).saveImage(widget.illusts);
    if (userSetting.starAfterSave &&
        (ref.read(_illustStoreProvider).state == 0)) {
      bool success = await ref
          .read(_illustStoreProvider.notifier)
          .star(
            restrict: userSetting.defaultPrivateLike ? "private" : "public",
          );
      if (mounted && success && userSetting.followAfterStar) {
        await ref.read(_illustStoreProvider.notifier).followAfterStar();
      }
    }
  }

  Widget _buildPic(String tag, bool tooLong, UserSettingState userSetting) {
    final url = switch (userSetting.feedPreviewQuality) {
      0 => widget.illusts.imageUrls.medium,
      1 => widget.illusts.imageUrls.large,
      2 =>
        widget.illusts.metaSinglePage?.originalImageUrl ??
            widget.illusts.metaPages.firstOrNull?.imageUrls?.original ??
            widget.illusts.imageUrls.large,
      _ => widget.illusts.imageUrls.medium,
    };
    final quality = IllustQualityExtension.fromValue(
      userSetting.feedPreviewQuality,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final pixels =
            (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil();
        return Hero(
          tag: tag,
          createRectTween: (begin, end) => RectTween(begin: begin, end: end),
          flightShuttleBuilder: (_, _, direction, from, to) {
            final thumbnail = direction == HeroFlightDirection.push ? from : to;
            return (thumbnail.widget as Hero).child;
          },
          child: PixivImage(
            tooLong ? widget.illusts.imageUrls.squareMedium : url,
            fit: BoxFit.fitWidth,
            fade: false,
            placeWidget: const SizedBox.expand(),
            decodeWidth: pixels > 0 ? ((pixels + 63) ~/ 64) * 64 : null,
            cacheHeaderData: tooLong
                ? null
                : PixEzCacheHeaderData(key: tag, quality: quality),
          ),
        );
      },
    );
  }

  Widget _tile(
    BuildContext context,
    UserSettingState settings, {
    required bool obscured,
  }) {
    final art = widget.illusts;
    final tooLong = art.height > art.width * 3;
    final ratio = tooLong || art.width <= 0 || art.height <= 0
        ? 1.0
        : art.width / art.height;
    final badges = [
      if (settings.feedAIBadge && art.illustAIType == 2) 'AI',
      if (art.type != 'illust') art.type,
      if (art.pageCount > 1 || art.metaPages.isNotEmpty)
        '×${art.pageCount > 1 ? art.pageCount : art.metaPages.length}',
    ];
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: Gallery.radius,
        clipBehavior: Clip.antiAlias,
        child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Semantics(
                button: true,
                label: '${art.title}, ${art.user.name}',
                child: InkWell(
                  onTap: () => _buildInkTap(context, tag),
                  onLongPress: _buildLongPressToSaveHint,
                  onHighlightChanged: (v) => setState(() => _pressed = v),
                  // Keep a failed PixivImage's own Retry button above the tile gesture.
                  child: obscured
                      ? Image.asset(Constants.no_h, fit: BoxFit.cover)
                      : _buildPic(tag, tooLong, settings),
                ),
              ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _pressed ? 1 : 0,
                  duration: Gallery.motion(context, Gallery.controls),
                  child: const ColoredBox(color: Color(0x14000000)),
                ),
              ),
              if (!obscured && badges.isNotEmpty)
                PositionedDirectional(
                  top: 6,
                  start: 6,
                  end: 6,
                  child: IgnorePointer(
                    child: Align(
                      alignment: AlignmentDirectional.topEnd,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.all(Radius.circular(6)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            badges.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (!obscured)
                PositionedDirectional(
                  bottom: 0,
                  end: 0,
                  child: _buildStar(context),
                ),
              if (art.series case final series? when !obscured)
                PositionedDirectional(
                  bottom: 0,
                  start: 0,
                  child: IconButton(
                    tooltip: series.title,
                    icon: const Icon(
                      Icons.collections_bookmark_outlined,
                      size: 18,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.surface
                          .withValues(alpha: .94),
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => IllustSeriesPage(id: series.id),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  _buildLongPressToSaveHint() async {
    if (Platform.isIOS) {
      final firstLongPress = await Prefer.getBool("first_long_press") ?? true;
      if (firstLongPress) {
        await Prefer.setBool("first_long_press", false);
        await showDialog(
          context: context,
          builder: (context) {
            return AlertDialog(
              title: Text('长按保存'),
              content: Text('长按卡片将会保存插画到相册'),
              actions: <Widget>[
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                  },
                  child: Text(I18n.of(context).ok),
                ),
              ],
            );
          },
        );
      }
    }
    if (mounted) _onLongPressSave();
  }

  Future<void> _buildInkTap(BuildContext context, String heroTag) async {
    HapticUtil.selectionClick();
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) {
          if (widget.illustsList != null) {
            return PictureListPage(
              heroString: heroTag,
              illusts: widget.illusts,
              lightingStoreTag: widget.lightingStoreTag,
              illustsList: widget.illustsList!,
            );
          }
          return IllustLightingPage(
            id: widget.illusts.id,
            heroString: heroTag,
            illusts: widget.illusts,
          );
        },
      ),
    );
  }

  Widget _buildStar(BuildContext context) {
    final state = ref.watch(_illustStoreProvider.select((s) => s.state));
    return Semantics(
      button: true,
      toggled: state != 0,
      label: I18n.of(context).bookmark,
      child: InkResponse(
        onTap: _onStar,
        radius: 24,
        onLongPress: () async {
          HapticUtil.heavy();
          final result = await showModalBottomSheet(
            context: context,
            clipBehavior: Clip.hardEdge,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            constraints: BoxConstraints.expand(
              height: MediaQuery.of(context).size.height * .618,
            ),
            isScrollControlled: true,
            builder: (_) => TagForIllustPage(id: widget.illusts.id),
          );
          if (mounted && (result?.isNotEmpty ?? false)) {
            LPrinter.d(result);
            String restrict = result['restrict'];
            List<String>? tags = result['tags'];
            ref
                .read(_illustStoreProvider.notifier)
                .star(restrict: restrict, tags: tags, force: true);
          }
        },
        child: SizedBox.square(
          dimension: Gallery.touch,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Theme.of(context).colorScheme.surface
                    .withValues(alpha: .94),
              ),
              child: IconTheme(
                data: const IconThemeData(size: 19),
                child: StarIcon(state: state),
              ),
            ),
          ),
        ),
      ),
    );
  }

  _onStar() async {
    final userSetting = ref.read(userSettingProvider);
    if (userSetting.saveAfterStar &&
        (ref.read(_illustStoreProvider).state == 0)) {
      ref.read(saveStoreProvider).saveImage(widget.illusts);
    }
    // TODO: 添加配置项 开关和过滤器
    final List<String>? tags;
    if (userSetting.autoTagWhenStar) {
      final filters = [RegExp(r"\d+users入り")];
      tags = widget.illusts.tags
          .map((tag) => tag.name)
          .where((tag) => !filters.any((regex) => regex.hasMatch(tag)))
          .toList();
    } else {
      tags = null;
    }
    bool success = await ref
        .read(_illustStoreProvider.notifier)
        .star(
          restrict: userSetting.defaultPrivateLike ? "private" : "public",
          tags: tags,
        );
    if (mounted && success && userSetting.followAfterStar) {
      bool followSuccess = await ref
          .read(_illustStoreProvider.notifier)
          .followAfterStar();
      if (mounted && followSuccess) {
        BotToast.showText(
          text: "${widget.illusts.user.name} ${I18n.of(context).followed}",
        );
      }
    }
  }
}

class TrianglePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    var paint = Paint()
      ..color = Colors.yellow
      ..style = PaintingStyle.fill;

    var path = Path();
    path.moveTo(0, 0);
    path.lineTo(size.width, 0);
    path.lineTo(0, size.height);
    path.lineTo(0, 0);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) {
    return false;
  }
}
