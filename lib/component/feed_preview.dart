import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'image_activity.dart';

/// Defer offscreen work before the cache manager's FIFO download queue.
/// Only used for previews whose parent already reserves their full size.
class FeedPreview extends StatefulWidget {
  const FeedPreview({super.key, required this.child});
  final Widget child;

  @override
  State<FeedPreview> createState() => _FeedPreviewState();
}

class _FeedPreviewState extends State<FeedPreview> {
  ScrollPosition? _position;
  Timer? _timer;
  bool _ready = false;
  bool _active = true;
  bool _scheduled = false;
  bool _prefetchDue = false;

  final _activity = ImageActivity.instance;

  @override
  void initState() {
    super.initState();
    _activity.addListener(_activityChanged);
  }

  void _activityChanged() {
    _cancelPrefetch();
    if (_activity.releasePreviews || (!_active && _activity.conserve)) {
      if (_ready) setState(() => _ready = false);
    } else if (!_activity.paused) {
      _schedule();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _detach();
    // A retained tab still has a full-size viewport. Keep the outgoing frame
    // for the dissolve, but stop prefetch and let memory pressure release it.
    _active = TickerMode.valuesOf(context).enabled;
    if (!_active) return;
    _position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (_position == null) {
      if (!_activity.paused) _ready = true;
      return;
    }
    _position!.addListener(_schedule);
    _position!.isScrollingNotifier.addListener(_schedule);
    _schedule();
  }

  void _schedule() {
    if (_scheduled || !_active || _activity.paused) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && _active && !_activity.paused) _check();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _check() {
    final box = context.findRenderObject() as RenderBox;
    final RenderObject? viewport = RenderAbstractViewport.maybeOf(box);
    if (_position != null &&
        viewport is RenderBox &&
        box.attached &&
        box.hasSize) {
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final distance = top >= viewport.size.height
          ? top - viewport.size.height
          : -top - box.size.height;
      if (distance >= 0) {
        final low = imageCache.maximumSizeBytes <= 32 * 1024 * 1024;
        final screens =
            distance / viewport.size.height.clamp(1.0, double.infinity);
        // Slivers may keep many screens alive. Limit the actual image subtree
        // independently, with a small hysteresis band for direction changes.
        final radius = low ? .25 : .5;
        if (_activity.conserve || screens >= radius + (_ready ? .25 : 0)) {
          _cancelPrefetch();
          if (_ready) setState(() => _ready = false);
          return;
        }
        if (_ready) return;
        final position = _position!;
        if (position.isScrollingNotifier.value &&
            position.recommendDeferredLoading(context)) {
          _cancelPrefetch();
          return;
        }
        if (_timer != null) return;
        if (_prefetchDue && imageCache.pendingImageCount < (low ? 3 : 6)) {
          _show();
          return;
        }
        // Keep one deadline while this preview remains eligible, rather than
        // restarting it on every scroll tick. Recheck geometry and activity
        // after layout before admitting work, including backpressure retries.
        final delay = _prefetchDue
            ? const Duration(milliseconds: 250)
            : Duration(milliseconds: 45 + (screens.clamp(0, 3) * 100).round());
        _prefetchDue = false;
        _timer = Timer(delay, () {
          _timer = null;
          _prefetchDue = true;
          _schedule();
        });
        return;
      }
    }
    _show();
  }

  void _cancelPrefetch() {
    _timer?.cancel();
    _timer = null;
    _prefetchDue = false;
  }

  void _show() {
    _cancelPrefetch();
    if (!_ready && !_activity.paused) setState(() => _ready = true);
  }

  void _detach() {
    _cancelPrefetch();
    _position?.removeListener(_schedule);
    _position?.isScrollingNotifier.removeListener(_schedule);
    _position = null;
  }

  @override
  void dispose() {
    _activity.removeListener(_activityChanged);
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ready ? widget.child : const SizedBox.expand();
}
