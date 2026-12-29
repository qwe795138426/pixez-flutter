import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/utils/haptic_util.dart';

/// Offset in the artwork pane, not the enclosing horizontal pager.
double? detailOffset(GlobalKey anchor) {
  final box = anchor.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return RenderAbstractViewport.maybeOf(box)?.getOffsetToReveal(box, 0).offset;
}

class DetailJumpButton extends StatefulWidget {
  final GlobalKey anchorKey;
  final ScrollController scrollController;

  const DetailJumpButton({
    super.key,
    required this.anchorKey,
    required this.scrollController,
  });

  @override
  State<DetailJumpButton> createState() => _DetailJumpButtonState();
}

class _DetailJumpButtonState extends State<DetailJumpButton> {
  bool _up = false;
  bool _scheduled = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onScroll();
  }

  @override
  void didUpdateWidget(DetailJumpButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScroll);
      widget.scrollController.addListener(_onScroll);
      _request++;
    }
    _onScroll();
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !widget.scrollController.hasClients) return;
      final p = widget.scrollController.position;
      if (!p.hasContentDimensions) return;
      final detail = detailOffset(widget.anchorKey);
      // A sliver of the title near the bottom isn't a visit to details yet.
      final inset = MediaQuery.paddingOf(context).top + 72;
      final up =
          p.pixels > p.minScrollExtent + 1 &&
          (p.extentAfter < 1 ||
              (detail != null && detail - p.pixels <= inset + 1));
      if (up != _up) setState(() => _up = up);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _jump() async {
    final controller = widget.scrollController;
    if (!controller.hasClients || !controller.position.hasContentDimensions)
      return;
    HapticUtil.selectionClick();
    final request = ++_request;
    final up = _up;
    final duration = Gallery.motion(context, Gallery.turn);
    final inset = MediaQuery.paddingOf(context).top + 72;
    // Lazy lists can refine both extents during a jump. A restored manga
    // can also have a negative minimum, so zero isn't necessarily page one.
    for (var pass = 0; pass < 3; pass++) {
      final p = controller.position;
      final detail = detailOffset(widget.anchorKey);
      final target = up
          ? p.minScrollExtent
          : (detail == null
                ? p.maxScrollExtent
                : (detail - inset).clamp(p.minScrollExtent, p.maxScrollExtent));
      if ((target - p.pixels).abs() < 1) break;
      if (pass == 0 && duration != Duration.zero) {
        await controller.animateTo(
          target,
          duration: duration,
          curve: Gallery.curve,
        );
      } else {
        controller.jumpTo(target);
      }
      // animateTo also completes when a finger cancels it. Only refine a
      // completed jump, never override the reader's next gesture.
      if (!mounted || request != _request || !controller.hasClients) return;
      final current = controller.position;
      if ((current.pixels -
                  target.clamp(
                    current.minScrollExtent,
                    current.maxScrollExtent,
                  ))
              .abs() >
          1)
        return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          request != _request ||
          !controller.hasClients ||
          controller.position.isScrollingNotifier.value)
        return;
    }
    _onScroll();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _up ? I18n.of(context).backToArtworkTop : I18n.of(context).detail,
    icon: Icon(_up ? Icons.expand_less : Icons.expand_more),
    onPressed: _jump,
  );
}
