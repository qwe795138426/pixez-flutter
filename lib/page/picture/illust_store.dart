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
import 'package:pixez/models/error_message.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_series_detail.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/history/history_store.dart';
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'illust_store.freezed.dart';
part 'illust_store.g.dart';

@freezed
abstract class IllustStoreState with _$IllustStoreState {
  const factory IllustStoreState({
    Illusts? illusts,
    @Default(false) bool isBookmark,
    String? errorMessage,
    @Default(0) int state,
    @Default(false) bool captionFetchError,
    @Default(false) bool captionFetching,
    IllustSeriesDetailResponse? illustSeriesDetailResponse,
  }) = _IllustStoreState;
}

/// Per-illust detail state. The [illusts] argument seeds the provider with
/// data the caller already holds (list items); pass null to fetch by id only.
@riverpod
class IllustStore extends _$IllustStore {
  @override
  IllustStoreState build(int id, Illusts? illusts) {
    final session = ref.read(bookmarkSessionProvider);
    ref.watch(accountStoreProvider.select((s) => s.now?.userId));
    final snapshot = session.snapshot;
    final bookmarked =
        illusts != null &&
        session.seed(illusts, false, id, illusts.isBookmarked);
    illusts?.isBookmarked = bookmarked;
    final changes = ref.read(bookmarkChangesProvider).stream.listen((change) {
      if (!change.novel &&
          change.id == id &&
          change.account == snapshot.account &&
          change.session == snapshot.revision &&
          session.isCurrent(snapshot)) {
        _revision++;
        _update(change.restrict != null);
      }
    });
    ref.onDispose(changes.cancel);
    return IllustStoreState(
      illusts: illusts,
      // An id-only page has no seed to fall back to if its session changes.
      // Expose the existing retry action instead of an endless spinner.
      errorMessage: illusts == null && _fetchRevision > 0
          ? 'Account changed'
          : null,
      isBookmark: bookmarked,
      state: bookmarked ? 2 : 0,
    );
  }

  void _update(bool value) {
    state.illusts?.isBookmarked = value;
    illusts?.isBookmarked = value;
    state = state.copyWith(isBookmark: value, state: value ? 2 : 0);
  }

  BookmarkSessionSnapshot? _saving;
  int _fetchRevision = 0;
  int _revision = 0;

  Future<void> fetch() async {
    final visitTime = DateTime.now().millisecondsSinceEpoch;
    final revision = _revision;
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    final request = ++_fetchRevision;
    bool currentRequest() =>
        ref.mounted && session.isCurrent(snapshot) && request == _fetchRevision;
    final pending = _saving == snapshot;
    state = state.copyWith(errorMessage: null);
    final illusts = state.illusts;
    if (illusts == null || illusts.caption.isEmpty) {
      final captionEmtpyCase = illusts != null && illusts.caption.isEmpty;
      if (captionEmtpyCase) {
        state = state.copyWith(captionFetching: true);
      }
      try {
        Response response = await apiClient.getIllustDetail(id);
        if (!currentRequest()) return;
        final result = Illusts.fromJson(response.data['illust']);
        if (result.id != id) throw const FormatException('Artwork mismatch');
        result.isBookmarked = pending || revision != _revision
            ? state.isBookmark
            : session.seed(result, false, id, result.isBookmarked);
        state = state.copyWith(
          illusts: result,
          isBookmark: result.isBookmarked,
          state: result.isBookmarked ? 2 : 0,
          captionFetching: false,
        );
      } on DioException catch (e) {
        if (!currentRequest()) return;
        state = state.copyWith(captionFetching: false);
        if (captionEmtpyCase) {
          state = state.copyWith(captionFetchError: true);
        } else {
          if (e.response != null) {
            if (e.response!.statusCode == HttpStatus.notFound) {
              state = state.copyWith(errorMessage: '404 Not Found');
              return;
            }
            try {
              state = state.copyWith(
                errorMessage: ErrorMessage.fromJson(e.response!.data)
                    .error
                    .message,
              );
            } catch (e) {
              state = state.copyWith(errorMessage: e.toString());
            }
          } else {
            state = state.copyWith(errorMessage: e.toString());
          }
        }
      } catch (_) {
        if (!currentRequest()) return;
        state = state.copyWith(
          captionFetching: false,
          captionFetchError: captionEmtpyCase,
          errorMessage: captionEmtpyCase ? null : 'Invalid artwork',
        );
      }
    }
    final current = state.illusts;
    if (current != null) {
      unawaited(ref.read(historyProvider).recordIllust(current, visitTime));
    }
    if (current?.series != null && state.illustSeriesDetailResponse == null) {
      try {
        Response response = await apiClient.illustSeriesIllust(id);
        if (!currentRequest()) return;
        final result = IllustSeriesDetailResponse.fromJson(response.data);
        state = state.copyWith(illustSeriesDetailResponse: result);
      } catch (e) {
        print(e);
      }
    }
  }

  Future<bool> followAfterStar() async {
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    final illusts = state.illusts;
    try {
      if (!(illusts!.user.isFollowed ?? false)) {
        await apiClient.postFollowUser(illusts.user.id, "public");
        if (!ref.mounted || !session.isCurrent(snapshot)) return false;
        illusts.user.isFollowed = true;
        return true;
      }
    } catch (e) {}
    return false;
  }

  List<String>? _autoTagsWhenStar() {
    final illusts = state.illusts;
    if (!ref.read(userSettingProvider).autoTagWhenStar || illusts == null) {
      return null;
    }
    final filters = [RegExp(r"\d+users入り")];
    return illusts.tags
        .map((tag) => tag.name)
        .where((tag) => !filters.any((regex) => regex.hasMatch(tag)))
        .toList();
  }

  Future<bool> star({
    String restrict = 'public',
    List<String>? tags,
    bool force = false,
  }) async {
    final illusts = state.illusts;
    if (illusts == null || illusts.id != id) return false;
    final previous = state.isBookmark;
    final session = ref.read(bookmarkSessionProvider);
    final snapshot = session.snapshot;
    if (!session.begin(snapshot, novel: false, id: id)) return false;
    final target = force || !previous;
    final link = ref.keepAlive();
    _saving = snapshot;
    _revision++;
    try {
      // Only the owner renders the optimistic value. Shared models stay
      // committed until success, so an account switch cannot inherit it.
      state = state.copyWith(isBookmark: target, state: target ? 2 : 0);
      final submittedTags = target ? tags ?? _autoTagsWhenStar() : null;
      if (force) BotToast.showText(text: '正在保存收藏修改');
      if (target) {
        HapticUtil.medium();
        await apiClient.postLikeIllust(illusts.id, restrict, submittedTags);
      } else {
        HapticUtil.light();
        await apiClient.postUnLikeIllust(illusts.id);
      }
      if (!ref.mounted || !session.isCurrent(snapshot)) return false;
      session.commit(false, id, target);
      _update(target);
      if (force) BotToast.showText(text: '收藏修改已保存');
      if (snapshot.account != null) {
        ref.read(bookmarkChangesProvider).add((
          account: snapshot.account!,
          session: snapshot.revision,
          novel: false,
          id: id,
          restrict: target ? restrict : null,
          tags: submittedTags,
        ));
      }
      return target && ref.mounted;
    } catch (_) {
      if (ref.mounted && session.isCurrent(snapshot)) {
        _update(previous);
        BotToast.showText(text: '收藏操作失败，请重试');
      }
      return false;
    } finally {
      session.finish(snapshot, novel: false, id: id);
      if (_saving == snapshot) _saving = null;
      link.close();
    }
  }
}
