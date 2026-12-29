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
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pixez/network/network_mode.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/component/image_activity.dart';

import 'package:pixez/component/feed_preview.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:dio_compatibility_layer/dio_compatibility_layer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';

import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/hoster.dart';
import 'package:pixez/er/illust_cacher.dart';
import 'package:pixez/er/pixiv_image_source.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/network/pixez_network_settings.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:rhttp/rhttp.dart' as r;

const ImageHost = "i.pximg.net";
const ImageCatHost = "i.pixiv.re";
const ImageSHost = "s.pximg.net";

// 注意，stable的http_interceptor这里是无效的，因为实现send是todo
// 实现CacheManager和混入ImageCacheManager缺一不可
// 如果你恰好看到这个实现方法实例，且对你有些帮助或者启发：
// 听一首Mili-Salt, Pepper, Birds, And the Thought Police吧 🎵

CacheManager? pixivCacheManager = PixivCacheManager.instance;

class PixEzCacheHeaderData {
  final String key;
  final IllustQuality quality;

  PixEzCacheHeaderData({required this.key, required this.quality});
}

/// The cover owns the aspect ratio; the image owns the retry action.
class CoverRetryScope extends InheritedWidget {
  const CoverRetryScope({
    required this.url,
    required this.ready,
    required this.onChanged,
    required super.child,
  });

  final String url;
  final bool ready;
  final ValueChanged<bool> onChanged;

  @override
  bool updateShouldNotify(CoverRetryScope oldWidget) =>
      oldWidget.ready != ready || oldWidget.url != url;
}

class PixivImage extends StatelessWidget {
  final String url;
  final Widget? placeWidget;
  final Widget? errorPlaceholder;
  final String? previewUrl;
  final bool fade;
  final BoxFit? fit;
  final bool? enableMemoryCache;
  final int? decodeWidth;
  final bool fitDecodeToLayout;
  final double? height;
  final double? width;
  final String? host;
  final PixEzCacheHeaderData? cacheHeaderData;

  PixivImage(
    this.url, {
    this.placeWidget,
    this.errorPlaceholder,
    this.previewUrl,
    this.fade = true,
    this.fit,
    this.enableMemoryCache,
    this.decodeWidth,
    this.fitDecodeToLayout = false,
    this.height,
    this.host,
    this.width,
    this.cacheHeaderData,
  });

  @override
  Widget build(BuildContext context) {
    // Gate the subscriptions and retry state as well as the decoded image.
    final loader = _ImageLoader(this);
    return decodeWidth != null && !fitDecodeToLayout
        ? FeedPreview(child: loader)
        : loader;
  }

  static Dio? _cacheDio;
  static final _networkRevision = ImageActivity.instance.recovery;

  @visibleForTesting
  static bool get debugRecoveryIdle =>
      _PixivImageState._waiting.isEmpty && _PixivImageState._drain == null;

  static Future<void> generatePixivCache() async {
    final userSetting = appContainer.read(userSettingProvider);
    final client = await r.RhttpCompatibleClient.create(
      settings: PixezNetworkSettings.forImages(
        userSetting.pictureSource,
        userSetting.networkMode,
        proxyUrl: userSetting.proxyUrl,
      ),
    );
    final existing = _cacheDio;
    if (existing != null) {
      existing.httpClientAdapter = ConversionLayerAdapter(client);
      _networkRevision.value++;
      return;
    }
    final dio = Dio();
    dio.interceptors.add(
      PixivImageSourceInterceptor(
        networkMode: () => appContainer.read(userSettingProvider).networkMode,
        pictureSource: () =>
            appContainer.read(userSettingProvider).pictureSource,
      ),
    );
    dio.httpClientAdapter = ConversionLayerAdapter(client);
    _cacheDio = dio;
    PixivCacheManager.initialize(dio);
    _networkRevision.value++;
  }
}

class PixivImageInterceptor extends Interceptor {
  static String cacheKey = 'cache_key';
  static String cacheQualityKey = 'cache_quality';
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    super.onRequest(options, handler);
    if (options.headers.containsKey(cacheKey)) {
      final key = options.headers[cacheKey] as String?;
      final quality = options.headers[cacheQualityKey] as String?;
      options.headers.remove(cacheKey);
      if (key != null && quality != null) {
        options.extra[cacheKey] = key;
        options.extra[cacheQualityKey] = quality;
      }
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    super.onResponse(response, handler);
    final extra = response.extra;
    if (extra.containsKey(cacheKey)) {
      final key = extra[cacheKey] as String?;
      final quality = int.tryParse(extra[cacheQualityKey] as String? ?? '');
      if (key != null && quality != null) {
        IllustCacher.saveCacheIllustQuality(
          key,
          IllustQualityExtension.fromValue(quality),
          response.realUri.toString(),
        );
      }
    }
    handler.next(response);
  }
}

class _ImageLoader extends StatefulWidget {
  _ImageLoader(this.image) : super(key: ValueKey(image.url));
  final PixivImage image;

  @override
  State<_ImageLoader> createState() => _PixivImageState();
}

class _PixivImageState extends State<_ImageLoader> {
  // Pace reconnects across tiles, not just across platform network events.
  // The cache manager still coalesces requests for identical byte keys.
  static final _waiting = <_PixivImageState>{};
  static Timer? _drain;
  int _recoveries = 0;
  int _retryPointers = 0;
  bool _deferredRecovery = false;
  bool _recoverOnReturn = false;
  bool _waitingForResume = false;
  ScrollPosition? _parked;
  bool _checkingPosition = false;

  // Only a failed tile with an unspent reconnect listens for re-entry. Never
  // poll or occupy the paced queue while it stays outside the viewport.
  void _afterScroll() {
    if (_checkingPosition) return;
    _checkingPosition = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkingPosition = false;
      if (!mounted || _parked == null) return;
      if (_visibleForRecovery()) _queueRecovery();
    });
  }

  void _watchPosition(ScrollPosition? position) {
    if (position == _parked) return;
    _parked?.removeListener(_afterScroll);
    _parked = position;
    position?.addListener(_afterScroll);
  }

  void _releaseRetry(PointerEvent event) {
    if (--_retryPointers == 0 && _deferredRecovery) {
      _deferredRecovery = false;
      // A completed tap cancels the queue; a cancelled tap still recovers.
      _queueRecovery();
    }
  }

  void _resumeRecovery() {
    if (ImageActivity.instance.paused) return;
    _cancelRecovery();
    _queueRecovery();
  }

  void _cancelRecovery() {
    _watchPosition(null);
    if (_waitingForResume) {
      ImageActivity.instance.removeListener(_resumeRecovery);
      _waitingForResume = false;
    }
    _deferredRecovery = false;
    _recoverOnReturn = false;
    _waiting.remove(this);
    if (_waiting.isEmpty) {
      _drain?.cancel();
      _drain = null;
    }
  }

  void _queueRecovery() {
    if (_recoveries >= 2 || _waitingForResume) return;
    _watchPosition(null);
    // A reconnect may already have been delivered when the app pauses.
    // Park only that work, without polling or rebroadcasting to other tiles.
    if (ImageActivity.instance.paused) {
      _waitingForResume = true;
      ImageActivity.instance.addListener(_resumeRecovery);
      return;
    }
    _waiting.add(this);
    _drain ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
      // Recheck at dispatch, not at enqueue: cached sliver children and
      // routes animating out can still be mounted several ticks later.
      while (_waiting.isNotEmpty) {
        final tile = _waiting.first;
        tile._cancelRecovery();
        if (!tile._visibleForRecovery()) continue;
        tile._retry(automatic: true);
        break;
      }
    });
  }

  bool get _pageActive =>
      ModalRoute.isCurrentOf(context) != false &&
      TickerMode.valuesOf(context).enabled;

  bool get _coverPreview {
    final scope = context.getInheritedWidgetOfExactType<CoverRetryScope>();
    return scope != null && scope.url != widget.image.url;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Rebuilding the primary cover may remount a failed preview. Restore its
    // last consumed signal and budget, not a permanent ban on transient errors.
    if (!_failed && _attempt == 0 && _coverPreview) {
      final marker = PageStorage.maybeOf(context)
          ?.readState(context, identifier: ('failedCoverPreview', _key));
      if (marker case (int revision, int spent)) {
        _failed = _transient = true;
        _recoveries = spent;
        _loadRevision = revision;
        if (revision != PixivImage._networkRevision.value) _queueRecovery();
      }
    }
    if (_parked != null) _afterScroll();
    if (_recoverOnReturn && _pageActive) {
      _recoverOnReturn = false;
      _queueRecovery();
    }
  }

  bool _visibleForRecovery() {
    if (!mounted) return false;
    if (ImageActivity.instance.paused) {
      _queueRecovery();
      return false;
    }
    if (!_pageActive) {
      // Keep one notification on the tile, not a timer or a queue reference.
      // A popped route disposes it; a retained route checks geometry on return.
      _watchPosition(null);
      _recoverOnReturn = true;
      return false;
    }
    // A failed thumbnail has no paint area of its own; use the actual cover.
    final box = _coverPreview
        ? context
              .getElementForInheritedWidgetOfExactType<CoverRetryScope>()
              ?.findRenderObject()
        : context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final RenderObject? viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is! RenderBox) return true;
    final bounds =
        box.localToGlobal(Offset.zero, ancestor: viewport) & box.size;
    if (bounds.overlaps(Offset.zero & viewport.size)) return true;
    _watchPosition(Scrollable.maybeOf(context)?.position);
    return false;
  }

  int _attempt = 0;
  bool _failed = false;
  int? _failureStatus;
  bool _retrying = false;
  int _loadRevision = 0;

  void _networkChanged() {
    if (!mounted) return;
    if (_key != PixivProvider.key(widget.image.url)) {
      _recoveries = 0;
      setState(_reset);
    } else if (_failed && _transient) {
      _queueRecovery();
    }
  }

  bool _transient = false;
  late PixivImageRequest _request;
  String get _key => _request.key;
  late final ProviderSubscription<String?> _account;
  late final ProviderSubscription<String> _source;

  void _reportRetry(bool visible) {
    final scope = context.getInheritedWidgetOfExactType<CoverRetryScope>();
    if (scope == null || scope.url != widget.image.url) return;
    // The error builder can run during sliver layout. Don't rebuild a parent
    // in place, or publish a failure already retried or recycled.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _failed == visible) scope.onChanged(visible);
    });
  }

  void _reset() {
    _cancelRecovery();
    if (_failed) _reportRetry(false);
    _retrying = false;
    _request = PixivImageScope.current().request(widget.image.url);
    _failed = false;
    _failureStatus = null;
    _transient = false;
    _loadRevision = PixivImage._networkRevision.value;
  }

  Future<void> _retry({bool automatic = false}) async {
    if (_retrying || !mounted || !_failed) return;
    // Removing a pressed button lets the underlying artwork win the tap.
    if (automatic && _retryPointers > 0) {
      _deferredRecovery = true;
      return;
    }
    _cancelRecovery();
    _recoveries = automatic ? _recoveries + 1 : 0;
    if (_coverPreview) {
      PageStorage.maybeOf(context)
          ?.writeState(context, null, identifier: ('failedCoverPreview', _key));
    }
    _retrying = true;
    final failedRequest = _request;
    try {
      // A failed transport has no file. Only remove potentially corrupt bytes
      // on an explicit retry after a decoder failure.
      if (!_transient) await pixivCacheManager?.removeFile(failedRequest.key);
    } catch (_) {
      // A failed cache cleanup must not disable manual retry.
    } finally {
      if (mounted && identical(_request, failedRequest)) {
        setState(() {
          _reset();
          _attempt++;
        });
      }
    }
  }

  // A metrics change can force layout even when the app is paused. Only
  // defer newly mounted images; never detach an already running stream.
  bool _deferFirstLoad = false;

  void _startWhenResumed() {
    if (!ImageActivity.instance.paused) setState(() {});
  }

  @override
  void dispose() {
    if (_deferFirstLoad)
      ImageActivity.instance.removeListener(_startWhenResumed);
    _cancelRecovery();
    _account.close();
    _source.close();
    PixivImage._networkRevision.removeListener(_networkChanged);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _reset();
    _deferFirstLoad = ImageActivity.instance.paused;
    if (_deferFirstLoad) ImageActivity.instance.addListener(_startWhenResumed);
    _account = appContainer.listen(
      accountStoreProvider.select((s) => s.now?.userId),
      (_, _) => _networkChanged(),
    );
    _source = appContainer.listen(
      userSettingProvider.select((s) => s.pictureSource),
      (_, _) => _networkChanged(),
    );
    PixivImage._networkRevision.addListener(_networkChanged);
  }

  @override
  Widget build(BuildContext context) {
    if (_deferFirstLoad) {
      if (ImageActivity.instance.paused) {
        final image = widget.image;
        return SizedBox(
          width: image.width,
          height: image.height,
          child: image.placeWidget is PixivImage ? null : image.placeWidget,
        );
      }
      ImageActivity.instance.removeListener(_startWhenResumed);
      _deferFirstLoad = false;
      _loadRevision = PixivImage._networkRevision.value;
    }
    if (!widget.image.fitDecodeToLayout)
      return _image(widget.image.decodeWidth);
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedWidth || box.maxWidth <= 0) return _image(null);
        final pixels = box.maxWidth * MediaQuery.devicePixelRatioOf(context);
        return _image((pixels / 64).ceil() * 64);
      },
    );
  }

  Widget _image(int? decodeWidth) {
    final url = widget.image.url;
    final width = widget.image.width;
    final height = widget.image.height;
    final previewUrl = widget.image.previewUrl;
    final placeholder = previewUrl != null && previewUrl != url
        ? PixivImage(
            previewUrl,
            width: width,
            height: height,
            fit: widget.image.fit,
            placeWidget: widget.image.placeWidget,
            fade: false,
          )
        : widget.image.placeWidget;
    // The cover is rebuilt on failure, retry and orientation changes. Keep
    // just a failure marker in this route, scoped to the account/source key.
    Widget fallback(BuildContext context) {
      if (placeholder is PixivImage &&
          context.getInheritedWidgetOfExactType<CoverRetryScope>()?.url ==
              url) {
        final id = ('failedCoverPreview', PixivProvider.key(placeholder.url));
        if (PageStorage.maybeOf(context)?.readState(context, identifier: id) ==
            true) {
          return const SizedBox.shrink();
        }
      }
      return placeholder!;
    }

    Widget failure() {
      if (widget.image.errorPlaceholder != null)
        return widget.image.errorPlaceholder!;
      final retry = Tooltip(
        message:
            '${I18n.of(context).load_image_failed_click_to_reload}${_failureStatus == null ? '' : ' (HTTP $_failureStatus)'}',
        child: Listener(
          onPointerDown: (_) => _retryPointers++,
          onPointerUp: _releaseRetry,
          onPointerCancel: _releaseRetry,
          child: TextButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(I18n.of(context).retry),
          ),
        ),
      );
      if (placeholder == null)
        return SizedBox(
          height: height,
          child: Center(child: retry),
        );
      final chip = Material(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: .9),
        borderRadius: BorderRadius.circular(24),
        child: retry,
      );
      return Stack(
        alignment: Alignment.center,
        children: [
          fallback(context),
          Positioned(
            bottom: 4,
            right: 4,
            child: Builder(
              builder: (context) {
                final scope = context
                    .dependOnInheritedWidgetOfExactType<CoverRetryScope>();
                if (scope == null || scope.url != widget.image.url) return chip;
                // Don't expose the action in the old, obstructed layout even
                // for one frame. The preview stays visible during the resize.
                if (!scope.ready) return const SizedBox.shrink();
                return SafeArea(top: false, bottom: false, child: chip);
              },
            ),
          ),
        ],
      );
    }

    // A failed Image resolves its evicted key again on TickerMode changes,
    // bypassing the recovery queue. Keep only the retry UI until a new attempt.
    if (_failed) {
      if (_coverPreview) return const SizedBox.shrink();
      return SizedBox(width: width, height: height, child: failure());
    }

    final size = min(min(width ?? 60, height ?? 60), 60.0);
    final request = _request;
    final key = request.key;
    return CachedNetworkImage(
      key: ValueKey((key, _attempt)),
      cacheKey: key,
      placeholder: (context, url) => placeholder != null
          ? fallback(context)
          : Container(
              height: height,
              child: Center(
                child: SizedBox(
                  width: size,
                  height: size,
                  child: const Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: const CircularProgressIndicator(),
                  ),
                ),
              ),
            ),
      errorWidget: (context, url, error) {
        if (mounted && !_failed && identical(request, _request)) {
          // Only the primary cover owns a retry action. A failed thumbnail
          // must not put another button under the toolbar or retry itself.
          _transient = ImageFileService.transient(error);
          if (_coverPreview) {
            PageStorage.maybeOf(context)?.writeState(
              context,
              _transient ? (_loadRevision, _recoveries) : true,
              identifier: ('failedCoverPreview', request.key),
            );
          } else if (placeholder != null &&
              widget.image.errorPlaceholder == null) {
            _reportRetry(true);
          }
          _failed = true;
          _failureStatus = error is DioException
              ? error.response?.statusCode
              : null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && identical(request, _request) && _failed)
              setState(() {});
          });
          if (_transient && _loadRevision != PixivImage._networkRevision.value)
            _queueRecovery();
          if (_coverPreview) return const SizedBox.shrink();
        }
        return placeholder == null
            ? const SizedBox.shrink()
            : fallback(context);
      },
      fadeOutDuration: widget.image.fade
          ? const Duration(milliseconds: 1000)
          : Duration.zero,
      fadeInDuration: widget.image.fade
          ? const Duration(milliseconds: 500)
          : Duration.zero,
      memCacheWidth: decodeWidth,
      imageUrl: _request.resolvedUrl,
      cacheManager: pixivCacheManager,
      height: height,
      width: width,
      fit: widget.image.fit ?? BoxFit.fitWidth,
      httpHeaders: _request.headers,
    );
  }
}

/// Capture before any awaits. Background jobs must not read the UI isolate's
/// current account or re-resolve the source after a settings change.
class PixivImageScope {
  final String? accountId;
  final String source;
  final NetworkMode mode;
  final String? proxyUrl;

  PixivImageScope._(this.accountId, this.source, this.mode, this.proxyUrl);

  factory PixivImageScope.current() {
    final settings = appContainer.read(userSettingProvider);
    return PixivImageScope._(
      appContainer.read(accountStoreProvider).now?.userId,
      settings.pictureSource,
      settings.networkMode,
      settings.proxyUrl,
    );
  }

  PixivImageRequest request(String url) => PixivImageRequest._(
    this,
    url,
    PixivImageSource.resolve(url, networkMode: mode, pictureSource: source),
  );
}

class PixivImageRequest {
  final PixivImageScope scope;
  final String url;
  final String resolvedUrl;
  // Decode widths share bytes, but queries, pages and quality paths do not.
  final String key;

  PixivImageRequest._(this.scope, this.url, this.resolvedUrl)
    : key = sha256
          .convert(utf8.encode(jsonEncode([scope.accountId, url, resolvedUrl])))
          .toString();

  Map<String, String> get headers => {
    ...Hoster.header(url: url),
    PixivImageSourceInterceptor.resolved: '1',
  };
}

class _ByteRead {
  _ByteRead(this.result);
  final Future<Uint8List> result;
  bool shared = false;
}

class PixivProvider {
  // Only in-flight reads: never retain completed image bytes or failed futures.
  static final _byteReads =
      Map<CacheManager, Map<String, _ByteRead>>.identity();

  static String key(String url) => PixivImageScope.current().request(url).key;

  static Future<Uint8List> bytes(String url) async {
    final request = PixivImageScope.current().request(url);
    final manager = pixivCacheManager!;
    final reads = _byteReads.putIfAbsent(manager, () => {});
    final read = reads[request.key];
    if (read != null) {
      read.shared = true;
      return Uint8List.fromList(await read.result);
    }
    final pending = reads[request.key] = _ByteRead(
      _readBytes(manager, request),
    );
    try {
      // Preserve the single-consumer path: no extra copy of a large original.
      final bytes = await pending.result;
      return pending.shared ? Uint8List.fromList(bytes) : bytes;
    } finally {
      reads.remove(request.key);
      if (reads.isEmpty) _byteReads.remove(manager);
    }
  }

  static Future<Uint8List> _readBytes(
    CacheManager manager,
    PixivImageRequest request,
  ) async {
    final file = await manager.getSingleFile(
      request.resolvedUrl,
      key: request.key,
      headers: request.headers,
    );
    return file.readAsBytes();
  }

  static ImageProvider url(String url, {String? preUrl}) {
    final request = PixivImageScope.current().request(url);
    return CachedNetworkImageProvider(
      request.resolvedUrl,
      cacheKey: request.key,
      headers: request.headers,
      cacheManager: pixivCacheManager,
    );
  }
}

// class RubyProvider extends ImageProvider{
//   @override
//   ImageStreamCompleter load(Object key, Future<Codec> Function(Uint8List bytes, {bool allowUpscaling, int cacheHeight, int cacheWidth}) decode) {
//     // TODO: implement load
//     throw UnimplementedError();
//   }
//
//   @override
//   Future<Object> obtainKey(ImageConfiguration configuration) {
//     // TODO: implement obtainKey
//     throw UnimplementedError();
//   }
// }
