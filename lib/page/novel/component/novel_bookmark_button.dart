/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */
import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';

class NovelBookmarkButton extends ConsumerStatefulWidget {
  final Novel novel;
  const NovelBookmarkButton({super.key, required this.novel});

  @override
  ConsumerState<NovelBookmarkButton> createState() =>
      _NovelBookmarkButtonState();
}

class _NovelBookmarkButtonState extends ConsumerState<NovelBookmarkButton> {
  late final StreamSubscription<BookmarkChange> _changes;
  BookmarkSessionSnapshot? _saving;
  bool get _busy => _saving == ref.read(bookmarkSessionProvider).snapshot;

  @override
  void initState() {
    super.initState();
    final session = ref.read(bookmarkSessionProvider);
    _changes = ref.read(bookmarkChangesProvider).stream.listen((change) {
      if (change.novel &&
          change.id == widget.novel.id &&
          session.isCurrent((
            account: change.account,
            revision: change.session,
          ))) {
        setState(() => widget.novel.isBookmarked = change.restrict != null);
      }
    });
  }

  @override
  void dispose() {
    _changes.cancel();
    super.dispose();
  }

  int _request = 0;

  @override
  void didUpdateWidget(covariant NovelBookmarkButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.novel, widget.novel)) {
      _request++;
      _saving = null;
    }
  }

  Future<void> _manage() async {
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    final novel = widget.novel;
    final remove = novel.isBookmarked;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(remove ? '取消这篇小说的收藏？' : '私密收藏这篇小说？'),
        content: Text(novel.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(I18n.of(dialog).cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(remove ? '取消收藏' : '私密收藏'),
          ),
        ],
      ),
    );
    if (confirmed == true &&
        mounted &&
        session.isCurrent(snapshot) &&
        identical(widget.novel, novel) &&
        novel.isBookmarked == remove) {
      await _toggle(private: true);
    }
  }

  Future<void> _toggle({bool private = false}) async {
    if (!mounted || _busy) return;
    final novel = widget.novel;
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    if (!session.begin(snapshot, novel: true, id: novel.id)) return;
    final request = ++_request;
    final changes = ref.read(bookmarkChangesProvider);
    final restrict = novel.isBookmarked
        ? null
        : private || ref.read(userSettingProvider).defaultPrivateLike
        ? 'private'
        : 'public';
    setState(() => _saving = snapshot);
    try {
      if (restrict == null) {
        await apiClient.postNovelBookmarkDelete(novel.id);
      } else {
        await apiClient.postNovelBookmarkAdd(novel.id, restrict);
      }
      if (!session.isCurrent(snapshot)) return;
      session.commit(true, novel.id, restrict != null);
      novel.isBookmarked = restrict != null;
      if (snapshot.account != null && !changes.isClosed) {
        changes.add((
          account: snapshot.account!,
          session: snapshot.revision,
          novel: true,
          id: novel.id,
          restrict: restrict,
          tags: null,
        ));
      }
      if (mounted && request == _request) HapticUtil.light();
    } catch (_) {
      if (mounted && request == _request && session.isCurrent(snapshot)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: const Text('收藏操作失败，请重试')));
      }
    } finally {
      session.finish(snapshot, novel: true, id: novel.id);
      if (mounted && request == _request) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStoreProvider.select((s) => s.now?.userId));
    final novel = widget.novel;
    novel.isBookmarked = ref
        .read(bookmarkSessionProvider)
        .seed(novel, true, novel.id, novel.isBookmarked);
    return IconButton(
      onLongPress: _busy ? null : _manage,
      tooltip: widget.novel.isBookmarked ? '取消收藏' : I18n.of(context).bookmark,
      onPressed: _busy ? null : _toggle,
      icon: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              widget.novel.isBookmarked
                  ? Icons.bookmark
                  : Icons.bookmark_border,
              color: Theme.of(context).textTheme.bodySmall!.color,
            ),
    );
  }
}
