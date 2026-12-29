// Copyright (C) 2020 perol_notsf. GPL-3.0-or-later.
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/user/bookmark/tag/bookmark_tag_store.dart';
import 'package:pixez/store/account_store.dart';

class UserBookmarkTagPage extends ConsumerStatefulWidget {
  final String? currentTag;
  final String restrict;
  const UserBookmarkTagPage({
    super.key,
    this.currentTag,
    this.restrict = 'public',
  });

  @override
  ConsumerState<UserBookmarkTagPage> createState() =>
      _UserBookmarkTagPageState();
}

class _UserBookmarkTagPageState extends ConsumerState<UserBookmarkTagPage>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(
    length: 2,
    vsync: this,
    initialIndex: widget.restrict == 'private' ? 1 : 0,
  );
  late final _search = TextEditingController(text: widget.currentTag);

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  void _submit() {
    final tag = _search.text.trim();
    if (tag.isNotEmpty)
      Navigator.pop(context, <String, String?>{
        'tag': tag,
        'restrict': _tabs.index == 0 ? 'public' : 'private',
      });
  }

  @override
  Widget build(BuildContext context) {
    final t = I18n.of(context);
    final id = int.tryParse(ref.watch(accountStoreProvider).now?.userId ?? '');
    return Scaffold(
      appBar: AppBar(
        title: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: t.public),
            Tab(text: t.private),
          ],
        ),
      ),
      body: id == null
          ? ContentFeedback(message: t.login)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: t.tag,
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_search.text.isNotEmpty)
                            IconButton(
                              tooltip: t.clear,
                              icon: const Icon(Icons.clear),
                              onPressed: () => setState(_search.clear),
                            ),
                          IconButton(
                            tooltip: t.ok,
                            icon: const Icon(Icons.check),
                            onPressed: _submit,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      for (final restrict in ['public', 'private'])
                        _Tags(
                          key: ValueKey((id, restrict)),
                          id: id,
                          restrict: restrict,
                          query: _search.text.trim().toLowerCase(),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _Tags extends ConsumerStatefulWidget {
  const _Tags({
    super.key,
    required this.id,
    required this.restrict,
    required this.query,
  });
  final int id;
  final String restrict;
  final String query;
  @override
  ConsumerState<_Tags> createState() => _TagsState();
}

class _TagsState extends ConsumerState<_Tags> {
  bool _busy = true;
  bool _failed = false;
  bool _more = false;
  BookMarkTagStoreProvider get _provider =>
      bookMarkTagStoreProvider(widget.id, widget.restrict);

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load({bool more = false}) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _failed = false;
      _more = more;
    });
    final store = ref.read(_provider.notifier);
    final ok = await (more ? store.next() : store.fetch());
    if (mounted)
      setState(() {
        _busy = false;
        _failed = !ok;
      });
  }

  void _choose(String? tag) => Navigator.pop(context, <String, String?>{
    'tag': tag,
    'restrict': widget.restrict,
  });

  @override
  Widget build(BuildContext context) {
    final t = I18n.of(context);
    final tags = ref
        .watch(_provider)
        .bookmarkTags
        .where((tag) => tag.name.toLowerCase().contains(widget.query));
    return RefreshIndicator(
      onRefresh: () async {
        if (!_busy) await _load();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ListTile(title: Text(t.all), onTap: () => _choose(null)),
          ListTile(title: Text(t.unclassified), onTap: () => _choose('未分類')),
          for (final tag in tags)
            ListTile(
              title: Text(tag.name),
              trailing: Text('${tag.count}'),
              onTap: () => _choose(tag.name),
            ),
          if (_busy)
            const Center(child: CircularProgressIndicator())
          else if (_failed)
            ContentFeedback(onRetry: () => _load(more: _more))
          else ...[
            if (tags.isEmpty) const ContentFeedback(),
            if (ref.read(_provider.notifier).nextUrl?.isNotEmpty == true)
              TextButton(
                onPressed: () => _load(more: true),
                child: const Text('加载更多'),
              ),
          ],
        ],
      ),
    );
  }
}
