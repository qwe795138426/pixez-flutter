import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/content_feedback.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/translation/translation_cache_dialog.dart';
import 'package:pixez/translation/translation_service.dart';

import 'settings_list.dart';

class TranslationSettingsPage extends StatefulWidget {
  const TranslationSettingsPage({
    super.key,
    this.target,
    this.cacheService,
    this.service,
  });

  final String? target;
  final TranslationService? cacheService;
  final TranslationService? service;

  @override
  State<TranslationSettingsPage> createState() =>
      _TranslationSettingsPageState();
}

class _TranslationSettingsPageState extends State<TranslationSettingsPage> {
  late Future<TranslationSettings> _settings;

  TranslationService get _service =>
      widget.service ?? widget.cacheService ?? TranslationService.instance;

  @override
  void initState() {
    super.initState();
    _settings = TranslationSettings.load();
  }

  void _retry() => setState(() {
    _settings = TranslationSettings.load();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(I18n.of(context).readerTranslation),
      actions: [
        IconButton(
          tooltip: I18n.of(context).translatedCache,
          onPressed: () =>
              showTranslationCache(context, widget.cacheService ?? _service),
          icon: const Icon(Icons.storage_outlined),
        ),
      ],
    ),
    body: FutureBuilder<TranslationSettings>(
      future: _settings,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ContentFeedback(
            message: I18n.of(context).translationLoadError,
            onRetry: _retry,
          );
        }
        if (snapshot.data case final settings?) {
          return _TranslationForm(
            settings,
            widget.target,
            _service,
            onShowCache: () =>
                showTranslationCache(context, widget.cacheService ?? _service),
          );
        }
        return const Center(child: CircularProgressIndicator());
      },
    ),
  );
}

class _TranslationForm extends StatefulWidget {
  const _TranslationForm(
    this.settings,
    this.target,
    this.service, {
    required this.onShowCache,
  });

  final TranslationSettings settings;
  final String? target;
  final TranslationService service;
  final VoidCallback onShowCache;

  @override
  State<_TranslationForm> createState() => _TranslationFormState();
}

class _TranslationFormState extends State<_TranslationForm> {
  late final _textKey = TextEditingController(text: widget.settings.textKey);
  late final _textAppId = TextEditingController(
    text: widget.settings.textAppId,
  );
  late final _imageAppId = TextEditingController(
    text: widget.settings.imageAppId,
  );
  late final _imageKey = TextEditingController(text: widget.settings.imageKey);
  late NovelTranslator _provider = widget.settings.novelProvider;
  late final _providerKeys = {
    for (final p in NovelTranslator.values.where(
      (p) => p != NovelTranslator.niuTrans,
    ))
      p: TextEditingController(text: widget.settings.providerKeys[p]),
  };
  late final _region = TextEditingController(text: widget.settings.azureRegion);
  late NiuTextApi _textApi = widget.settings.textApi;
  late bool _autoNovel = widget.settings.autoNovel;
  late bool _autoManga = widget.settings.autoManga;
  bool _saving = false;
  CancelToken? _test;
  String? _status;

  bool get _busy => _saving || _test != null;

  TranslationSettings get _current => TranslationSettings(
    novelProvider: _provider,
    providerKeys: {
      for (final entry in _providerKeys.entries)
        entry.key: entry.value.text.trim(),
    },
    azureRegion: _region.text.trim(),
    textKey: _textKey.text.trim(),
    textApi: _textApi,
    textAppId: _textApi == NiuTextApi.flash ? _textAppId.text.trim() : '',
    imageAppId: _imageAppId.text.trim(),
    imageKey: _imageKey.text.trim(),
    autoNovel: _autoNovel,
    autoManga: _autoManga,
  );

  @override
  void dispose() {
    _test?.cancel();
    _region.dispose();
    for (final controller in _providerKeys.values) {
      controller.dispose();
    }
    _textKey.dispose();
    _textAppId.dispose();
    _imageAppId.dispose();
    _imageKey.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final settings = _current;
    if ((_autoNovel ||
            settings.selectedTextKey.isNotEmpty ||
            (_provider == NovelTranslator.niuTrans &&
                _textApi == NiuTextApi.flash &&
                settings.textAppId.isNotEmpty)) &&
        !settings.configured(TranslationKind.novel)) {
      setState(() => _status = I18n.of(context).missingTextKeys);
      return;
    }
    if ((_autoManga ||
            settings.imageAppId.isNotEmpty ||
            settings.imageKey.isNotEmpty) &&
        !settings.configured(TranslationKind.manga)) {
      setState(() => _status = I18n.of(context).missingImageKeys);
      return;
    }
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      await settings.save();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _status = I18n.of(context).failedSaveKeys;
        });
      }
    }
  }

  Future<void> _clearCredentials() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(I18n.of(context).clearKeysTitle),
        content: Text(I18n.of(context).clearKeysHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(I18n.of(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(I18n.of(context).clearKeysConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      await const TranslationSettings().save();
      if (!mounted) return;
      for (final controller in _providerKeys.values) {
        controller.clear();
      }
      setState(() {
        _provider = NovelTranslator.niuTrans;
        _textApi = NiuTextApi.pro;
        _region.clear();
        _textKey.clear();
        _textAppId.clear();
        _imageAppId.clear();
        _imageKey.clear();
        _autoNovel = false;
        _autoManga = false;
        _saving = false;
        _status = I18n.of(context).keysRemoved;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _status = I18n.of(context).keysRemoveError;
        });
      }
    }
  }

  Future<void> _testText() async {
    final settings = _current;
    if (!settings.configured(TranslationKind.novel)) {
      setState(() => _status = I18n.of(context).missingTextKeys);
      return;
    }
    final token = CancelToken();
    final owner = widget.service.cacheOwner;
    final session = widget.service.session.value;
    setState(() {
      _test = token;
      _status = I18n.of(context).testingApi;
    });
    String status;
    try {
      final result = await widget.service.testText(settings, token);
      if (token.isCancelled) {
        status = I18n.of(context).testCanceled;
      } else if (widget.service.cacheOwner != owner ||
          widget.service.session.value != session) {
        status = I18n.of(context).testDiscarded;
      } else {
        // Only the fixed test sentence and the returned translation are shown;
        // credentials never enter a log or a status label.
        status = '${I18n.of(context).testSuccess} · $result';
      }
    } on DioException catch (_) {
      status = token.isCancelled
          ? I18n.of(context).testCanceled
          : I18n.of(context).testFailed;
    } on TranslationFailure catch (_) {
      status = token.isCancelled
          ? I18n.of(context).testCanceled
          : I18n.of(context).testProviderFailed;
    } catch (_) {
      status = token.isCancelled
          ? I18n.of(context).testCanceled
          : I18n.of(context).testFailed;
    }
    if (mounted) {
      setState(() {
        _test = null;
        _status = status;
      });
    }
  }

  void _cancelTest() {
    _test?.cancel('cancelled by user');
    if (mounted) setState(() => _status = I18n.of(context).testCanceled);
  }

  @override
  Widget build(BuildContext context) => SettingsList(
    target: widget.target,
    padding: const EdgeInsets.fromLTRB(
      Gallery.gutter,
      Gallery.gap,
      Gallery.gutter,
      Gallery.gutter * 2,
    ),
    children: [
      Text(I18n.of(context).translationNotice),
      const SizedBox(height: Gallery.gap),
      GallerySection(title: I18n.of(context).providerGroup),
      DropdownButtonFormField<NovelTranslator>(
        key: const ValueKey('novel-provider'),
        isExpanded: true,
        initialValue: _provider,
        decoration: InputDecoration(labelText: I18n.of(context).novelProvider),
        items: [
          for (final p in NovelTranslator.values)
            DropdownMenuItem(
              value: p,
              child: Text(
                p == NovelTranslator.niuTrans &&
                        Localizations.localeOf(context).languageCode != 'zh'
                    ? 'NiuTrans'
                    : p.label,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _busy
            ? null
            : (p) => setState(() {
                _provider = p!;
                _status = null;
              }),
      ),
      if (_provider == NovelTranslator.niuTrans)
        DropdownButtonFormField<NiuTextApi>(
          key: const ValueKey('textApi'),
          isExpanded: true,
          initialValue: _textApi,
          decoration: InputDecoration(labelText: I18n.of(context).novelApi),
          items: [
            DropdownMenuItem(
              value: NiuTextApi.pro,
              child: Text(I18n.of(context).apiPro),
            ),
            DropdownMenuItem(
              value: NiuTextApi.flash,
              child: Text(I18n.of(context).apiFlash),
            ),
            DropdownMenuItem(
              value: NiuTextApi.legacy,
              child: Text(I18n.of(context).apiLegacy),
            ),
          ],
          onChanged: _busy
              ? null
              : (api) => setState(() {
                  _textApi = api!;
                  _status = null;
                }),
        ),
      GallerySection(title: I18n.of(context).credentialsGroup),
      if (_provider == NovelTranslator.niuTrans) ...[
        if (_textApi == NiuTextApi.flash || widget.target == 'textAppId')
          _field(_textAppId, I18n.of(context).textAppId, target: 'textAppId'),
        _field(
          _textKey,
          I18n.of(context).textApiKey,
          secret: true,
          target: 'textKey',
        ),
      ] else
        _field(
          _providerKeys[_provider]!,
          '${_provider.label} API Key',
          secret: true,
          target: 'textKey',
        ),
      if (_provider == NovelTranslator.azure || widget.target == 'azure-region')
        _field(
          _region,
          I18n.of(context).azureRegionHint,
          target: 'azure-region',
        ),
      _field(_imageAppId, I18n.of(context).imageAppId, target: 'appId'),
      _field(
        _imageKey,
        I18n.of(context).imageKeyLabel,
        secret: true,
        target: 'imageKey',
      ),
      GallerySection(title: I18n.of(context).automaticGroup),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        key: const ValueKey('autoNovel'),
        title: Text(I18n.of(context).autoNovelTranslation),
        value: _autoNovel,
        onChanged: _busy ? null : (value) => setState(() => _autoNovel = value),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        key: const ValueKey('autoManga'),
        title: Text(I18n.of(context).autoMangaTranslation),
        value: _autoManga,
        onChanged: _busy ? null : (value) => setState(() => _autoManga = value),
      ),
      GallerySection(title: I18n.of(context).testGroup),
      TextButton.icon(
        key: const ValueKey('test'),
        onPressed: _saving ? null : (_test == null ? _testText : _cancelTest),
        icon: Icon(_test == null ? Icons.wifi_tethering : Icons.close),
        label: Text(
          _test == null
              ? I18n.of(context).testTextApi
              : I18n.of(context).stopTest,
        ),
      ),
      if (_status case final status?)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Gallery.gap),
            child: Text(status),
          ),
        ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(I18n.of(context).save),
      ),
      TextButton(
        key: const ValueKey('clear-credentials'),
        onPressed: _busy ? null : _clearCredentials,
        child: Text(I18n.of(context).removeCredentials),
      ),
      GallerySection(title: I18n.of(context).localCacheGroup),
      ListTile(
        key: const ValueKey('cache'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.storage_outlined),
        title: Text(I18n.of(context).viewCache),
        subtitle: Text(I18n.of(context).localCacheHint),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : widget.onShowCache,
      ),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool secret = false,
    String? target,
  }) => TextField(
    key: target == null ? null : ValueKey(target),
    controller: controller,
    enabled: !_busy,
    obscureText: secret,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
  );
}
