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
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/selectable_html.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/models/novel_web_response.dart';
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/page/novel/component/novel_bookmark_button.dart';
import 'package:pixez/page/novel/search/novel_result_page.dart';
import 'package:pixez/page/novel/series/novel_series_page.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/novel/viewer/image_text.dart';
import 'package:pixez/page/novel/viewer/novel_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/translation/novel_progress.dart';
import 'package:pixez/translation/reader_translation.dart';

import 'package:pixez/models/novel_viewer_persist.dart';
import 'package:pixez/store/account_store.dart';

import 'novel_paragraphs.dart';
import 'paragraph_view.dart';
import 'reader_paper.dart';
import 'reading_seek.dart';

import 'package:pixez/store/reading_shelf.dart';

import 'package:pixez/translation/translation_service.dart';
import 'package:pixez_saf/pixez_saf.dart';
import 'package:pixez_text_processing/pixez_text_processing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path/path.dart' as Path;

typedef _GuardedTranslateBatch = Future<String> Function(
  String,
  TranslationSettings,
  CancelToken, {
  bool Function()? canRequest,
});

final novelTranslationProvider = Provider<TranslateBatch?>(
  (ref) => Platform.isAndroid ? TranslationService.instance.text : null,
);

// A preview contains only the original chapter. It has no provider, history,
// bookmark, images or translation session until the user actually opens it.
class _Preview {
  _Preview(this.id, this.owner);
  final int id;
  final String owner;
  final _cancel = CancelToken();
  late final Future<NovelWebResponse?> body = _load();

  void cancel() => _cancel.cancel();

  Future<NovelWebResponse?> _load() async {
    try {
      final result = await Future.any<NovelWebResponse?>([
        loadNovelBody(id, cancelToken: _cancel),
        _cancel.whenCancel.then((_) => null),
      ]).timeout(const Duration(seconds: 8));
      if (_cancel.isCancelled || result == null || result.text.isEmpty)
        return null;
      return result;
    } catch (_) {
      cancel();
      return null; // The normal reader can retry when the chapter is opened.
    }
  }
}

class NovelViewerPage extends ConsumerStatefulWidget {
  final int id;
  final Novel? novel;

  final double? resumeOffset;
  const NovelViewerPage({
    Key? key,
    required this.id,
    this.novel,
    this.resumeOffset,
  }) : super(key: key);

  @override
  _NovelViewerPageState createState() => _NovelViewerPageState();
}

class _NovelViewerPageState extends ConsumerState<NovelViewerPage> {
  late int _id = widget.id;
  late final String? _initialOwner = ref.read(accountStoreProvider).now?.userId;
  _Preview? _preview;
  int _accountEpoch = 0;

  @override
  void initState() {
    super.initState();
    ref.listenManual(accountStoreProvider.select((s) => s.now?.userId), (_, _) {
      _preview?.cancel();
      _preview = null;
      // Even an A -> B -> A change between frames ends the old session.
      setState(() => _accountEpoch++);
    });
  }

  bool _firstChapter = true;
  bool _immersive = false;

  void _systemBars(bool hide) {
    if (Platform.isAndroid) {
      const OptionalMethodChannel('com.perol.pixez/viewer')
          .invokeMethod<void>('immersive', hide);
    } else {
      SystemChrome.setEnabledSystemUIMode(
        hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  void _toggleImmersive() {
    setState(() => _immersive = !_immersive);
    _systemBars(_immersive);
  }

  @override
  void dispose() {
    _preview?.cancel();
    if (_immersive) _systemBars(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(accountStoreProvider.select((s) => s.now?.userId));

    final chapter = _NovelChapter(
      key: ValueKey((_id, owner, _accountEpoch)),
      preview: _preview,
      id: _id,
      owner: owner,
      novel: _id == widget.id && owner == _initialOwner ? widget.novel : null,
      allowAutomatic: owner == _initialOwner && _accountEpoch == 0,
      resumeOffset: _firstChapter && _initialOwner == owner
          ? widget.resumeOffset
          : null,
      immersive: _immersive,
      toggleImmersive: _toggleImmersive,
      onChapter: (id, preview) => setState(() {
        _preview?.cancel();
        _preview = preview;
        _firstChapter = false;
        _id = id;
      }),
      onResume: () {
        if (_immersive && ModalRoute.isCurrentOf(context) == true)
          _systemBars(true);
      },
    );
    return PopScope(
      canPop: !_immersive,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _immersive) _toggleImmersive();
      },
      child: chapter,
    );
  }
}

class _NovelChapter extends ConsumerStatefulWidget {
  const _NovelChapter({
    required super.key,
    required this.id,
    required this.owner,
    required this.preview,
    required this.novel,
    required this.resumeOffset,
    required this.immersive,
    required this.toggleImmersive,
    required this.onChapter,
    required this.allowAutomatic,
    required this.onResume,
  });
  final int id;
  final String? owner;
  final _Preview? preview;
  final Novel? novel;
  final double? resumeOffset;
  final bool immersive;
  final VoidCallback toggleImmersive, onResume;
  final bool allowAutomatic;
  final void Function(int, _Preview?) onChapter;

  @override
  ConsumerState<_NovelChapter> createState() => _NovelChapterState();
}

class _NovelChapterState extends ConsumerState<_NovelChapter> {
  var _view = GlobalKey<ParagraphViewState>();
  (Size, TextScaler)? _layout;
  bool _preload = Prefer.getBool('reader.preload') ?? false;
  _Preview? _next;
  bool _foreground = !const {
    AppLifecycleState.detached,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.inactive,
  }.contains(WidgetsBinding.instance.lifecycleState);
  int _session = 0;
  int? _runSession;
  bool _wasBusy = false;
  bool _closed = false;

  void _discardNext() {
    _next?.cancel();
    _next = null;
  }

  void _maybePreload() {
    final next = _novelState.novelTextResponse?.seriesNavigation?.nextNovel;
    final owner = widget.owner;
    if (_closed ||
        !_preload ||
        _next != null ||
        !_foreground ||
        _fraction.value < .8 ||
        next == null ||
        !next.viewable ||
        next.id <= 0 ||
        next.id == widget.id ||
        owner == null ||
        owner.isEmpty ||
        owner != ref.read(accountStoreProvider).now?.userId ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    _next = _Preview(next.id, owner);
    unawaited(_next!.body);
  }

  late NovelStore _novelStore;
  VoidCallback? _cancelFetch;

  void _retry() {
    if (!_closed) _cancelFetch = _novelStore.startReading();
  }

  NovelState _novelState = const NovelState();
  late final AppLifecycleListener _lifecycle;
  NovelPosition? _current;
  bool _pending = false;
  final _fraction = ValueNotifier<double>(0);
  late final _shelf = ReadingShelf(widget.owner);

  void _progress(NovelPosition value, double progress, bool settled) {
    if (_closed || widget.owner != ref.read(accountStoreProvider).now?.userId)
      return;
    final previous = _current;
    _current = value;
    _fraction.value = progress;
    if (settled) _maybePreload();
    if (!_autoSave) return;
    if (previous?.row != value.row || previous?.within != value.within)
      _pending = true;
    if (settled) _saveProgress();
  }

  void _record(NovelPosition value) {
    final novel = _novelState.novel;
    if (novel == null || widget.owner != _novelStore.owner) return;
    _novelStore.bookPosition(
      value.offset,
      row: value.row,
      within: value.within,
    );
    _shelf.save(
      ReadingEntry(
        id: widget.id,
        title: novel.title,
        cover: novel.imageUrls.medium,
        progress: _fraction.value,
        offset: value.offset,
      ),
    );
  }

  bool _autoSave = Prefer.getBool('reader.autoSave') ?? true;
  int _paper = (Prefer.getInt('reader.paper') ?? 0).clamp(0, 3);

  void _saveProgress() {
    if (!_pending || !_autoSave) return;
    _pending = false;
    _record(_current!);
  }

  bool supportTranslate = false;
  String _selectedText = "";
  final novelSpansGenerator = NovelSpansGenerator();
  ReaderTranslation<List<NovelSpansData>>? _translation;
  final _translationProgress = ValueNotifier<double>(0);
  final _batches = ValueNotifier<NovelProgress?>(null);

  Future<void> initMethod() async {
    if (!Platform.isAndroid) return;
    bool results = await SupportorPlugin.processText();
    if (mounted) {
      setState(() {
        supportTranslate = results;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final provider = novelStoreProvider(widget.id, widget.novel);
    _novelStore = ref.read(provider.notifier);
    ref.listenManual(accountStoreProvider.select((s) => s.now?.userId), (_, _) {
      _close();
    });
    final request = ref.read(novelTranslationProvider);
    if (request != null) {
      final translator = NovelTranslation((source, settings, token) async {
        // Finish and checkpoint an already-sent batch. Never replay it or
        // begin another billable batch merely because the app resumed.
        // Capture this run's epoch, not the mutable value a future retry sets.
        // A disk miss may return after an entire pause/resume cycle.
        final started = _runSession;
        bool canRequest() =>
            mounted &&
            !_closed &&
            !token.isCancelled &&
            _foreground &&
            started == _session &&
            widget.owner == ref.read(accountStoreProvider).now?.userId;
        if (!canRequest()) {
          throw const TranslationFailure('翻译已暂停，请手动继续');
        }
        if (request is _GuardedTranslateBatch) {
          return request(source, settings, token, canRequest: canRequest);
        }
        return request(source, settings, token);
      });
      late final ReaderTranslation<List<NovelSpansData>> translation;
      _translation = translation = ReaderTranslation(
        TranslationKind.novel,
        (settings, token) async {
          if (!translation.hasTranslation) _translationProgress.value = 0;
          return translator.run(
            ref.read(provider).spans,
            settings,
            token,
            (rows, progress) {
              if (!mounted || _closed || token.isCancelled) return;
              _translationProgress.value = progress;
              translation.publish(token, rows);
            },
            report: (value) {
              if (mounted && !_closed && !token.isCancelled)
                _batches.value = value;
            },
          );
        },
        available: () => ref.read(provider).spans.isNotEmpty,
        skipAutomatic: () =>
            !_foreground ||
            // First load can finish after resume; an explicit retry of a
            // previously running automatic translation must still be allowed.
            (_runSession == null && _session != 0) ||
            isSimplifiedNovel(
              ref
                  .read(provider)
                  .spans
                  .where((span) => span.type == NovelSpansType.normal)
                  .map((span) => span.text),
            ),
      );
      translation.addListener(_translationChanged);
      ref.listenManual(provider.select((state) => state.spans), (_, _) {
        if (!_closed) translation.reload();
      });
      translation.initialize(allowAutomatic: widget.allowAutomatic);
    }
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (_closed) return;
        _foreground = state == AppLifecycleState.resumed;
        if (_foreground) {
          widget.onResume();
        } else {
          _saveProgress();
          _session++;
        }
      },
    );
    Future.microtask(() {
      if (!mounted || _closed) return;
      final preview = widget.preview;
      if (preview != null &&
          preview.id == widget.id &&
          preview.owner == widget.owner) {
        _cancelFetch = _novelStore.startReading(preview.body);
      } else {
        _retry();
      }
    });
    initMethod();
  }

  void _translationChanged() {
    if (_closed || !mounted) return;
    // Capture before the debounce timer runs, not after a possible resume.
    final busy = _translation!.busy;
    if (busy && !_wasBusy) _runSession = _session;
    _wasBusy = busy;
    setState(() {});
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _cancelFetch?.call();
    _discardNext();
    widget.preview?.cancel();
    _translation?.dispose();
    _translation = null;
    _saveProgress();
  }

  @override
  void dispose() {
    _close();
    _translationProgress.dispose();
    _batches.dispose();
    _lifecycle.dispose();
    _fraction.dispose();
    super.dispose();
  }

  final double leading = 0.9;
  final double textLineHeight = 2;
  double? _previewSize;
  double _leading = (Prefer.getInt('reader.leading') ?? 17).clamp(12, 24) / 10;
  double _margin = (Prefer.getInt('reader.margin') ?? 20)
      .clamp(8, 40)
      .toDouble();
  TextStyle? _textStyle;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _close();
      },
      child: Theme(
        data: readerTheme(Theme.of(context), _paper),
        child: Builder(builder: _buildReader),
      ),
    );
  }

  Widget _buildReader(BuildContext context) {
    final userSetting = ref.watch(userSettingProvider);
    _novelState = ref.watch(novelStoreProvider(widget.id, widget.novel));
    _textStyle = Theme.of(context).textTheme.bodyLarge!.copyWith(
      fontSize: _previewSize ?? userSetting.novelFontsize.clamp(12.0, 32.0),
      height: _leading,
    );
    if (_novelState.errorMessage != null) {
      return _buildErrorContent(context);
    }
    if (_novelState.novelTextResponse != null && _novelState.novel != null) {
      if (_novelState.spans.isEmpty) {
        return Scaffold(
          appBar: AppBar(),
          body: ContentFeedback(message: '暂无小说正文', onRetry: _retry),
        );
      }
      return Scaffold(
        appBar: widget.immersive ? null : _buildAppbar(context),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: widget.toggleImmersive,
                child: _buildBody(context),
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(elevation: 0.0, backgroundColor: Colors.transparent),
      body: Container(child: Center(child: CircularProgressIndicator())),
    );
  }

  Scaffold _buildErrorContent(BuildContext context) {
    return Scaffold(
      appBar: AppBar(elevation: 0.0),
      body: ContentFeedback(onRetry: _retry),
    );
  }

  Widget _buildBody(BuildContext context) {
    // Recreate the lazy slivers around the last stable paragraph on rotation
    // or system text scaling, even if the old scroll was still ballistic.
    final layout = (
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context),
    );
    if (_layout != null && layout != _layout)
      _view = GlobalKey<ParagraphViewState>();
    _layout = layout;
    final spans = _translation?.result ?? _novelState.spans;
    return ParagraphView(
      key: _view,
      initial:
          _current ??
          _novelStore.position ??
          NovelPosition(widget.resumeOffset ?? _novelState.bookedOffset),
      count: spans.length + 2,
      onProgress: _progress,
      builder: (context, index) {
        if (index == 0) {
          return _buildHeader(context);
        } else if (index == spans.length + 1) {
          final series = _novelState.novelTextResponse?.seriesNavigation;
          return Column(
            children: [
              if (series?.nextNovel case final next?)
                _chapter(context, next, true),
              if (series?.prevNovel case final previous?)
                _chapter(context, previous, false),
              _buildCommentButton(context),
              SizedBox(height: 10 + MediaQuery.paddingOf(context).bottom),
            ],
          );
        } else {
          return _buildSpanText(context, index - 1, spans);
        }
      },
    );
  }

  void _changeChapter(PrevNovel chapter) {
    if (!mounted ||
        _closed ||
        !chapter.viewable ||
        chapter.id <= 0 ||
        chapter.id == widget.id)
      return;
    if (widget.owner != ref.read(accountStoreProvider).now?.userId) return;
    final transfer = _preload && _next?.id == chapter.id ? _next : null;
    if (transfer != null) _next = null;
    _close();
    widget.onChapter(chapter.id, transfer);
  }

  Widget _chapter(BuildContext context, PrevNovel chapter, bool next) =>
      ListTile(
        leading: Icon(next ? Icons.arrow_forward : Icons.arrow_back),
        title: Text(next ? I18n.of(context).next : I18n.of(context).pre),
        subtitle: Text(
          chapter.title ?? chapter.contentOrder,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        enabled: chapter.viewable,
        onTap: chapter.viewable ? () => _changeChapter(chapter) : null,
      );

  AppBar _buildAppbar(BuildContext context) {
    return AppBar(
      elevation: 0.0,
      leading: IconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        icon: Icon(
          Icons.arrow_back,
          color: Theme.of(context).textTheme.bodyLarge!.color,
        ),
        onPressed: () {
          Navigator.of(context).pop();
        },
      ),
      title: Text(
        _novelState.novel!.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
      scrolledUnderElevation: 0,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(2),
        child: ValueListenableBuilder<double>(
          valueListenable: _fraction,
          builder: (_, fraction, _) =>
              LinearProgressIndicator(minHeight: 2, value: fraction),
        ),
      ),
      actions: <Widget>[
        IconButton(
          tooltip: I18n.of(context).setting,
          icon: const Icon(Icons.text_fields),
          onPressed: () => _showSettings(context),
        ),
        if (_translation case final translation?)
          TranslationMenu(
            state: translation,
            progress: _translationProgress,
            batches: _batches,
          ),
        Builder(
          builder: (context) {
            return IconButton(
              tooltip: I18n.of(context).more,
              icon: Icon(
                Icons.more_vert,
                color: Theme.of(context).textTheme.bodyLarge!.color,
              ),
              onPressed: () {
                _showMessage(context);
              },
            );
          },
        ),
      ],
    );
  }

  Widget _buildSpanText(
    BuildContext context,
    int index,
    List<NovelSpansData> spanDatas,
  ) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: _margin),
      child: SelectionArea(
        onSelectionChanged: (value) {
          _selectedText = value?.plainText ?? "";
        },
        contextMenuBuilder: (context, editableTextState) {
          return _buildSelectionMenu(editableTextState, context);
        },
        child: GestureDetector(
          onTap: spanDatas[index].type == NovelSpansType.normal
              ? widget.toggleImmersive
              : null,
          child: Text.rich(
            novelSpansGenerator.novelSpansDatatoInlineSpan(
              context,
              spanDatas[index],
            ),
            style: _textStyle,
            textHeightBehavior: const TextHeightBehavior(
              applyHeightToLastDescent: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommentButton(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: 16.0, horizontal: 16.0),
      child: Center(
        child: TextButton(
          onPressed: () {
            Leader.push(
              context,
              CommentPage(id: widget.id, type: CommentArtWorkType.NOVEL),
            );
          },
          child: Text(
            '${I18n.of(context).view_comment}(${_novelState.novel?.totalComments ?? 0})',
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final novel = _novelState.novel!;
    final theme = Theme.of(context);
    return Padding(
      key: const Key('novel-frontmatter'),
      padding: EdgeInsets.fromLTRB(_margin, 24, _margin, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (novel.imageUrls.medium.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 76,
                    height: 108,
                    child: PixivImage(
                      novel.imageUrls.medium,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(novel.title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(
                      novel.user.name,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (novel.series.id != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          alignment: Alignment.centerLeft,
                        ),
                        onPressed: () => Leader.push(
                          context,
                          NovelSeriesPage(novel.series.id!),
                        ),
                        child: Text(
                          novel.series.title ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '${novel.createDate}  ·  ${_novelState.novelTextResponse!.text.length} ${Localizations.localeOf(context).languageCode == 'zh' ? '字' : 'chars'}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (novel.NovelAIType == 2)
                Text(
                  I18n.of(context).ai_generated,
                  style: theme.textTheme.bodySmall,
                ),
              for (final tag in novel.tags) buildRow(context, tag),
            ],
          ),
          if (novel.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SelectionArea(
                onSelectionChanged: (value) =>
                    _selectedText = value?.plainText ?? '',
                contextMenuBuilder: (context, state) =>
                    _buildSelectionMenu(state, context),
                child: SelectableHtml(data: novel.caption),
              ),
            ),
          _buildNumItem(novel),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => Leader.push(
                      context,
                      CommentPage(
                        id: widget.id,
                        type: CommentArtWorkType.NOVEL,
                      ),
                    ),
                    icon: const Icon(Icons.chat_bubble_outline, size: 18),
                    label: Text(
                      '${I18n.of(context).view_comment}(${novel.totalComments})',
                    ),
                  ),
                ),
              ),
              NovelBookmarkButton(novel: novel),
            ],
          ),
          const Divider(height: 24),
        ],
      ),
    );
  }

  AdaptiveTextSelectionToolbar _buildSelectionMenu(
    SelectableRegionState editableTextState,
    BuildContext context,
  ) {
    final List<ContextMenuButtonItem> buttonItems =
        editableTextState.contextMenuButtonItems;
    if (supportTranslate) {
      buttonItems.insert(
        buttonItems.length,
        ContextMenuButtonItem(
          label: I18n.of(context).translate,
          onPressed: () async {
            final selectionText = _selectedText;
            if (Platform.isIOS) {
              final box = context.findRenderObject() as RenderBox?;
              final pos = box != null
                  ? box.localToGlobal(Offset.zero) & box.size
                  : null;
              SharePlus.instance.share(
                ShareParams(text: selectionText, sharePositionOrigin: pos),
              );
              return;
            }
            await SupportorPlugin.start(selectionText);
            ContextMenuController.removeAny();
          },
        ),
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }

  Future<void> _showSettings(BuildContext context) async {
    var size = _textStyle!.fontSize!;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          Widget control(
            IconData icon,
            String label,
            double value,
            double min,
            double max,
            int steps,
            ValueChanged<double> change,
          ) {
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        icon,
                        size: 20,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        value.toStringAsFixed(max < 3 ? 1 : 0),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ],
                  ),
                  Semantics(
                    label: label,
                    child: Slider(
                      value: value,
                      min: min,
                      max: max,
                      divisions: steps,
                      label: value.toStringAsFixed(max < 3 ? 1 : 0),
                      onChanged: (v) {
                        if (!mounted) return;
                        setState(() => change(v));
                        update(() {});
                      },
                    ),
                  ),
                ],
              ),
            );
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    I18n.of(context).setting,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  if (_view.currentState?.scrollable == true)
                    ReadingSeek.paragraphs(
                      progress: _fraction,
                      count: _novelState.spans.length,
                      onJump: (row) => _view.currentState?.jump(row),
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.fullscreen),
                    title: Text(zh ? '沉浸阅读' : 'Immersive reading'),
                    subtitle: Text(
                      zh ? '轻触正文或返回退出' : 'Tap the text or go back to exit',
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      widget.toggleImmersive();
                    },
                  ),
                  const Divider(height: 24),
                  PaperPicker(
                    selected: _paper,
                    onChanged: (value) {
                      if (!mounted) return;
                      setState(() => _paper = value);
                      update(() {});
                      Prefer.setInt('reader.paper', value);
                    },
                  ),
                  const SizedBox(height: 8),
                  control(
                    Icons.format_size,
                    zh ? '字号' : 'Size',
                    size,
                    12,
                    32,
                    20,
                    (v) => _previewSize = size = v,
                  ),
                  control(
                    Icons.format_line_spacing,
                    zh ? '行距' : 'Spacing',
                    _leading,
                    1.2,
                    2.4,
                    12,
                    (v) => _leading = v,
                  ),
                  control(
                    Icons.horizontal_distribute,
                    zh ? '边距' : 'Margin',
                    _margin,
                    8,
                    40,
                    16,
                    (v) => _margin = v,
                  ),
                  const Divider(height: 24),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(zh ? '预加载下一章' : 'Preload next chapter'),
                    subtitle: Text(
                      zh ? '读到 80% 后仅预取下一章原文，不翻译' : 'At 80%, fetch only the next original text. No translation.',
                    ),
                    value: _preload,
                    onChanged: (value) {
                      if (!mounted) return;
                      if (!value) _discardNext();
                      update(() => _preload = value);
                      Prefer.setBool('reader.preload', value);
                    },
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      zh ? '自动保存阅读位置' : 'Save reading position automatically',
                    ),
                    value: _autoSave,
                    onChanged: (value) {
                      if (!mounted) return;
                      setState(() {
                        _autoSave = value;
                        _pending = false;
                      });
                      update(() {});
                      Prefer.setBool('reader.autoSave', value);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    _maybePreload();
    await Future.wait([
      Prefer.setInt('reader.leading', (_leading * 10).round()),
      Prefer.setInt('reader.margin', _margin.round()),
      if (_previewSize != null)
        ref.read(userSettingProvider.notifier).setNovelFontsize(size),
    ]);
    if (mounted) setState(() => _previewSize = null);
  }

  Future _longPressTag(BuildContext context, Tag f) async {
    switch (await showDialog(
      context: context,
      builder: (BuildContext context) {
        return SimpleDialog(
          title: Text(f.name),
          children: <Widget>[
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 0);
              },
              child: Text(I18n.of(context).ban),
            ),
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context, 2);
              },
              child: Text(I18n.of(context).copy),
            ),
          ],
        );
      },
    )) {
      case 0:
        {
          await ref
              .read(muteStoreProvider.notifier)
              .insertBanTag(
                BanTagPersist(
                  name: f.name,
                  translateName: f.translatedName ?? "",
                ),
              );
          Navigator.of(context).pop();
        }
        break;
      case 2:
        {
          await Clipboard.setData(ClipboardData(text: f.name));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: Duration(seconds: 1),
              content: Text(I18n.of(context).copied_to_clipboard),
            ),
          );
        }
    }
  }

  Widget buildRow(BuildContext context, Tag f) {
    return GestureDetector(
      onLongPress: () async {
        _longPressTag(context, f);
      },
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) {
              return NovelResultPage(
                word: f.name,
                translatedName: f.translatedName ?? "",
              );
            },
          ),
        );
      },
      child: RichText(
        textAlign: TextAlign.center,
        text: TextSpan(
          text: "#${f.name}",
          children: [
            TextSpan(text: " ", style: Theme.of(context).textTheme.bodySmall),
            TextSpan(
              text: "${f.translatedName ?? "~"}",
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          style: Theme.of(context).textTheme.bodySmall!
              .copyWith(color: Theme.of(context).colorScheme.secondary),
        ),
      ),
    );
  }

  Widget _buildNumItem(Novel novel) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        runSpacing: 0,
        children: [
          Text(I18n.of(context).total_bookmark),
          Text(
            "${novel.totalBookmarks}",
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8.0),
            child: Text(I18n.of(context).total_view),
          ),
          Text(
            "${novel.totalView}",
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        ],
      ),
    );
  }

  Future _showMessage(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16.0)),
      ),
      builder: (context) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: <Widget>[
              ListTile(
                trailing: NovelBookmarkButton(novel: _novelState.novel!),
                subtitle: Text(_novelState.novel!.user.name, maxLines: 2),
                title: Text(_novelState.novel!.title, maxLines: 2),
                leading: _novelState.novel!.user.profileImageUrls.medium.isEmpty
                    ? const Icon(Icons.person)
                    : Container(
                        child: PainterAvatar(
                          url: _novelState.novel!.user.profileImageUrls.medium,
                          id: _novelState.novel!.user.id,
                          size: Size(40, 40),
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (context) {
                                  return NovelUsersPage(
                                    id: _novelState.novel!.user.id,
                                  );
                                },
                              ),
                            );
                          },
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(I18n.of(context).pre),
              ),
              buildListTile(
                _novelState.novelTextResponse!.seriesNavigation?.prevNovel,
              ),
              Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(I18n.of(context).next),
              ),
              buildListTile(
                _novelState.novelTextResponse!.seriesNavigation?.nextNovel,
              ),
              if (Platform.isAndroid)
                ListTile(
                  title: Text(I18n.of(context).export),
                  leading: Icon(Icons.folder_zip),
                  onTap: () {
                    _export();
                  },
                ),
              ListTile(
                title: Text(
                  Localizations.localeOf(context).languageCode == 'zh'
                      ? (_novelState.positionBooked ? '清除阅读位置' : '保存阅读位置')
                      : (_novelState.positionBooked
                            ? 'Clear reading position'
                            : 'Save reading position'),
                ),
                leading: const Icon(Icons.history),
                onTap: () {
                  Navigator.of(context).pop();
                  if (_novelState.positionBooked) {
                    _pending = false;
                    _novelStore.deleteBookPosition();
                    _shelf.update((false, widget.id));
                  } else if (_current != null) {
                    _record(_current!);
                  }
                },
              ),
              Builder(
                builder: (context) {
                  return ListTile(
                    title: Text(I18n.of(context).share),
                    leading: Icon(Icons.share),
                    onTap: () {
                      Navigator.of(context).pop();
                      final box = context.findRenderObject() as RenderBox?;
                      final pos = box != null
                          ? box.localToGlobal(Offset.zero) & box.size
                          : null;
                      final link =
                          "https://www.pixiv.net/novel/show.php?id=${widget.id}";
                      SharePlus.instance.share(
                        ShareParams(text: link, sharePositionOrigin: pos),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget buildListTile(PrevNovel? series) {
    if (series == null) return ListTile(title: Text("no more"));
    return ListTile(
      title: Text(
        series.title ?? series.contentOrder,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      enabled: series.viewable,
      onTap: series.viewable
          ? () {
              Navigator.of(context).pop();
              _changeChapter(series);
            }
          : null,
    );
  }

  void _export() async {
    if (_novelState.novelTextResponse == null) return;
    if (Platform.isAndroid) {
      final data = _novelState.novelTextResponse!.text;
      final uri = await SAFPlugin.createFile(
        "${_novelState.novel!.title.trim().toLegal()}.txt",
        "application/txt",
      );
      await SAFPlugin.writeUri(uri!, utf8.encode(data));
      BotToast.showText(text: "export success");
    } else if (Platform.isIOS) {
      final path = await getApplicationDocumentsDirectory();
      final dirPath = Path.join(path.path, "novel_export");
      final dir = Directory(dirPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final allPath = Path.join(dirPath, "All");
      final allDir = Directory(allPath);
      if (!allDir.existsSync()) {
        allDir.createSync(recursive: true);
      }
      final novelDirPath = Path.join(
        dirPath,
        _novelState.novel!.title.trim().toLegal(),
      );
      final novelDir = Directory(novelDirPath);
      if (!novelDir.existsSync()) {
        novelDir.createSync(recursive: true);
      }
      final fileInAllPath = Path.join(
        allPath,
        "${_novelState.novel!.title.trim().toLegal()}.txt",
      );
      final filePath = Path.join(novelDirPath, "${_novelState.novel!.id}.txt");
      final resultFile = File(filePath);
      final data = _novelState.novelTextResponse!.text;
      resultFile.writeAsStringSync(data);
      File(fileInAllPath).writeAsStringSync(data);
      LPrinter.d("path: $filePath");
      BotToast.showText(text: "export ${filePath}");
    }
  }
}
