import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:pixez/models/novel_viewer_persist.dart';

/// Use two lazy lists meeting at the target row. A distant jump doesn't have
/// to estimate heights or lay out the preceding thousands of paragraphs.
class ParagraphView extends StatefulWidget {
  const ParagraphView({
    required super.key,
    required this.initial,
    required this.count,
    required this.builder,
    required this.onProgress,
  });

  final NovelPosition initial;
  final int count;
  final IndexedWidgetBuilder builder;
  final void Function(NovelPosition position, double progress, bool settled)
  onProgress;

  @override
  State<ParagraphView> createState() => ParagraphViewState();
}

class ParagraphViewState extends State<ParagraphView> {
  late int _pivot = (widget.initial.row ?? 0).clamp(0, widget.count - 1);
  final _scroll = ScrollController(keepScrollOffset: false);
  GlobalKey _before = GlobalKey();
  GlobalKey _after = GlobalKey();
  NovelPosition? _last;
  bool _aligning = true;
  bool _scheduled = false;
  bool _settled = false;
  bool get scrollable =>
      _scroll.hasClients &&
      _scroll.position.hasContentDimensions &&
      _scroll.position.maxScrollExtent > _scroll.position.minScrollExtent;

  @override
  void initState() {
    super.initState();
    _align(widget.initial);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Coordinates are relative to the viewport, independent of the app bar,
  // status bar, and of the growth direction of either sliver.
  Iterable<({int row, double top, double height})> _visible() sync* {
    for (final key in [_before, _after]) {
      final list = key.currentContext?.findRenderObject() as RenderSliverList?;
      if (list == null || !list.attached || list.geometry?.visible != true)
        continue;
      final viewport = RenderAbstractViewport.of(list);
      for (
        var child = list.firstChild;
        child != null;
        child = list.childAfter(child)
      ) {
        final i = list.indexOf(child);
        yield (
          row: key == _before ? _pivot - 1 - i : _pivot + i,
          top: child.localToGlobal(Offset.zero, ancestor: viewport).dy,
          height: child.size.height,
        );
      }
    }
  }

  NovelPosition? _capture() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions)
      return null;
    final p = _scroll.position;
    for (final item in _visible()) {
      if (item.top <= .01 && item.top + item.height > .01) {
        return NovelPosition(
          (p.pixels - p.minScrollExtent).clamp(0.0, double.maxFinite),
          row: item.row,
          within: (-item.top / item.height).clamp(0, 1),
        );
      }
    }
    return null;
  }

  void _report(bool settled) {
    final position = _capture();
    if (position == null) return;
    _last = position;
    final p = _scroll.position;
    final progress = p.extentAfter <= .01
        ? 1.0
        : ((position.row! + position.within) / (widget.count - 1)).clamp(
            0.0,
            1.0,
          );
    widget.onProgress(position, progress, settled);
  }

  void jump(int row, {double within = 0}) {
    setState(() {
      _pivot = row.clamp(0, widget.count - 1);
      _before = GlobalKey();
      _after = GlobalKey();
    });
    _align(NovelPosition(0, row: _pivot, within: within));
  }

  void _align(
    NovelPosition target, {
    int corrections = 2,
    double? previousHeight,
  }) {
    final key = _after;
    _aligning = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || key != _after || !_scroll.hasClients) return;
      final p = _scroll.position;
      var pixels = target.offset;
      double? height;
      if (target.row != null) {
        final item = _visible().where((e) => e.row == target.row).firstOrNull;
        if (item == null && target.row != _pivot) {
          jump(target.row!, within: target.within);
          return;
        }
        height = item?.height;
        if (height != previousHeight) corrections = 2;
        pixels = item == null
            ? 0
            : p.pixels + item.top + item.height * target.within;
      }
      // An old offset has no row. Let the lazy list find its actual limit
      // instead of clipping to the estimate from the header and first line.
      if (target.row != null)
        pixels = pixels.clamp(p.minScrollExtent, p.maxScrollExtent);
      if ((pixels - p.pixels).abs() > .01 && corrections > 0) {
        _scroll.jumpTo(pixels);
        // Keep the original target through the relayout caused by jumpTo.
        // Do not persist an intermediate frame or recapture it as the anchor.
        if (target.row != null) {
          _align(target, corrections: corrections - 1, previousHeight: height);
          WidgetsBinding.instance.ensureVisualUpdate();
          return;
        }
        _aligning = false;
        _schedule(true);
        return;
      }
      _aligning = false;
      _report(true);
    });
  }

  @override
  void didUpdateWidget(ParagraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _restoreAnchor();
  }

  void _restoreAnchor() {
    if (_aligning ||
        _scheduled ||
        !_scroll.hasClients ||
        _scroll.position.isScrollingNotifier.value)
      return;
    final anchor = _last ?? _capture();
    if (anchor != null) _align(anchor);
  }

  void _schedule(bool settled) {
    _settled = settled;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && !_aligning) _report(_settled);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget _row(BuildContext context, int index) =>
      SizeChangedLayoutNotifier(child: widget.builder(context, index));

  /// A transient position indicator, not a competing navigation gesture.
  /// Use the existing viewport metrics; reading anchors are still row/within.
  Widget _readerRail(BuildContext context, Widget child) {
    // Flutter already supplies a platform scrollbar on desktop.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return child;
    return RawScrollbar(
      key: const ValueKey('novel.android.scrollbar'),
      controller: _scroll,
      thumbVisibility: false,
      trackVisibility: false,
      interactive: false,
      thickness: 4,
      radius: const Radius.circular(8),
      mainAxisMargin: 4,
      crossAxisMargin: 2,
      scrollbarOrientation: ScrollbarOrientation.right,
      thumbColor: Theme.of(context).colorScheme.onSurfaceVariant.withAlpha(150),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          // A delayed image/font can resize a row without rebuilding this view.
          _restoreAnchor();
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) {
            if (event.depth == 0 &&
                !_aligning &&
                (event is ScrollUpdateNotification ||
                    event is ScrollEndNotification)) {
              _schedule(event is ScrollEndNotification);
            }
            return false;
          },
          child: _readerRail(
            context,
            CustomScrollView(
              key: ObjectKey(_after),
              center: _after,
              controller: _scroll,
              slivers: [
                if (_pivot > 0)
                  SliverList.builder(
                    key: _before,
                    itemCount: _pivot,
                    itemBuilder: (context, i) => _row(context, _pivot - 1 - i),
                  ),
                SliverList.builder(
                  key: _after,
                  itemCount: widget.count - _pivot,
                  itemBuilder: (context, i) => _row(context, _pivot + i),
                ),
              ],
            ),
          ),
        ),
      );
}
