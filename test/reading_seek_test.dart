import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/novel/viewer/reading_seek.dart';

void main() {
  for (final height in [80.0, 2000.0]) {
    testWidgets('reading seek with content height $height', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 200,
                  child: SingleChildScrollView(
                    controller: controller,
                    child: SizedBox(height: height),
                  ),
                ),
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (_) => SizedBox(
                        height: 80,
                        child: ReadingSeek(controller: controller),
                      ),
                    ),
                    child: const Text('settings'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('settings'));
      await tester.pumpAndSettle();
      if (height < 200) {
        expect(find.byType(Slider), findsNothing);
        return;
      }
      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(.75);
      await tester.pump();
      expect(find.text('75%'), findsOneWidget);
      expect(controller.offset, 0);
      slider.onChangeEnd!(.75);
      await tester.pumpAndSettle();
      expect(controller.offset, 1350);
    });
  }

  for (final language in ['en', 'zh']) {
    final zh = language == 'zh';
    final first = zh ? '正文首段' : 'First paragraph';
    final last = zh ? '正文末段' : 'Last paragraph';
    final cancel = zh ? '取消' : 'Cancel';
    final go = zh ? '跳转' : 'Go';
    final error = zh ? '请输入 1 – 9 之间的整数' : 'Enter a whole number from 1 to 9.';

    testWidgets('$language: first/last jump to body rows, not header/footer', (
      tester,
    ) async {
      final jumps = <int>[];
      await _pumpParagraphs(tester, jumps, language: language);
      expect(find.text('5/9\n50%'), findsOneWidget);
      expect(find.text(first), findsNothing);
      expect(find.text(last), findsNothing);
      expect(find.byType(TextButton), findsOneWidget);

      await _openParagraphDialog(tester);
      expect(
        find.text(zh ? '当前第 5 段，共 9 段' : 'Current paragraph 5 of 9'),
        findsOneWidget,
      );
      expect(find.text(zh ? '跳转到段落' : 'Go to paragraph'), findsOneWidget);
      expect(find.text('1 – 9'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.keyboardType, TextInputType.number);
      expect(field.textInputAction, TextInputAction.go);
      await _tapVisible(tester, find.text(first));
      expect(jumps, [1]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('1/9\n10%'), findsOneWidget);

      await _openParagraphDialog(tester);
      expect(
        find.text(zh ? '当前第 1 段，共 9 段' : 'Current paragraph 1 of 9'),
        findsOneWidget,
      );
      // Shortcuts must also work with an invalid draft, without validation.
      await tester.enterText(find.byType(TextFormField), '0');
      await _tapVisible(tester, find.text(last));
      expect(jumps, [1, 9]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('9/9\n90%'), findsOneWidget);
      expect(find.text(first), findsNothing);
      expect(find.text(last), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '$language: invalid input stays open; numeric button/IME jumps',
      (tester) async {
        final jumps = <int>[];
        await _pumpParagraphs(tester, jumps, language: language);
        await _openParagraphDialog(tester);
        for (final input in [
          '',
          ' ',
          '0',
          '10',
          '-1',
          '1.5',
          'abc',
          '0x2',
          '999999999999999999999999',
        ]) {
          await tester.enterText(find.byType(TextFormField), input);
          await _tapVisible(tester, find.text(go));
          expect(find.text(error), findsOneWidget, reason: input);
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(jumps, isEmpty);
          expect(find.text('5/9\n50%'), findsOneWidget);
        }
        await tester.showKeyboard(find.byType(TextFormField));
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();
        expect(find.text(error), findsOneWidget);
        expect(jumps, isEmpty);

        await tester.enterText(find.byType(TextFormField), ' 4 ');
        await tester.pumpAndSettle();
        expect(find.text(error), findsNothing);
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();
        expect(jumps, [4]);
        expect(find.byType(AlertDialog), findsNothing);

        for (final number in [1, 9]) {
          await _openParagraphDialog(tester);
          await tester.enterText(find.byType(TextFormField), '$number');
          await _tapVisible(tester, find.text(go));
          expect(jumps.last, number);
          expect(find.byType(AlertDialog), findsNothing);
        }
        expect(jumps, [4, 1, 9]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('$language: cancel and dismiss never jump or keep a draft', (
      tester,
    ) async {
      final jumps = <int>[];
      await _pumpParagraphs(tester, jumps, language: language);
      for (final input in ['7', '0']) {
        await _openParagraphDialog(tester);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
        expect(find.text(error), findsNothing);
        await tester.enterText(find.byType(TextFormField), input);
        await _tapVisible(tester, find.text(cancel));
        expect(find.byType(AlertDialog), findsNothing);
        expect(jumps, isEmpty);
        expect(find.text('5/9\n50%'), findsOneWidget);
      }
      await _openParagraphDialog(tester);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await _openParagraphDialog(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(jumps, isEmpty);
      expect(tester.takeException(), isNull);
    });

    for (final size in [const Size(640, 320), const Size(320, 480)]) {
      testWidgets('$language: $size with large text and keyboard is operable', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final jumps = <int>[];
        await _pumpParagraphs(tester, jumps, language: language);
        await _openParagraphDialog(tester);
        tester.view.viewInsets = const FakeViewPadding(bottom: 160);
        await tester.pumpAndSettle();
        final scroll = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SingleChildScrollView),
        );
        expect(scroll, findsOneWidget);
        final scrollState = tester.state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)).first,
        );
        expect(scrollState.position.maxScrollExtent, greaterThan(0));
        // A real drag as well as hit-tested taps exercises the clipped dialog.
        await tester.drag(scroll, const Offset(0, -100));
        await tester.pumpAndSettle();
        await _tapVisible(tester, find.text(first));
        expect(jumps, [1]);
        await _openParagraphDialog(tester);
        await _tapVisible(tester, find.text(last));
        expect(jumps, [1, 9]);

        await _openParagraphDialog(tester);
        await _tapVisible(tester, find.byType(EditableText));
        await tester.enterText(find.byType(TextFormField), '10');
        await _tapVisible(tester, find.text(go));
        expect(find.text(error), findsOneWidget);
        expect(jumps, [1, 9]);
        await _tapVisible(tester, find.text(cancel));
        expect(find.byType(AlertDialog), findsNothing);
        expect(jumps, [1, 9]);

        await _openParagraphDialog(tester);
        await _tapVisible(tester, find.byType(EditableText));
        await tester.enterText(find.byType(TextFormField), '6');
        await _tapVisible(tester, find.text(go));
        expect(jumps, [1, 9, 6]);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('single paragraph: both shortcuts target row 1', (tester) async {
    final jumps = <int>[];
    await _pumpParagraphs(tester, jumps, count: 1);
    for (final action in ['First paragraph', 'Last paragraph']) {
      await _openParagraphDialog(tester);
      expect(find.text('Current paragraph 1 of 1'), findsOneWidget);
      await _tapVisible(tester, find.text(action));
    }
    expect(jumps, [1, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no body paragraphs: no jump dialog entry', (tester) async {
    await _pumpParagraphs(tester, <int>[], count: 0);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
    expect(find.text('50%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'paragraph slider previews then retains header/footer endpoints',
    (tester) async {
      final jumps = <int>[];
      await _pumpParagraphs(tester, jumps);
      final bounds = tester.getRect(find.byType(Slider));
      final gesture = await tester.startGesture(bounds.center);
      await gesture.moveTo(Offset(bounds.right - 1, bounds.center.dy));
      await tester.pump();
      expect(jumps, isEmpty);
      expect(find.text('9/9\n100%'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(jumps, [10]);
      await tester.dragFrom(bounds.center, Offset(-bounds.width / 2, 0));
      await tester.pumpAndSettle();
      expect(jumps, [10, 0]);
      expect(find.text('1/9\n0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _pumpParagraphs(
  WidgetTester tester,
  List<int> jumps, {
  String language = 'en',
  int count = 9,
}) async {
  final progress = ValueNotifier<double>(.5);
  addTearDown(progress.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('zh')],
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: Center(
          child: ReadingSeek.paragraphs(
            progress: progress,
            count: count,
            onJump: (row) {
              jumps.add(row);
              progress.value = row / (count + 1);
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openParagraphDialog(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(ReadingSeek),
      matching: find.byType(TextButton),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
}

Future<void> _tapVisible(WidgetTester tester, Finder target) async {
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}
