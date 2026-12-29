import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/account.dart' show AccountPersist;
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/models/novel_viewer_persist.dart';
import 'package:pixez/models/novel_web_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/history/novel_history_store.dart';
import 'package:pixez/page/novel/viewer/image_text.dart';
import 'package:pixez/page/novel/viewer/novel_paragraphs.dart';
import 'package:pixez/page/novel/viewer/novel_store.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/novel/viewer/paragraph_view.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/reading_shelf.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/translation/niutrans_client.dart' show NiuTransClient;
import 'package:pixez/translation/novel_progress.dart';
import 'package:pixez/translation/translation_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'personal_ui_test.dart' show work;

// Always miss, even on retry: only a reader checkpoint can save a batch.
class _DelayedCache extends Fake implements CacheManager {
  final first = Completer<void>();
  final second = Completer<void>();
  final reads = <String>[];
  final writes = <String>[];

  @override
  Future<Never> putFile(
    String url,
    Uint8List fileBytes, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) async {
    writes.add(key ?? url);
    throw StateError('Simulated unavailable cache');
  }

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    reads.add(key);
    if (reads.length == 1) await first.future;
    if (reads.length == 3) await second.future;
    return null;
  }
}

class _PaidClient extends Fake implements NiuTransClient {
  final sent = <String>[];

  @override
  Future<String> translateText(
    String text,
    String key,
    CancelToken token, {
    NiuTextApi api = NiuTextApi.pro,
    String appId = '',
  }) async {
    sent.add(text);
    return text.toUpperCase();
  }
}

class _User extends Fake implements AccountPersist {
  @override
  final String userId;
  _User([this.userId = 'test-novel']);
}

class _Accounts extends AccountStore {
  @override
  AccountState build() => AccountState(now: _User('testA'));
  void selectB() => state = AccountState(now: _User('testB'));
}

class _History extends NovelHistoryStore {
  final opened = <int>[];
  @override
  Future<void> insert(Novel novel) async {
    opened.add(novel.id);
  }
}

Map<String, dynamic> _web(int id) => {
  'id': '$id',
  'title': 'Book $id',
  'userId': '1',
  'coverUrl': '',
  'tags': [],
  'caption': '',
  'cdate': '',
  'rating': {'like': 1, 'bookmark': 1, 'view': 1},
  'text': List.generate(
    5000,
    (i) => 'line-$id-${i + 1} ${'日' * 32}',
  ).join('\n'),
};

class _Settings extends UserSetting {
  @override
  Future<void> setNovelFontsize(double v) => setNovelFontsizeWithoutSave(v);
}

class _Books extends NovelStore {
  _Books(this.saved, this.count, this.ready);
  final Future<void>? ready;
  final int count;

  @override
  Future<void> fetchOffset() async {
    position = saved[id];
  }

  final Map<int, NovelPosition> saved;

  @override
  Future<void> bookPosition(
    double offset, {
    int? row,
    double within = 0,
  }) async {
    saved[id] = NovelPosition(offset, row: row, within: within);
  }

  @override
  Future<void> fetch() async {
    await ready;
    if (!ref.mounted) return;
    position = saved[id];
    final text = List.generate(
      count,
      (i) => 'source-$id-${i + 1} ${'日' * 27}',
    ).join('\n');
    final book = Novel(
      id: id,
      title: 'Book $id',
      caption: '',
      restrict: 0,
      xRestrict: 0,
      isOriginal: false,
      imageUrls: ImageUrls(squareMedium: '', medium: '', large: ''),
      createDate: DateTime(2025),
      tags: [],
      pageCount: 1,
      textLength: text.length,
      user: User(
        id: 1,
        name: 'author',
        account: '',
        profileImageUrls: ProfileImageUrls(medium: ''),
        isFollowed: false,
      ),
      series: Series(),
      isBookmarked: false,
      totalBookmarks: 0,
      totalView: 1,
      visible: true,
      totalComments: 0,
      isMuted: false,
      isMypixivOnly: false,
      isXRestricted: false,
      NovelAIType: 0,
    );
    PrevNovel link(int n) => PrevNovel(
      id: n,
      viewable: true,
      contentOrder: '$n',
      title: 'Open $n',
      coverUrl: null,
    );
    final web =
        NovelWebResponse.fromJson({
            'id': '$id',
            'title': 'Book $id',
            'userId': '1',
            'coverUrl': '',
            'tags': [],
            'caption': '',
            'cdate': '',
            'rating': {'like': 1, 'bookmark': 1, 'view': 1},
            'text': text,
          })
          ..seriesNavigation = SeriesNavigation(
            nextNovel: link(id + 1),
            prevNovel: link(id - 1),
          );
    state = NovelState(
      novel: book,
      novelTextResponse: web,
      spans: await buildSpans(web),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
  });
  setUp(() async {
    await (await Prefer.getInstance()).clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
    await const TranslationSettings(textKey: 'fake').save();
  });

  testWidgets(
    'pixel fallback, jump 4000 rows, reverse scroll, reflow and reopen',
    (tester) async {
      var key = GlobalKey<ParagraphViewState>();
      var height = 50.0;
      var initial = const NovelPosition(525);
      late NovelPosition latest;
      Future<void> show() async {
        await tester.pumpWidget(
          MaterialApp(
            home: ParagraphView(
              key: key,
              count: 5000,
              initial: initial,
              builder: (_, i) =>
                  SizedBox(height: height, child: Text('line $i')),
              onProgress: (position, _, _) => latest = position,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show();
      expect(latest.row, 10);
      expect(latest.within, closeTo(.5, .01));
      key.currentState!.jump(4000, within: .5);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('line 4000')).dy, closeTo(-25, .01));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(latest.row, lessThan(4000));
      initial = latest;
      height = 96;
      await show();
      expect(latest.row, initial.row);
      expect(latest.within, closeTo(initial.within, .01));
      key = GlobalKey();
      await show();
      expect(
        tester.getTopLeft(find.text('line ${initial.row}')).dy,
        closeTo(-96 * initial.within, .1),
      );
    },
  );

  test('translation batches preserve images, whitespace and isolate exact content and configuration', () async {
    final image = NovelSpansData(NovelSpansType.uploadedImage, 'sample');
    final source = novelParagraphs([
      NovelSpansData(NovelSpansType.normal, 'abc\r\n\r\ndef'),
      image,
      NovelSpansData(NovelSpansType.normal, '𠮷' * 1700),
    ]);
    expect(source.length, 6);
    expect(source[1].text, '');
    expect(source[4].text.runes.length, 1600);
    var calls = 0;
    final translator = NovelTranslation((text, settings, token) async {
      calls++;
      return text.toUpperCase();
    });
    Future<void> run(TranslationSettings settings) async {
      final progress = <double>[];
      final result = await translator.run(
        source,
        settings,
        CancelToken(),
        (rows, fraction) => progress.add(fraction),
      );
      expect(result[3], same(image));
      expect(result[0].text, source[0].text.toUpperCase());
      expect(progress.last, 1);
      expect(progress.first, lessThan(progress[1]));
    }

    const config = TranslationSettings(textKey: 'fake');
    await run(config);
    await run(config);
    expect(calls, 3);
    source[0] = NovelSpansData(NovelSpansType.normal, 'changed');
    await run(config);
    expect(calls, 4);
    await run(const TranslationSettings(textKey: 'another'));
    expect(calls, 7);
    for (final region in ['a', 'b']) {
      await run(
        TranslationSettings(
          novelProvider: NovelTranslator.azure,
          providerKeys: const {NovelTranslator.azure: 'fake'},
          azureRegion: region,
        ),
      );
    }
    expect(calls, 13);
  });

  testWidgets(
    'reader settings, immersive back, footer, menu, shelf and reopening the current chapter',
    (tester) async {
      final saved = <int, NovelPosition>{};
      await _open(tester, saved);
      await _jump(tester, 120);
      expect(saved[1]!.row, 120);
      await tester.tap(find.byIcon(Icons.text_fields));
      await tester.pumpAndSettle();
      tester.widget<Slider>(find.byType(Slider).at(1)).onChanged!(27);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(saved[1]!.row, 120);
      expect(_line('source-1-120 '), findsOneWidget);
      await tester.tap(_line('source-1-120 '));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(saved[1]!.row, 120);
      await _jump(tester, 180);
      await tester.tap(find.text('Open 2').hitTestable());
      await tester.pumpAndSettle();
      expect(ReadingShelf('test-novel').read().first.id, 2);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open 3').hitTestable().last);
      await tester.pumpAndSettle();
      await _jump(tester, 62);
      expect(ReadingShelf('test-novel').read().first.id, 3);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('shelf'), findsOneWidget);
      await _open(tester, saved, id: 3);
      expect(_line('source-3-62 '), findsOneWidget);
      expect(saved[3]!.row, 62);
    },
  );

  testWidgets(
    'changing chapters cancels a delayed request and ignores its late result',
    (tester) async {
      final saved = <int, NovelPosition>{};
      final response = Completer<String>();
      late CancelToken pending;
      await _open(
        tester,
        saved,
        request: (text, settings, token) {
          pending = token;
          return response.future;
        },
      );
      await _jump(tester, 180);
      await tester.tap(find.byIcon(Icons.translate));
      await tester.pumpAndSettle();
      await tester.tap(find.text('翻译成简体中文'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Open 2').hitTestable());
      await tester.pumpAndSettle();
      expect(pending.isCancelled, isTrue);
      response.complete('obsolete result');
      await tester.pumpAndSettle();
      expect(_line('source-2-1 '), findsOneWidget);
      expect(find.textContaining('obsolete result'), findsNothing);
      expect(ReadingShelf('test-novel').read().first.id, 2);
    },
  );

  test(
    'a cancelled lookup owner does not hide the surviving request attempt',
    () async {
      final cache = _DelayedCache();
      final client = _PaidClient();
      final service = TranslationService(
        owner: () => 'fixture',
        textCache: cache,
        imageCache: cache,
        client: client,
      );
      const config = TranslationSettings(textKey: 'fake');
      final counts = <int>[];
      final first = NovelRequestToken()..onAttempt = (_) => fail('cancelled');
      final active = NovelRequestToken()..onAttempt = counts.add;
      final cancelled = expectLater(
        service.text('abc', config, first),
        throwsA(isA<DioException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cache.reads, hasLength(1));
      final waiting = service.text('abc', config, active);
      first.cancel();
      cache.first.complete();
      await cancelled;
      expect(await waiting, 'ABC');
      expect(client.sent, ['abc']);
      expect(counts, [3]);
      expect(cache.reads, hasLength(1));
    },
  );

  test(
    'only the permitted reader counts a shared request after the owner pauses',
    () async {
      final cache = _DelayedCache();
      final client = _PaidClient();
      final service = TranslationService(
        owner: () => 'fixture',
        textCache: cache,
        imageCache: cache,
        client: client,
      );
      const config = TranslationSettings(textKey: 'fake');
      final firstCounts = <int>[];
      final secondCounts = <int>[];
      final first = NovelRequestToken()..onAttempt = firstCounts.add;
      final second = NovelRequestToken()..onAttempt = secondCounts.add;
      var permitted = true;
      final owner = service.text(
        'abc',
        config,
        first,
        canRequest: () => permitted,
      );
      await Future<void>.delayed(Duration.zero);
      expect(cache.reads, hasLength(1));
      final peer = service.text('abc', config, second, canRequest: () => true);
      permitted = false;
      expect(client.sent, isEmpty);
      cache.first.complete();
      expect(await Future.wait([owner, peer]), ['ABC', 'ABC']);
      expect(first.isCancelled, isFalse);
      expect(second.isCancelled, isFalse);
      expect(cache.reads, hasLength(1));
      expect(client.sent, ['abc']);
      expect(
        [firstCounts, secondCounts],
        [
          <int>[],
          [3],
        ],
      );
    },
  );

  testWidgets(
    'offline partial toggles and single-batch resume never replay a success',
    (tester) async {
      final calls = <String>[];
      await _open(
        tester,
        {},
        request: (text, settings, token) async {
          calls.add(text);
          (token as NovelRequestToken).onAttempt!(text.runes.length);
          if (calls.length == 2) throw const TranslationFailure('offline');
          return text.toUpperCase();
        },
      );
      await _translationAction(tester, '翻译成简体中文');
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(_line('SOURCE-1-1 '), findsOneWidget);
      await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuButton));
      await tester.pumpAndSettle();
      expect(find.textContaining('本章已译 1/'), findsOneWidget);
      expect(find.textContaining('尝试请求 2 次'), findsOneWidget);
      expect(find.textContaining('超时也可能已扣费'), findsOneWidget);
      await tester.tap(find.text('查看原文'));
      await tester.pumpAndSettle();
      expect(_line('source-1-1 '), findsOneWidget);
      await _translationAction(tester, '查看译文');
      expect(_line('SOURCE-1-1 '), findsOneWidget);
      expect(calls, hasLength(2));
      await _translationAction(tester, '仅续译一批');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      expect(calls, [calls.first, calls[1], calls[1]]);
      expect(find.byIcon(Icons.pause_circle_outline), findsOneWidget);
      await _translationAction(tester, '继续翻译');
      await tester.pumpAndSettle();
      expect(calls.length, greaterThan(3));
      expect(calls.where((c) => c == calls.first), hasLength(1));
      expect(calls.where((c) => c == calls[1]), hasLength(2));
    },
  );

  testWidgets(
    'live batches, failed retry, cancellation with late replies and original toggle preserve the visible row',
    (tester) async {
      final saved = <int, NovelPosition>{};
      final calls = <String>[];
      final replies = <Completer<String>>[];
      final tokens = <CancelToken>[];
      await _open(
        tester,
        saved,
        request: (text, settings, token) {
          calls.add(text);
          tokens.add(token);
          replies.add(Completer<String>());
          return replies.last.future;
        },
      );
      await _jump(tester, 17);
      tester
          .state<ParagraphViewState>(find.byType(ParagraphView))
          .jump(17, within: .37);
      await tester.pumpAndSettle();
      await _translationAction(tester, '翻译成简体中文');
      expect(calls, hasLength(1));
      String result(int i) =>
          calls[i].replaceAll('source', 'translated').replaceAll('日', '中文');
      replies.first.complete(result(0));
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(_line('translated-1-17 '), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d+%$')), findsOneWidget);
      expect(saved[1]!.row, 17);
      expect(saved[1]!.within, closeTo(.37, .01));
      replies[1].completeError(const TranslationFailure('offline'));
      await tester.pumpAndSettle();
      expect(_line('translated-1-17 '), findsOneWidget);
      await _translationAction(tester, '继续翻译');
      expect(calls, [calls.first, calls[1], calls[1]]);
      await _translationAction(tester, '取消翻译');
      expect(tokens[2].isCancelled, isTrue);
      replies[2].complete('late');
      await tester.pumpAndSettle();
      expect(_line('source-1-17 '), findsOneWidget);
      expect(calls, hasLength(3));
      await _translationAction(tester, '翻译成简体中文');
      expect(calls[3], calls[1]);
      for (var i = 3; i < replies.length && i < 12; i++) {
        replies[i].complete(result(i));
        await tester.pumpAndSettle();
      }
      expect(calls.where((c) => c == calls.first), hasLength(1));
      expect(_line('translated-1-17 '), findsOneWidget);
      await _translationAction(tester, '查看原文');
      await tester.pumpAndSettle();
      expect(_line('source-1-17 '), findsOneWidget);
      await _translationAction(tester, '查看译文');
      await tester.pumpAndSettle();
      expect(_line('translated-1-17 '), findsOneWidget);
      expect(saved[1]!.row, 17);
      expect(saved[1]!.within, closeTo(.37, .01));
    },
  );
  for (final failed in [false, true]) {
    testWidgets(
      '5000 rows: reflow, one in-flight next text, no speculative translation, failed=$failed',
      (tester) async {
        final saved = <int, NovelPosition>{
              2: const NovelPosition(0, row: 3100, within: .61),
            },
            history = _History(),
            requests = <String>[],
            gate = Completer<void>();
        final old = apiClient.httpClient;
        addTearDown(() => apiClient.httpClient = old);
        apiClient.httpClient = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (r, h) async {
                requests.add(r.path);
                if (r.path.contains('webview')) {
                  await gate.future;
                  if (failed && requests.length == 1) {
                    h.reject(
                      DioException(
                        requestOptions: r,
                        type: DioExceptionType.connectionError,
                      ),
                    );
                    return;
                  }
                  h.resolve(
                    Response(
                      requestOptions: r,
                      data:
                          '<script>var data={novel:${jsonEncode(_web(2))}}</script>',
                    ),
                  );
                } else {
                  h.resolve(
                    Response(
                      requestOptions: r,
                      data: {'novel': work(2, 'Book 2', type: 'novel')},
                    ),
                  );
                }
              },
            ),
          );
        var translations = 0;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(420, 800);
        addTearDown(tester.view.reset);
        await _open(
          tester,
          saved,
          count: 5000,
          history: history,
          request: (text, settings, token) async {
            translations++;
            return text;
          },
        );
        await _togglePreload(tester);
        void jump(int n) => tester
            .state<ParagraphViewState>(find.byType(ParagraphView))
            .jump(n, within: .4);
        jump(3500);
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        await tester.tap(find.byIcon(Icons.text_fields));
        await tester.pumpAndSettle();
        for (final (i, v) in [(1, 30.0), (2, 2.4), (3, 40.0), (1, 20.0)]) {
          tester.widget<Slider>(find.byType(Slider).at(i)).onChanged!(v);
          await tester.pump();
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(saved[1]!.row, 3500);
        expect(saved[1]!.within, closeTo(.4, .01));
        tester.view.physicalSize = const Size(850, 410);
        await tester.pumpAndSettle();
        expect(saved[1]!.row, 3500);
        expect(saved[1]!.within, closeTo(.4, .01));
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(saved[1]!.row, 3500);
        expect(saved[1]!.within, closeTo(.4, .01));
        jump(4500);
        await tester.pumpAndSettle();
        jump(5000);
        await tester.pumpAndSettle();
        expect(requests, ['/webview/v2/novel']);
        expect(history.opened, isEmpty);
        expect(translations, 0);
        await tester.tap(find.text('Open 2').hitTestable());
        await tester.pump();
        gate.complete();
        for (var i = 0; i < 80 && history.opened.isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pump();
        expect(requests, [
          '/webview/v2/novel',
          if (failed) '/webview/v2/novel',
          '/v2/novel/detail',
        ]);
        expect(history.opened, [2]);
        expect(translations, 0);
        expect(find.text('Book 2'), findsWidgets);
        await tester.tap(find.byType(ParagraphView));
        await tester.pumpAndSettle();
        expect(find.byType(ParagraphView), findsOneWidget);
        expect(requests.length, failed ? 3 : 2);
        expect(history.opened, [2]);
        expect(_line('line-2-3100 '), findsOneWidget);
        expect(saved[2]!.row, 3100);
        expect(saved[2]!.within, closeTo(.61, .01));
      },
    );
  }
  testWidgets(
    'delayed heights keep row and fraction through rapid frames and reopening',
    (tester) async {
      final height = ValueNotifier<double>(80);
      addTearDown(height.dispose);
      var latest = const NovelPosition(0, row: 4300, within: .375);
      Future<void> open() => tester.pumpWidget(
        MaterialApp(
          home: ParagraphView(
            key: UniqueKey(),
            count: 5000,
            initial: latest,
            builder: (_, i) => ValueListenableBuilder<double>(
              valueListenable: height,
              builder: (_, h, _) => SizedBox(height: h, child: Text('row $i')),
            ),
            onProgress: (value, _, _) {
              latest = value;
              expect(value.row, 4300);
              expect(value.within, closeTo(.375, .001));
            },
          ),
        ),
      );
      await open();
      await tester.pumpAndSettle();
      for (final h in [120, 400, 240, 360, 100, 180]) {
        height.value = h.toDouble();
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('row 4300')).dy, closeTo(-67.5, .1));
      await open();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('row 4300')).dy, closeTo(-67.5, .1));
    },
  );

  testWidgets(
    'switch off, account change, route exit cancel delayed bodies and translations',
    (tester) async {
      final old = apiClient.httpClient;
      final gates = <Completer<void>>[], tokens = <CancelToken>[];
      final translation = Completer<String>();
      final billed = <CancelToken>[];
      final history = _History(),
          accounts = _Accounts(),
          saved = <int, NovelPosition>{};
      addTearDown(() => apiClient.httpClient = old);
      apiClient.httpClient = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (r, h) async {
              expect(r.path, '/webview/v2/novel');
              expect(r.queryParameters['id'], 2);
              tokens.add(r.cancelToken!);
              final gate = Completer<void>();
              gates.add(gate);
              await gate.future;
              h.resolve(
                Response(
                  requestOptions: r,
                  data:
                      '<script>var data={novel:${jsonEncode(_web(2))}}</script>',
                ),
              );
            },
          ),
        );
      await _open(
        tester,
        saved,
        accounts: accounts,
        history: history,
        request: (text, settings, token) {
          billed.add(token);
          return translation.future;
        },
      );
      await _jump(tester, 180);
      expect(tokens, isEmpty);
      await _togglePreload(tester);
      expect(tokens, hasLength(1));
      await _togglePreload(tester);
      expect(tokens.first.isCancelled, isTrue);
      gates.first.complete();
      await tester.pumpAndSettle();
      await _togglePreload(tester);
      expect(tokens, hasLength(2));
      await tester.tap(find.byIcon(Icons.translate));
      await tester.pumpAndSettle();
      await tester.tap(find.text('翻译成简体中文'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(billed, hasLength(1));
      saved.clear();
      accounts.selectB();
      expect(tokens[1].isCancelled, isTrue);
      expect(billed.single.isCancelled, isTrue);
      gates[1].complete();
      translation.complete('obsolete');
      await tester.pumpAndSettle();
      expect(saved[1]!.row, 0);
      expect(ReadingShelf('testB').read().single.id, 1);
      expect(find.textContaining('obsolete'), findsNothing);
      await _jump(tester, 180);
      expect(tokens, hasLength(3));
      await tester.tap(find.text('Open 2').hitTestable());
      await tester.pump();
      // The speculative request was transferred to the new chapter. Closing
      // it must not turn a cancelled preview into a new fallback request.
      expect(tokens.last.isCancelled, isFalse);
      await tester.binding.handlePopRoute();
      expect(tokens.last.isCancelled, isTrue);
      gates.last.complete();
      await tester.pumpAndSettle();
      expect(find.text('shelf'), findsOneWidget);
      expect(history.opened, isEmpty);
      expect(saved.containsKey(2), isFalse);
      expect(billed, hasLength(1));
      expect(tokens, hasLength(3));
    },
  );

  testWidgets(
    'settings retry after account switch still requires manual translation',
    (tester) async {
      final accounts = _Accounts();
      var requests = 0;
      await _open(
        tester,
        {},
        accounts: accounts,
        count: 2,
        request: (text, settings, token) async {
          requests++;
          return text.toUpperCase();
        },
      );
      FlutterSecureStorage.setMockInitialValues({
        'niutrans_credentials_v1': '{',
      });
      accounts.selectB();
      await tester.pumpAndSettle();
      await const TranslationSettings(textKey: 'fake', autoNovel: true).save();
      await _translationAction(tester, '重试读取设置');
      await tester.pumpAndSettle();
      expect(requests, 0);
      await _translationAction(tester, '翻译成简体中文');
      await tester.pumpAndSettle();
      expect(requests, 1);
    },
  );

  testWidgets(
    'automatic translation does not start when a delayed chapter arrives after resume',
    (tester) async {
      await const TranslationSettings(textKey: 'fake', autoNovel: true).save();
      final ready = Completer<void>();
      var calls = 0;
      await _open(
        tester,
        {},
        ready: ready.future,
        request: (text, settings, token) async {
          calls++;
          return text.toUpperCase();
        },
      );
      for (var i = 0; i < 2; i++) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      ready.complete();
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(_line('source-1-1 '), findsOneWidget);
      await tester.tap(find.byIcon(Icons.translate));
      await tester.pumpAndSettle();
      await tester.tap(find.text('翻译成简体中文'));
      await tester.pumpAndSettle();
      expect(calls, 5);
      expect(_line('SOURCE-1-1 '), findsOneWidget);
    },
  );

  testWidgets(
    'shared miss rejects cancelled and stale readers before billing',
    (tester) async {
      final cache = _DelayedCache();
      final client = _PaidClient();
      final service = TranslationService(
        owner: () => 'testA',
        textCache: cache,
        imageCache: cache,
        client: client,
      );
      const settings = TranslationSettings(textKey: 'fake');
      final token = CancelToken();
      final cancelled = expectLater(
        service.text('same', settings, token),
        throwsA(isA<DioException>()),
      );
      var active = true;
      final paused = expectLater(
        service.text('same', settings, CancelToken(), canRequest: () => active),
        throwsA(isA<TranslationFailure>()),
      );
      await tester.pump();
      expect(cache.reads, hasLength(1));
      active = false;
      token.cancel();
      cache.first.complete();
      await tester.pump();
      await Future.wait([cancelled, paused]);
      expect(client.sent, isEmpty);
      expect(cache.writes, isEmpty);
    },
  );

  testWidgets('switch during cache lookup isolates the new reader and write', (
    tester,
  ) async {
    var owner = 'testA';
    final cache = _DelayedCache();
    final client = _PaidClient();
    final service = TranslationService(
      owner: () => owner,
      textCache: cache,
      imageCache: cache,
      client: client,
    );
    Future<String> read() => service.text(
      'same',
      const TranslationSettings(textKey: 'fake'),
      CancelToken(),
    );
    final old = expectLater(read(), throwsA(isA<TranslationFailure>()));
    await tester.pump();
    expect(cache.reads, hasLength(1));
    owner = 'testB';
    final current = read();
    await tester.pump();
    expect(await current, 'SAME');
    cache.first.complete();
    await tester.pump();
    await old;
    expect(client.sent, ['same']);
    expect(cache.reads, hasLength(2));
    expect(cache.reads.first, isNot(cache.reads.last));
    expect(cache.writes, [cache.reads.last]);
  });

  testWidgets(
    'cache misses spanning repeated resume require explicit retry, then continue without rebilling',
    (tester) async {
      final cache = _DelayedCache();
      final client = _PaidClient();
      final service = TranslationService(
        owner: () => 'test-novel',
        textCache: cache,
        imageCache: cache,
        client: client,
        canRequest: () =>
            tester.binding.lifecycleState == AppLifecycleState.resumed,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _open(tester, {}, count: 70, request: service.text);

      Future<void> resumeTwiceThenMiss(Completer<void> gate) async {
        for (var i = 0; i < 2; i++) {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
        }
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.byTooltip('翻译已暂停，请手动继续'), findsOneWidget);
      }

      await _translationAction(tester, '翻译成简体中文');
      expect(cache.reads, hasLength(1));
      await resumeTwiceThenMiss(cache.first);
      expect(client.sent, isEmpty);
      await _translationAction(tester, '重试翻译');
      expect(client.sent, hasLength(1));
      expect(cache.reads, hasLength(3));
      expect(cache.reads[1], cache.reads.first);
      await resumeTwiceThenMiss(cache.second);
      expect(client.sent, hasLength(1));
      expect(_line('SOURCE-1-1 '), findsOneWidget);
      await _translationAction(tester, '继续翻译');
      await tester.pumpAndSettle();
      expect(client.sent, hasLength(2));
      expect(client.sent.first, startsWith('source-1-1 '));
      expect(client.sent.last, contains('source-1-70 '));
      expect(cache.reads, hasLength(4));
      expect(cache.reads[2], cache.reads.last);
      expect(cache.reads[2], isNot(cache.reads.first));
      expect(cache.writes, [cache.reads.first, cache.reads.last]);
      print('Mock reader calls: resume 0, retry 1, resume 1, continue 2');
    },
  );

  for (final automatic in [true, false]) {
    testWidgets(
      'pause checkpoints sent batch, retry after failure, no resume charges, auto=$automatic',
      (tester) async {
        await TranslationSettings(textKey: 'fake', autoNovel: automatic).save();
        final calls = <String>[],
            replies = <Completer<String>>[],
            tokens = <CancelToken>[];
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _open(
          tester,
          {},
          count: 5000,
          ready: automatic ? Future<void>.value() : null,
          request: (text, settings, token) {
            calls.add(text);
            tokens.add(token);
            replies.add(Completer<String>());
            return replies.last.future;
          },
        );
        void pause() {
          for (final s in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(s);
          }
        }

        void resume() {
          for (final s in [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(s);
          }
        }

        if (!automatic) await _translationAction(tester, '翻译成简体中文');
        expect(calls.length, 1);
        pause();
        if (automatic) {
          replies.first.complete(calls.first.toUpperCase());
          await tester.pump();
        }
        resume();
        pause();
        resume();
        if (!automatic) replies.first.complete(calls.first.toUpperCase());
        await tester.pumpAndSettle();
        expect(_line('SOURCE-1-1 '), findsOneWidget);
        pause();
        resume();
        await tester.pumpAndSettle();
        expect(calls.length, 1);
        await _translationAction(tester, '继续翻译');
        expect(calls.length, 2);
        expect(calls.first, isNot(calls.last));
        replies[1].completeError(const TranslationFailure('offline'));
        await tester.pumpAndSettle();
        pause();
        resume();
        await tester.pumpAndSettle();
        expect(calls.length, 2);
        expect(_line('SOURCE-1-1 '), findsOneWidget);
        await _translationAction(tester, '继续翻译');
        expect(calls, [calls.first, calls[1], calls[1]]);
        await _translationAction(tester, '取消翻译');
        expect(tokens.last.isCancelled, true);
        replies.last.complete('late');
        pause();
        resume();
        await tester.pumpAndSettle();
        expect(calls.length, 3);
      },
    );
  }
}

Future<void> _translationAction(WidgetTester tester, String label) async {
  await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuButton));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text(label));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _togglePreload(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.text_fields));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Preload next chapter'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Preload next chapter'));
  await tester.pumpAndSettle();
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Finder _line(String prefix) => find.byWidgetPredicate(
  (w) => w is Text && (w.textSpan?.toPlainText().startsWith(prefix) ?? false),
);

Future<void> _jump(WidgetTester tester, int row) async {
  await tester.tap(find.byIcon(Icons.text_fields));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('/180'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), '$row');
  await tester.testTextInput.receiveAction(TextInputAction.go);
  await tester.pumpAndSettle();
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  Map<int, NovelPosition> saved, {
  int id = 1,
  TranslateBatch? request,
  int count = 180,
  Future<void>? ready,
  _Accounts? accounts,
  _History? history,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        if (accounts == null)
          accountStoreProvider.overrideWithValue(AccountState(now: _User()))
        else
          accountStoreProvider.overrideWith(() => accounts),
        if (history != null)
          novelHistoryStoreProvider.overrideWith(() => history),
        userSettingProvider.overrideWith(_Settings.new),
        novelTranslationProvider.overrideWithValue(request),
        for (final n in [1, 2, 3])
          novelStoreProvider(
            n,
            null,
          ).overrideWith(() => _Books(saved, count, ready)),
      ],
      child: MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => NovelViewerPage(id: id),
                ),
              ),
              child: const Text('shelf'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('shelf'));
  if (ready != null) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  } else {
    await tester.pumpAndSettle();
  }
}
