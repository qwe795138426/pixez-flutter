import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/store/reading_shelf.dart';

/// Shared by the portrait detail and the image pane of the landscape detail.
/// A restored page is the origin of two lazy lists, so a jump does not depend
/// on the heights (or downloads) of all the pages preceding it.
class ArtworkScrollView extends StatefulWidget {
  const ArtworkScrollView({
    super.key,
    required this.art,
    required this.shelf,
    required this.controller,
    required this.images,
    this.leading = const [],
    this.trailing = const [],
  });

  final Illusts art;
  final ReadingShelf shelf;
  final ScrollController controller;
  final List<Widget> images, leading, trailing;

  // A short cover may never cross the pane center. Use the same first-page
  // rule for the page badge and actions inside the image list.
  static bool startsOnCover(BuildContext context) =>
      context
          .findAncestorStateOfType<_ArtworkScrollViewState>()
          ?._initialCover ??
      false;

  @override
  State<ArtworkScrollView> createState() => _ArtworkScrollViewState();
}

class _ArtworkScrollViewState extends State<ArtworkScrollView>
    with WidgetsBindingObserver {
  final _before = GlobalKey();
  final _after = GlobalKey();
  final _page = ValueNotifier<int?>(null);
  int _pivot = 0;
  bool _initialCover = false;
  (int, double)? _anchor;
  (int, double)? _reflowAnchor;
  bool _scheduled = false;
  bool _realign = false;
  bool _scrolledSinceSample = false;
  bool _dirty = false;
  bool _settle = false;
  bool _paused = false;
  Size? _pane;
  bool get _manga =>
      widget.art.type == 'manga' &&
      widget.art.pageCount > 1 &&
      widget.art.metaPages.length == widget.art.pageCount;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_manga) return;
    final entry = widget.shelf
        .read()
        .where((e) => e.key == (true, widget.art.id))
        .firstOrNull;
    if (entry == null) {
      _initialCover = true;
      _page.value = 0;
      return;
    }
    _pivot = entry.page.clamp(0, widget.art.pageCount - 1);
    if (_pivot != 0 || entry.offset > 0) {
      _anchor = (
        _pivot,
        entry.offset > 0 && entry.offset <= 1 ? entry.offset : .5,
      );
    }
    _schedule(align: true);
  }

  @override
  void didChangeMetrics() => _save();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
    if (_paused) {
      _save();
    } else if (_manga) {
      _schedule(align: true);
    }
  }

  void _save() {
    final anchor = _anchor;
    if (!_dirty || anchor == null) return;
    _dirty = false;
    widget.shelf.manga(widget.art, anchor.$1, within: anchor.$2);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _save();
    _page.dispose();
    super.dispose();
  }

  void _schedule({bool align = false, bool settle = false}) {
    // Until the first scroll, don't turn temporary placeholder geometry
    // into a center anchor, a corrective jump or a saved reading position.
    if (_initialCover) return;
    _realign |= align;
    _settle |= settle;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _reflowAnchor = null;
      if (!mounted || _paused || !widget.controller.hasClients) return;
      final p = widget.controller.position;
      if (!p.hasContentDimensions || p.viewportDimension <= 0) return;
      final center = p.viewportDimension / 2;
      final anchor = _anchor;
      // A jump or wheel step can start and end before this frame. Keep the
      // sliver's height correction, but don't jump back to the old center.
      final align =
          _realign && !_scrolledSinceSample && !p.isScrollingNotifier.value;
      _scrolledSinceSample = false;
      _realign = false;
      (int, double)? current;
      for (final key in [_before, _after]) {
        final list =
            key.currentContext?.findRenderObject() as RenderSliverList?;
        if (list == null || !list.attached || list.geometry == null) continue;
        final viewport = RenderAbstractViewport.of(list);
        for (
          var box = list.firstChild;
          box != null;
          box = list.childAfter(box)
        ) {
          if (!box.hasSize || box.size.height <= 0) continue;
          final i = list.indexOf(box);
          final index = key == _after ? _pivot + i : _pivot - i - 1;
          final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
          final height = box.size.height;
          (box.parentData! as _PageData).height = height;
          if (align && anchor != null && anchor.$1 == index) {
            final target = (p.pixels + top + height * anchor.$2 - center).clamp(
              p.minScrollExtent,
              p.maxScrollExtent,
            );
            if ((p.pixels - target).abs() > .5) {
              widget.controller.jumpTo(target);
              _schedule();
              return;
            }
          }
          if (top <= center && center < top + height) {
            current = (index, (center - top) / height);
          }
        }
      }
      _page.value = current?.$1;
      if (current != null) _anchor = current;
      if (_settle) _save();
      _settle = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  (int, double)? _layoutAnchor(bool reverse) {
    var a = _anchor;
    if (a == null ||
        !_realign ||
        _paused ||
        // Rotation can briefly attach both panes to the same controller.
        widget.controller.positions.length != 1)
      return null;
    // While pulled past an edge the spring owns the distance to that edge.
    // Follow the edge, not a fraction of the page under the viewport center.
    final p = widget.controller.position;
    if (p.hasContentDimensions && p.outOfRange) {
      a = p.pixels < p.minScrollExtent
          ? (0, 0.0)
          : (widget.art.pageCount - 1, 1.0);
    }
    // Keep the same anchor across layout retries. A sliver correction can
    // move pixels beyond the old range before the new extents are applied;
    // that is not a new overscroll.
    final anchor = _reflowAnchor ??= a;
    // Each list measures from its own origin, including the fraction of a
    // page in the upward-growing list before a restored page.
    return reverse
        ? (_pivot - anchor.$1 - 1, 1 - anchor.$2)
        : (anchor.$1 - _pivot, anchor.$2);
  }

  @override
  Widget build(BuildContext context) {
    final low = imageCache.maximumSizeBytes <= 32 * 1024 * 1024;
    final cache = ScrollCacheExtent.viewport(low ? .25 : 1);
    if (!_manga) {
      return CustomScrollView(
        controller: widget.controller,
        scrollCacheExtent: cache,
        slivers: [...widget.leading, ...widget.images, ...widget.trailing],
      );
    }
    final pages = widget.images.single as SliverList;
    final builder = (pages.delegate as SliverChildBuilderDelegate).builder;
    Widget buildPage(BuildContext context, int index) =>
        SizeChangedLayoutNotifier(child: builder(context, index)!);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_pane != constraints.biggest) {
          _pane = constraints.biggest;
          _schedule(align: true);
        }
        return Stack(
          children: [
            NotificationListener<SizeChangedLayoutNotification>(
              onNotification: (_) {
                _schedule(align: true);
                return false;
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: (event) {
                  if (event.depth != 0 || event.metrics.axis != Axis.vertical)
                    return false;
                  if (event is ScrollUpdateNotification) {
                    _initialCover = false;
                    _scrolledSinceSample = true;
                    _dirty = true;
                    _schedule();
                  } else if (event is ScrollEndNotification) {
                    _schedule(settle: true);
                  }
                  return false;
                },
                child: CustomScrollView(
                  controller: widget.controller,
                  physics: const _MangaRangePhysics(),
                  scrollCacheExtent: cache,
                  center: _pivot == 0 ? null : _after,
                  anchor: _pivot == 0 ? 0 : .5,
                  slivers: [
                    ...widget.leading,
                    if (_pivot != 0)
                      _PageList(
                        key: _before,
                        anchor: _layoutAnchor,
                        itemCount: _pivot,
                        itemBuilder: (context, i) =>
                            buildPage(context, _pivot - i - 1),
                      ),
                    _PageList(
                      key: _after,
                      anchor: _layoutAnchor,
                      itemCount: widget.art.pageCount - _pivot,
                      itemBuilder: (context, i) =>
                          buildPage(context, _pivot + i),
                    ),
                    ...widget.trailing,
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              bottom: MediaQuery.paddingOf(context).bottom + 12,
              child: IgnorePointer(
                child: ValueListenableBuilder<int?>(
                  valueListenable: _page,
                  builder: (context, index, _) => index == null
                      ? const SizedBox.shrink()
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 3,
                              horizontal: 9,
                            ),
                            child: Text(
                              '${index + 1}/${widget.art.pageCount}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MangaRangePhysics extends ScrollPhysics {
  const _MangaRangePhysics({super.parent});

  @override
  _MangaRangePhysics applyTo(ScrollPhysics? ancestor) =>
      _MangaRangePhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final target = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    // A shorter last page can put the corrected anchor past the end even
    // during a drag or when earlier pages grow by as much or more. Limit
    // only the layout correction, leaving existing overscroll to the spring.
    if (!oldPosition.outOfRange && target > newPosition.maxScrollExtent) {
      return newPosition.maxScrollExtent;
    }
    return target;
  }
}

class _PageList extends SliverList {
  _PageList({
    required super.key,
    required this.anchor,
    required super.itemCount,
    required super.itemBuilder,
  }) : super.builder();

  final (int, double)? Function(bool) anchor;

  @override
  RenderSliverList createRenderObject(BuildContext context) => _PageSliver(
    childManager: context as SliverMultiBoxAdaptorElement,
    anchor: anchor,
  );
}

class _PageData extends SliverMultiBoxAdaptorParentData {
  double? height;
}

class _PageSliver extends RenderSliverList {
  _PageSliver({required super.childManager, required this.anchor});
  final (int, double)? Function(bool) anchor;

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! _PageData) child.parentData = _PageData();
  }

  @override
  void performLayout() {
    super.performLayout();
    if (geometry!.scrollOffsetCorrection != null) return;
    final a = anchor(constraints.growthDirection == GrowthDirection.reverse);
    if (a == null || a.$1 < 0) return;
    // A growing page can evict the anchor in a single layout. Correct before
    // painting and consume each height change once, even if layout retries.
    var delta = 0.0;
    for (var box = firstChild; box != null; box = childAfter(box)) {
      final i = indexOf(box);
      if (i > a.$1) break;
      final data = box.parentData! as _PageData;
      final old = data.height;
      data.height = box.size.height;
      if (old == null) continue;
      delta += (box.size.height - old) * (i == a.$1 ? a.$2 : 1);
    }
    if (delta.abs() > .5) {
      geometry = SliverGeometry(scrollOffsetCorrection: delta);
    }
  }
}
