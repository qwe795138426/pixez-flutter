import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/translation/reader_translation.dart';
import 'package:pixez/translation/translation_service.dart';

class _PendingTranslation {
  final requests = <({CancelToken token, Completer<String> reply})>[];
  late final reader = ReaderTranslation<String>(TranslationKind.novel, (
    _,
    token,
  ) {
    final reply = Completer<String>();
    requests.add((token: token, reply: reply));
    // Deliberately ignore cancellation to exercise late reply guards.
    return reply.future;
  })..settings = const TranslationSettings(textKey: 'fake-key');
}

Future<_PendingTranslation> _mount(WidgetTester tester) async {
  final pending = _PendingTranslation();
  final reader = pending.reader;
  // A fixed percentage avoids an indeterminate spinner during pumpAndSettle.
  final progress = ValueNotifier<double>(.5);
  addTearDown(() {
    reader.dispose();
    progress.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: AnimatedBuilder(
        animation: reader,
        builder: (_, _) => Scaffold(
          appBar: AppBar(
            actions: [TranslationMenu(state: reader, progress: progress)],
          ),
          body: Text(reader.result ?? '原文正文'),
        ),
      ),
    ),
  );
  return pending;
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byType(TranslationMenu<String>));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await _openMenu(tester);
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _failPartially(
  WidgetTester tester,
  _PendingTranslation pending,
) async {
  await _choose(tester, '翻译成简体中文');
  final request = pending.requests.single;
  pending.reader.publish(request.token, '部分译文');
  request.reply.completeError(const TranslationFailure('模拟失败'));
  await tester.pumpAndSettle();
  expect(pending.reader.busy, isFalse);
  expect(find.text('部分译文'), findsOneWidget);
}

void main() {
  testWidgets('continue keeps every displayed batch until the next publish', (
    tester,
  ) async {
    final pending = await _mount(tester);
    final reader = pending.reader;
    await _failPartially(tester, pending);
    final failed = pending.requests.single;
    final visible = <String?>[];
    reader.addListener(() => visible.add(reader.result));

    await _choose(tester, '继续翻译');
    expect(pending.requests, hasLength(2));
    final retry = pending.requests.last;
    expect(failed.token.isCancelled, isTrue);
    expect(retry.token, isNot(same(failed.token)));
    expect(reader.busy, isTrue);
    expect(reader.error, isNull);
    expect(visible, ['部分译文']);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('部分译文'), findsOneWidget);
    expect(find.text('原文正文'), findsNothing);

    reader.publish(failed.token, '过时译文');
    expect(reader.result, '部分译文');
    reader.publish(retry.token, '新增译文');
    await tester.pump();
    expect(find.text('新增译文'), findsOneWidget);
    retry.reply.complete('完整译文');
    await tester.pumpAndSettle();
    expect(reader.result, '完整译文');
    expect(reader.busy, isFalse);
    expect(visible, ['部分译文', '新增译文', '完整译文']);
  });

  testWidgets('failure without a batch still offers retry translation', (
    tester,
  ) async {
    final pending = await _mount(tester);
    await _choose(tester, '翻译成简体中文');
    final failed = pending.requests.single;
    failed.reply.completeError(const TranslationFailure('模拟失败'));
    await tester.pumpAndSettle();
    expect(pending.reader.hasTranslation, isFalse);
    await _choose(tester, '重试翻译');
    expect(failed.token.isCancelled, isTrue);
    expect(pending.requests, hasLength(2));
    expect(pending.reader.busy, isTrue);
    expect(pending.reader.error, isNull);
    expect(find.text('原文正文'), findsOneWidget);
    pending.requests.last.reply.complete('完整译文');
    await tester.pumpAndSettle();
    expect(find.text('完整译文'), findsOneWidget);
  });

  testWidgets('ordinary reload clears even a failed partial translation', (
    tester,
  ) async {
    final pending = await _mount(tester);
    final reader = pending.reader;
    await _failPartially(tester, pending);
    final failed = pending.requests.single;
    reader.reload(delay: const Duration(seconds: 1));
    expect(reader.result, isNull);
    expect(reader.hasTranslation, isFalse);
    expect(reader.error, isNull);
    expect(failed.token.isCancelled, isTrue);
    reader.publish(failed.token, '过时译文');
    await tester.pump(const Duration(milliseconds: 999));
    expect(find.text('原文正文'), findsOneWidget);
    expect(pending.requests, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(pending.requests, hasLength(2));
    pending.requests.last.reply.complete('新章译文');
    await tester.pumpAndSettle();
    expect(reader.result, '新章译文');
  });

  for (final resetSession in [false, true]) {
    testWidgets(
      '${resetSession ? 'account reset' : 'manual cancel'} clears a continued batch and rejects late replies',
      (tester) async {
        final pending = await _mount(tester);
        final reader = pending.reader;
        await _failPartially(tester, pending);
        await _choose(tester, '继续翻译');
        final retry = pending.requests.last;
        expect(reader.result, '部分译文');
        if (resetSession) {
          reader.resetSession();
          await tester.pump();
        } else {
          await _choose(tester, '取消翻译');
        }
        expect(retry.token.isCancelled, isTrue);
        expect(reader.enabled, isFalse);
        expect(reader.busy, isFalse);
        expect(reader.hasTranslation, isFalse);
        expect(reader.error, isNull);
        expect(find.text('原文正文'), findsOneWidget);
        reader.publish(retry.token, '过时译文');
        expect(reader.result, isNull);

        reader.toggle();
        await tester.pump(const Duration(milliseconds: 1));
        expect(pending.requests, hasLength(3));
        if (resetSession) {
          retry.reply.completeError(const TranslationFailure('过时错误'));
        } else {
          retry.reply.complete('过时完成');
        }
        await tester.pump();
        expect(reader.busy, isTrue);
        expect(reader.error, isNull);
        expect(reader.hasTranslation, isFalse);
        pending.requests.last.reply.complete('当前译文');
        await tester.pumpAndSettle();
        expect(reader.result, '当前译文');
      },
    );
  }

  for (final fail in [false, true]) {
    testWidgets(
      'an open cancel item does not toggle a ${fail ? 'failed' : 'completed'} translation',
      (tester) async {
        final pending = await _mount(tester);
        final reader = pending.reader;
        await _choose(tester, '翻译成简体中文');
        final request = pending.requests.single;
        reader.publish(request.token, '部分译文');
        await tester.pump();
        await _openMenu(tester);
        expect(find.text('取消翻译'), findsOneWidget);
        if (fail) {
          request.reply.completeError(const TranslationFailure('模拟失败'));
        } else {
          request.reply.complete('完整译文');
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消翻译'));
        await tester.pumpAndSettle();
        expect(reader.busy, isFalse);
        expect(reader.enabled, isTrue);
        expect(reader.result, fail ? '部分译文' : '完整译文');
        expect(reader.error, fail ? '模拟失败' : isNull);
        expect(request.token.isCancelled, isFalse);
        expect(pending.requests, hasLength(1));
        if (!fail) {
          await _choose(tester, '查看原文');
          expect(reader.result, isNull);
          expect(reader.hasTranslation, isTrue);
          await _choose(tester, '查看译文');
          expect(reader.result, '完整译文');
          expect(pending.requests, hasLength(1));
        }
      },
    );
  }

  testWidgets('an open cancel item still cancels the same advancing request', (
    tester,
  ) async {
    final pending = await _mount(tester);
    final reader = pending.reader;
    await _choose(tester, '翻译成简体中文');
    final request = pending.requests.single;
    await _openMenu(tester);
    reader.publish(request.token, '新增译文');
    await tester.pump();
    await tester.tap(find.text('取消翻译'));
    await tester.pumpAndSettle();
    expect(request.token.isCancelled, isTrue);
    expect(reader.enabled, isFalse);
    expect(reader.busy, isFalse);
    expect(reader.hasTranslation, isFalse);
    request.reply.complete('过时完成');
    await tester.pumpAndSettle();
    expect(find.text('原文正文'), findsOneWidget);
  });

  for (final resetSession in [false, true]) {
    testWidgets(
      'an open cancel item cannot cancel a new ${resetSession ? 'account' : 'chapter'} request',
      (tester) async {
        final pending = await _mount(tester);
        final reader = pending.reader;
        await _choose(tester, '翻译成简体中文');
        final old = pending.requests.single;
        reader.publish(old.token, '部分译文');
        await tester.pump();
        await _openMenu(tester);
        if (resetSession) {
          reader.resetSession();
          reader.toggle();
        } else {
          reader.reload();
        }
        expect(reader.hasTranslation, isFalse);
        expect(old.token.isCancelled, isTrue);
        reader.publish(old.token, '过时译文');
        expect(reader.result, isNull);
        await tester.pump(const Duration(milliseconds: 1));
        expect(pending.requests, hasLength(2));
        final current = pending.requests.last;
        reader.publish(current.token, '当前部分译文');
        await tester.pump();
        await tester.tap(find.text('取消翻译'));
        await tester.pumpAndSettle();
        expect(current.token.isCancelled, isFalse);
        expect(reader.enabled, isTrue);
        expect(reader.busy, isTrue);
        expect(reader.result, '当前部分译文');
        if (resetSession) {
          old.reply.completeError(const TranslationFailure('过时错误'));
        } else {
          old.reply.complete('过时完成');
        }
        await tester.pump();
        expect(reader.result, '当前部分译文');
        expect(reader.error, isNull);
        expect(reader.busy, isTrue);
        current.reply.complete('当前完整译文');
        await tester.pumpAndSettle();
        expect(reader.result, '当前完整译文');
      },
    );
  }
}
