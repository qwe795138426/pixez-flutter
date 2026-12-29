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
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';

import 'package:dio/dio.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/user_detail.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/history/history_store.dart';
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/store/account_store.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'user_store.freezed.dart';
part 'user_store.g.dart';

@freezed
abstract class UserState with _$UserState {
  const factory UserState({
    UserDetail? userDetail,
    User? user,
    @Default(false) bool isFollow,
    @Default(0) int value,
    String? errorMessage,
  }) = _UserState;
}

@riverpod
class UserStore extends _$UserStore {
  @override
  UserState build(int id, User? user) {
    ref.watch(accountStoreProvider.select((s) => s.now?.userId));
    return UserState(user: user, isFollow: user?.isFollowed ?? false);
  }

  BookmarkSessionSnapshot? _savingSession;
  int _revision = 0;
  int _fetchRevision = 0;

  Future<void> follow({bool needPrivate = false, User? source}) {
    final previous = state.user == null
        ? source?.isFollowed ?? false
        : state.isFollow;
    return followWithRestrict(
      !previous,
      needPrivate ? 'private' : 'public',
      source: source,
    );
  }

  Future<void> followWithRestrict(
    bool follow,
    String restrict, {
    User? source,
  }) async {
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    if (_savingSession == snapshot) return;
    final previous = state.user == null
        ? source?.isFollowed ?? false
        : state.isFollow;
    final link = ref.keepAlive();
    _savingSession = snapshot;
    _revision++;
    void update(bool value) {
      source?.isFollowed = value;
      user?.isFollowed = value;
      state.userDetail?.user.isFollowed = value;
      state.user?.isFollowed = value;
      state = state.copyWith(user: state.user ?? source, isFollow: value);
    }

    try {
      update(follow);
      if (follow) {
        await apiClient.postUserFollowAdd(id, restrict);
      } else {
        await apiClient.postUnFollowUser(id);
      }
    } catch (_) {
      if (ref.mounted && session.isCurrent(snapshot)) {
        update(previous);
        BotToast.showText(text: '关注操作失败，请重试');
      }
    } finally {
      if (_savingSession == snapshot) _savingSession = null;
      link.close();
    }
  }

  Future<void> firstFetch() async {
    final visitTime = DateTime.now().millisecondsSinceEpoch;
    final revision = _revision;
    final request = ++_fetchRevision;
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    final pending = _savingSession == snapshot;
    try {
      state = state.copyWith(errorMessage: null);
      Response response = await apiClient.getUser(id);
      if (!ref.mounted ||
          !session.isCurrent(snapshot) ||
          request != _fetchRevision)
        return;
      UserDetail userDetail = UserDetail.fromJson(response.data);
      if (pending || revision != _revision)
        userDetail.user.isFollowed = state.isFollow;
      state.user?.isFollowed = userDetail.user.isFollowed;
      state = state.copyWith(
        userDetail: userDetail,
        user: userDetail.user,
        isFollow: userDetail.user.isFollowed ?? false,
      );
      unawaited(
        ref.read(historyProvider).recordArtist(userDetail.user, visitTime),
      );
    } on DioException catch (e) {
      if (!ref.mounted ||
          !session.isCurrent(snapshot) ||
          request != _fetchRevision)
        return;
      if (e.response != null && e.response!.statusCode == HttpStatus.notFound) {
        state = state.copyWith(errorMessage: '404');
      } else {
        state = state.copyWith(errorMessage: e.toString());
      }
    } catch (_) {
      if (ref.mounted &&
          session.isCurrent(snapshot) &&
          request == _fetchRevision) {
        state = state.copyWith(errorMessage: 'Invalid profile');
      }
    }
  }
}
