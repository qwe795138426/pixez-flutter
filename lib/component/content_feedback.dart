import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/component/gallery.dart';

/// Use inside the content area, leaving navigation and filters accessible.
class ContentFeedback extends StatelessWidget {
  const ContentFeedback({
    super.key,
    this.message,
    this.onRetry,
    this.onAction,
    this.actionLabel,
  });

  final String? message;
  final VoidCallback? onRetry;
  final VoidCallback? onAction;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    final labels = I18n.of(context);
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.symmetric(
          horizontal: Gallery.gutter,
          vertical: 12,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  onRetry == null
                      ? Icons.inbox_outlined
                      : Icons.cloud_off_outlined,
                  size: 26,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  message ??
                      (onRetry == null
                          ? labels.no_result
                          : labels.loading_failed_retry_message),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (onRetry != null || onAction != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      if (onRetry != null)
                        TextButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(labels.retry),
                        ),
                      if (onAction != null)
                        TextButton(
                          onPressed: onAction,
                          child: Text(actionLabel ?? labels.clear),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Use the same small footprint while an empty content area is loading. A
/// stationary glyph replaces the indeterminate motion under Reduce Motion.
class ContentLoading extends StatelessWidget {
  const ContentLoading({super.key});
  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      label: I18n.of(context).footer_loading,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 24,
          child: MediaQuery.disableAnimationsOf(context)
              ? Icon(
                  Icons.hourglass_empty_rounded,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                )
              : const CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    ),
  );
}
