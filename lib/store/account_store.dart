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

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'account_store.freezed.dart';
part 'account_store.g.dart';

@freezed
abstract class AccountState with _$AccountState {
  const factory AccountState({
    AccountPersist? now,
    @Default(0) int index,
    @Default([]) List<AccountPersist> accounts,
    @Default(false) bool fetching,
  }) = _AccountState;
}

@Riverpod(keepAlive: true)
class AccountStore extends _$AccountStore {
  AccountProvider accountProvider = new AccountProvider();

  @override
  AccountState build() {
    return const AccountState();
  }

  static const _selection = 'account_selected_user_id';
  static const _legacyIndex = 'account_select_num';
  int _revision = 0;

  Future<void> select(int index) async {
    if (index < 0 || index >= state.accounts.length) return;
    _revision++;
    final account = state.accounts[index];
    state = state.copyWith(now: account, index: index, fetching: false);
    await Prefer.setString(_selection, account.userId);
  }

  Future<void> deleteAll() async {
    await accountProvider.open();
    await accountProvider.deleteAll();
    _revision++;
    state = const AccountState();
    await Prefer.remove(_selection);
    await Prefer.remove(_legacyIndex);
  }

  Future<void> updateSingle(AccountPersist accountPersist) async {
    await accountProvider.open();
    await accountProvider.update(accountPersist);
    await fetch();
  }

  Future<void> deleteSingle(int id) async {
    await accountProvider.open();
    await accountProvider.delete(id);
    await fetch();
  }

  Future<void> fetch() async {
    final revision = ++_revision;
    state = state.copyWith(fetching: true);
    try {
      await accountProvider.open();
      final list = await accountProvider.getAllAccount();
      await Prefer.init();
      if (!ref.mounted || revision != _revision) return;
      if (list.isEmpty) {
        state = const AccountState();
        await Prefer.remove(_selection);
        await Prefer.remove(_legacyIndex);
        return;
      }
      final selected = Prefer.getString(_selection) ?? state.now?.userId;
      final saved = selected == null
          ? Prefer.getInt(_legacyIndex) ?? 0
          : list.indexWhere((a) => a.userId == selected);
      final index = saved >= 0 && saved < list.length ? saved : 0;
      state = AccountState(accounts: list, now: list[index], index: index);
      if (selected != list[index].userId ||
          Prefer.getString(_selection) == null) {
        await Prefer.setString(_selection, list[index].userId);
      }
    } catch (_) {
      if (ref.mounted && revision == _revision)
        state = state.copyWith(fetching: false);
    }
  }
}
