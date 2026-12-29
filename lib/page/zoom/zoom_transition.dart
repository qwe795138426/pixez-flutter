import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Keep the decoded frame, not a screenshot or a second network request.
class ZoomPreview {
  const ZoomPreview(this.image, this.bounds);
  final ui.Image image;
  final Rect bounds;

  static ZoomPreview? capture(BuildContext context, RenderBox overlay) {
    RenderImage? visible;
    void visit(RenderObject node) {
      if (node is RenderImage &&
          node.image != null &&
          node.hasSize &&
          !node.size.isEmpty) {
        // Translated manga pages paint their replacement above the original.
        visible = node;
      }
      node.visitChildren((child) {
        if (node.paintsChild(child)) visit(child);
      });
    }

    visit(context.findRenderObject()!);
    final source = visible;
    if (source == null || !source.attached) return null;
    // A page may have letterboxing. Start at the pixels, not the padding of
    // the RawImage render box; the whole flight can then use BoxFit.contain.
    final frame = source.image!;
    final pixels = Size(
      frame.width / source.scale,
      frame.height / source.scale,
    );
    final fitted = applyBoxFit(
      source.fit ?? BoxFit.scaleDown,
      pixels,
      source.size,
    );
    final bounds = MatrixUtils.transformRect(
      source.getTransformTo(overlay),
      source.alignment
          .resolve(source.textDirection)
          .inscribe(fitted.destination, Offset.zero & source.size),
    );
    if (!bounds.isFinite || bounds.isEmpty) return null;
    return ZoomPreview(frame.clone(), bounds);
  }

  Rect destination(Size viewport) {
    final size = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.contain, size, viewport);
    return Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & viewport,
    );
  }

  Widget frame() => RawImage(
    image: image,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.medium,
  );
}

Future<void> openZoom(
  BuildContext context,
  Widget Function(ZoomPreview?) builder,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  // Reduced motion suppresses travel, never the already decoded preview.
  final reduced = MediaQuery.disableAnimationsOf(context);
  final preview = ZoomPreview.capture(context, overlay);
  late final _ZoomBackGesture back;
  final route = PageRouteBuilder<void>(
    allowSnapshotting: false,
    transitionDuration: Duration(
      milliseconds: preview == null || reduced ? 0 : 380,
    ),
    reverseTransitionDuration: Duration(
      milliseconds: preview == null || reduced ? 0 : 260,
    ),
    pageBuilder: (_, _, _) => builder(preview),
    transitionsBuilder: (context, animation, _, child) {
      final returning =
          back.route.popGestureInProgress ||
          animation.status == AnimationStatus.reverse;
      if (returning) {
        // Fade the *current* page (possibly translated or several pages away),
        // never an old cover. Cancellation restores this same live reader.
        return Opacity(
          opacity: animation.value * back.commitStart,
          child: child,
        );
      }
      if (preview == null || reduced || animation.isCompleted) return child;
      final t = Curves.easeInOutCubicEmphasized.transform(animation.value);
      final rect = Rect.lerp(
        preview.bounds,
        preview.destination(MediaQuery.sizeOf(context)),
        t,
      )!;
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Colors.black.withValues(alpha: t)),
          IgnorePointer(
            ignoring: animation.value < .7,
            child: Opacity(
              opacity: const Interval(.7, 1).transform(animation.value),
              child: child,
            ),
          ),
          Positioned.fromRect(
            rect: rect,
            child: IgnorePointer(child: preview.frame()),
          ),
        ],
      );
    },
  );
  // A PageRouteBuilder doesn't install MaterialPageRoute's predictive gesture
  // detector. Drive its own route controller so Android can scrub this custom
  // transition, even when reduced motion makes automatic transitions instant.
  back = _ZoomBackGesture(route);
  WidgetsBinding.instance.addObserver(back);
  try {
    navigator.push<void>(route);
    // The navigator itself can be removed without a user pop. Completion, not
    // the pop result, owns this observer and the last drawable clone.
    await route.completed;
  } finally {
    WidgetsBinding.instance.removeObserver(back);
    preview?.image.dispose();
  }
}

class _ZoomBackGesture with WidgetsBindingObserver {
  _ZoomBackGesture(this.route);
  final PageRoute<void> route;
  double commitStart = 1;

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    if (event.isButtonEvent || !route.isCurrent || !route.popGestureEnabled)
      return false;
    commitStart = 1;
    route.handleStartBackGesture(progress: 1 - event.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) =>
      route.handleUpdateBackGestureProgress(progress: 1 - event.progress);

  @override
  void handleCancelBackGesture() => route.handleCancelBackGesture();

  @override
  void handleCommitBackGesture() {
    // Flutter settles the committed reverse animation from its upper bound.
    // Continue from the interactive opacity, rather than flashing opaque.
    commitStart = route.animation?.value ?? 1;
    route.handleCommitBackGesture();
  }
}
