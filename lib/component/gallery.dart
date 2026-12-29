import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

/// The page is the mat; only controls and thumbnails need their own surface.
abstract final class Gallery {
  static const gutter = 16.0;
  static const gap = 8.0;
  static const touch = 48.0;
  static const radius = BorderRadius.all(Radius.circular(10));
  static const controls = Duration(milliseconds: 220);
  static const turn = Duration(milliseconds: 320);
  static const arrival = Duration(milliseconds: 440);
  static const curve = Curves.easeInOutCubic;

  static Duration motion(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

  static void scrollToStart(BuildContext context, ScrollController controller) {
    if (!controller.hasClients) return;
    final target = controller.position.minScrollExtent;
    if (controller.offset == target) return;
    if (MediaQuery.disableAnimationsOf(context) ||
        (controller.offset - target).abs() >
            controller.position.viewportDimension * 3) {
      controller.jumpTo(target);
    } else {
      controller.animateTo(target, duration: turn, curve: Curves.easeOutCubic);
    }
  }

  static ThemeData theme(ColorScheme scheme, {bool amoled = false}) {
    final paper = amoled && scheme.brightness == Brightness.dark
        ? Colors.black
        : scheme.surface;
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    final text = base.textTheme.copyWith(
      titleLarge: base.textTheme.titleLarge!.copyWith(
        fontSize: 20,
        height: 1.25,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: base.textTheme.titleMedium!.copyWith(
        fontSize: 16,
        height: 1.35,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: base.textTheme.titleSmall!.copyWith(
        fontSize: 14,
        height: 1.4,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: base.textTheme.bodyLarge!.copyWith(fontSize: 16, height: 1.45),
      bodyMedium: base.textTheme.bodyMedium!.copyWith(
        fontSize: 14,
        height: 1.45,
      ),
      bodySmall: base.textTheme.bodySmall!.copyWith(
        fontSize: 13,
        height: 1.4,
        color: scheme.onSurfaceVariant,
      ),
      labelLarge: base.textTheme.labelLarge!.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      labelSmall: base.textTheme.labelSmall!.copyWith(
        fontSize: 12,
        letterSpacing: .15,
      ),
    );
    final hairline = scheme.outlineVariant.withValues(alpha: .55);
    return base.copyWith(
      textTheme: text,
      primaryColor: scheme.primary,
      scaffoldBackgroundColor: paper,
      canvasColor: paper,
      cardColor: scheme.surfaceContainer,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      iconTheme: IconThemeData(size: 22, color: scheme.onSurfaceVariant),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: 22,
          minimumSize: const Size.square(touch),
        ),
      ),
      appBarTheme: AppBarThemeData(
        centerTitle: false,
        titleSpacing: gutter,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: paper,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleLarge,
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsetsDirectional.fromSTEB(
          gutter,
          0,
          gutter,
          0,
        ),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall,
        horizontalTitleGap: 12,
        minTileHeight: touch,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: paper,
        side: BorderSide(color: hairline),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainer,
        shape: const RoundedRectangleBorder(borderRadius: radius),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorSize: TabBarIndicatorSize.label,
        dividerHeight: 0,
        labelColor: scheme.primary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: text.titleSmall,
        unselectedLabelStyle: text.labelLarge,
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        backgroundColor: paper,
        indicatorColor: scheme.secondaryContainer,
        labelTextStyle: WidgetStatePropertyAll(text.labelSmall),
        iconTheme: const WidgetStatePropertyAll(IconThemeData(size: 22)),
      ),
      navigationRailTheme: NavigationRailThemeData(
        elevation: 0,
        backgroundColor: paper,
        indicatorColor: scheme.secondaryContainer,
        selectedLabelTextStyle: text.labelSmall,
        unselectedLabelTextStyle: text.labelSmall,
      ),
      dividerTheme: DividerThemeData(thickness: 1, space: 1, color: hairline),
      dialogTheme: DialogThemeData(backgroundColor: scheme.surfaceContainer),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainer,
        modalBackgroundColor: scheme.surfaceContainer,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}

/// A flat heading aligned with list content. No fixed text height at large type.
class GallerySection extends StatelessWidget {
  const GallerySection({super.key, required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      Gallery.gutter,
      4,
      trailing == null ? Gallery.gutter : 4,
      4,
    ),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

/// Non-interactive subtrees may remain painted during a dissolve; exclude
/// focus and semantics too (IgnorePointer alone keeps the semantic labels).
class GalleryGate extends StatelessWidget {
  const GalleryGate({super.key, required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: !active,
    child: ExcludeSemantics(
      excluding: !active,
      child: IgnorePointer(ignoring: !active, child: child),
    ),
  );
}

/// Collapse chrome *in layout* so work below it remains reachable. At rest a
/// hidden control has neither paint nor hit/semantic/focus entry, and its
/// tickers and Heroes are disabled. Reduce Motion takes effect on the same frame.
class GalleryVisibility extends StatefulWidget {
  const GalleryVisibility({
    super.key,
    required this.visible,
    this.axis,
    required this.child,
  });
  final bool visible;
  final Axis? axis;
  final Widget child;
  @override
  State<GalleryVisibility> createState() => _GalleryVisibilityState();
}

class _GalleryVisibilityState extends State<GalleryVisibility>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: Gallery.controls,
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_statusChanged);
  late final _ease = _controller.drive(CurveTween(curve: Gallery.curve));

  // Only status changes rebuild the gates; opacity/size listen to values directly.
  void _statusChanged(AnimationStatus status) => setState(() {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.visible ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(GalleryVisibility oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget transition = FadeTransition(opacity: _ease, child: widget.child);
    if (widget.axis != null) {
      transition = SizeTransition(
        axis: widget.axis!,
        sizeFactor: _ease,
        child: transition,
      );
    }
    final hidden = _controller.isDismissed;
    return Offstage(
      offstage: hidden,
      child: TickerMode(
        enabled: !hidden,
        child: HeroMode(
          enabled: !hidden,
          child: GalleryGate(
            active: widget.visible && _controller.isCompleted,
            child: transition,
          ),
        ),
      ),
    );
  }
}
