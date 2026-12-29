import 'package:material_ui/material_ui.dart';
import 'package:pixez/store/user_setting.dart';

/// Measure the actual gallery, not the display behind a navigation rail or
/// detail pane. Fixed and adaptive portrait/landscape preferences stay distinct.
int galleryColumns(
  UserSettingState settings,
  Orientation orientation,
  double width,
) {
  final portrait = orientation == Orientation.portrait;
  if (portrait ? settings.crossAdapt : settings.hCrossAdapt) {
    final extent =
        (portrait ? settings.crossAdapterWidth : settings.hCrossAdapterWidth)
            .clamp(50, 2160);
    return (width ~/ extent).clamp(1, 1000);
  }
  return (portrait ? settings.crossCount : settings.hCrossCount).clamp(1, 1000);
}
