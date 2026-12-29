import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/bookmark_detail.dart';
import 'package:pixez/page/picture/tag_for_illust_store.dart';
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/store/account_store.dart';

class TagForIllustPage extends ConsumerStatefulWidget {
  final int id;

  const TagForIllustPage({Key? key, required this.id}) : super(key: key);

  @override
  ConsumerState<TagForIllustPage> createState() => _TagForIllustPageState();
}

class _TagForIllustPageState extends ConsumerState<TagForIllustPage> {
  final TextEditingController textEditingController = TextEditingController();
  late final BookmarkSessionSnapshot _session;

  @override
  void initState() {
    super.initState();
    _session = ref.read(bookmarkSessionProvider).snapshot;
    Future.microtask(_load);
  }

  bool _loading = true;
  Future<void> _load() async {
    if (!mounted || !ref.read(bookmarkSessionProvider).isCurrent(_session))
      return;
    setState(() => _loading = true);
    await ref.read(tagForIllustStoreProvider(widget.id).notifier).fetch();
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    textEditingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStoreProvider.select((s) => s.now?.userId));
    if (!ref.read(bookmarkSessionProvider).isCurrent(_session)) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('账号已切换，请重新打开收藏编辑'),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(I18n.of(context).cancel),
            ),
          ],
        ),
      );
    }
    final state = ref.watch(tagForIllustStoreProvider(widget.id));
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (state.errorMessage != null) return ContentFeedback(onRetry: _load);
    final store = ref.read(tagForIllustStoreProvider(widget.id).notifier);
    return Container(
      child: Column(
        children: <Widget>[
          AppBar(
            title: Text(
              (state.restrict == "public"
                      ? I18n.of(context).public
                      : I18n.of(context).private) +
                  I18n.of(context).bookmark,
            ),
            actions: [
              IconButton(
                icon: Icon(Icons.check_box),
                onPressed: () {
                  store.checkAll();
                },
              ),
              Switch(
                onChanged: (bool value) {
                  store.setRestrict(value);
                },
                value: state.restrict == "public",
              ),
              // 确认图标
              IconButton(
                icon: Icon(Icons.check),
                onPressed: () {
                  confirm();
                },
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.all(8.0),
            child: TextField(
              controller: textEditingController,
              decoration: InputDecoration(
                suffixIcon: IconButton(
                  icon: Icon(Icons.add),
                  onPressed: () {
                    final value = textEditingController.value.text.trim();
                    if (value.isNotEmpty)
                      store.insert(TagsR(isRegistered: true, name: value));
                    textEditingController.clear();
                  },
                ),
              ),
            ),
          ),
          Expanded(
            child: state.checkList.isEmpty
                ? const ContentFeedback(message: '暂无收藏标签')
                : ListView.builder(
                    padding: EdgeInsets.all(2.0).copyWith(
                      bottom:
                          (MediaQuery.maybeOf(context)?.padding.bottom ?? 0.0) +
                          2.0,
                    ),
                    itemCount: state.checkList.length,
                    itemBuilder: (BuildContext context, int index) {
                      return Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                store.check(index, !state.checkList[index]);
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Text(state.tags[index].name),
                              ),
                            ),
                          ),
                          Checkbox(
                            onChanged: (bool? value) {
                              store.check(index, value!);
                            },
                            activeColor: Theme.of(context)
                                .colorScheme
                                .secondary,
                            value: state.checkList[index],
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  confirm() async {
    if (!ref.read(bookmarkSessionProvider).isCurrent(_session)) return;
    final state = ref.read(tagForIllustStoreProvider(widget.id));
    final tags = state.tags;
    final tempTags = <String>[];
    for (int i = 0; i < tags.length; i++) {
      if (tags[i].isRegistered) {
        tempTags.add(tags[i].name);
      }
    }
    Navigator.of(context).pop({"restrict": state.restrict, "tags": tempTags});
  }
}
