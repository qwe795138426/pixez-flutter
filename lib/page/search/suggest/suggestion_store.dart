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

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/store/account_store.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'suggestion_store.freezed.dart';
part 'suggestion_store.g.dart';

@freezed
abstract class SuggestionState with _$SuggestionState {
  const factory SuggestionState({AutoWords? autoWords}) = _SuggestionState;
}

@riverpod
class SuggestionStore extends _$SuggestionStore {
  static const _cacheLifetime = Duration(seconds: 30);
  static const _cacheLimit = 32;
  final _cache = <(String?, String), (AutoWords, Timer)>{};
  final _inFlight = <(String?, String), Future<AutoWords>>{};
  int _revision = 0;
  int _session = 0;

  @override
  SuggestionState build() {
    // Listen to every switch, including A -> B -> A before the next frame.
    ref.listen(accountStoreProvider.select((s) => s.now?.userId), (_, _) {
      _resetSession();
      state = const SuggestionState();
    });
    ref.onDispose(_resetSession);
    return const SuggestionState();
  }

  void _resetSession() {
    _session++;
    _revision++;
    _inFlight.clear();
    for (final entry in _cache.values) {
      entry.$2.cancel();
    }
    _cache.clear();
  }

  void clear() {
    // Editing/clearing only invalidates presentation, not reusable requests.
    _revision++;
    if (state.autoWords != null) state = const SuggestionState();
  }

  Future<AutoWords> _load((String?, String) key, int session) async {
    try {
      final words = await apiClient.getSearchAutoCompleteKeywords(key.$2);
      if (ref.mounted && session == _session) {
        _cache[key] = (words, Timer(_cacheLifetime, () => _cache.remove(key)));
        if (_cache.length > _cacheLimit) {
          _cache.remove(_cache.keys.first)!.$2.cancel();
        }
      }
      return words;
    } finally {
      // An old account's completion must not remove a new account's request.
      if (session == _session) _inFlight.remove(key);
    }
  }

  Future<void> fetch(String query) async {
    clear();
    query = query.trim();
    if (query.isEmpty) return;
    final revision = _revision;
    final key = (ref.read(accountStoreProvider).now?.userId, query);
    final cached = _cache.remove(key);
    if (cached != null) {
      // LRU order changes on a hit; the success TTL does not get extended.
      _cache[key] = cached;
      state = SuggestionState(autoWords: cached.$1);
      return;
    }
    try {
      final words = await _inFlight.putIfAbsent(
        key,
        () => _load(key, _session),
      );
      if (!ref.mounted || revision != _revision) return;
      state = SuggestionState(autoWords: words);
    } catch (_) {
      // Failed requests are removed by _load and remain retryable.
    }
  }
}
