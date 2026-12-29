import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/common_back_area.dart';

/// Contrast belongs to controls, not a veil over the artwork. The trailing
/// strip scrolls at large text sizes rather than compressing touch targets.
class ArtworkChrome extends StatelessWidget {
  const ArtworkChrome({super.key, required this.actions});
  final List<Widget> actions;

  static const corner = 16.0;
  static const inset = 4.0;
  static const actionShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(corner - inset)),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget surface(Widget child) => Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(corner),
      ),
      clipBehavior: Clip.antiAlias,
      child: IconTheme(
        data: IconThemeData(color: colors.onSurface),
        child: child,
      ),
    );
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            surface(
              Tooltip(
                message: MaterialLocalizations.of(context).backButtonTooltip,
                child: const CommonBackArea(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.topEnd,
                child: surface(
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
