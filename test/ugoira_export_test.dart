import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/picture/ugoira_store.dart';
import 'package:pixez_saf/pixez_saf.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final bytes = Uint8List.fromList([80, 75, 3, 4]);
  const name = '721.zip';
  const uri = 'content://fixture/selected';
  const selection = [name, 'application/zip'];
  final calls = <Object?>[];

  void reply(String method, Future<Object?> Function() next) {
    final channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.pixez_saf.SafApi.$method',
      SafApi.pigeonChannelCodec,
    );
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) {
      calls.add(message);
      return next();
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
    );
  }

  setUp(calls.clear);
  for (final (label, response, result) in [
    ('cancel', [null], ZipExportResult.cancelled),
    ('busy', ['PICKER_BUSY', 'busy', null], ZipExportResult.busy),
    ('picker error', ['IOException', uri, null], ZipExportResult.failed),
    ('disconnected picker', null, ZipExportResult.failed),
  ]) {
    test('ZIP export: $label never writes', () async {
      reply('createFile', () async => response);
      reply('writeUri', () async => [null]);
      expect(await exportAndroidZip(name, bytes), result);
      expect(calls, [selection]);
    });
  }

  for (final code in ['WRITE_FAILED', 'IOException']) {
    test(
      'ZIP export: $code waits for explicit retry and a new selection',
      () async {
        var attempt = 0;
        reply('createFile', () async => ['$uri/${++attempt}']);
        reply(
          'writeUri',
          () async => attempt == 1 ? [code, uri, null] : [null],
        );
        expect(await exportAndroidZip(name, bytes), ZipExportResult.failed);
        expect(calls, [
          selection,
          ['$uri/1', bytes],
        ]);
        expect(await exportAndroidZip(name, bytes), ZipExportResult.success);
        expect(calls, [
          selection,
          ['$uri/1', bytes],
          selection,
          ['$uri/2', bytes],
        ]);
      },
    );
  }

  test(
    'ZIP export: no success before write completion, including close',
    () async {
      final started = Completer<void>();
      final closed = Completer<void>();
      reply('createFile', () async => [uri]);
      reply('writeUri', () async {
        started.complete();
        await closed.future;
        return ['IOException', 'close failed', null];
      });
      var finished = false;
      final result = exportAndroidZip(
        name,
        bytes,
      ).whenComplete(() => finished = true);
      await started.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      closed.complete();
      expect(await result, ZipExportResult.failed);
      expect(calls, [
        selection,
        [uri, bytes],
      ]);
    },
  );
}
