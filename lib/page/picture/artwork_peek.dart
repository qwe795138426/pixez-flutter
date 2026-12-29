import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/detail_jump_button.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/models/illust.dart';

/// A short drag reveals the byline without moving the image or taking taps.
class ArtworkPeek extends StatefulWidget {
  const ArtworkPeek({
    super.key,
    required this.art,
    required this.anchor,
    required this.child,
  });

  final Illusts art;
  final GlobalKey anchor;
  final Widget child;

  @override
  State<ArtworkPeek> createState() => _ArtworkPeekState();
}

class _ArtworkPeekState extends State<ArtworkPeek> {
  static const _minDrag = 40.0;
  static const _maxDrag = 180.0;
  static const _settle = Duration(milliseconds: 180);
  Timer? _reveal;
  Timer? _dismiss;
  double? _start;
  double _inertia = 0;
  bool _fromTop = false;
  bool _visible = false;

  @override
  void dispose() {
    _reveal?.cancel();
    _dismiss?.cancel();
    super.dispose();
  }

  void _show(bool visible) {
    _dismiss?.cancel();
    if (_visible != visible) setState(() => _visible = visible);
    if (visible) {
      _dismiss = Timer(const Duration(seconds: 3), () => _show(false));
    }
  }

  bool _scroll(ScrollNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.vertical) return false;
    final p = event.metrics;
    if (event is ScrollStartNotification) {
      _reveal?.cancel();
      _start = event.dragDetails == null ? null : p.pixels;
      _inertia = 0;
      _fromTop = p.extentBefore < 1;
      if (_start == null) _show(false);
    } else if (event is ScrollUpdateNotification) {
      if (_start == null) return false;
      // A fling also passes through the short-drag range. Reject the whole
      // gesture once it travels too far, even if it bounces back.
      if (event.dragDetails == null) _inertia += (event.scrollDelta ?? 0).abs();
      if ((p.pixels - _start!).abs() > _maxDrag ||
          _inertia > 24 ||
          p.outOfRange) {
        _start = null;
        _show(false);
      }
    } else if (event is ScrollEndNotification) {
      final start = _start;
      _start = null;
      if (start == null) return false;
      // Keep the first peek discoverable. Further down, only a deliberate
      // backscroll should interrupt reading, not every short advance.
      final delta = p.pixels - start;
      if (!_canPreview(p) || (!_fromTop && delta >= _minDrag)) {
        _show(false);
      } else if (delta.abs() >= _minDrag) {
        _reveal = Timer(_settle, () {
          if (mounted && _canPreview(p)) {
            _show(true);
          }
        });
      }
    }
    return false;
  }

  bool _canPreview(ScrollMetrics p) {
    final detail = detailOffset(widget.anchor);
    return p.extentBefore >= 1 &&
        (detail == null || detail - p.pixels > p.viewportDimension - 24);
  }

  @override
  Widget build(BuildContext context) {
    final art = widget.art;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Stack(
      children: [
        Listener(
          // Cancel during touch slop too, before a second drag starts.
          onPointerDown: (_) => _reveal?.cancel(),
          child: NotificationListener<ScrollNotification>(
            onNotification: _scroll,
            child: widget.child,
          ),
        ),
        PositionedDirectional(
          start: 12,
          end: 84,
          bottom:
              MediaQuery.paddingOf(context).bottom +
              (art.type == 'manga' ? 56 : 16),
          child: IgnorePointer(
            child: GalleryVisibility(
              visible: _visible,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 420),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh.withValues(alpha: .96),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        art.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        art.user.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (art.tags.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          art.tags
                              .take(6)
                              .map((tag) => '#${tag.name}')
                              .join('  '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
