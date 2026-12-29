import 'package:material_ui/material_ui.dart' hide SearchBar;
import 'package:pixez/i18n.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';

class SearchBar extends StatelessWidget {
  const SearchBar({super.key, this.onSaucenao});
  final VoidCallback? onSaucenao;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Material(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        color: colors.surfaceContainerLow,
        child: InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SearchSuggestionPage()),
          ),
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                const SizedBox(width: 20),
                Icon(Icons.search, color: colors.primary),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    I18n.of(context).search_word_hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
                IconButton(
                  tooltip: I18n.of(context).upload_picture,
                  icon: const Icon(Icons.image_search),
                  onPressed: onSaucenao,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ResultQueryButton extends StatelessWidget {
  const ResultQueryButton({super.key, required this.word, this.onEdit});

  final String word;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap:
          onEdit ??
          () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SearchSuggestionPage(preword: word),
            ),
          ),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Icon(Icons.search, semanticLabel: I18n.of(context).search),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                word,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The committed query never competes with date/sort/filter hit targets.
class ResultToolbar extends StatelessWidget {
  const ResultToolbar({super.key, required this.query, required this.tools});
  final Widget query;
  final List<Widget> tools;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final controls = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: tools),
      );
      return Padding(
        padding: const EdgeInsets.only(right: 8, bottom: 4),
        child:
            box.maxWidth >= 520 &&
                MediaQuery.textScalerOf(context).scale(14) < 23
            ? Row(
                children: [
                  Expanded(child: query),
                  controls,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  query,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: controls,
                  ),
                ],
              ),
      );
    },
  );
}

/// Images have real tight bounds; labels are on the canvas, not a dark veil.
class SearchTrendTile extends StatelessWidget {
  const SearchTrendTile({
    super.key,
    required this.url,
    required this.label,
    this.translation,
    required this.onTap,
    required this.onLongPress,
  });
  final String url, label;
  final String? translation;
  final VoidCallback onTap, onLongPress;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox.expand(child: PixivImage(url, fit: BoxFit.cover)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
            child: Text(
              '#$label',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          Text(
            translation ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}
