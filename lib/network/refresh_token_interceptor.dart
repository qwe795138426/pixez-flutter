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

import 'package:dio/dio.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/models/error_message.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/network/oauth_client.dart';

class RefreshTokenInterceptor extends Interceptor {
  Future<void>? _loading;
  static const _owner = 'pixez.account';
  static const _retried = 'pixez.retry';
  final _refreshes = <String, Future<void>>{};

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.path.contains('v1/walkthrough/illusts'))
      return handler.next(options);
    var account = appContainer.read(accountStoreProvider).now;
    if (account == null && !options.extra.containsKey(_owner)) {
      await (_loading ??= appContainer
          .read(accountStoreProvider.notifier)
          .fetch()
          .whenComplete(() => _loading = null));
      account = appContainer.read(accountStoreProvider).now;
    }
    if (account == null ||
        (options.extra.containsKey(_owner) &&
            options.extra[_owner] != account.userId)) {
      return handler.reject(DioException(requestOptions: options));
    }
    options.extra[_owner] = account.userId;
    options.headers[OAuthClient.AUTHORIZATION] =
        'Bearer ${account.accessToken}';
    handler.next(options);
  }

  int bti(bool value) => value ? 1 : 0;

  Future<void> refreshAccount(AccountPersist accountPersist) async {
    final accountStoreNotifier = appContainer.read(
      accountStoreProvider.notifier,
    );
    final client = OAuthClient();
    await client.createDioClient();

    Response response1 = await client.postRefreshAuthToken(
      refreshToken: accountPersist.refreshToken,
      deviceToken: accountPersist.deviceToken,
    );
    AccountResponse accountResponse = Account.fromJson(response1.data).response;
    final user = accountResponse.user;
    if (user.id != accountPersist.userId ||
        appContainer.read(accountStoreProvider).now?.userId !=
            accountPersist.userId)
      return;
    await accountStoreNotifier.updateSingle(
      AccountPersist(
        userId: user.id,
        userImage: user.profileImageUrls.px170x170,
        accessToken: accountResponse.accessToken,
        refreshToken: accountResponse.refreshToken,
        deviceToken: "",
        passWord: "no more",
        name: user.name,
        account: user.account,
        mailAddress: user.mailAddress,
        isPremium: bti(user.isPremium),
        xRestrict: user.xRestrict,
        isMailAuthorized: bti(user.isMailAuthorized),
        id: accountPersist.id,
      ),
    );
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final request = err.requestOptions;
    final account = appContainer.read(accountStoreProvider).now;
    if (account == null ||
        request.extra[_owner] != account.userId ||
        request.extra[_retried] == true ||
        request.cancelToken?.isCancelled == true)
      return handler.next(err);
    try {
      if (err.response?.statusCode == 400) {
        final error = ErrorMessage.fromJson(err.response!.data).error;
        if (error.message?.contains('OAuth') != true) return handler.next(err);
        if (request.headers[OAuthClient.AUTHORIZATION] ==
            'Bearer ${account.accessToken}') {
          await (_refreshes[account.userId] ??= refreshAccount(account)
              .whenComplete(() {
                _refreshes.remove(account.userId);
              }));
        }
      } else if (request.method != 'GET' ||
          err.message?.contains(
                'Connection closed before full header was received',
              ) !=
              true) {
        return handler.next(err);
      }
      if (appContainer.read(accountStoreProvider).now?.userId !=
              account.userId ||
          request.cancelToken?.isCancelled == true)
        return handler.next(err);
      final retry = request.copyWith(extra: {...request.extra, _retried: true});
      handler.resolve(await apiClient.httpClient.fetch<dynamic>(retry));
    } on DioException catch (failure) {
      handler.next(failure);
    } catch (_) {
      handler.next(err);
    }
  }
}
