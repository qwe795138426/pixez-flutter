import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/selectable_html.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_detail_content.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/picture/user_follow_button.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

import 'support/personal_18_fixtures.dart' show p18Work, P18Fixtures;

// Avatar loading stays offline; the real detail, HTML and selection widgets
// remain mounted. No real network or system clipboard access is needed.
class _NoImages extends Fake implements CacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) => const Stream.empty();
}

class _CaptionStore extends IllustStore {
  int retries = 0;

  @override
  IllustStoreState build(int id, Illusts? illusts) =>
      IllustStoreState(illusts: illusts);

  void show(IllustStoreState value) => state = value;

  @override
  Future<void> fetch() async {
    retries++;
    state = state.copyWith(captionFetchError: false, captionFetching: true);
  }
}

Illusts _art(int revision, {int id = 180101, String caption = ''}) =>
    Illusts.fromJson({
      ...p18Work(0),
      'id': id,
      'title': 'Title $revision',
      'caption': caption,
      'user': {
        'id': 700 + revision,
        'name': 'Author $revision',
        'account': 'author-$revision',
        'profile_image_urls': {
          'medium': 'https://detail.invalid/avatar-$revision.png',
        },
        'is_followed': revision.isOdd,
      },
      'tags': [
        {'name': 'tag-$revision', 'translated_name': 'translation-$revision'},
      ],
      'total_view': 11000 + revision,
      'total_bookmarks': 1000 + revision,
      'total_comments': 20 + revision,
      'width': 600 + revision,
      'height': 800 + revision,
      'create_date': '2025-01-${(revision + 1).toString().padLeft(2, '0')}',
      'series': {'id': 800 + revision, 'title': 'Series $revision'},
      'illust_ai_type': revision.isOdd ? 2 : 1,
    });

Widget _app(
  Illusts art, {
  ProviderContainer? container,
  Locale locale = const Locale('en'),
  VoidCallback? loadAbout,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: SingleChildScrollView(
        child: IllustDetailContent(
          key: const ValueKey('detail'),
          illusts: art,
          loadAbout: loadAbout ?? () {},
        ),
      ),
    ),
  );
  return container == null
      ? ProviderScope(child: app)
      : UncontrolledProviderScope(container: container, child: app);
}

void _expectDetails(WidgetTester tester, Illusts art) {
  final strings = I18n.of(tester.element(find.byType(IllustDetailContent)));
  for (final text in [
    art.title,
    art.user.name,
    art.series!.title!,
    art.totalView.toString(),
    art.totalBookmarks.toString(),
    art.createDate.toShortTime(),
    '${strings.illust_id} ${art.id}',
    '${art.width} × ${art.height}',
    '${strings.view_comment}${art.commentCountText}',
  ]) {
    expect(find.text(text), findsOneWidget);
  }
  expect(
    find.textContaining('#${art.tags.single.name}', findRichText: true),
    findsOneWidget,
  );
  expect(
    find.textContaining(art.tags.single.translatedName!, findRichText: true),
    findsOneWidget,
  );
  final avatar = tester.widget<PainterAvatar>(find.byType(PainterAvatar));
  expect(avatar.id, art.user.id);
  expect(avatar.url, art.user.profileImageUrls.medium);
  final follow = tester.widget<UserFollowButton>(find.byType(UserFollowButton));
  expect(follow.id, art.user.id);
  expect(follow.followed, art.user.isFollowed);
  expect(
    find.textContaining(strings.ai_generated, findRichText: true),
    art.illustAIType == 2 ? findsOneWidget : findsNothing,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(P18Fixtures.initialize);
  late List<MethodCall> clipboardWrites;
  Completer<void>? clipboardGate;

  setUp(() {
    final oldImages = pixivCacheManager;
    pixivCacheManager = _NoImages();
    clipboardWrites = [];
    clipboardGate = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          clipboardWrites.add(call);
          await clipboardGate?.future;
          return null;
        case 'Clipboard.getData':
          return clipboardWrites.isEmpty
              ? null
              : clipboardWrites.last.arguments;
        case 'Clipboard.hasStrings':
          return {'value': clipboardWrites.isNotEmpty};
        default:
          return null;
      }
    });
    addTearDown(() {
      if (clipboardGate case final gate? when !gate.isCompleted) {
        gate.complete();
      }
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      pixivCacheManager = oldImages;
    });
  });

  for (final caption in ['', 'Unchanged caption']) {
    testWidgets('reused detail refreshes all fields with caption "$caption"', (
      tester,
    ) async {
      var loads = 0;
      final first = _art(0, caption: caption);
      await tester.pumpWidget(_app(first, loadAbout: () => loads++));
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(IllustDetailContent));
      _expectDetails(tester, first);

      // A new snapshot of the same work, then a different work, neither of
      // which changes the caption. Both must update without recreating state.
      for (final art in [
        _art(1, caption: caption),
        _art(2, id: 180102, caption: caption),
      ]) {
        await tester.pumpWidget(_app(art, loadAbout: () => loads++));
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(IllustDetailContent)), same(state));
        _expectDetails(tester, art);
        expect(find.text(first.title), findsNothing);
        expect(find.text(first.user.name), findsNothing);
        if (caption.isEmpty) {
          expect(find.byType(SelectableHtml), findsNothing);
        } else {
          expect(
            tester.widget<SelectableHtml>(find.byType(SelectableHtml)).data,
            caption,
          );
        }
      }
      expect(loads, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'caption fallback, retry and supplied-caption priority survive reuse',
    (tester) async {
      final empty = _art(0);
      final supplied = _art(1, caption: 'Supplied caption');
      final other = _art(2, id: 180102);
      final store = _CaptionStore();
      final container = ProviderContainer(
        overrides: [
          illustStoreProvider(empty.id, empty).overrideWith(() => store),
          illustStoreProvider(supplied.id, supplied).overrideWithValue(
            IllustStoreState(
              illusts: _art(1, caption: 'Provider caption'),
              captionFetching: true,
              captionFetchError: true,
            ),
          ),
          illustStoreProvider(other.id, other).overrideWithValue(
            IllustStoreState(
              illusts: _art(2, id: other.id, caption: 'Other caption'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(_app(empty, container: container));
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(IllustDetailContent));
      expect(find.byType(SelectableHtml), findsNothing);
      expect(find.byIcon(Icons.refresh), findsNothing);

      store.show(const IllustStoreState(captionFetchError: true));
      await tester.pump();
      await tester.ensureVisible(find.byIcon(Icons.refresh));
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect(store.retries, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsNothing);

      store.show(
        IllustStoreState(illusts: _art(0, caption: 'Fetched caption')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Fetched caption', findRichText: true), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      for (final art in [supplied, other]) {
        await tester.pumpWidget(_app(art, container: container));
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(IllustDetailContent)), same(state));
        _expectDetails(tester, art);
        expect(
          tester.widget<SelectableHtml>(find.byType(SelectableHtml)).data,
          art == supplied ? 'Supplied caption' : 'Other caption',
        );
        expect(find.text('Fetched caption', findRichText: true), findsNothing);
        expect(find.text('Provider caption', findRichText: true), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byIcon(Icons.refresh), findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in [const Locale('en'), const Locale('zh', 'CN')]) {
    testWidgets('copy current numeric ID at 320px / 2x text ($locale)', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(_app(_art(0, id: 123456789), locale: locale));
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(IllustDetailContent));
      final art = _art(1, id: 987654321);
      await tester.pumpWidget(_app(art, locale: locale));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(IllustDetailContent)), same(state));
      final strings = I18n.of(tester.element(find.byType(IllustDetailContent)));
      final label = '${strings.copy} ${strings.illust_id}';
      final copy = find.widgetWithIcon(IconButton, Icons.copy);
      expect(find.byTooltip(label), findsOneWidget);
      for (final text in [
        art.title,
        art.user.name,
        '${strings.illust_id} ${art.id}',
      ]) {
        expect(
          find.ancestor(
            of: find.text(text),
            matching: find.byType(SelectionArea),
          ),
          findsOneWidget,
        );
      }
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      expect(copy.hitTestable(), findsOneWidget);
      expect(tester.getSize(copy).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(copy).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(copy),
        isSemantics(tooltip: label, isButton: true, hasTapAction: true),
      );
      final gate = clipboardGate = Completer<void>();
      await tester.tap(copy);
      await tester.pump();
      expect(clipboardWrites.single.arguments, {'text': '987654321'});
      expect(find.byType(SnackBar), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        (await Clipboard.getData(Clipboard.kTextPlain))?.text,
        '987654321',
      );
      expect(find.text(strings.copied_to_clipboard), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('failed clipboard write never shows a success message', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_art(0)));
    await tester.pumpAndSettle();
    final copy = find.widgetWithIcon(IconButton, Icons.copy);
    final strings = I18n.of(tester.element(copy));
    await tester.ensureVisible(copy);
    final gate = clipboardGate = Completer<void>();
    await tester.tap(copy);
    await tester.pump();
    gate.completeError(PlatformException(code: 'unavailable'));
    await tester.pumpAndSettle();
    expect(find.text(strings.failed), findsOneWidget);
    expect(find.text(strings.copied_to_clipboard), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('copy completion after detail disposal does not show feedback', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_art(0)));
    await tester.pumpAndSettle();
    final copy = find.widgetWithIcon(IconButton, Icons.copy);
    await tester.ensureVisible(copy);
    final gate = clipboardGate = Completer<void>();
    await tester.tap(copy);
    await tester.pump();
    expect(clipboardWrites.single.arguments, {'text': '180101'});
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
