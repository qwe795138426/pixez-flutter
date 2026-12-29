import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/account.dart' show AccountPersist;
import 'package:pixez/page/user/bookmark/bookmark_changes.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/user/user_store.dart';

import 'personal_ui_test.dart' show work;

class _Artwork extends Fake implements Illusts {
  @override
  int id = 42;
  @override
  bool isBookmarked = false;
}

class _Account extends Fake implements AccountPersist {
  _Account(this.userId);
  @override
  String userId;
}

class _Accounts extends AccountStore {
  @override
  AccountState build() => AccountState(now: _Account('42'));

  void switchTo(String id) => state = AccountState(now: _Account(id));
}

void main() {
  testWidgets('optimistic actions guard repeats and restore failed changes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(builder: BotToastInit(), home: const Scaffold()),
    );
    final container = ProviderContainer();
    final old = apiClient.httpClient;
    addTearDown(() {
      apiClient.httpClient = old;
      container.dispose();
    });
    final pending = Completer<void>();
    final calls = <String>[];
    apiClient.httpClient = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            calls.add(options.path);
            await pending.future;
            if (options.path.endsWith('/delete')) {
              handler.reject(DioException(requestOptions: options));
            } else {
              handler.resolve(
                Response(requestOptions: options, statusCode: 200),
              );
            }
          },
        ),
      );
    final art = _Artwork();
    final author = User(
      id: 7,
      name: 'test',
      account: 'test',
      profileImageUrls: ProfileImageUrls(medium: ''),
    );
    final artKey = illustStoreProvider(art.id, art);
    final userKey = userStoreProvider(author.id, null);
    container.listen(artKey, (_, _) {});
    container.listen(userKey, (_, _) {});
    final store = container.read(artKey.notifier);
    final users = container.read(userKey.notifier);
    final star = store.star(tags: []);
    final follow = users.follow(source: author);
    expect(container.read(artKey).state, 2);
    expect(container.read(userKey).isFollow, isTrue);
    await store.star(tags: []);
    await users.follow(source: author);
    await tester.pump(const Duration(milliseconds: 10));
    expect(calls, hasLength(2));
    pending.complete();
    await tester.pump(const Duration(milliseconds: 10));
    expect(await star, isTrue);
    await follow;
    final remove = store.star();
    final unfollow = users.follow(source: author);
    expect(container.read(artKey).state, 0);
    expect(container.read(userKey).isFollow, isFalse);
    await tester.pump(const Duration(milliseconds: 10));
    await remove;
    await unfollow;
    expect(container.read(artKey).state, 2);
    expect(art.isBookmarked, isTrue);
    expect(container.read(userKey).isFollow, isTrue);
    expect(author.isFollowed, isTrue);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'separate artwork instances share a session lock and stale results are discarded',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(builder: BotToastInit(), home: const Scaffold()),
      );
      final container = ProviderContainer(
        overrides: [accountStoreProvider.overrideWith(_Accounts.new)],
      );
      final old = apiClient.httpClient;
      addTearDown(() {
        apiClient.httpClient = old;
        container.dispose();
      });
      final firstPending = Completer<void>();
      final secondPending = Completer<void>();
      var calls = 0;
      apiClient.httpClient = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              final number = ++calls;
              if (number == 1) await firstPending.future;
              if (number == 2) await secondPending.future;
              if (number == 2) {
                handler.reject(DioException(requestOptions: options));
              } else {
                handler.resolve(
                  Response(requestOptions: options, statusCode: 200),
                );
              }
            },
          ),
        );
      final firstArt = _Artwork();
      final secondArt = _Artwork();
      final firstKey = illustStoreProvider(firstArt.id, firstArt);
      final secondKey = illustStoreProvider(secondArt.id, secondArt);
      container.listen(firstKey, (_, _) {});
      container.listen(secondKey, (_, _) {});
      final events = <BookmarkChange>[];
      final subscription = container
          .read(bookmarkChangesProvider)
          .stream
          .listen(events.add);
      addTearDown(subscription.cancel);

      final first = container.read(firstKey.notifier).star(tags: []);
      expect(await container.read(secondKey.notifier).star(tags: []), isFalse);
      await tester.pump(const Duration(milliseconds: 10));
      expect(calls, 1);
      (container.read(accountStoreProvider.notifier) as _Accounts).switchTo(
        '43',
      );
      final second = container.read(secondKey.notifier).star(tags: []);
      await tester.pump(const Duration(milliseconds: 10));
      expect(calls, 2);
      firstPending.complete();
      await tester.pump();
      expect(await first, isFalse);
      expect(events, isEmpty);
      secondPending.complete();
      await tester.pump();
      expect(await second, isFalse);
      expect(secondArt.isBookmarked, isFalse);
      expect(container.read(secondKey).state, 0);
      final retry = container.read(secondKey.notifier).star(tags: []);
      await tester.pump(const Duration(milliseconds: 10));
      expect(await retry, isTrue);
      await tester.pump();
      expect(calls, 3);
      expect(events, hasLength(1));
      expect(events.single.account, '43');
      expect(events.single.id, 42);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  for (final back in [false, true]) {
    for (final staleFailure in [false, true]) {
      testWidgets(
        'same artwork ${back ? 'A-B-A' : 'A-B'} ignores delayed detail and star ${staleFailure ? 'failure' : 'success'}',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(builder: BotToastInit(), home: const Scaffold()),
          );
          final container = ProviderContainer(
            overrides: [accountStoreProvider.overrideWith(_Accounts.new)],
          );
          final old = apiClient.httpClient;
          addTearDown(() {
            apiClient.httpClient = old;
            container.dispose();
          });
          final calls = <String>[];
          final releaseOld = Completer<void>();
          final releaseNew = Completer<void>();
          apiClient.httpClient = Dio()
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) async {
                  final detail = options.method == 'GET';
                  final index = calls.length;
                  calls.add(options.uri.pathSegments.last);
                  if (index < 2) {
                    await releaseOld.future;
                    if (staleFailure) {
                      handler.reject(DioException(requestOptions: options));
                      return;
                    }
                  } else if (index == 2) {
                    await releaseNew.future;
                  }
                  handler.resolve(
                    Response(
                      requestOptions: options,
                      data: detail
                          ? {'illust': work(42, 'Stale')..remove('series')}
                          : {},
                    ),
                  );
                },
              ),
            );
          final art = Illusts.fromJson(work(42, 'Initial')..remove('series'))
            ..isBookmarked = false;
          final key = illustStoreProvider(42, art);
          container.listen(key, (_, _) {});
          final store = container.read(key.notifier);
          final oldFetch = store.fetch();
          final oldStar = store.star(tags: []);
          await tester.pump(const Duration(milliseconds: 10));
          expect(container.read(key).state, 2);
          expect(art.isBookmarked, isFalse);
          final accounts =
              container.read(accountStoreProvider.notifier) as _Accounts;
          accounts.switchTo('43');
          if (back) accounts.switchTo('42');
          expect(container.read(key).state, 0);
          expect(container.read(key).captionFetching, isFalse);
          final currentStar = container.read(key.notifier).star(tags: []);
          await tester.pump(const Duration(milliseconds: 10));
          expect(calls, ['detail', 'add', 'add']);
          releaseOld.complete();
          await tester.pump();
          await oldFetch;
          expect(await oldStar, isFalse);
          expect(container.read(key).illusts!.title, 'Initial');
          expect(container.read(key).captionFetchError, isFalse);
          expect(container.read(key).state, 2);
          expect(art.isBookmarked, isFalse);
          expect(await container.read(key.notifier).star(tags: []), isFalse);
          releaseNew.complete();
          await tester.pump();
          expect(await currentStar, isTrue);
          expect(art.isBookmarked, isTrue);
          final remove = container.read(key.notifier).star();
          await tester.pump(const Duration(milliseconds: 10));
          await remove;
          expect(calls, ['detail', 'add', 'add', 'delete']);
          expect(container.read(key).state, 0);
          expect(art.isBookmarked, isFalse);
        },
      );
    }
  }

  testWidgets(
    'id-only detail after switch exposes retry and ignores stale success',
    (tester) async {
      final container = ProviderContainer(
        overrides: [accountStoreProvider.overrideWith(_Accounts.new)],
      );
      final old = apiClient.httpClient;
      addTearDown(() {
        apiClient.httpClient = old;
        container.dispose();
      });
      final release = Completer<void>();
      var requests = 0;
      apiClient.httpClient = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              if (++requests == 1) {
                await release.future;
                handler.resolve(
                  Response(
                    requestOptions: options,
                    data: {'illust': work(42, 'Old')..remove('series')},
                  ),
                );
              } else {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    response: Response(
                      requestOptions: options,
                      statusCode: 404,
                    ),
                  ),
                );
              }
            },
          ),
        );
      final key = illustStoreProvider(42, null);
      container.listen(key, (_, _) {});
      final oldFetch = container.read(key.notifier).fetch();
      await tester.pump(const Duration(milliseconds: 10));
      (container.read(accountStoreProvider.notifier) as _Accounts).switchTo(
        '43',
      );
      expect(container.read(key).errorMessage, isNotNull);
      final retry = container.read(key.notifier).fetch();
      await tester.pump(const Duration(milliseconds: 10));
      await retry;
      release.complete();
      await tester.pump();
      await oldFetch;
      expect(requests, 2);
      expect(container.read(key).errorMessage, '404 Not Found');
      expect(container.read(key).illusts, isNull);
      expect(container.read(key).state, 0);
    },
  );
}
