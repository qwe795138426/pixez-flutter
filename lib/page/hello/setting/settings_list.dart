import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';

/// A flat settings list that can optionally focus one real row from search.
///
/// Search destinations use the same children as the ordinary page.  This is
/// intentional: a result never executes an action while searching, and the
/// target row remains reachable after returning from it.
class SettingsList extends StatelessWidget {
  const SettingsList({
    super.key,
    required this.children,
    required this.target,
    this.padding,
  });

  final List<Widget> children;
  final String? target;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final content = [
      for (final child in children)
        if (target != null && child.key == ValueKey<String>(target!))
          SettingHighlight(child: child)
        else
          child,
    ];
    if (target == null) return ListView(padding: padding, children: content);
    return SingleChildScrollView(
      key: const PageStorageKey<String>('settings-search-destination'),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: content,
      ),
    );
  }
}

/// A subtle, non-blocking focus treatment for a row opened from settings
/// search.  The row is scrolled only after the route has arrived, so retries
/// that replace a loading/error state keep the same target semantics.
class SettingHighlight extends StatefulWidget {
  const SettingHighlight({super.key, required this.child});
  final Widget child;

  @override
  State<SettingHighlight> createState() => _SettingHighlightState();
}

class _SettingHighlightState extends State<SettingHighlight> {
  Animation<double>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (_route == animation && animation != null) return;
    _route?.removeStatusListener(_reveal);
    _route = animation;
    if (animation == null || animation.isCompleted) {
      _reveal(AnimationStatus.completed);
    } else {
      animation.addStatusListener(_reveal);
    }
  }

  void _reveal(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _route?.removeStatusListener(_reveal);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Let the route and semantics tree finish their first layout before
      // changing the scroll position. This avoids parent-data churn on the
      // first frame of a large-text destination.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Scrollable.ensureVisible(
            context,
            alignment: .35,
            duration: Gallery.motion(context, Gallery.controls),
            curve: Gallery.curve,
          );
        }
      });
    });
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_reveal);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: Gallery.radius,
      border: Border.all(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: .42),
      ),
    ),
    child: widget.child,
  );
}
