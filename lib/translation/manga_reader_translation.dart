import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/store/account_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/network/pixiv_cache_manager.dart' show SharedImageReads;
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/artwork_chrome.dart';
import 'package:pixez/page/picture/artwork_scroll_view.dart';
import 'package:pixez/page/hello/setting/translation_settings_page.dart';

import 'reader_translation.dart';
import 'translation_service.dart';

bool supportsMangaTranslation(Illusts? artwork) =>
    defaultTargetPlatform == TargetPlatform.android &&
    artwork != null &&
    artwork.type != 'ugoira';

String mangaPageUrl(Illusts artwork, int index) => artwork.pageCount == 1
    ? artwork.imageUrls.large
    : artwork.metaPages[index].imageUrls?.large ?? '';

Future<Uint8List> translateMangaPage(
  String url,
  TranslationSettings settings,
  CancelToken token,
) {
  if (url.isEmpty) throw const TranslationFailure('无法读取这一页的图片地址');
  // Bind the translation identity and original file to the same snapshot,
  // even if the translated-cache lookup completes after a source switch.
  final image = PixivImageScope.current().request(url);
  return TranslationService.instance.manga(
    image.key,
    () async {
      final cache = pixivCacheManager!;
      try {
        if (cache is SharedImageReads) {
          final pending = cache.joinTranslationFile(
            image.key,
            image.resolvedUrl,
          );
          if (pending != null) return (await pending).file;
        }
        return await cache.getSingleFile(
          image.resolvedUrl,
          key: image.key,
          headers: image.headers,
        );
      } catch (_) {
        // Never fall back to a second transfer on a shared failure.
        throw const TranslationFailure('图片读取失败，未提交翻译。请在图片加载后重试');
      }
    },
    settings,
    token,
  );
}

final mangaTranslationProvider = Provider((ref) => translateMangaPage);

/// A page may remain mounted through both lifecycle and account changes.
/// Invalidate pending settings, debounce and cache lookups synchronously.
class MangaReader extends ReaderTranslation<Uint8List> {
  MangaReader(WidgetRef ref, String Function() url)
    : super(
        TranslationKind.manga,
        (settings, token) =>
            ref.read(mangaTranslationProvider)(url(), settings, token),
        available: () =>
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      ) {
    ref.listenManual(accountStoreProvider.select((s) => s.now?.userId), (_, _) {
      epoch++;
      resetSession();
    });
    ref.listenManual(
      userSettingProvider.select(
        (s) => s.networkMode.allowsImageSource ? s.pictureSource : null,
      ),
      (_, _) {
        epoch++;
        resetImageSource();
      },
    );
    _listener = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) return;
        // Brief loss of focus must not opt the reader out of automatic mode.
        // A real departure also invalidates pending settings. Neither event
        // can authorize new work or cancel an already submitted translation.
        if (state != AppLifecycleState.inactive) {
          epoch++;
          suppressAutomatic();
        }
        pausePendingImage();
      },
    );
  }

  late final AppLifecycleListener _listener;
  int epoch = 0;

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }
}

String mangaTranslationLabel(ReaderTranslation<Uint8List> reader) {
  if (reader.busy) return '取消翻译';
  if (reader.error != null) return '重试翻译';
  if (reader.enabled) return '查看原图';
  return reader.hasTranslation ? '查看译文' : '翻译本页';
}

class MangaTranslateButton extends StatelessWidget {
  const MangaTranslateButton({
    super.key,
    required this.onPressed,
    this.label = '翻译本页',
    this.inToolbar = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool inToolbar;

  @override
  Widget build(BuildContext context) {
    final button = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xEE24242B),
        foregroundColor: Colors.white,
        shape: inToolbar ? ArtworkChrome.actionShape : null,
        minimumSize: inToolbar ? const Size(64, 40) : null,
        tapTargetSize: inToolbar ? MaterialTapTargetSize.padded : null,
        visualDensity: inToolbar ? VisualDensity.standard : null,
      ),
      icon: const Icon(Icons.translate, size: 18),
      label: Text(label),
      onPressed: onPressed,
    );
    if (!inToolbar) return button;
    // The padded tap target already adds 4dp above and below the button.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ArtworkChrome.inset),
      child: button,
    );
  }
}

/// The continuous reader builds adjacent pages before they enter the viewport.
/// Resolve the visible page on tap, using the image pane's own scroll viewport.
class MangaDetailTranslation {
  final _pages = <_MangaDetailImageState>{};
  final activeUrl = ValueNotifier<String?>(null);
  MangaDetailTranslation(WidgetRef ref) {
    reader = MangaReader(ref, () => activeUrl.value!);
  }
  late final MangaReader reader;
  int _intent = 0;
  bool _disposed = false;

  Widget image(Illusts artwork, int index, Widget original) {
    if (!supportsMangaTranslation(artwork)) return original;
    final url = mangaPageUrl(artwork, index);
    return _MangaDetailImage(
      key: ValueKey((artwork.id, index, url)),
      owner: this,
      url: url,
      index: index,
      original: original,
    );
  }

  final _onActivePage = ValueNotifier<bool>(false);
  ScrollController? _scroll;
  bool _scheduled = false;

  void _syncAfterLayout() {
    if (_scheduled || activeUrl.value == null) return;
    _scheduled = true;
    // A scroll notification precedes sliver layout. After a jump the old
    // page may still be at the center until this frame has been laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed) return;
      _onActivePage.value = _visiblePage()?.widget.url == activeUrl.value;
    });
  }

  Widget button(ScrollController scroll) {
    if (_scroll != scroll) {
      _scroll?.removeListener(_syncAfterLayout);
      _scroll = scroll..addListener(_syncAfterLayout);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([_onActivePage, reader]),
      builder: (context, _) {
        final current = _onActivePage.value;
        final button = MangaTranslateButton(
          inToolbar: true,
          label: current ? mangaTranslationLabel(reader) : '翻译本页',
          onPressed: () => activate(context),
        );
        if (current && reader.error != null) {
          return Tooltip(message: reader.error!, child: button);
        }
        return button;
      },
    );
  }

  int? get visibleIndex => _visiblePage()?.widget.index;

  _MangaDetailImageState? _visiblePage() {
    _MangaDetailImageState? selected;
    var bestHeight = 0.0;
    for (final page in _pages) {
      final height = page.visibleHeight;
      if (page.widget.index == 0 &&
          height > 0 &&
          ArtworkScrollView.startsOnCover(page.context)) {
        return page;
      }
      if (height > bestHeight) {
        selected = page;
        bestHeight = height;
      }
    }
    return selected;
  }

  Future<void> activate(BuildContext context) async {
    if (_disposed ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    final intent = ++_intent;
    final selected = _visiblePage();
    if (selected == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请滚动到要翻译的漫画页')));
      return;
    }
    final page = selected.widget;
    if (activeUrl.value == page.url && reader.error == null) {
      reader.toggle();
      return;
    }
    final epoch = reader.epoch;
    // New explicit taps supersede old settings reads. Check before applying
    // the settings too: a stale reload would clear another page's result.
    bool current() =>
        !_disposed &&
        intent == _intent &&
        epoch == reader.epoch &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        context.mounted &&
        selected.mounted &&
        selected.widget.url == page.url &&
        _visiblePage() == selected;
    await reader.initialize(allowAutomatic: false, stillCurrent: current);
    if (!current()) return;
    if (reader.error case final error?) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    if (!reader.settings.configured(TranslationKind.manga)) {
      await openMangaTranslationSettings(context);
      return;
    }
    activeUrl.value = page.url;
    _onActivePage.value = true;
    reader.toggle();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('正在翻译第 ${page.index + 1} 页'),
          duration: const Duration(seconds: 1),
        ),
      );
  }

  void dispose() {
    _disposed = true;
    _scroll?.removeListener(_syncAfterLayout);
    _onActivePage.dispose();
    reader.dispose();
    activeUrl.dispose();
  }
}

Future<void> openMangaTranslationSettings(BuildContext context) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const TranslationSettingsPage()),
    );

class _MangaDetailImage extends StatefulWidget {
  const _MangaDetailImage({
    super.key,
    required this.owner,
    required this.url,
    required this.index,
    required this.original,
  });
  final MangaDetailTranslation owner;
  final String url;
  final int index;
  final Widget original;

  @override
  State<_MangaDetailImage> createState() => _MangaDetailImageState();
}

class _MangaDetailImageState extends State<_MangaDetailImage> {
  double get visibleHeight {
    final box = context.findRenderObject();
    final pane = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox ||
        pane is! RenderBox ||
        !box.attached ||
        !pane.attached ||
        !box.hasSize ||
        !pane.hasSize)
      return 0;
    final bounds = box.localToGlobal(Offset.zero, ancestor: pane) & box.size;
    final visible = bounds.intersect(Offset.zero & pane.size);
    if (bounds.top <= pane.size.height / 2 &&
        bounds.bottom > pane.size.height / 2) {
      return pane.size.height;
    }
    return visible.isEmpty ? 0 : visible.height;
  }

  @override
  void initState() {
    super.initState();
    widget.owner._pages.add(this);
  }

  @override
  void dispose() {
    widget.owner._pages.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.owner;
    return ListenableBuilder(
      listenable: Listenable.merge([owner.activeUrl, owner.reader]),
      child: widget.original,
      builder: (context, original) {
        final active = owner.activeUrl.value == widget.url;
        final bytes = active ? owner.reader.result : null;
        // Preserve the original image element and its measured height even
        // while the translation is decoding or switching between pages.
        return Stack(
          fit: StackFit.passthrough,
          children: [
            original!,
            if (bytes != null)
              Positioned.fill(child: Image.memory(bytes, fit: BoxFit.contain)),
          ],
        );
      },
    );
  }
}
