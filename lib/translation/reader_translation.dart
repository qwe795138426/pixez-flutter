import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import 'translation_service.dart';

final _simplified = RegExp(
  '[这们来时说个么为还没过对开头见听会点发从让当进样经长问门间给东书读写话爱欢吗边车两觉无风气声现应该实动场别带转脸体亲学岁连变离刚认简汉语译页与总远处国难种将结却终买轻梦忆云尽请关]',
);
final _traditional = RegExp(
  '[這們來時說個麼為還沒過對開頭見聽會點發後從讓當進樣經長問門間給東書讀寫話愛歡嗎邊車兩覺無風氣聲現應該實動場別帶轉臉體親學歲連變離剛認簡漢語譯頁與裡總遠處國難種將結卻終買輕夢憶雲盡請關]',
);

bool isSimplifiedNovel(Iterable<String> paragraphs) {
  final sample = StringBuffer();
  for (final text in paragraphs) {
    final remaining = 4096 - sample.length;
    if (remaining == 0) break;
    sample.write(
      text.length <= remaining ? text : text.substring(0, remaining),
    );
  }
  final text = sample.toString();
  final han = RegExp(r'[一-鿿]').allMatches(text).length;
  final other = RegExp(r'[A-Za-zぁ-ヿ가-힣а-яА-Я]').allMatches(text).length;
  if (han == 0 || other * 5 > han) return false;
  // Common Han words alone cannot distinguish Simplified from Traditional.
  // Repeating the same ambiguous character is not independent evidence.
  int distinct(RegExp pattern) =>
      pattern.allMatches(text).map((m) => m[0]).toSet().length;
  final simplified = distinct(_simplified);
  final traditional = distinct(_traditional);
  if (simplified >= 2 && simplified > traditional * 3) return true;
  if (simplified != 1 || traditional != 0 || han < 6) return false;
  return distinct(RegExp('[的了你她他在我不很是就也都把被和要]')) >= 2;
}

bool hasSimplifiedLabel(String text) => RegExp(
  r'简中|简体|簡中|簡体字|簡體中文|简字版|zh[-_]?(?:cn|hans)\b',
  caseSensitive: false,
).hasMatch(text);

/// Binds one translation request to the current chapter or page.
class ReaderTranslation<T> extends ChangeNotifier {
  ReaderTranslation(
    this.kind,
    this._translate, {
    this.available,
    this.skipAutomatic,
  });

  final TranslationKind kind;
  final Future<T> Function(TranslationSettings, CancelToken) _translate;
  final bool Function()? available;
  final bool Function()? skipAutomatic;
  bool _manual = false;
  TranslationSettings settings = const TranslationSettings();
  bool _automatic = false;
  bool enabled = false;
  bool busy = false;
  T? _translated;
  T? get result => enabled ? _translated : null;
  bool get hasTranslation => _translated != null;
  String? error;
  bool _disposed = false;
  CancelToken? _token;
  Timer? _debounce;

  bool _allowAutomatic = true;
  int _initialization = 0;

  Future<void> initialize({
    bool? allowAutomatic,
    bool Function()? stillCurrent,
  }) async {
    // A settings retry belongs to the same reader, not a new automatic opt-in.
    if (allowAutomatic != null) _allowAutomatic = allowAutomatic;
    final generation = ++_initialization;
    bool current() =>
        !_disposed &&
        generation == _initialization &&
        (stillCurrent?.call() ?? true);
    try {
      final loaded = await TranslationSettings.load();
      if (!current()) return;
      settings = loaded;
      error = null;
      _manual = false;
      enabled = _automatic = _allowAutomatic && loaded.automatic(kind);
      reload();
    } catch (_) {
      if (!current()) return;
      error = '无法读取翻译设置，请在应用设置中检查';
      notifyListeners();
    }
  }

  void suppressAutomatic() => _allowAutomatic = false;

  // A lifecycle pause is not a manual opt-out. Cancel only work that has
  // not reached the image client. Resume alone never triggers a reload.
  void pausePendingImage() {
    final token = _token;
    if (!busy || token is! MangaRequestToken || token.submitted) return;
    _invalidate();
    enabled = busy = false;
    notifyListeners();
  }

  void resetSession() {
    _initialization++;
    error = null;
    _allowAutomatic = _automatic = enabled = _manual = false;
    reload();
  }

  void publish(CancelToken token, T value) {
    if (_token != token || token.isCancelled) return;
    _translated = value;
    notifyListeners();
  }

  void toggle() {
    _manual = true;
    enabled = !enabled;
    if (busy || error != null) {
      _invalidate();
      busy = false;
      error = null;
      _translated = null;
      notifyListeners();
      return;
    }
    if (_translated != null) {
      notifyListeners();
      return;
    }
    reload();
  }

  void reload({Duration delay = Duration.zero}) => _reload(delay: delay);

  void _retry() {
    if (busy || error == null) return;
    _reload(keepTranslation: true);
  }

  void _reload({Duration delay = Duration.zero, bool keepTranslation = false}) {
    _invalidate();
    // Only an explicit retry keeps the last batch visible until publication.
    if (!keepTranslation) _translated = null;
    // Body arrival must not dismiss a failed settings read.
    if (settings.configured(kind)) error = null;
    if (!_manual && _automatic) enabled = !(skipAutomatic?.call() ?? false);
    busy = enabled && (available?.call() ?? true);
    if (!busy && kind == TranslationKind.manga) enabled = false;
    if (busy) {
      final token = _token = kind == TranslationKind.manga
          ? MangaRequestToken()
          : CancelToken();
      _debounce = Timer(delay, () => _run(token));
    }
    notifyListeners();
  }

  Future<void> _run(CancelToken token) async {
    try {
      final value = await _translate(settings, token);
      if (_token != token) return;
      _translated = value;
    } catch (failure) {
      if (_token != token) return;
      error = failure is TranslationFailure ? failure.message : '翻译未完成，请稍后重试';
    }
    busy = false;
    notifyListeners();
  }

  void _invalidate() {
    _debounce?.cancel();
    final previous = _token;
    _token = null;
    previous?.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidate();
    super.dispose();
  }
}

enum _Action { toggle, cancel, retry, reloadSettings }

class TranslationMenu<T> extends StatelessWidget {
  const TranslationMenu({
    super.key,
    required this.state,
    this.color,
    this.progress,
  });
  final ValueNotifier<double>? progress;

  final ReaderTranslation<T> state;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final error = state.error;
    return PopupMenuButton<(_Action, CancelToken?)>(
      tooltip: error ?? (state.busy ? '正在翻译' : '阅读翻译'),
      icon: state.busy
          ? progress == null
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : ValueListenableBuilder<double>(
                    valueListenable: progress!,
                    builder: (context, value, _) => value <= 0
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : FittedBox(
                            child: Text(
                              '${(100 * value).floor()}%',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                  )
          : Icon(
              error != null ? Icons.error_outline : Icons.translate,
              color: color,
            ),
      itemBuilder: (_) {
        final error = state.error;
        final configured = state.settings.configured(state.kind);
        final token = state._token;
        return [
          if (configured)
            PopupMenuItem(
              value: (state.busy ? _Action.cancel : _Action.toggle, token),
              child: Text(
                state.busy
                    ? '取消翻译'
                    : state.enabled
                    ? '查看原文'
                    : state.hasTranslation
                    ? '查看译文'
                    : '翻译成简体中文',
              ),
            )
          else if (error == null)
            const PopupMenuItem(
              enabled: false,
              child: Text('请先在「设置 → 阅读翻译」填写凭据'),
            ),
          if (error != null)
            PopupMenuItem<(_Action, CancelToken?)>(
              enabled: false,
              child: Text(error),
            ),
          if (error != null && !configured)
            PopupMenuItem(
              value: (_Action.reloadSettings, token),
              child: const Text('重试读取设置'),
            ),
          if (error != null && configured)
            PopupMenuItem(
              value: (_Action.retry, token),
              child: Text(state.hasTranslation ? '继续翻译' : '重试翻译'),
            ),
        ];
      },
      onSelected: (selection) {
        final (action, token) = selection;
        // A popup can outlive both its request and the reader's session.
        if (state._disposed || state._token != token) return;
        switch (action) {
          case _Action.toggle:
            state.toggle();
          case _Action.cancel:
            if (state.busy) state.toggle();
          case _Action.reloadSettings:
            state.initialize();
          case _Action.retry:
            state._retry();
        }
      },
    );
  }
}
