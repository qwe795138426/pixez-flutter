import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/network/network_mode.dart';
import 'package:pixez/page/picture/ugoira_store.dart';
import 'package:pixez/store/user_setting.dart';

class _Temp extends PathProviderPlatform {
  _Temp(this.path);
  final String path;
  @override
  Future<String> getTemporaryPath() async => path;
}

class _Standard extends UserSetting {
  @override
  UserSettingState build() =>
      const UserSettingState(networkMode: NetworkMode.standard);
}

class _Local extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (_) => 'DIRECT';
}

void main() {
  final frame = img.encodePng(img.Image(width: 8, height: 6));
  final archive = ZipEncoder().encode(
    Archive()..addFile(ArchiveFile('frame.png', frame.length, frame)),
  );
  for (final mode in [
    'fixed',
    'chunked',
    'interrupted',
    'metadata',
    'double',
  ]) {
    test('ugoira: $mode ZIP completion and retry through the detail store', () async {
      final dir = await Directory.systemTemp.createTemp('ugoira-test-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final base = 'http://127.0.0.1:${server.port}';
      final oldPath = PathProviderPlatform.instance;
      final oldApi = apiClient.httpClient;
      final container = ProviderContainer(
        overrides: [userSettingProvider.overrideWith(_Standard.new)],
      );
      const id = 71;
      final provider = ugoiraStoreProvider(id);
      final updates = <UgoiraState>[];
      container.listen(provider, (_, s) => updates.add(s));
      final store = container.read(provider.notifier);
      var transfers = 0;
      var metadataCalls = 0;
      final cached = File('${dir.path}/$id.zip');
      if (mode == 'metadata') cached.writeAsBytesSync(archive);
      final sent = Completer<void>();
      addTearDown(() async {
        container.dispose();
        apiClient.httpClient.close(force: true);
        apiClient.httpClient = oldApi;
        PathProviderPlatform.instance = oldPath;
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      PathProviderPlatform.instance = _Temp(dir.path);
      server.listen((req) async {
        final res = req.response;
        if (req.uri.path == '/v1/ugoira/metadata') {
          metadataCalls++;
          if (mode == 'metadata' && metadataCalls == 1) {
            res.statusCode = HttpStatus.serviceUnavailable;
            await res.close();
            sent.complete();
            return;
          }
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'ugoira_metadata': {
                'frames': [
                  {'file': 'frame.png', 'delay': 100},
                ],
                'zip_urls': {'medium': '$base/frames.zip'},
              },
            }),
          );
          await res.close();
          return;
        }
        expect(req.uri.path, '/frames.zip');
        transfers++;
        if (mode == 'interrupted' && transfers == 1) {
          final socket = await res.detachSocket(writeHeaders: false);
          socket.write(
            'HTTP/1.1 200 OK\r\nContent-Length: ${archive.length}\r\nConnection: close\r\n\r\n',
          );
          socket.add(archive.sublist(0, archive.length ~/ 2));
          await socket.flush();
          await socket.close();
          socket.destroy();
        } else {
          if (mode == 'chunked') {
            res.headers.chunkedTransferEncoding = true;
          } else {
            res.contentLength = archive.length;
          }
          res.add(archive);
          await res.close();
        }
        if (!sent.isCompleted) sent.complete();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        apiClient.httpClient = Dio(BaseOptions(baseUrl: base));
        final loading = store.downloadAndUnzip();
        if (mode == 'double') await store.downloadAndUnzip();
        await loading;
        await sent.future.timeout(const Duration(seconds: 3));
        final deadline = Stopwatch()..start();
        while (container.read(provider).status == UgoiraStatus.progress &&
            deadline.elapsedMilliseconds < 800) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        final first = container.read(provider);
        print(
          '$mode after response: ${first.status} count=${first.count} total=${first.total} transfers=$transfers',
        );
        if (mode == 'metadata') {
          expect(first.status, UgoiraStatus.pre);
          expect(cached.existsSync(), isTrue);
          expect(cached.readAsBytesSync(), archive);
          await store.downloadAndUnzip();
        }
        if (mode == 'interrupted') {
          expect(first.status, UgoiraStatus.pre);
          expect(File('${dir.path}/$id.zip').existsSync(), isFalse);
          await store.downloadAndUnzip();
        }
        final current = container.read(provider);
        expect(current.status, UgoiraStatus.play);
        expect((current.drawPool.single as File).readAsBytesSync(), frame);
        expect(
          transfers,
          mode == 'metadata'
              ? 0
              : mode == 'interrupted'
              ? 2
              : 1,
        );
        expect(
          metadataCalls,
          mode == 'metadata' || mode == 'interrupted' ? 2 : 1,
        );
        if (mode == 'chunked')
          expect(updates.any((s) => s.count > 0 && s.total <= 0), isTrue);
      }, _Local());
    });
  }
}
