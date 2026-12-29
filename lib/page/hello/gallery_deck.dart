import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';

/// A shell is not a horizontal pager. Mount just the requested destination,
/// leave previous visits in place, and dissolve over the last visible page.
class GalleryDeck extends StatefulWidget {
  const GalleryDeck({
    super.key,
    required this.index,
    required this.itemBuilder,
  });
  final int index;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<GalleryDeck> createState() => _GalleryDeckState();
}

class _GalleryDeckState extends State<GalleryDeck>
    with SingleTickerProviderStateMixin {
  late final _visited = <int>{widget.index};
  int? _outgoing;
  bool _reduced = false;
  late final _controller = AnimationController(
    vsync: this,
    duration: Gallery.turn,
    value: 1,
  )..addStatusListener(_finish);
  late final _opacity = _controller.drive(CurveTween(curve: Gallery.curve));

  void _finish(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoing != null) {
      setState(() => _outgoing = null);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      _outgoing = null;
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(GalleryDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    _visited.add(widget.index);
    if (!_reduced) {
      // Reversing a half-finished dissolve should not flash either endpoint.
      // For a third destination, dissolve from the visually dominant page.
      final reversing = widget.index == _outgoing;
      final from = reversing ? 1.0 - _controller.value : 0.0;
      if (reversing || _outgoing == null || _opacity.value >= .5) {
        _outgoing = oldWidget.index;
      }
      _controller.forward(from: from);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (final index in [
        ..._visited.where((i) => i != widget.index),
        widget.index,
      ])
        Offstage(
          key: ValueKey(index),
          offstage: index != widget.index && index != _outgoing,
          child: HeroMode(
            enabled: index == widget.index,
            child: TickerMode(
              enabled: index == widget.index,
              child: FadeTransition(
                opacity: index == widget.index
                    ? _opacity
                    : kAlwaysCompleteAnimation,
                child: AnimatedBuilder(
                  animation: index == widget.index
                      ? _controller
                      : kAlwaysCompleteAnimation,
                  builder: (_, child) => GalleryGate(
                    active: index == widget.index && _opacity.value > .02,
                    child: child!,
                  ),
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: widget.itemBuilder(context, index),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
