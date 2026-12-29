import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/follow_detail_alert.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/utils/haptic_util.dart';

class UserFollowButton extends StatelessWidget {
  final int id;
  final bool followed;
  final Future<void> Function() onPressed;
  final Function(bool follow, String restrict) onConfirm;
  const UserFollowButton({
    super.key,
    required this.id,
    required this.followed,
    required this.onPressed,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.secondary;
    final t = I18n.of(context);
    return GestureDetector(
      onTap: () {
        if (followed) {
          HapticUtil.light();
        } else {
          HapticUtil.medium();
        }
        onPressed();
      },
      onLongPress: () => _longPressAction(context),
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: followed ? Border.all(color: color) : null,
          color: followed ? null : color,
        ),
        child: Center(
          heightFactor: 1,
          widthFactor: 1,
          child: Text(
            followed ? t.followed : t.follow,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: followed
                  ? color
                  : Theme.of(context).colorScheme.onSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  void _longPressAction(BuildContext context) {
    HapticUtil.heavy();
    showDialog(
      context: context,
      builder: (context) {
        return FollowDetailAlert(
          id: id,
          onConfirm: (follow, restrict) {
            onConfirm(follow, restrict);
          },
        );
      },
    );
  }
}
