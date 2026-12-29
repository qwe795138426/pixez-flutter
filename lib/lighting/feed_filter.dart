import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/mute_store.dart';

/// Paging preserves artwork instances. Weak keys let replaced pages go away.
class FeedFilter {
  var _hidden = Expando<bool>();
  Object? _rules;

  List<Illusts> visible(
    WidgetRef ref,
    List<Illusts> items, {
    bool ai = false,
    bool Function(Illusts)? filter,
  }) {
    final rules = (
      ref.watch(muteStoreProvider),
      ref.watch(accountStoreProvider.select((s) => s.now?.mailAddress)),
      ai,
    );
    if (_rules != rules) {
      _rules = rules;
      _hidden = Expando<bool>();
    }
    return items.where((item) {
      final hidden = _hidden[item] ??= item.hateByUser(ai: ai);
      return !hidden && (filter == null || filter(item));
    }).toList();
  }
}
