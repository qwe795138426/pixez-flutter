import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/gestures.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:pixez/page/zoom/zoom_transition.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:pixez/clipboard_plugin.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/component/image_activity.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/translation/manga_reader_translation.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/translation/reader_translation.dart';
import 'package:pixez/translation/translation_service.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path/path.dart' show join, basenameWithoutExtension;

class PhotoZoomPage extends ConsumerStatefulWidget {
  final int index;
  final ZoomPreview? preview;
  final Illusts illusts;

  const PhotoZoomPage({
    Key? key,
    this.preview,
    required this.index,
    required this.illusts,
  }) : super(key: key);

  @override
  ConsumerState<PhotoZoomPage> createState() => _PhotoZoomPageState();
}

class _PhotoZoomPageState extends ConsumerState<PhotoZoomPage> {
  late Illusts _illusts;
  int _index = 0;
  late PageController _pageController;
  final _shelf = ReadingShelf.current();
  int _direction = (Prefer.getInt('reader.pageDirection') ?? 0).clamp(0, 2);
  MangaReader? _translation;

  @override
  void initState() {
    _loadSource = ref.read(userSettingProvider).zoomQuality == 1;
    _illusts = widget.illusts;
    _index = widget.index;
    nowUrl = _illusts.pageCount == 1
        ? (_loadSource
              ? _illusts.metaSinglePage!.originalImageUrl!
              : _illusts.imageUrls.large)
        : (_loadSource
              ? _illusts.metaPages[_index].imageUrls!.original
              : _illusts.metaPages[_index].imageUrls!.large);

    super.initState();
    ImageActivity.instance.recovery.addListener(_recover);
    _pageController = PageController(initialPage: _index, keepPage: false);
    final saved = _shelf
        .read()
        .where(
          (entry) => entry.key == (true, _illusts.id) && entry.page == _index,
        )
        .firstOrNull;
    _shelf.manga(_illusts, _index, within: saved?.offset ?? 0);
    if (supportsMangaTranslation(_illusts)) {
      final translation = _translation = MangaReader(
        ref,
        () => mangaPageUrl(_illusts, _index),
      );
      translation.addListener(_translationChanged);
      translation.initialize(
        allowAutomatic:
            _illusts.type == 'manga' &&
            !hasSimplifiedLabel(_illusts.title) &&
            !_illusts.tags.any((tag) => hasSimplifiedLabel(tag.name)),
      );
    }
  }

  void _translationChanged() {
    if (!mounted) return;
    setState(() {});
    if (_translation?.error case final message?) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  ImageProvider _pageImage(String url, int index) {
    final bytes = index == _index ? _translation?.result : null;
    return bytes == null ? PixivProvider.url(url) : MemoryImage(bytes);
  }

  Widget _withTranslationControl(Widget image) {
    final translation = _translation;
    if (translation == null) return image;
    return Stack(
      fit: StackFit.expand,
      children: [
        image,
        Positioned(
          top: 0,
          right: 8,
          child: GalleryVisibility(
            visible: !_fullScreen,
            child: SafeArea(
              child: MangaTranslateButton(
                label: mangaTranslationLabel(translation),
                onPressed: () async {
                  if (!translation.settings.configured(TranslationKind.manga)) {
                    await openMangaTranslationSettings(this.context);
                    if (mounted)
                      await translation.initialize(allowAutomatic: false);
                  } else if (translation.error != null) {
                    translation.reload();
                  } else {
                    translation.toggle();
                  }
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    ImageActivity.instance.recovery.removeListener(_recover);
    _translation?.dispose();
    _pageController.dispose();
    if (_fullScreen) _setImmersive(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(
      accountStoreProvider.select((state) => state.now?.userId),
    );
    final imageKey = ValueKey((owner, _reload, _loadSource));
    return Builder(
      builder: (context) {
        if (_illusts.pageCount == 1) {
          final url = _loadSource
              ? _illusts.metaSinglePage!.originalImageUrl!
              : _illusts.imageUrls.large;
          return Scaffold(
            extendBody: true,
            extendBodyBehindAppBar: true,
            backgroundColor: Colors.black,
            bottomNavigationBar: _buildBottom(context),
            body: _withTranslationControl(
              PhotoView(
                key: imageKey,
                errorBuilder: (_, error, _) => _failed(0, error),
                onTapUp: (_, _, _) => _toggleControls(),
                filterQuality: FilterQuality.medium,
                initialScale: PhotoViewComputedScale.contained,
                gaplessPlayback: true,
                imageProvider: _pageImage(url, 0),
                loadingBuilder: _buildLoading,
              ),
            ),
          );
        } else {
          return Scaffold(
            extendBody: true,
            bottomNavigationBar: _buildBottom(context),
            extendBodyBehindAppBar: true,
            backgroundColor: Colors.black,
            body: _withTranslationControl(
              ScrollConfiguration(
                // Flutter excludes mouse from dragDevices by default (#1308).
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.stylus,
                    PointerDeviceKind.invertedStylus,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: PhotoViewGallery.builder(
                  key: imageKey,
                  reverse: _direction == 1,
                  scrollDirection: _direction == 2
                      ? Axis.vertical
                      : Axis.horizontal,
                  gaplessPlayback: true,
                  scrollPhysics: const BouncingScrollPhysics(),
                  pageController: _pageController,
                  builder: (BuildContext context, int index) {
                    final url = _loadSource
                        ? _illusts.metaPages[index].imageUrls!.original
                        : _illusts.metaPages[index].imageUrls!.large;
                    return PhotoViewGalleryPageOptions(
                      imageProvider: _pageImage(url, index),
                      errorBuilder: (_, error, _) => _failed(index, error),
                      initialScale: PhotoViewComputedScale.contained,
                      onTapUp: (_, _, _) => _toggleControls(),
                      filterQuality: FilterQuality.medium,
                    );
                  },
                  itemCount: _illusts.metaPages.length,
                  onPageChanged: (index) {
                    if (index == _index) return;
                    final previous = _index;
                    nowUrl = _loadSource
                        ? _illusts.metaPages[index].imageUrls!.original
                        : _illusts.metaPages[index].imageUrls!.large;
                    setState(() {
                      _index = index;
                    });
                    _failedPage = null;
                    _pendingRecovery = false;
                    _recoveries = 0;
                    _shelf.manga(_illusts, index);
                    _translation?.changeMangaPage(previous, index);
                  },
                  loadingBuilder: _buildLoading,
                ),
              ),
            ),
          );
        }
      },
    );
  }

  String nowUrl = "";

  bool _loadSource = false;
  bool _fullScreen = false;

  Future<void> _setImmersive(bool hidden) async {
    if (Platform.isAndroid) {
      await const OptionalMethodChannel('com.perol.pixez/viewer')
          .invokeMethod<void>('immersive', hidden);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        hidden ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  void _toggleControls() {
    setState(() => _fullScreen = !_fullScreen);
    _setImmersive(_fullScreen);
  }

  Widget _buildBottom(BuildContext context) =>
      GalleryVisibility(visible: !_fullScreen, child: _tools(context));

  Widget _tools(BuildContext context) {
    final t = I18n.of(context);
    final count = _illusts.pageCount;
    final compact = MediaQuery.sizeOf(context).width < 380;
    return Material(
      key: const Key('zoom-tools'),
      color: const Color(0xf2181b19),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 4 : 12,
            vertical: 4,
          ),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: compact ? 0 : 4,
            children: [
              IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
              IconButton(
                tooltip: t.galleryEnterFullscreen,
                icon: const Icon(Icons.fullscreen, color: Colors.white),
                onPressed: _toggleControls,
              ),
              if (_illusts.pageCount > 1)
                Tooltip(
                  message: t.galleryGoToPage,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      minimumSize: const Size.square(48),
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 4 : 8,
                      ),
                      textStyle: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    onPressed: _goToPage,
                    // Reserve the widest page number so 9 → 10 and 99 → 100
                    // never move the save button under a reader's finger.
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Opacity(
                          opacity: 0,
                          child: Text(
                            '0' * count.toString().length + '/$count',
                          ),
                        ),
                        Text('${_index + 1}/$count'),
                      ],
                    ),
                  ),
                ),
              GestureDetector(
                onLongPress: () {
                  HapticUtil.heavy();
                  _save(bookmark: false);
                },
                child: IconButton(
                  tooltip: t.save,
                  icon: const Icon(Icons.save_alt, color: Colors.white),
                  onPressed: _save,
                ),
              ),
              IconButton(
                tooltip: _loadSource
                    ? t.galleryUseStandard
                    : t.galleryUseOriginal,
                isSelected: _loadSource,
                icon: Icon(
                  _loadSource ? Icons.hd : Icons.hd_outlined,
                  color: Colors.white,
                ),
                onPressed: _changeQuality,
              ),
              IconButton(
                tooltip: t.more,
                icon: const Icon(Icons.more_horiz, color: Colors.white),
                onPressed: _showTools,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _goToPage() async {
    final t = I18n.of(context);
    final count = _illusts.pageCount;
    final range = '1 – $count';
    final form = GlobalKey<FormState>();
    int? page; // Keep the dialog one-based, matching the visible counter.
    final selected = await showDialog<int>(
      context: context,
      builder: (dialog) {
        void submit() {
          if (form.currentState!.validate()) Navigator.pop(dialog, page);
        }

        return AlertDialog(
          scrollable: true,
          title: Text(t.galleryGoToPage),
          content: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.go,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(hintText: range),
              validator: (value) {
                final n = int.tryParse(value ?? '');
                if (n == null || n < 1 || n > count) return range;
                page = n;
                return null;
              },
              onFieldSubmitted: (_) => submit(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(t.cancel),
            ),
            FilledButton(onPressed: submit, child: Text(t.ok)),
          ],
        );
      },
    );
    if (!mounted || selected == null || !_pageController.hasClients) return;
    if (selected != _index + 1) _pageController.jumpToPage(selected - 1);
  }

  void _save({bool bookmark = true}) {
    ref
        .read(saveStoreProvider)
        .saveImage(
          widget.illusts,
          index: _illusts.metaPages.isNotEmpty ? _index : null,
        );
    final setting = ref.read(userSettingProvider);
    final provider = illustStoreProvider(widget.illusts.id, widget.illusts);
    if (bookmark && setting.starAfterSave && ref.read(provider).state == 0) {
      ref
          .read(provider.notifier)
          .star(restrict: setting.defaultPrivateLike ? 'private' : 'public');
    }
  }

  void _changeQuality() {
    setState(() {
      _recoveries = 0;
      _rebuildGallery();
      _loadSource = !_loadSource;
      final page = _illusts.pageCount == 1
          ? null
          : _illusts.metaPages[_index].imageUrls;
      nowUrl = _loadSource
          ? (page?.original ?? _illusts.metaSinglePage!.originalImageUrl!)
          : (page?.large ?? _illusts.imageUrls.large);
    });
  }

  Future<void> _share(Rect origin) async {
    // Snapshot the URL before IO so a late cache lookup cannot share another page.
    final url = nowUrl;
    final key = PixivProvider.key(url);
    try {
      final file = await pixivCacheManager!.getFileFromCache(key);
      if (!mounted || key != PixivProvider.key(url)) return;
      if (file == null) {
        BotToast.showText(text: I18n.of(context).footer_loading);
        return;
      }
      final directory = Directory(
        join((await getTemporaryDirectory()).path, 'share_cache'),
      );
      await directory.create(recursive: true);
      final path = join(
        directory.path,
        basenameWithoutExtension(file.file.path) +
            (Uri.parse(url).path.toLowerCase().endsWith('.png')
                ? '.png'
                : '.jpg'),
      );
      await file.file.copy(path);
      if (!mounted || key != PixivProvider.key(url)) return;
      await SharePlus.instance.share(
        ShareParams(files: [XFile(path)], sharePositionOrigin: origin),
      );
    } catch (_) {
      if (mounted) BotToast.showText(text: I18n.of(context).failed);
    }
  }

  Future<void> _showTools() async {
    final t = I18n.of(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    var page = _index.toDouble();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _illusts.title,
                  style: Theme.of(sheet).textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
                if (_illusts.pageCount > 1) ...[
                  Text(
                    '${page.round() + 1}/${_illusts.pageCount}',
                    style: Theme.of(sheet).textTheme.bodyMedium,
                  ),
                  Slider(
                    value: page,
                    max: (_illusts.pageCount - 1).toDouble(),
                    divisions: _illusts.pageCount - 1,
                    semanticFormatterCallback: (v) =>
                        '${v.round() + 1}/${_illusts.pageCount}',
                    onChanged: (v) => update(() => page = v),
                    onChangeEnd: (v) {
                      if (_pageController.hasClients)
                        _pageController.jumpToPage(v.round());
                    },
                  ),
                  Text(
                    zh ? '翻页方向' : 'Page direction',
                    style: Theme.of(sheet).textTheme.titleSmall,
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (i, label)
                          in (zh
                                  ? ['从左到右', '从右到左', '从上到下']
                                  : [
                                      'Left to right',
                                      'Right to left',
                                      'Vertical',
                                    ])
                              .indexed)
                        ChoiceChip(
                          label: Text(label),
                          selected: i == _direction,
                          onSelected: (_) {
                            setState(() {
                              _direction = i;
                              _rebuildGallery();
                            });
                            update(() {});
                            Prefer.setInt('reader.pageDirection', i);
                          },
                        ),
                    ],
                  ),
                  const Divider(height: 24),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.share),
                  title: Text(t.share),
                  onTap: () {
                    final box = sheet.findRenderObject()! as RenderBox;
                    final origin = box.localToGlobal(Offset.zero) & box.size;
                    Navigator.pop(sheet);
                    _share(origin);
                  },
                ),
                if (ClipboardPlugin.supported)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.copy),
                    title: Text(t.copy),
                    onTap: () {
                      Navigator.pop(sheet);
                      ClipboardPlugin.copy(context, _illusts, _index);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int _reload = 0;
  int? _failedPage;
  int _recoveries = 0;

  bool _pendingRecovery = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == true && _pendingRecovery) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingRecovery) _recover();
      });
    }
  }

  void _recover() {
    if (_failedPage != _index ||
        _recoveries >= 2 ||
        ImageActivity.instance.paused)
      return;
    // Coalesce reconnects behind a menu or another page. Don't spend the
    // retry budget or rebuild a hidden gallery until the reader returns.
    if (ModalRoute.isCurrentOf(context) == false) {
      _pendingRecovery = true;
      return;
    }
    _recoveries++;
    setState(_rebuildGallery);
  }

  void _retry() {
    _recoveries = 0;
    setState(_rebuildGallery);
  }

  // Replacing a gallery creates a new PagePosition. Its initial page must
  // reflect the most recent swipe, including a retry after switching to HD.
  void _rebuildGallery() {
    final previous = _pageController;
    _pageController = PageController(initialPage: _index, keepPage: false);
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    _failedPage = null;
    _pendingRecovery = false;
    _reload++;
  }

  Widget _preview(int index, {bool failed = false}) {
    if (index == widget.index && widget.preview != null)
      return widget.preview!.frame();
    final page = _illusts.pageCount == 1
        ? null
        : _illusts.metaPages[index].imageUrls;
    final medium = page?.medium ?? _illusts.imageUrls.medium;
    final large = page?.large ?? _illusts.imageUrls.large;
    final original =
        page?.original ?? _illusts.metaSinglePage?.originalImageUrl;
    final target = _loadSource ? original : large;
    final preview = _loadSource && large != target ? large : medium;
    if (preview.isEmpty || preview == target) {
      return failed
          ? const SizedBox.shrink()
          : const Center(child: CircularProgressIndicator());
    }
    return PixivImage(
      preview,
      previewUrl: medium,
      fade: false,
      fit: BoxFit.contain,
    );
  }

  // PhotoView installs its tap recognizer only after its image decodes. The
  // fallback surface has the same action while waiting or after a failure;
  // a Retry button inside it wins its own tap in the gesture arena.
  Widget _pendingSurface(Widget child) => Semantics(
    button: true,
    explicitChildNodes: true,
    label: _fullScreen
        ? I18n.of(context).galleryExitFullscreen
        : I18n.of(context).galleryEnterFullscreen,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: child,
    ),
  );

  Widget _failed(int index, Object error) {
    if (index == _index && ImageFileService.transient(error))
      _failedPage = index;
    return _pendingSurface(
      Stack(
        fit: StackFit.expand,
        children: [
          _preview(index, failed: true),
          // Scaffold.extendBody supplies the actual toolbar height as bottom
          // padding, including wrapped actions and the system gesture area.
          SafeArea(
            // Leave the old toolbar strip free for taps that exit immersive mode.
            minimum: const EdgeInsets.fromLTRB(12, 0, 12, 56),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Material(
                  color: const Color(0xf2181b19),
                  borderRadius: BorderRadius.circular(16),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        onPressed: index == _index ? _retry : null,
                        icon: const Icon(Icons.refresh),
                        label: Text(I18n.of(context).galleryRetryLoading),
                      ),
                      if (_loadSource)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                          ),
                          onPressed: index == _index ? _changeQuality : null,
                          icon: const Icon(Icons.hd_outlined),
                          label: Text(I18n.of(context).galleryUseStandard),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading(BuildContext context, ImageChunkEvent? event) {
    final isCurrent =
        context.findAncestorWidgetOfExactType<PhotoView>()?.imageProvider ==
        _pageImage(nowUrl, _index);
    final total = event?.expectedTotalBytes ?? 0;
    final value = total <= 0
        ? 0.0
        : (event!.cumulativeBytesLoaded / total).clamp(0.0, 1.0);
    return _pendingSurface(
      isCurrent
          ? Stack(
              fit: StackFit.expand,
              children: [
                _preview(_index),
                if (value > 0 && value < 1)
                  SafeArea(
                    top: false,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(
                        value: value,
                        minHeight: 3,
                        semanticsLabel: I18n.of(context).footer_loading,
                      ),
                    ),
                  ),
              ],
            )
          : const Center(
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(),
              ),
            ),
    );
  }
}
