import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/network/refresh_token_interceptor.dart';
import 'package:pixez/store/account_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Refresh extends RefreshTokenInterceptor {
  int count = 0;
  final pending = Completer<void>();
  int errors = 0;
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    super.onError(err, handler);
    if (++errors == 2) pending.complete();
  }

  @override
  Future<void> refreshAccount(AccountPersist account) {
    count++;
    return pending.future.then((_) {
      account.accessToken = 'renewed';
    });
  }
}

class _Accounts extends Fake implements AccountProvider {
  final rows = [
    for (final i in [1, 2, 3])
      AccountPersist(
        id: i,
        userId: '$i',
        userImage: '',
        accessToken: 'fake-$i',
        refreshToken: '',
        deviceToken: '',
        passWord: '',
        name: '',
        account: '',
        mailAddress: '',
        isPremium: 0,
        xRestrict: 0,
        isMailAuthorized: 0,
      ),
  ];
  @override
  Future<void> open() async {}
  @override
  Future<List<AccountPersist>> getAllAccount() async => [...rows];
  @override
  Future<int> delete(int id) async {
    rows.removeWhere((r) => r.id == id);
    return 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
  });
  late AccountStore store;
  setUp(() async {
    appContainer.invalidate(accountStoreProvider);
    store = appContainer.read(accountStoreProvider.notifier)
      ..accountProvider = _Accounts();
    await Prefer.remove('account_selected_user_id');
    await Prefer.setInt('account_select_num', 1);
    await store.fetch();
  });
  test(
    'legacy selection migrates to user id and survives row deletion',
    () async {
      expect(appContainer.read(accountStoreProvider).now?.userId, '2');
      await store.deleteSingle(1);
      expect(appContainer.read(accountStoreProvider).now?.userId, '2');
      expect(appContainer.read(accountStoreProvider).index, 0);
      await store.deleteSingle(2);
      await store.deleteSingle(3);
      expect(appContainer.read(accountStoreProvider).now, isNull);
    },
  );
  test('invalid legacy selection falls back to first row', () async {
    await Prefer.remove('account_selected_user_id');
    await Prefer.setInt('account_select_num', 99);
    appContainer.invalidate(accountStoreProvider);
    store = appContainer.read(accountStoreProvider.notifier)
      ..accountProvider = _Accounts();
    await store.fetch();
    expect(appContainer.read(accountStoreProvider).now?.userId, '1');
  });
  test('cache keys do not mix sessions', () {
    String key(String value) => apiClient.options.keyBuilder(
      url: Uri.parse('https://example.invalid/list'),
      headers: {'Authorization': value},
    );
    expect(key('fake-first'), isNot(key('fake-second')));
    expect(key('fake-first'), isNot(contains('fake-first')));
  });
  test('concurrent expired requests share a single refresh', () async {
    final original = apiClient.httpClient;
    addTearDown(() => apiClient.httpClient = original);
    final dio = apiClient.httpClient = Dio();
    final auth = _Refresh();
    dio.interceptors.add(auth);
    var calls = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          calls++;
          if (calls <= 2) {
            h.reject(
              DioException(
                requestOptions: o,
                response: Response(
                  requestOptions: o,
                  statusCode: 400,
                  data: {
                    'error': {'message': 'OAuth'},
                  },
                ),
              ),
              true,
            );
          } else {
            expect(o.headers['Authorization'], 'Bearer renewed');
            h.resolve(Response(requestOptions: o, statusCode: 200));
          }
        },
      ),
    );
    await Future.wait([dio.get('/a'), dio.get('/b')])
        .timeout(const Duration(seconds: 2));
    expect(auth.count, 1);
    expect(calls, 4);
  });
  for (final scenario in ['GET', 'POST', 'switch']) {
    test('bounded connection retry: $scenario', () async {
      final original = apiClient.httpClient;
      addTearDown(() => apiClient.httpClient = original);
      var count = 0;
      final dio = apiClient.httpClient = Dio();
      dio.interceptors.add(RefreshTokenInterceptor());
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) async {
            count++;
            if (scenario == 'switch') await store.select(0);
            h.reject(
              DioException(
                requestOptions: o,
                message: 'Connection closed before full header was received',
              ),
              true,
            );
          },
        ),
      );
      await expectLater(
        dio
            .request(
              '/test',
              options: Options(method: scenario == 'POST' ? 'POST' : 'GET'),
            )
            .timeout(const Duration(seconds: 2)),
        throwsA(isA<DioException>()),
      );
      expect(count, scenario == 'GET' ? 2 : 1);
    });
  }
}
