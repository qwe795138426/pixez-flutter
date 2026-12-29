import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/store/account_store.dart';

/// A session changes even when the user switches away and back to the same ID.
typedef BookmarkSessionSnapshot = ({String? account, int revision});
typedef _OperationKey = ({int revision, bool novel, int id});

class BookmarkSession {
  BookmarkSession(this._account);

  String? _account;
  int _revision = 0;
  // Models can outlive their cards or be shared across account changes.
  final _modelRevision = Expando<int>();
  final _committed = <(bool, int), bool>{};

  bool seed(Object model, bool novel, int id, bool initial) {
    final revision = _modelRevision[model];
    _modelRevision[model] = _revision;
    return _committed[(novel, id)] ??
        ((revision == null || revision == _revision) && initial);
  }

  void commit(bool novel, int id, bool bookmarked) {
    _committed[(novel, id)] = bookmarked;
  }

  final _pending = <_OperationKey>{};

  BookmarkSessionSnapshot get snapshot =>
      (account: _account, revision: _revision);

  void changeAccount(String? account) {
    if (account == _account) return;
    _account = account;
    _revision++;
    _committed.clear();
  }

  bool isCurrent(BookmarkSessionSnapshot snapshot) => snapshot == this.snapshot;

  bool begin(
    BookmarkSessionSnapshot snapshot, {
    required bool novel,
    required int id,
  }) =>
      isCurrent(snapshot) &&
      _pending.add((revision: snapshot.revision, novel: novel, id: id));

  void finish(
    BookmarkSessionSnapshot snapshot, {
    required bool novel,
    required int id,
  }) {
    _pending.remove((revision: snapshot.revision, novel: novel, id: id));
  }
}

final bookmarkSessionProvider = Provider((ref) {
  final session = BookmarkSession(ref.read(accountStoreProvider).now?.userId);
  ref.listen(accountStoreProvider.select((s) => s.now?.userId), (_, account) {
    session.changeAccount(account);
  });
  return session;
});

/// Only successful writes from the current session change an open list.
/// A null restriction means the bookmark was deleted.
typedef BookmarkChange = ({
  String account,
  int session,
  bool novel,
  int id,
  String? restrict,
  List<String>? tags,
});

final bookmarkChangesProvider = Provider((ref) {
  final changes = StreamController<BookmarkChange>.broadcast(sync: true);
  ref.onDispose(changes.close);
  return changes;
});
