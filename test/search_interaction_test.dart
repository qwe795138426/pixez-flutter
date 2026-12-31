import 'dart:async';
import 'dart:convert';

import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide SearchBar;
import 'package:pixez/er/prefer.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/search/novel_result_page.dart';
import 'package:pixez/page/novel/search/novel_search_page.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/search/search_bar.dart';
import 'package:pixez/page/search/search_page.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';
import 'package:pixez/page/search/suggest/suggestion_store.dart';
import 'package:pixez/page/search/search_scope.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/tag_history_store.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

class _History extends TagHistoryStore {
  @override
  TagHistoryState build() => TagHistoryState(
    tags: [
      TagsPersist(name: 'recent art', translatedName: ''),
      TagsPersist(name: 'recent novel', translatedName: '')..type = 1,
    ],
  );

  final writes = <(String, int?)>[];
  bool get novelPinned => state.tags.last.pinned;
  @override
  Future<void> setPinned(TagsPersist tag, bool pinned) async {
    tag.pinned = pinned;
    state = state.copyWith(tags: [...state.tags]);
  }

  @override
  Future<void> rename(TagsPersist tag, String value) async {
    tag.name = value.trim();
    state = state.copyWith(tags: [...state.tags]);
  }

  @override
  Future<void> fetch() async {}

  @override
  Future<void> insert(TagsPersist tag, {int? type}) async {
    writes.add((tag.name, type));
  }
}

class _SuggestionAccounts extends AccountStore {
  @override
  AccountState build() => AccountState(now: P18Account()..userId = 'A');

  String? get owner => state.now?.userId;
  void switchTo(String? id) => state = AccountState(
    now: id == null ? null : (P18Account()..userId = id),
  );
}

class _SuggestionRequest {
  _SuggestionRequest(this.owner, this.options, this.handler);
  final String? owner;
  final RequestOptions options;
  final RequestInterceptorHandler handler;
  String get word => options.queryParameters['word'] as String;

  void succeed(String? tag) => handler.resolve(
    Response(
      requestOptions: options,
      data: {
        'tags': [
          if (tag != null) {'name': tag},
        ],
      },
    ),
  );

  void fail() => handler.reject(DioException(requestOptions: options));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(P18Fixtures.initialize);

  late _History history;
  late List<RequestOptions> searches;
  late List<String> suggestions;
  late Completer<void> pending;
  late String delayedWord;
  setUp(() {
    SearchScope.artwork.select();
    history = _History();
    searches = [];
    suggestions = [];
    pending = Completer<void>();
    delayedWord = 'slow';
    final original = apiClient.httpClient;
    addTearDown(() => apiClient.httpClient = original);
    apiClient.httpClient = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            final word = request.queryParameters['word'];
            if (request.path.contains('autocomplete')) {
              suggestions.add(word);
              if (word == delayedWord) await pending.future;
              if (word == 'fail' &&
                  suggestions.where((s) => s == 'fail').length == 1) {
                handler.reject(DioException(requestOptions: request));
                return;
              }
            } else if (request.path.contains('/search/')) {
              searches.add(request);
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'tags': [
                    if (word != 'empty') ...[
                      {'name': '${word}One', 'translated_name': 'First'},
                      {'name': '${word}Two'},
                    ],
                  ],
                  'trend_tags': [],
                  'illusts': [],
                  'novels': [],
                  'user_previews': [],
                },
              ),
            );
          },
        ),
      );
  });

  Future<void> pumpPage(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [tagHistoryStoreProvider.overrideWith(() => history)],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: const [AppLocalizations.delegate],
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'direct search entry restores scoped history without submitting',
    (tester) async {
      await pumpPage(tester, const SearchSuggestionPage());
      expect(find.text('recent art'), findsOneWidget);
      SearchScope.novel.select();
      await tester.pumpAndSettle();
      expect(find.text('recent art'), findsNothing);
      await tester.tap(find.text('recent novel'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'recent novel ',
      );
      expect(history.writes, isEmpty);
      expect(searches, isEmpty);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('recent novel'), findsOneWidget);
    },
  );

  Future<void> open(WidgetTester tester, [SearchScope? scope]) async {
    await pumpPage(
      tester,
      scope == null
          ? const Scaffold(body: SearchPage())
          : ResultPage(word: 'old', scope: scope),
    );
    if (scope == null) {
      await tester.tap(find.byType(SearchBar));
    } else {
      expect(searches.single.queryParameters['word'], 'old');
      expect(history.writes.single, ('old', scope.index));
      history.writes.clear();
      searches.clear();
      await tester.tap(find.byType(ResultQueryButton));
    }
    await tester.pumpAndSettle();
  }

  final field = find.byType(TextField);
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  void checkDraft(WidgetTester tester, String text, {int? caret}) {
    final input = tester.widget<TextField>(field);
    expect(input.controller!.text, text);
    expect(
      input.controller!.selection,
      TextSelection.collapsed(offset: caret ?? text.length),
    );
    expect(input.focusNode!.hasFocus, isTrue);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.showCursor, isTrue);
    expect(searches, isEmpty);
    expect(history.writes, isEmpty);
  }

  group('SuggestionStore session', () {
    late _SuggestionAccounts accounts;
    late List<_SuggestionRequest> requests;
    late ProviderContainer container;
    late SuggestionStore store;

    setUp(() {
      accounts = _SuggestionAccounts();
      requests = [];
      apiClient.httpClient = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(
                _SuggestionRequest(accounts.owner, options, handler),
              );
            },
          ),
        );
    });

    tearDown(() {
      expect(
        requests.map((r) => r.options.path),
        everyElement(contains('/search/autocomplete')),
      );
    });

    Future<void> mount(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [accountStoreProvider.overrideWith(() => accounts)],
          child: Consumer(
            builder: (context, ref, _) {
              ref.watch(suggestionStoreProvider);
              return const SizedBox();
            },
          ),
        ),
      );
      container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
      );
      store = container.read(suggestionStoreProvider.notifier);
    }

    AutoWords? visible() => container.read(suggestionStoreProvider).autoWords;

    Future<void> load(WidgetTester tester, String word) async {
      final count = requests.length;
      final task = store.fetch(word);
      await tester.pump(Duration.zero);
      expect(requests, hasLength(count + 1));
      requests.last.succeed(word);
      await tester.pump(Duration.zero);
      await task;
    }

    testWidgets('coalesces in flight across clear and returning to a word', (
      tester,
    ) async {
      await mount(tester);
      final first = store.fetch('cat');
      final repeated = store.fetch('cat');
      await tester.pump(Duration.zero);
      expect(requests.map((r) => (r.owner, r.word)), [('A', 'cat')]);
      store.clear();
      await load(tester, 'dog');
      expect(visible()!.tags.single.name, 'dog');
      store.clear();
      final returned = store.fetch('cat');
      await tester.pump(Duration.zero);
      expect(requests, hasLength(2));
      requests.first.succeed('cat');
      await tester.pump(Duration.zero);
      await Future.wait([first, repeated, returned]);
      expect(visible()!.tags.single.name, 'cat');
      await store.fetch('dog');
      expect(visible()!.tags.single.name, 'dog');
      expect(requests, hasLength(2));
    });

    testWidgets(
      'out-of-order success is reusable but never replaces the draft',
      (tester) async {
        await mount(tester);
        final slow = store.fetch('slow');
        await tester.pump(Duration.zero);
        await load(tester, 'fast');
        requests.first.succeed('slow');
        await tester.pump(Duration.zero);
        await slow;
        expect(visible()!.tags.single.name, 'fast');
        await store.fetch('slow');
        expect(visible()!.tags.single.name, 'slow');
        expect(requests, hasLength(2));
        final cleared = store.fetch('clear');
        await tester.pump(Duration.zero);
        await store.fetch('   ');
        requests.last.succeed('clear');
        await tester.pump(Duration.zero);
        await cleared;
        expect(visible(), isNull);
        expect(requests.map((r) => r.word), ['slow', 'fast', 'clear']);
      },
    );

    testWidgets('shared failure retries; empty successes are cached', (
      tester,
    ) async {
      await mount(tester);
      await load(tester, 'previous');
      final first = store.fetch('retry');
      final repeated = store.fetch('retry');
      await tester.pump(Duration.zero);
      expect(visible(), isNull);
      expect(requests, hasLength(2));
      requests.last.fail();
      await tester.pump(Duration.zero);
      await Future.wait([first, repeated]);
      expect(visible(), isNull);
      final retry = store.fetch('retry');
      await tester.pump(Duration.zero);
      expect(requests, hasLength(3));
      requests.last.succeed(null);
      await tester.pump(Duration.zero);
      await retry;
      expect(visible()!.tags, isEmpty);
      store.clear();
      await store.fetch('retry');
      expect(visible()!.tags, isEmpty);
      expect(requests, hasLength(3));
    });

    testWidgets('30 second TTL starts at success and hits do not extend it', (
      tester,
    ) async {
      await mount(tester);
      final slow = store.fetch('slow');
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(seconds: 31));
      requests.single.succeed('slow');
      await tester.pump(Duration.zero);
      await slow;
      await tester.pump(const Duration(seconds: 29));
      await store.fetch('slow');
      expect(requests, hasLength(1));
      expect(visible()!.tags.single.name, 'slow');
      await tester.pump(const Duration(seconds: 1));
      await load(tester, 'slow');
      expect(requests, hasLength(2));
    });

    testWidgets('keeps only 32 successes, evicting least recently used', (
      tester,
    ) async {
      await mount(tester);
      for (var i = 0; i < 32; i++) {
        await load(tester, 'word$i');
      }
      await store.fetch('word0');
      await load(tester, 'word32');
      await store.fetch('word0');
      expect(requests, hasLength(33));
      await load(tester, 'word1');
      expect(requests, hasLength(34));
    });

    testWidgets('account switch clears visible, cached and in-flight results', (
      tester,
    ) async {
      await mount(tester);
      await load(tester, 'cached');
      // A profile/token refresh for the same account is not a session switch.
      accounts.switchTo('A');
      await store.fetch('cached');
      expect(requests, hasLength(1));
      final old = store.fetch('slow');
      await tester.pump(Duration.zero);
      await store.fetch('cached');
      accounts.switchTo('B');
      expect(visible(), isNull);
      await load(tester, 'cached');
      final current = store.fetch('slow');
      await tester.pump(Duration.zero);
      expect(requests.map((r) => (r.owner, r.word)), [
        ('A', 'cached'),
        ('A', 'slow'),
        ('B', 'cached'),
        ('B', 'slow'),
      ]);
      requests[1].succeed('old A');
      await tester.pump(Duration.zero);
      await old;
      expect(visible(), isNull);
      requests.last.succeed('new B');
      await tester.pump(Duration.zero);
      await current;
      expect(visible()!.tags.single.name, 'new B');
      accounts.switchTo('A');
      expect(visible(), isNull);
      await load(tester, 'cached');
      accounts.switchTo(null);
      expect(visible(), isNull);
      await load(tester, 'cached');
      expect(requests.last.owner, isNull);
    });

    for (final other in ['B', null]) {
      testWidgets('rapid A -> $other -> A rejects the old session response', (
        tester,
      ) async {
        await mount(tester);
        final old = store.fetch('same');
        await tester.pump(Duration.zero);
        accounts.switchTo(other);
        accounts.switchTo('A');
        final current = store.fetch('same');
        await tester.pump(Duration.zero);
        expect(requests, hasLength(2));
        requests.first.succeed('old');
        await tester.pump(Duration.zero);
        await old;
        expect(visible(), isNull);
        final repeated = store.fetch('same');
        await tester.pump(Duration.zero);
        expect(requests, hasLength(2));
        requests.last.succeed('new');
        await tester.pump(Duration.zero);
        await Future.wait([current, repeated]);
        expect(visible()!.tags.single.name, 'new');
      });
    }
  });

  for (final page in [null, SearchScope.artwork]) {
    testWidgets(
      '${page ?? 'home'}: returning to a word reuses completion only',
      (tester) async {
        await open(tester, page);
        await type(tester, 'cat');
        await type(tester, 'dog');
        await type(tester, 'cat');
        expect(suggestions, ['cat', 'dog']);
        expect(find.text('dogOne'), findsNothing);
        await tester.tap(find.text('catTwo'));
        await tester.pumpAndSettle();
        checkDraft(tester, 'catTwo ');
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        expect(searches, hasLength(1));
        expect(searches.single.queryParameters['word'], 'catTwo');
        expect(history.writes, [('catTwo', SearchScope.artwork.index)]);
      },
    );

    testWidgets('${page ?? 'home'}: cancel discards the suggestion session', (
      tester,
    ) async {
      await open(tester, page);
      await type(tester, 'cached');
      await type(tester, 'slow');
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(
        page == null ? find.byType(SearchBar) : find.byType(ResultQueryButton),
      );
      await tester.pumpAndSettle();
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('slowOne'), findsNothing);
      expect(find.text('cachedOne'), findsNothing);
      await type(tester, 'cached');
      expect(find.text('cachedOne'), findsOneWidget);
      expect(suggestions, ['cached', 'slow', 'cached']);
      expect(searches, isEmpty);
      expect(history.writes, isEmpty);
    });

    testWidgets('${page ?? 'home'}: arrow keys invalidate visible suggestions', (
      tester,
    ) async {
      await open(tester, page);
      await type(tester, 'cat do');
      final first = tester.widget<ListTile>(find.byType(ListTile).first);
      final staleTap = first.onTap!;
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
      }
      checkDraft(tester, 'cat do', caret: 4);
      expect(find.text('doOne'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      // A tap from the previous frame must not replace the newly targeted word.
      staleTap();
      await tester.pump();
      checkDraft(tester, 'cat do', caret: 3);
      expect(find.text('doOne'), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(suggestions, ['do', 'cat']);
      await tester.tap(find.text('catOne'));
      await tester.pumpAndSettle();
      checkDraft(tester, 'catOne do', caret: 7);
    });

    testWidgets('${page ?? 'home'}: selection ignores late suggestions', (
      tester,
    ) async {
      delayedWord = 'do';
      await open(tester, page);
      await type(tester, 'cat do');
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'cat do',
          selection: TextSelection(baseOffset: 0, extentOffset: 3),
        ),
      );
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(suggestions, ['do', 'cat']);
      expect(find.text('catTwo'), findsOneWidget);
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('doOne'), findsNothing);
      await tester.tap(find.text('catTwo'));
      await tester.pumpAndSettle();
      checkDraft(tester, 'catTwo do', caret: 7);
    });

    for (final keyboard in [false, true]) {
      testWidgets(
        '${page ?? 'home'}: complete twice, then submit once (keyboard: $keyboard)',
        (tester) async {
          await open(tester, page);
          if (page != null) {
            checkDraft(tester, 'old');
            await tester.tap(find.byTooltip('Clear'));
            await tester.pump();
            checkDraft(tester, '');
          }
          for (final blank in ['', '   ']) {
            await type(tester, blank);
            await tester.tap(find.byTooltip('Search'));
            await tester.pump();
            await tester.testTextInput.receiveAction(TextInputAction.search);
            await tester.pumpAndSettle();
            checkDraft(tester, blank);
          }
          await type(tester, 'a');
          await tester.tap(find.text('aOne'));
          await tester.pumpAndSettle();
          checkDraft(tester, 'aOne ');
          await type(tester, 'aOne b');
          await tester.tap(find.text('bTwo'));
          await tester.pumpAndSettle();
          checkDraft(tester, 'aOne bTwo ');
          expect(suggestions, ['a', 'b']);
          if (keyboard) {
            await tester.testTextInput.receiveAction(TextInputAction.search);
          } else {
            await tester.tap(find.byTooltip('Search'));
          }
          await tester.pumpAndSettle();
          expect(searches.single.queryParameters['word'], 'aOne bTwo');
          expect(history.writes.single, ('aOne bTwo', 0));
          expect(find.byType(ResultPage, skipOffstage: false), findsOneWidget);
          expect(find.text('aOne bTwo'), findsOneWidget);
        },
      );
    }
  }

  for (final scope in [SearchScope.artwork, SearchScope.painter]) {
    testWidgets('standalone novel edit ignores global $scope', (tester) async {
      final previous = SearchScope.current.value;
      final saved = Prefer.getString(SearchScope.key);
      addTearDown(() async {
        SearchScope.current.value = previous;
        if (saved == null) {
          await Prefer.remove(SearchScope.key);
        } else {
          await Prefer.setString(SearchScope.key, saved);
        }
      });
      scope.select();
      await pumpPage(tester, const NovelResultPage(word: 'old'));
      expect(searches.single.queryParameters['word'], 'old');
      searches.clear();

      await tester.tap(find.byType(ResultQueryButton));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'old');
      await type(tester, 'discard');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final query = find.byType(ResultQueryButton);
      expect(tester.widget<ResultQueryButton>(query).word, 'old');
      expect(searches, isEmpty);

      await tester.tap(query);
      await tester.pumpAndSettle();
      await type(tester, '   ');
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await type(tester, ' new ');
      expect(searches, isEmpty);
      if (scope == SearchScope.artwork) {
        await tester.tap(find.byTooltip('Search'));
      } else {
        await tester.testTextInput.receiveAction(TextInputAction.search);
      }
      await tester.pumpAndSettle();

      expect(searches.single.path, contains('/search/novel'));
      expect(searches.single.queryParameters['word'], 'new');
      final page = find.byType(NovelResultPage);
      expect(tester.widget<NovelResultPage>(page).word, 'new');
      expect(history.writes.last, ('new', SearchScope.novel.index));
      expect(SearchScope.current.value, scope);
      expect(SearchScope.restore(), scope);
    });
  }

  for (final scope in SearchScope.values) {
    testWidgets(
      '$scope: cancel keeps results, commit keeps scope and filters',
      (tester) async {
        await open(tester, scope);
        checkDraft(tester, 'old');
        await tester.tap(find.byTooltip('Clear'));
        await tester.pump();
        checkDraft(tester, '');
        await type(tester, '123');
        expect(
          find.text(switch (scope) {
            SearchScope.artwork => 'Pixivision ID  123',
            SearchScope.novel => 'Novel series ID  123',
            SearchScope.painter => 'User ID  123',
          }),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('old'), findsOneWidget);
        expect(searches, isEmpty);
        if (scope != SearchScope.painter) {
          await tester.tap(find.byIcon(Icons.sort));
          await tester.pumpAndSettle();
          await tester.tap(find.text('100 users入り'));
          await tester.pumpAndSettle();
          expect(searches.single.queryParameters['word'], 'old 100users入り');
          searches.clear();
        }
        await tester.tap(find.text('old'));
        await tester.pumpAndSettle();
        await type(tester, 'cat  b cat');
        await tester.tap(find.text('b'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        await tester.tap(find.text('bTwo'));
        await tester.pump();
        checkDraft(tester, 'cat  bTwo cat', caret: 10);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text('old'));
        await tester.pumpAndSettle();
        checkDraft(tester, 'old');
        await type(tester, 'new');
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        expect(
          searches.single.queryParameters['word'],
          scope == SearchScope.painter ? 'new' : 'new 100users入り',
        );
        expect(
          searches.single.path,
          contains(['illust', 'novel', 'user'][scope.index]),
        );
        expect(history.writes.single, ('new', scope.index));
        expect(find.text('new'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'paste, accessible suggestions and long press copy do not submit',
    (tester) async {
      String clipboard = 'paste';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') return {'text': clipboard};
          if (call.method == 'Clipboard.setData')
            clipboard = call.arguments['text'];
          return null;
        },
      );
      await open(tester, SearchScope.novel);
      await tester.tap(find.byIcon(Icons.paste));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('pasteOne'), findsOneWidget);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await tester.longPress(find.text('pasteOne'));
      await tester.pump();
      expect(clipboard, 'pasteOne');
      expect(tester.widget<TextField>(field).controller!.text, 'paste');
      expect(searches, isEmpty);
      expect(history.writes, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'P18 narrow large text: rapid explicit submission creates one request',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      await type(tester, 'one');
      await tester.tap(find.text('oneTwo'));
      await tester.pumpAndSettle();
      checkDraft(tester, 'oneTwo ');
      final submit = tester.widget<TextField>(field).onSubmitted!;
      // A keyboard action and a queued button callback can land in one frame.
      submit('oneTwo');
      submit('oneTwo');
      await tester.pumpAndSettle();
      expect(searches, hasLength(1));
      expect(history.writes, [('oneTwo', SearchScope.artwork.index)]);
      expect(find.byType(ResultPage, skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);
      final sort = find.byIcon(Icons.sort);
      expect(sort.hitTestable(), findsOneWidget);
      print(
        'T2_EVIDENCE search rapid-submit: suggestions=${suggestions.length} requests=${searches.length} history=${history.writes.length}; 320px/textScale=2',
      );
    },
  );

  for (final scope in [SearchScope.artwork, SearchScope.novel]) {
    testWidgets('P18 $scope 320px 2x filters are scrollable and apply once', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpPage(tester, ResultPage(word: 'filter', scope: scope));
      searches.clear();
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Older'));
      await tester.tap(find.text('Older'));
      await tester.pumpAndSettle();
      expect(searches, isEmpty);
      await tester.ensureVisible(find.text('Apply'));
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(searches, hasLength(1));
      expect(searches.single.queryParameters['sort'], 'date_asc');
      expect(
        searches.single.uri.queryParametersAll['include_translated_tag_results'],
        ['true'],
      );
      expect(tester.takeException(), isNull);
      print(
        'T2_EVIDENCE $scope filters requests=1 sort=date_asc overflow=0; 320px/textScale=2',
      );
    });
  }

  p18TestWidgets(
    'P18 nonempty novel results: 320dp, 2x, author, length, filter and open',
    (tester, f, render) async {
      const word = '河岸';
      const author = '一个特别长的小说作者名字 · Long unbroken author pen name';
      final book = p18Work(1, novel: true)
        ..['user'] = <String, dynamic>{...p18User(), 'name': author}
        ..['text_length'] = 123456;
      final words = <String>[];
      f.network.routes.add((r) {
        final q = r.uri.queryParameters;
        if (r.method != 'GET' ||
            r.uri.path != '/v1/search/novel' ||
            r.uri.queryParametersAll.values.any((values) => values.length != 1) ||
            q['filter'] != 'for_android' ||
            q['merge_plain_keyword_results'] != 'true' ||
            q['include_translated_tag_results'] != 'true')
          return null;
        if (!(q.length == 4 && q['word'] == word ||
            q.length == 6 &&
                q['word'] == '$word 100users入り' &&
                q['sort'] == 'date_desc' &&
                q['search_target'] == 'partial_match_for_tags'))
          return null;
        words.add(q['word']!);
        return {
          'novels': [book],
          'next_url': null,
        };
      });
      await render.open(
        const ResultPage(word: word, scope: SearchScope.novel),
        size: const Size(320, 600),
        scale: 2,
      );
      await render.waitFor(find.text(author));
      expect(find.text('123456'), findsOneWidget);
      expect(words, [word]);
      final cover = find.byWidgetPredicate(
        (w) => w is PixivImage && w.url == book['image_urls']['medium'],
      );
      expect(tester.getSize(cover), const Size(64, 86));
      expect(tester.widget<PixivImage>(cover).fit, BoxFit.cover);
      await tester.tap(find.byIcon(Icons.sort).hitTestable());
      await render.frames(count: 8);
      await tester.tap(find.text('100 users入り').hitTestable());
      await render.frames(count: 12);
      expect(words, [word, '$word 100users入り']);
      render.expectNoOverflowOrException();
      await tester.tap(find.text(book['title']).hitTestable());
      await render.frames(count: 14);
      final viewer = tester.widget<NovelViewerPage>(
        find.byType(NovelViewerPage),
      );
      expect(viewer.id, p18NovelId);
      expect(viewer.novel?.user.name, author);
      expect(viewer.novel?.textLength, 123456);
      render.expectNoOverflowOrException();
      print(
        'T2_EVIDENCE ${jsonEncode({
          'scenario': 'nonempty-novel-result',
          'width': 320,
          'textScale': 2,
          'cover': [64, 86],
          'length': viewer.novel!.textLength,
          'openedId': viewer.id,
          'queries': words,
          'overflow': render.exceptions.length,
        })}',
      );
    },
  );

  testWidgets(
    'P18 standalone novel history filter, pin and cancelled edit stay scoped',
    (tester) async {
      SearchScope.painter.select();
      await pumpPage(tester, const Scaffold(body: NovelSearchPage()));
      expect(find.text('recent art'), findsNothing);
      expect(find.text('recent novel'), findsOneWidget);
      await tester.tap(find.byKey(const Key('novel-history-filter-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('novel-history-filter-field')),
        'novel',
      );
      await tester.longPress(find.text('recent novel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();
      expect(history.novelPinned, isTrue);
      await tester.longPress(find.text('recent novel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('history-edit-field')),
        'discard',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('recent novel'), findsOneWidget);
      expect(SearchScope.current.value, SearchScope.painter);
      expect(searches, isEmpty);
      expect(history.writes, isEmpty);
      print(
        'T2_EVIDENCE standalone-novel: scope=painter unchanged; pin=true cancelledEdit=true searchRequests=0 historyWrites=0',
      );
    },
  );

  testWidgets('loading, clear invalidates slow response, empty and retry', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'slow');
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Clear'));
    pending.complete();
    await tester.pumpAndSettle();
    checkDraft(tester, '');
    expect(find.text('slowOne'), findsNothing);
    await type(tester, 'empty');
    expect(find.text('0 result'), findsOneWidget);
    await type(tester, 'fail');
    await tester.tap(find.text('Failed to load. Click to retry'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('failOne'), findsOneWidget);
    expect(searches, isEmpty);
  });
}
