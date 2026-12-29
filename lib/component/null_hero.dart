/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful, but WITHOUT ANY
 *  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 *  FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with
 *  this program. If not, see <http://www.gnu.org/licenses/>.
 */

import 'dart:math' show max;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/models/illust.dart';

class NullHero extends StatefulWidget {
  final String? tag;
  final Widget child;

  final double? aspectRatio;

  final Illusts? _cover;

  const NullHero({super.key, this.tag, required this.child, this.aspectRatio})
    : _cover = null;

  // Only the first detail page represents the card's cover. Other heroes
  // (avatars, series labels, etc.) never borrow a frame from another route.
  NullHero.cover({
    super.key,
    this.tag,
    required this.child,
    required Illusts art,
  }) : _cover = art,
       aspectRatio = art.width / art.height;

  @override
  State<NullHero> createState() => _NullHeroState();
}

class _NullHeroState extends State<NullHero> {
  ui.Image? _preview;
  bool _captured = false;
  String? _retryUrl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_captured) {
      _captured = true;
      _scheduleCapture();
    }
  }

  void _scheduleCapture() {
    final cover = widget._cover;
    if (widget.tag == null || cover == null) return;
    final tag = widget.tag;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          tag != widget.tag ||
          cover.id != widget._cover?.id ||
          _preview != null)
        return;
      _captureSource(cover);
      if (_preview != null) setState(() {});
    });
  }

  void _captureSource(Illusts cover) {
    // A feed decode is deliberately smaller than a detail decode. On reduced
    // motion the Hero can finish before that second decode. Borrow the live
    // source Hero frame once, without changing cache keys or requesting bytes.
    final overlay = Navigator.maybeOf(context, rootNavigator: true)?.overlay;
    if (overlay == null) return;
    void image(RenderObject node) {
      if (_preview != null) return;
      if (node is RenderImage &&
          node.image != null &&
          node.attached &&
          node.hasSize) {
        _preview = node.image!.clone();
        return;
      }
      node.visitChildren(image);
    }

    // A list tile can be recycled. A matching Hero tag alone is not evidence
    // that the decoded image still represents this work (or this page).
    final firstPage = cover.metaPages.firstOrNull?.imageUrls;
    final urls = {
      cover.imageUrls.medium,
      cover.imageUrls.large,
      cover.imageUrls.squareMedium,
      cover.metaSinglePage?.originalImageUrl,
      firstPage?.medium,
      firstPage?.large,
      firstPage?.squareMedium,
      firstPage?.original,
    };
    void source(Element element) {
      if (_preview != null || element == context) return;
      final candidate = element.widget;
      if (candidate is Hero && candidate.tag == widget.tag) {
        final picture = candidate.child;
        if (picture is PixivImage && urls.contains(picture.url)) {
          final object = element.findRenderObject();
          if (object != null) image(object);
        }
      } else {
        element.visitChildren(source);
      }
    }

    overlay.context.visitChildElements(source);
  }

  @override
  void didUpdateWidget(NullHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final child = widget.child;
    if (child is! PixivImage || child.url != _retryUrl) _retryUrl = null;
    if (oldWidget.tag != widget.tag ||
        oldWidget._cover?.id != widget._cover?.id) {
      final previous = _preview;
      _preview = null;
      _scheduleCapture();
      // RawImage from the previous build may still be painted this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    }
  }

  @override
  void dispose() {
    _preview?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only a dedicated cover reserves image geometry without a Hero flight.
    if (widget.tag == null && widget._cover == null) return widget.child;
    final ratio = widget.aspectRatio;
    final hasRatio = ratio != null && ratio.isFinite && ratio > 0;
    final image = _preview == null || !hasRatio
        ? widget.child
        : Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(
                child: RawImage(image: _preview, fit: BoxFit.contain),
              ),
              widget.child,
            ],
          );
    final content = widget.tag == null
        ? image
        : Hero(
            tag: widget.tag!,
            createRectTween: hasRatio
                ? (begin, end) => RectTween(begin: begin, end: end)
                : null,
            child: image,
          );
    // Reserve final geometry even while the target network frame is cold.
    if (!hasRatio) return content;
    final frame = AspectRatio(aspectRatio: ratio, child: content);
    final child = widget.child;
    if (widget._cover == null || child is! PixivImage) return frame;
    // Only a failed cover needs two touch rows below the status bar: the
    // artwork toolbar and the retry button. Preserve the normal Hero size.
    final retry = _retryUrl == child.url;
    var minHeight = 0.0;
    if (retry) {
      final row = max(48.0, MediaQuery.textScalerOf(context).scale(20) + 12);
      // Toolbar inset, gap between controls, retry bottom inset.
      minHeight = MediaQuery.paddingOf(context).top + 2 * row + 8 + 8 + 4;
    }
    return CoverRetryScope(
      url: child.url,
      ready: retry,
      onChanged: (visible) =>
          setState(() => _retryUrl = visible ? child.url : null),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: frame,
      ),
    );
  }
}
