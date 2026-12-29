import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image/image.dart' as image;
import 'package:pixez/er/app_container.dart';
import 'package:pixez/store/account_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'niutrans_client.dart';
import 'novel_translation_client.dart';
import 'novel_progress.dart';

export 'novel_translation_client.dart' show NovelTranslator;

export 'niutrans_client.dart' show NiuTextApi, TranslationFailure;

enum TranslationKind { novel, manga }

class TranslationSettings {
  const TranslationSettings({
    this.novelProvider = NovelTranslator.niuTrans,
    this.providerKeys = const {},
    this.azureRegion = '',
    this.textKey = '',
    this.textApi = NiuTextApi.pro,
    this.textAppId = '',
    this.imageAppId = '',
    this.imageKey = '',
    this.autoNovel = false,
    this.autoManga = false,
  });

  final NovelTranslator novelProvider;
  final Map<NovelTranslator, String> providerKeys;
  final String azureRegion;
  final String textKey;

  String get selectedTextKey => novelProvider == NovelTranslator.niuTrans
      ? textKey
      : providerKeys[novelProvider] ?? '';

  String get textCacheScope => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            novelProvider.name,
            'ja-zh-Hans',
            selectedTextKey,
            if (novelProvider == NovelTranslator.niuTrans) ...[
              textApi.name,
              textAppId,
            ],
            if (novelProvider == NovelTranslator.azure) azureRegion,
          ]),
        ),
      )
      .toString();
  final NiuTextApi textApi;
  final String textAppId;
  final String imageAppId;
  final String imageKey;
  final bool autoNovel;
  final bool autoManga;

  bool configured(TranslationKind kind) => switch (kind) {
    TranslationKind.novel =>
      selectedTextKey.isNotEmpty &&
          (novelProvider != NovelTranslator.niuTrans ||
              textApi != NiuTextApi.flash ||
              textAppId.isNotEmpty),
    TranslationKind.manga => imageAppId.isNotEmpty && imageKey.isNotEmpty,
  };

  bool automatic(TranslationKind kind) =>
      configured(kind) &&
      switch (kind) {
        TranslationKind.novel => autoNovel,
        TranslationKind.manga => autoManga,
      };

  static const _storage = FlutterSecureStorage();
  static final _prefs = SharedPreferencesAsync();
  static const _credentialsKey = 'niutrans_credentials_v1';
  static const _novelPreference = 'niutrans_auto_novel';
  static const _mangaPreference = 'niutrans_auto_manga';

  static Future<TranslationSettings> load() async {
    final saved = await _storage.read(key: _credentialsKey);
    final data = saved == null
        ? <String, dynamic>{}
        : jsonDecode(saved) as Map<String, dynamic>;
    return TranslationSettings(
      novelProvider:
          NovelTranslator.values
              .where((p) => p.name == data['novelProvider'])
              .firstOrNull ??
          NovelTranslator.niuTrans,
      providerKeys: {
        for (final provider in NovelTranslator.values)
          if (provider != NovelTranslator.niuTrans &&
              data[provider.name] is String)
            provider: data[provider.name] as String,
      },
      azureRegion: data['azureRegion'] as String? ?? '',
      textKey: data['textKey'] as String? ?? '',
      textApi:
          NiuTextApi.values
              .where((api) => api.name == data['textApi'])
              .firstOrNull ??
          NiuTextApi.pro,
      textAppId: data['textAppId'] as String? ?? '',
      imageAppId: data['imageAppId'] as String? ?? '',
      imageKey: data['imageKey'] as String? ?? '',
      autoNovel: await _prefs.getBool(_novelPreference) ?? false,
      autoManga: await _prefs.getBool(_mangaPreference) ?? false,
    );
  }

  Future<void> save() async {
    if (novelProvider == NovelTranslator.niuTrans &&
        providerKeys.values.every((key) => key.isEmpty) &&
        azureRegion.isEmpty &&
        textKey.isEmpty &&
        textAppId.isEmpty &&
        imageKey.isEmpty &&
        imageAppId.isEmpty) {
      await _storage.delete(key: _credentialsKey);
    } else {
      await _storage.write(
        key: _credentialsKey,
        value: jsonEncode({
          'novelProvider': novelProvider.name,
          for (final entry in providerKeys.entries) entry.key.name: entry.value,
          'azureRegion': azureRegion,
          'textKey': textKey,
          'textApi': textApi.name,
          'textAppId': textAppId,
          'imageAppId': imageAppId,
          'imageKey': imageKey,
        }),
      );
    }
    await _prefs.setBool(_novelPreference, automatic(TranslationKind.novel));
    await _prefs.setBool(_mangaPreference, automatic(TranslationKind.manga));
  }
}

typedef TranslationCacheSize = ({int count, int bytes});

typedef _Scope = ({
  String prefix,
  int session,
  int epoch,
  TranslationKind kind,
});

// A reader may pause while a shared lookup is still preparing the image.
// Once handed to the client, keep the result instead of paying for it twice.
class MangaRequestToken extends CancelToken {
  bool _submitted = false;
  bool get submitted => _submitted;
}

// Share a cache lookup and a possibly billable request, never a caller's
// cancellation token. Leaving one reader must not cancel another reader.
class _Flight<T> {
  final token = CancelToken();
  final callers = <CancelToken, bool Function()?>{};
  late final Future<T> result;
  bool _submitted = false;

  void submittingImage() {
    _submitted = true;
    for (final caller in callers.keys.whereType<MangaRequestToken>()) {
      caller._submitted = true;
    }
  }

  bool get active => callers.keys.any((t) => !t.isCancelled);
  bool get permitted => callers.entries.any(
    (e) => !e.key.isCancelled && (e.value?.call() ?? true),
  );

  Future<T> join(CancelToken caller, bool Function()? guard) async {
    callers[caller] = guard;
    if (_submitted && caller is MangaRequestToken) caller._submitted = true;
    final subscription = caller.whenCancel.asStream().listen((_) {
      if (!active && !token.isCancelled) token.cancel();
    });
    try {
      return await result;
    } finally {
      // This stream only wraps whenCancel. Detach synchronously; waiting for
      // cleanup can stall delivery of a completed batch or pause notification.
      unawaited(subscription.cancel());
      callers.remove(caller);
    }
  }
}

class TranslationService {
  TranslationService._()
    : this(
        owner: () => appContainer.read(accountStoreProvider).now?.userId,
        textCache: CacheManager(
          Config('niutrans_text_v1', maxNrOfCacheObjects: 650),
        ),
        imageCache: CacheManager(
          Config('niutrans_image_v1', maxNrOfCacheObjects: 60),
        ),
        client: NiuTransClient(),
        canRequest: () =>
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      );

  @visibleForTesting
  TranslationService({
    required String? Function() owner,
    required CacheManager textCache,
    required CacheManager imageCache,
    required NiuTransClient client,
    Future<Uint8List> Function(String)? prepareImage,
    bool Function()? canRequest,
  }) : _convert = prepareImage ?? ((path) => compute(_prepareImage, path)),
       _canRequest = canRequest,
       _owner = owner,
       _textCache = textCache,
       _imageCache = imageCache,
       _client = client;

  static final instance = _production();
  static TranslationService _production() {
    final service = TranslationService._();
    // Invalidate outstanding work even on a rapid A -> B -> A transition.
    appContainer.listen(accountStoreProvider, (previous, next) {
      if (previous?.now?.userId != next.now?.userId) service._session.value++;
    });
    return service;
  }

  final _session = ValueNotifier(0);
  ValueListenable<int> get session => _session;
  final String? Function() _owner;
  final bool Function()? _canRequest;

  // A cache miss or image conversion can finish after the app was hidden.
  // Check immediately before handing any potentially paid work to a client.
  void _checkForeground() {
    if (_canRequest?.call() == false) {
      throw const TranslationFailure('翻译已暂停，请手动继续');
    }
  }

  final Future<Uint8List> Function(String) _convert;
  final NiuTransClient _client;
  final _novelClient = NovelTranslationClient();
  final CacheManager _textCache, _imageCache;

  // Keep keys opaque. Old, unowned entries must never be attributed to the
  // first account that happens to open this installation after an upgrade.
  String? get cacheOwner {
    final user = _owner();
    if (user == null || user.trim().isEmpty) return null;
    return 'v2.${_cacheKey(jsonEncode(user))}.';
  }

  _Scope _scope(TranslationKind kind) => (
    prefix: cacheOwner ?? (throw const TranslationFailure('请先登录')),
    session: session.value,
    kind: kind,
    epoch: cacheRevision(kind),
  );

  int cacheRevision(TranslationKind kind) => _epochs[kind] ?? 0;

  void _check(_Scope scope) {
    if (scope.session != session.value || scope.prefix != cacheOwner) {
      throw const TranslationFailure('账号已切换，翻译已停止');
    }
    if (scope.epoch != cacheRevision(scope.kind)) {
      throw const TranslationFailure('缓存已清理，请手动继续');
    }
  }

  CacheManager _cache(TranslationKind kind) =>
      kind == TranslationKind.novel ? _textCache : _imageCache;

  Future<List<CacheObject>> _entries(CacheManager cache, String prefix) async {
    final repo = cache.config.repo;
    // CacheManager opens its repository asynchronously. Acquire a connection
    // while listing, without touching entries or refreshing their LRU age.
    await repo.open();
    try {
      return (await repo.getAllObjects())
          .where((e) => e.key.startsWith(prefix))
          .toList();
    } finally {
      await repo.close();
    }
  }

  Future<TranslationCacheSize> cacheSize(TranslationKind kind) async {
    final scope = _scope(kind);
    await _ready(kind);
    final cache = _cache(kind);
    var bytes = 0, count = 0;
    for (final entry in await _entries(cache, scope.prefix)) {
      final file = await cache.config.fileSystem.createFile(entry.relativePath);
      try {
        bytes += await file.length();
        count++;
      } on FileSystemException {
        if (await file.exists()) rethrow;
      }
    }
    _check(scope);
    return (count: count, bytes: bytes);
  }

  // Serialize disk mutations per physical cache. A large image write must
  // not stall a novel hit. Shared managers still use one queue.
  final _mutations = Map<CacheManager, Future<void>>.identity();
  final _epochs = <TranslationKind, int>{};
  Future<void> _ready(TranslationKind kind) =>
      _mutations.putIfAbsent(_cache(kind), () => Future<void>.value());

  Future<void> _mutate(
    TranslationKind kind,
    Future<void> Function() operation,
  ) {
    final next = _ready(kind).then((_) => operation());
    _mutations[_cache(kind)] = next.catchError((Object _) {});
    return next;
  }

  Future<void> clearCache(TranslationKind kind) async {
    final prefix = _scope(kind).prefix;
    final cache = _cache(kind);
    _epochs[kind] = (_epochs[kind] ?? 0) + 1;
    return _mutate(kind, () async {
      for (final entry in await _entries(cache, prefix)) {
        await cache.store.removeCachedFile(entry);
      }
    });
  }

  // The existing device-wide data management action also purges legacy files.
  Future<void> clearCachedTranslations() {
    for (final kind in TranslationKind.values) {
      _epochs[kind] = (_epochs[kind] ?? 0) + 1;
    }
    // Publish a common barrier synchronously, before any post-clear lookup.
    final caches = Set<CacheManager>.identity()
      ..addAll([_textCache, _imageCache]);
    final next = Future.wait(_mutations.values).then<void>((_) async {
      await Future.wait(caches.map((cache) => cache.emptyCache()));
    });
    final barrier = next.catchError((Object _) {});
    for (final cache in caches) {
      _mutations[cache] = barrier;
    }
    return next;
  }

  String _cacheKey(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  Future<String> testText(TranslationSettings settings, CancelToken token) =>
      _requestText('こんにちは。', settings, token);

  Future<String> _requestText(
    String source,
    TranslationSettings settings,
    CancelToken token,
  ) => settings.novelProvider == NovelTranslator.niuTrans
      ? _client.translateText(
          source,
          settings.textKey,
          token,
          api: settings.textApi,
          appId: settings.textAppId,
        )
      : _novelClient.translate(
          settings.novelProvider,
          source,
          settings.selectedTextKey,
          token,
          region: settings.azureRegion,
        );

  Future<String> text(
    String source,
    TranslationSettings settings,
    CancelToken token, {
    void Function(int length)? onChunk,
    bool Function()? canRequest,
  }) async {
    final scope = _scope(TranslationKind.novel);
    final result = StringBuffer();
    for (final chunk in translationChunks(source)) {
      _checkCancelled(token);
      final trimmed = chunk.trim();
      if (trimmed.isEmpty) {
        result.write(chunk);
        onChunk?.call(chunk.length);
        continue;
      }
      final key =
          scope.prefix + _cacheKey('${settings.textCacheScope}\u0000$trimmed');
      final translated = await _shared<String>(scope, key, token, canRequest, (
        flight,
      ) async {
        final cached = await _readCache(
          _textCache,
          key,
          (file) => file.readAsString(),
        );
        if (cached != null && cached.trim().isNotEmpty) return cached;
        _beforeRequest(scope, flight);
        // A peer can permit the flight even if its original reader paused
        // during the cache lookup. Attribute it to one eligible reader only.
        for (final entry in flight.callers.entries) {
          final caller = entry.key;
          if (caller is! NovelRequestToken ||
              caller.isCancelled ||
              caller.onAttempt == null ||
              entry.value?.call() == false) {
            continue;
          }
          caller.onAttempt!(trimmed.runes.length);
          break;
        }
        final translated = await _requestText(trimmed, settings, flight.token);
        if (translated.trim().isEmpty)
          throw const TranslationFailure('未收到有效译文，请重试');
        await _writeCache(
          scope,
          flight,
          key,
          Uint8List.fromList(utf8.encode(translated)),
          'txt',
        );
        return translated;
      });
      final start = chunk.indexOf(trimmed);
      result
        ..write(chunk.substring(0, start))
        ..write(translated)
        ..write(chunk.substring(start + trimmed.length));
      _checkCancelled(token);
      _check(scope);
      onChunk?.call(chunk.length);
    }
    return result.toString();
  }

  Future<Uint8List> manga(
    String url,
    Future<File> Function() getOriginal,
    TranslationSettings settings,
    CancelToken token,
  ) async {
    final scope = _scope(TranslationKind.manga);
    final key =
        scope.prefix +
        _cacheKey(jsonEncode([url, settings.imageAppId, settings.imageKey]));
    return _shared<Uint8List>(scope, key, token, null, (flight) async {
      final cached = await _readCache(
        _imageCache,
        key,
        (file) => file.readAsBytes(),
      );
      if (cached != null && cached.isNotEmpty) return cached;
      _beforeRequest(scope, flight);
      final file = await getOriginal();
      _beforeRequest(scope, flight);
      final input = await _convert(file.path);
      _beforeRequest(scope, flight);
      flight.submittingImage();
      final translated = await _client.translateImage(
        input,
        settings.imageAppId,
        settings.imageKey,
        flight.token,
      );
      await _writeCache(scope, flight, key, translated, 'img');
      return translated;
    });
  }

  final _pending = <(_Scope, String), _Flight<Object>>{};

  Future<T> _shared<T extends Object>(
    _Scope scope,
    String key,
    CancelToken token,
    bool Function()? guard,
    Future<T> Function(_Flight<T>) run,
  ) async {
    _checkCancelled(token);
    _check(scope);
    final id = (scope, key);
    final existing = _pending[id] as _Flight<T>?;
    final _Flight<T> flight;
    if (existing != null && existing.active) {
      flight = existing;
    } else {
      flight = _Flight<T>();
      _pending[id] = flight;
      // A lookup started after a clear must wait until deletion is finished.
      flight.result = _ready(scope.kind)
          .then((_) {
            _check(scope);
            return run(flight);
          })
          .whenComplete(() {
            if (identical(_pending[id], flight)) _pending.remove(id);
          });
    }
    try {
      return await flight.join(token, guard);
    } finally {
      _checkCancelled(token);
      _check(scope);
    }
  }

  void _beforeRequest(_Scope scope, _Flight<Object> flight) {
    _check(scope);
    _checkForeground();
    if (!flight.permitted) throw const TranslationFailure('翻译已暂停，请手动继续');
  }

  static Future<T?> _readCache<T>(
    CacheManager cache,
    String key,
    Future<T> Function(File) read,
  ) async {
    try {
      final entry = await cache.getFileFromCache(key);
      return entry == null ? null : await read(entry.file);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(
    _Scope scope,
    _Flight<Object> flight,
    String key,
    Uint8List data,
    String extension,
  ) => _mutate(scope.kind, () async {
    _check(scope);
    if (!flight.active) return;
    try {
      final cache = _cache(scope.kind);
      await cache.putFile(key, data, fileExtension: extension);
      // Cancellation or account change can arrive during the disk write.
      if (!flight.active ||
          scope.session != session.value ||
          scope.prefix != cacheOwner) {
        await cache.removeFile(key);
      }
    } catch (_) {
      // A full or unavailable cache does not prevent reading a fresh result.
    }
  });

  static void _checkCancelled(CancelToken token) {
    if (token.isCancelled) throw token.cancelError!;
  }
}

Future<Uint8List> _prepareImage(String path) async {
  final source = await image.decodeImageFile(path);
  if (source == null) throw const TranslationFailure('无法读取这一页漫画');
  var converted = image.bakeOrientation(source);
  if (converted.width > 2048 || converted.height > 2048) {
    converted = image.copyResize(
      converted,
      width: converted.width >= converted.height ? 2048 : null,
      height: converted.height > converted.width ? 2048 : null,
      interpolation: image.Interpolation.average,
    );
  }
  if (converted.width < 128 || converted.height < 128) {
    throw const TranslationFailure('这一页的图片尺寸小牛暂不支持');
  }
  return image.encodeJpg(converted, quality: 91);
}
