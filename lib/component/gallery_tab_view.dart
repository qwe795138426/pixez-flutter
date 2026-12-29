import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';

/// Keep horizontal swipe for related categories. PageView may retain off-screen
/// render objects; they are not eligible artwork Heroes or accessible controls.
class GalleryTabView extends StatelessWidget {
  const GalleryTabView({
    super.key,
    required this.controller,
    required this.children,
  });
  final TabController controller;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (_, _) => TabBarView(
      controller: controller,
      children: [
        for (final (index, child) in children.indexed)
          _TabPage(active: controller.index == index, child: child),
      ],
    ),
  );
}

class _TabPage extends StatefulWidget {
  const _TabPage({required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  State<_TabPage> createState() => _TabPageState();
}

class _TabPageState extends State<_TabPage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return HeroMode(
      enabled: widget.active,
      child: TickerMode(
        enabled: widget.active,
        child: GalleryGate(active: widget.active, child: widget.child),
      ),
    );
  }
}
