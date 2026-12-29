import 'package:material_ui/material_ui.dart';

const _papers = [Color(0xfff7edd7), Color(0xffe4efe2), Color(0xff151718)];

ThemeData readerTheme(ThemeData base, int index) {
  if (index <= 0 || index > _papers.length) return base;
  final paper = _papers[index - 1];
  final colors = ColorScheme.fromSeed(
    seedColor: index == 1 ? const Color(0xff855a29) : const Color(0xff38715c),
    brightness: index == 3 ? Brightness.dark : Brightness.light,
    surface: paper,
  );
  return ThemeData(
    colorScheme: colors,
    useMaterial3: true,
    scaffoldBackgroundColor: paper,
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      foregroundColor: colors.onSurface,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: colors.onSurface,
      displayColor: colors.onSurface,
    ),
  );
}

class PaperPicker extends StatelessWidget {
  const PaperPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final labels = Localizations.localeOf(context).languageCode == 'zh'
        ? ['跟随应用', '暖纸', '浅绿', '夜间']
        : ['App theme', 'Sepia', 'Green', 'Night'];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final (i, label) in labels.indexed)
          Semantics(
            selected: selected == i,
            child: IconButton(
              tooltip: label,
              onPressed: () => onChanged(i),
              style: IconButton.styleFrom(
                minimumSize: const Size.square(48),
                backgroundColor: i == 0 ? colors.surface : _papers[i - 1],
                foregroundColor: i == 0
                    ? colors.onSurface
                    : i == 3
                    ? Colors.white
                    : Colors.black87,
                side: BorderSide(
                  color: i == selected ? colors.primary : colors.outlineVariant,
                  width: i == selected ? 3 : 1,
                ),
              ),
              icon: Icon(
                i == 0
                    ? Icons.brightness_auto_outlined
                    : i == selected
                    ? Icons.check
                    : Icons.text_fields,
              ),
            ),
          ),
      ],
    );
  }
}
