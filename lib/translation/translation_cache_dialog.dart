import 'package:material_ui/material_ui.dart';

import 'translation_service.dart';

Future<void> showTranslationCache(
  BuildContext context,
  TranslationService service,
) => showDialog<void>(
  context: context,
  builder: (_) => _CacheDialog(service: service),
);

class _CacheDialog extends StatefulWidget {
  const _CacheDialog({required this.service});
  final TranslationService service;

  @override
  State<_CacheDialog> createState() => _CacheDialogState();
}

class _CacheDialogState extends State<_CacheDialog> {
  late final owner = widget.service.cacheOwner;
  late final session = widget.service.session.value;
  bool get current =>
      mounted &&
      owner == widget.service.cacheOwner &&
      session == widget.service.session.value;

  @override
  void initState() {
    super.initState();
    widget.service.session.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    widget.service.session.removeListener(_changed);
    super.dispose();
  }

  bool clearing = false;
  String? message;
  late Future<List<TranslationCacheSize>> sizes = load();

  Future<List<TranslationCacheSize>> load() =>
      Future.wait(TranslationKind.values.map(widget.service.cacheSize));

  Future<void> clear(TranslationKind kind, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('清理$name缓存？'),
        content: const Text('仅删除当前账号的本地译文，不影响阅读记录。再次翻译可能消耗额度。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清理'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!current) {
      _changed();
      return;
    }
    setState(() {
      clearing = true;
      message = null;
    });
    try {
      await widget.service.clearCache(kind);
      message = '已清理当前账号的$name缓存';
    } catch (_) {
      message = '清理未完成，请重试';
    } finally {
      if (mounted)
        setState(() {
          if (current) sizes = load();
          clearing = false;
        });
    }
  }

  Widget row(TranslationKind kind, TranslationCacheSize size) {
    final novel = kind == TranslationKind.novel;
    final name = novel ? '小说译文' : '漫画译图';
    final bytes = size.bytes;
    final label = bytes < 1024
        ? '$bytes B'
        : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(name),
      subtitle: Text('${size.count} ${novel ? '批' : '页'} · $label'),
      trailing: IconButton(
        tooltip: '清理$name',
        icon: const Icon(Icons.delete_outline),
        onPressed: clearing || size.count == 0 ? null : () => clear(kind, name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('翻译缓存'),
      scrollable: true,
      content: !current
          ? const Text('账号已切换，请重新打开')
          : owner == null
          ? const Text('请先登录后查看翻译缓存')
          : SizedBox(
              width: 300,
              child: FutureBuilder(
                future: sizes,
                builder: (context, snapshot) {
                  if (!current) return const Text('账号已切换，请重新打开');
                  if (snapshot.hasError)
                    return TextButton(
                      onPressed: () => setState(() {
                        sizes = load();
                      }),
                      child: const Text('读取失败，点击重试'),
                    );
                  if (clearing ||
                      snapshot.connectionState != ConnectionState.done)
                    return const LinearProgressIndicator();
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final kind in TranslationKind.values)
                        row(kind, snapshot.requireData[kind.index]),
                      if (snapshot.requireData.every((size) => size.count == 0))
                        const Text('当前账号暂无翻译缓存'),
                      if (message != null) Text(message!),
                      const Text('仅统计当前账号。清理磁盘缓存不会关闭正在阅读的译文。'),
                    ],
                  );
                },
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
