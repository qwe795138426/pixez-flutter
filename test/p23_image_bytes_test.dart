import 'dart:async';
import 'dart:typed_data';

import 'package:file/file.dart' show File;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/pixiv_image_source.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart' show AccountPersist, AccountProvider;
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Account extends Fake implements AccountPersist {
  _Account(this.userId);
  @override
  final String userId;
}

class _Accounts extends Fake implements AccountProvider {
  @override
  Future<void> open() async {}
  @override
  Future<List<AccountPersist>> getAllAccount() async => [
    _Account('42'),
    _Account('43'),
  ];
}

// Count actual readAsBytes calls independently of cache lookups. Gates keep
// both stages pending without sleeps, disk access or network requests.
class _ReadFile extends Fake implements File {
  int reads = 0;
  final started = Completer<void>();
  final result = Completer<Uint8List>();

  @override
  Future<Uint8List> readAsBytes() {
    reads++;
    if (!started.isCompleted) started.complete();
    return result.future;
  }
}

class _Lookup {
  _Lookup(this.url, this.key, this.headers);
  final String url;
  final String? key;
  final Map<String, String>? headers;
  final result = Completer<File>();
  final file = _ReadFile();

  Future<void> open() async {
    result.complete(file);
    await file.started.future;
  }

  Future<void> complete(List<int> bytes) async {
    await open();
    file.result.complete(Uint8List.fromList(bytes));
  }
}

class _Cache extends Fake implements CacheManager {
  final lookups = <_Lookup>[];
  Object? synchronousError;

  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) {
    final lookup = _Lookup(url, key, headers);
    lookups.add(lookup);
    if (synchronousError != null) throw synchronousError!;
    return lookup.result.future;
  }
}

// Even managers with value equality must not share in-flight bytes.
class _EqualCache extends _Cache {
  @override
  bool operator ==(Object other) => other is _EqualCache;
  @override
  int get hashCode => 0;
}

const _url = 'https://i.pximg.net/img-original/123_p0.jpg?v=1';
const _other = 'https://i.pximg.net/img-original/456_p0.jpg?v=1';
const _mirror = 'https://example.invalid/prefix';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late UserSetting settings;
  late AccountStore accounts;
  late _Cache cache;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    settings = appContainer.read(userSettingProvider.notifier)
      ..prefs = await Prefer.getInstance()
      ..rebuildImageTransport = () async {};
    accounts = appContainer.read(accountStoreProvider.notifier)
      ..accountProvider = _Accounts();
    await accounts.fetch();
  });

  setUp(() async {
    pixivCacheManager = cache = _Cache();
    await accounts.select(0);
    await settings.setPictureSource(ImageHost);
  });

  test('failed transport change restores saved source and cache key', () async {
    final original = settings.rebuildImageTransport;
    addTearDown(() {
      settings.rebuildImageTransport = original;
    });
    final key = PixivProvider.key(_url);
    settings.rebuildImageTransport = () async => throw StateError('offline');
    await expectLater(settings.setPictureSource(_mirror), throwsStateError);
    expect(appContainer.read(userSettingProvider).pictureSource, ImageHost);
    expect(settings.prefs.getString(UserSetting.PICTURE_SOURCE_KEY), ImageHost);
    expect(PixivProvider.key(_url), key);
  });

  tearDown(() => pixivCacheManager = null);

  test('one reader does not allocate a second copy of the original', () async {
    final pending = PixivProvider.bytes(_url);
    final lookup = cache.lookups.single;
    await lookup.open();
    final original = Uint8List(1024 * 1024);
    lookup.file.result.complete(original);
    expect(await pending, same(original));
  });

  test('32 concurrent callers share one read, not buffers or settled bytes', () async {
    final pending = List.generate(24, (_) => PixivProvider.bytes(_url));
    expect(cache.lookups, hasLength(1));
    final lookup = cache.lookups.single;
    expect(lookup.key, PixivProvider.key(_url));
    expect(lookup.url, _url);
    expect(lookup.headers, {
      'referer': 'https://app-api.pixiv.net/',
      'User-Agent': 'PixivIOSApp/5.8.0',
      PixivImageSourceInterceptor.resolved: '1',
    });
    await lookup.open();
    pending.addAll(List.generate(8, (_) => PixivProvider.bytes(_url)));
    expect(cache.lookups, hasLength(1));
    expect(lookup.file.reads, 1);

    final original = Uint8List.fromList([1, 2, 3]);
    lookup.file.result.complete(original);
    final results = await Future.wait(pending);
    for (var i = 0; i < results.length; i++) {
      expect(results[i], [1, 2, 3]);
      expect(identical(results[i], original), isFalse);
      // A read-only view alone still exposes a shared, mutable backing buffer.
      results[i].buffer.asUint8List()[results[i].offsetInBytes] = i + 10;
    }
    for (var i = 0; i < results.length; i++) {
      expect(results[i], [i + 10, 2, 3]);
    }
    expect(original, [1, 2, 3]);

    final fresh = PixivProvider.bytes(_url);
    expect(cache.lookups, hasLength(2));
    await cache.lookups.last.complete([4, 5, 6]);
    expect(await fresh, [4, 5, 6]);
    expect(cache.lookups.map((lookup) => lookup.file.reads), [1, 1]);
  });

  for (final synchronous in [false, true]) {
    test(
      '${synchronous ? 'sync' : 'async'} lookup failure is shared and retryable',
      () async {
        final unrelated = PixivProvider.bytes(_other);
        final error = StateError('cache lookup failed');
        if (synchronous) cache.synchronousError = error;
        final first = PixivProvider.bytes(_url);
        final second = PixivProvider.bytes(_url);
        expect(cache.lookups, hasLength(2));
        final failed = Future.wait([
          expectLater(first, throwsA(same(error))),
          expectLater(second, throwsA(same(error))),
        ]);
        if (!synchronous) cache.lookups.last.result.completeError(error);
        await failed;
        expect(cache.lookups.last.file.reads, 0);

        cache.synchronousError = null;
        final retry = PixivProvider.bytes(_url);
        final retryPeer = PixivProvider.bytes(_url);
        final unrelatedPeer = PixivProvider.bytes(_other);
        expect(cache.lookups, hasLength(3));
        await cache.lookups.last.complete([7]);
        expect(await retry, [7]);
        expect(await retryPeer, [7]);
        await cache.lookups.first.complete([8]);
        expect(await unrelated, [8]);
        expect(await unrelatedPeer, [8]);
        expect(cache.lookups.map((lookup) => lookup.file.reads), [1, 0, 1]);
      },
    );
  }

  test(
    'disk read failure reaches all waiters and does not poison retry',
    () async {
      final first = PixivProvider.bytes(_url);
      await cache.lookups.single.open();
      final second = PixivProvider.bytes(_url);
      final error = StateError('disk read failed');
      final failed = Future.wait([
        expectLater(first, throwsA(same(error))),
        expectLater(second, throwsA(same(error))),
      ]);
      cache.lookups.single.file.result.completeError(error);
      await failed;
      expect(cache.lookups, hasLength(1));
      expect(cache.lookups.single.file.reads, 1);

      final retry = PixivProvider.bytes(_url);
      final peer = PixivProvider.bytes(_url);
      expect(cache.lookups, hasLength(2));
      await cache.lookups.last.complete([9]);
      expect(await retry, [9]);
      expect(await peer, [9]);
      expect(cache.lookups.map((lookup) => lookup.file.reads), [1, 1]);
    },
  );

  test('manager identity isolates reads across a manager swap', () async {
    final a = _EqualCache();
    final b = _EqualCache();
    expect(a, b);
    pixivCacheManager = a;
    final first = PixivProvider.bytes(_url);
    pixivCacheManager = b;
    final second = PixivProvider.bytes(_url);
    expect(a.lookups, hasLength(1));
    expect(b.lookups, hasLength(1));
    expect(a.lookups.single.key, b.lookups.single.key);
    await b.lookups.single.complete([2]);
    expect(await second, [2]);

    // Finishing B must not evict the still-pending entry for A.
    pixivCacheManager = a;
    final peer = PixivProvider.bytes(_url);
    expect(a.lookups, hasLength(1));
    await a.lookups.single.complete([1]);
    expect(await first, [1]);
    expect(await peer, [1]);
    expect(a.lookups.single.file.reads, 1);
    expect(b.lookups.single.file.reads, 1);
  });

  test(
    'account and resolved source stay isolated while reads are pending',
    () async {
      final firstKey = PixivProvider.key(_url);
      final first = PixivProvider.bytes(_url);
      await accounts.select(1);
      final secondKey = PixivProvider.key(_url);
      final second = PixivProvider.bytes(_url);
      await settings.setPictureSource(_mirror);
      final thirdKey = PixivProvider.key(_url);
      final third = PixivProvider.bytes(_url);
      expect({firstKey, secondKey, thirdKey}, hasLength(3));
      expect(cache.lookups.map((lookup) => lookup.key), [
        firstKey,
        secondKey,
        thirdKey,
      ]);
      expect(cache.lookups.map((lookup) => lookup.url), [
        _url,
        _url,
        '$_mirror/img-original/123_p0.jpg?v=1',
      ]);

      await accounts.select(0);
      await settings.setPictureSource(ImageHost);
      final peer = PixivProvider.bytes(_url);
      expect(cache.lookups, hasLength(3));
      // Complete out of order, after the active account/source have changed.
      for (final i in [2, 0, 1]) {
        await cache.lookups[i].complete([i]);
      }
      expect(await first, [0]);
      expect(await second, [1]);
      expect(await third, [2]);
      expect(await peer, [0]);
      expect(cache.lookups.map((lookup) => lookup.file.reads), [1, 1, 1]);
    },
  );

  test(
    'query, page, quality and original URL remain distinct request keys',
    () async {
      await settings.setPictureSource(_mirror);
      final urls = [
        _url,
        _url.replaceFirst('v=1', 'v=2'),
        _url.replaceFirst('_p0', '_p1'),
        _url.replaceFirst('img-original', 'img-master'),
        _url.replaceFirst('https://i.pximg.net', _mirror),
      ];
      final pending = urls.map(PixivProvider.bytes).toList();
      expect(cache.lookups, hasLength(5));
      expect(cache.lookups.map((lookup) => lookup.key).toSet(), hasLength(5));
      // Same resolved URL, but not the same original request URL/key.
      expect(cache.lookups.first.url, cache.lookups.last.url);
      expect(
        cache.lookups.map((lookup) => lookup.key),
        urls.map(PixivProvider.key),
      );
      for (var i = 0; i < urls.length; i++) {
        await cache.lookups[i].complete([i]);
      }
      expect(await Future.wait(pending), [
        [0],
        [1],
        [2],
        [3],
        [4],
      ]);
      expect(cache.lookups.map((lookup) => lookup.file.reads), [1, 1, 1, 1, 1]);
    },
  );

  test(
    'equivalent source settings still share the actual request key',
    () async {
      final key = PixivProvider.key(_url);
      final first = PixivProvider.bytes(_url);
      await settings.setPictureSource('https://i.pximg.net/');
      expect(PixivProvider.key(_url), key);
      final second = PixivProvider.bytes(_url);
      expect(cache.lookups, hasLength(1));
      await cache.lookups.single.complete([3]);
      expect(await first, [3]);
      expect(await second, [3]);
      expect(cache.lookups.single.file.reads, 1);
    },
  );
}
