import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';

class PixezDefault {
  static Header header(
    BuildContext context, {
    IndicatorPosition position = IndicatorPosition.above,
    bool safeArea = true,
  }) {
    return MaterialHeader(
      position: position,
      safeArea: safeArea,
      color: Theme.of(context).colorScheme.primary,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    );
  }

  static double feedExtent(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    if (PaintingBinding.instance.imageCache.maximumSizeBytes <=
        32 * 1024 * 1024) {
      return height.clamp(400.0, 1100.0);
    }
    return (height * 2).clamp(800.0, 2200.0);
  }

  static Footer footer(
    BuildContext context, {
    IndicatorPosition position = IndicatorPosition.above,
    bool preload = false,
    double? availableWidth,
  }) {
    // ClassicFooter's intrinsic Row otherwise exceeds compact panes / 2x text.
    // Reserve text width and height, not a smaller accessibility text scale.
    final width = availableWidth ?? MediaQuery.sizeOf(context).width;
    final text = Theme.of(context).textTheme.bodySmall;
    final line =
        MediaQuery.textScalerOf(context).scale(text?.fontSize ?? 13) *
        (text?.height ?? 1.4);
    return ClassicFooter(
      triggerOffset: (line * 2 + 16).clamp(70.0, 240.0),
      textDimension: (width - 88).clamp(32.0, 280.0),
      textBuilder: (context, state, label) => Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: text,
      ),
      infiniteOffset: preload ? feedExtent(context) : 70,
      position: position,
      processingText: I18n.of(context).footer_loading,
      failedText: I18n.of(context).failed,
      noMoreText: I18n.of(context).no_more,
      showMessage: false,
      processedText: I18n.of(context).successed,
    );
  }
}
