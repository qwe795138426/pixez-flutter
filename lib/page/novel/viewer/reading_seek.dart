import 'package:material_ui/material_ui.dart';

class ReadingSeek extends StatefulWidget {
  const ReadingSeek({super.key, required this.controller})
    : progress = null,
      count = 0,
      onJump = null;
  const ReadingSeek.paragraphs({
    super.key,
    required this.progress,
    required this.count,
    required this.onJump,
  }) : controller = null;
  final ScrollController? controller;
  final ValueNotifier<double>? progress;
  final int count;
  final ValueChanged<int>? onJump;

  @override
  State<ReadingSeek> createState() => _ReadingSeekState();
}

class _ReadingSeekState extends State<ReadingSeek> {
  double? preview;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller ?? widget.progress!,
    builder: (context, _) {
      final c = widget.controller;
      if (c != null && !c.hasClients) return const SizedBox.shrink();
      final p = c?.position;
      if (p != null &&
          (!p.hasContentDimensions ||
              p.maxScrollExtent <= 0 ||
              !p.maxScrollExtent.isFinite))
        return const SizedBox.shrink();
      final value =
          preview ??
          widget.progress?.value ??
          (p!.pixels / p.maxScrollExtent).clamp(0.0, 1.0);
      final row = (value * (widget.count + 1)).round();
      final label = '${(value * 100).round()}%';
      final zh = Localizations.localeOf(context).languageCode == 'zh';
      return Row(
        children: [
          const Icon(Icons.menu_book_outlined),
          Expanded(
            child: Semantics(
              label: Localizations.localeOf(context).languageCode == 'zh'
                  ? '阅读进度'
                  : 'Reading progress',
              child: Slider(
                value: value,
                label: label,
                onChanged: (fraction) => setState(() => preview = fraction),
                onChangeEnd: (fraction) {
                  setState(() => preview = null);
                  if (c != null && c.hasClients) {
                    c.jumpTo(fraction * c.position.maxScrollExtent);
                  } else {
                    widget.onJump?.call(
                      (fraction * (widget.count + 1)).round(),
                    );
                  }
                },
              ),
            ),
          ),
          if (widget.count > 0)
            TextButton(
              onPressed: () async {
                final count = widget.count;
                final current = row.clamp(1, count);
                final form = GlobalKey<FormState>();
                var number = '';
                void submit(BuildContext dialog) {
                  if (form.currentState!.validate())
                    Navigator.pop(dialog, int.parse(number.trim(), radix: 10));
                }

                final selected = await showDialog<int>(
                  context: context,
                  builder: (context) => AlertDialog(
                    scrollable: true,
                    insetPadding: const EdgeInsets.all(16),
                    title: Text(zh ? '跳转到段落' : 'Go to paragraph'),
                    // Keep every control in the scrollable area, including
                    // actions, when the keyboard or large text limits height.
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          zh
                              ? '当前第 $current 段，共 $count 段'
                              : 'Current paragraph $current of $count',
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: () => Navigator.pop(context, 1),
                              child: Text(zh ? '正文首段' : 'First paragraph'),
                            ),
                            OutlinedButton(
                              onPressed: () => Navigator.pop(context, count),
                              child: Text(zh ? '正文末段' : 'Last paragraph'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Form(
                          key: form,
                          child: TextFormField(
                            autofocus: true,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.go,
                            decoration: InputDecoration(
                              labelText: zh ? '段号' : 'Paragraph',
                              hintText: '1 – $count',
                              errorMaxLines: 4,
                            ),
                            autovalidateMode:
                                AutovalidateMode.onUserInteraction,
                            validator: (text) {
                              final n = int.tryParse(
                                (text ?? '').trim(),
                                radix: 10,
                              );
                              return n == null || n < 1 || n > count
                                  ? (zh
                                        ? '请输入 1 – $count 之间的整数'
                                        : 'Enter a whole number from 1 to $count.')
                                  : null;
                            },
                            onChanged: (text) => number = text,
                            onFieldSubmitted: (_) => submit(context),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(zh ? '取消' : 'Cancel'),
                            ),
                            TextButton(
                              onPressed: () => submit(context),
                              child: Text(zh ? '跳转' : 'Go'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
                if (mounted && selected != null) widget.onJump?.call(selected);
              },
              child: Text(
                '${row.clamp(1, widget.count)}/${widget.count}\n$label',
                textAlign: TextAlign.center,
              ),
            )
          else
            Text(label),
        ],
      );
    },
  );
}
