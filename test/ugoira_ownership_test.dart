import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

class _Settings extends UserSetting {
  @override
  UserSettingState build() =>
      const UserSettingState(networkMode: NetworkMode.standard);
}

class _Direct extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (_) => 'DIRECT';
}

const _id = 721;
const _limit = Duration(seconds: 5);
final _provider = ugoiraStoreProvider(_id);
final _oldFrame = img.encodePng(img.Image(width: 12, height: 10));
final _newFrame = img.encodePng(img.Image(width: 23, height: 9));
List<int> _zip(Uint8List data) => ZipEncoder().encode(
  Archive()..addFile(ArchiveFile.bytes('frame.png', data)),
);
final _old = _zip(_oldFrame);
final _fresh = _zip(_newFrame);

// Only loopback metadata and ZIPs. In the half-written cases the barrier is
// the actual Dio file-write progress callback, not a delay or server flush.
class _Site {
  late final root = Directory.systemTemp.createTempSync('ugoira-race-');
  late final cache = File('${root.path}/$_id.zip');
  late final prior = File('${root.path}/$_id/keep')
    ..createSync(recursive: true)
    ..writeAsStringSync('untouched');
  late HttpServer server;
  final release = Completer<void>();
  final firstRequest = Completer<void>();
  final halfWritten = Completer<void>();
  final secondHalf = Completer<void>();
  final finishSecond = Completer<void>();
  bool pauseSecond = false;
  bool missingFrame = false;
  bool holdHeaders = false;
  bool truncate = false;
  bool malformed = false;
  int downloads = 0;
  final a = _container();
  final b = _container();
  static ProviderContainer _container() => ProviderContainer(
    overrides: [userSettingProvider.overrideWith(_Settings.new)],
  );
  late final first = a.listen(_provider, (_, s) {
    if (s.count > 0 && !halfWritten.isCompleted) halfWritten.complete();
  });

  Future<void> run(Future<void> Function() testBody) async {
    final original = apiClient.httpClient;
    final paths = PathProviderPlatform.instance;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/v1/ugoira/metadata') {
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'ugoira_metadata': {
              'zip_urls': {'medium': '$base/animation.zip'},
              'frames': [
                {'file': 'frame.png', 'delay': 80},
                if (missingFrame) {'file': 'more.png', 'delay': 50},
              ],
            },
          }),
        );
        await response.close();
        return;
      }
      expect(request.uri.path, '/animation.zip');
      final isFirst = ++downloads == 1;
      if (isFirst) firstRequest.complete();
      if (isFirst && holdHeaders) await release.future;
      final data = malformed
          ? _fresh.sublist(0, _fresh.length ~/ 2)
          : isFirst
          ? _old
          : _fresh;
      final socket = await response.detachSocket(writeHeaders: false);
      try {
        socket.write(
          'HTTP/1.1 200 OK\r\nContent-Length: ${data.length}\r\nConnection: close\r\n\r\n',
        );
        final half = data.length ~/ 2;
        socket.add(data.sublist(0, half));
        await socket.flush();
        if (isFirst && !holdHeaders) await release.future;
        if (!isFirst && pauseSecond) await finishSecond.future;
        if (!isFirst || !truncate) socket.add(data.sublist(half));
        await socket.flush();
        await socket.close();
      } finally {
        socket.destroy();
      }
    });
    try {
      PathProviderPlatform.instance = _Temp(root.path);
      apiClient.httpClient = Dio(BaseOptions(baseUrl: base));
      first.read();
      b.listen(_provider, (_, s) {
        if (s.count > 0 && !secondHalf.isCompleted) secondHalf.complete();
      });
      await testBody();
    } finally {
      if (!release.isCompleted) release.complete();
      if (!finishSecond.isCompleted) finishSecond.complete();
      a.dispose();
      b.dispose();
      apiClient.httpClient.close(force: true);
      apiClient.httpClient = original;
      PathProviderPlatform.instance = paths;
      await server.close(force: true);
      root.deleteSync(recursive: true);
    }
  }

  Future<void> load(ProviderContainer owner) =>
      owner.read(_provider.notifier).downloadAndUnzip().timeout(_limit);
  Future<void> leave() async {
    first.close();
    await a.pump();
    expect(
      a.exists(_provider),
      isFalse,
      reason: 'the first autoDispose provider must be gone',
    );
  }

  List<File> get parts => root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.part'))
      .toList();
  void expectWinner(ProviderContainer winner) {
    expect(winner.read(_provider).status, UgoiraStatus.play);
    expect(cache.readAsBytesSync(), _fresh);
    expect(
      (winner.read(_provider).drawPool.single as File).readAsBytesSync(),
      _newFrame,
    );
  }
}

void main() {
  void scenario(String title, Future<void> Function(_Site site) exercise) {
    test('ugoira ownership: $title', () async {
      final site = _Site();
      await HttpOverrides.runWithHttpOverrides(
        () => site.run(() => exercise(site)),
        _Direct(),
      );
    });
  }

  for (final leave in [true, false]) {
    scenario(
      leave
          ? 'autoDispose and reopen during a half-written ZIP'
          : 'two live stores compete after half a ZIP',
      (s) async {
        final old = s.load(s.a);
        await s.halfWritten.future.timeout(_limit);
        final visible = s.cache.existsSync() ? s.cache.lengthSync() : null;
        final pending = s.parts.map((f) => f.lengthSync()).toList();
        final next = leave ? s.a : s.b;
        if (leave) {
          await s.leave();
          s.a.listen(_provider, (_, _) {});
        }
        try {
          await s.load(next);
        } finally {
          s.release.complete();
          await old;
        }
        final frames = next.read(_provider).drawPool.length;
        print(
          'leave=$leave at half: public=$visible parts=$pending; after close: downloads=${s.downloads} cache=${s.cache.existsSync()} frames=$frames state=${next.read(_provider).status}',
        );
        expect(visible, isNull);
        expect(pending, [_old.length ~/ 2]);
        expect(s.downloads, 2);
        s.expectWinner(next);
        expect(s.parts, isEmpty);
        if (!leave) expect(s.a.read(_provider).status, UgoiraStatus.pre);
      },
    );
  }
  for (final fail in [false, true]) {
    scenario('old headers arrive last, late transfer failure=$fail', (s) async {
      s.holdHeaders = true;
      s.truncate = fail;
      final old = s.load(s.a);
      await s.firstRequest.future.timeout(_limit);
      try {
        await s.load(s.b);
        s.expectWinner(s.b);
      } finally {
        s.release.complete();
        await old;
      }
      print(
        'late failure=$fail cached=${s.cache.existsSync()} newBytes=${s.cache.existsSync() && base64Encode(s.cache.readAsBytesSync()) == base64Encode(_fresh)} old=${s.a.read(_provider).status}',
      );
      s.expectWinner(s.b);
      expect(s.a.read(_provider).status, UgoiraStatus.pre);
      expect(s.parts, isEmpty);
    });
  }
  scenario('late old error while new writer is still open', (s) async {
    s.holdHeaders = true;
    s.truncate = true;
    s.pauseSecond = true;
    final old = s.load(s.a);
    await s.firstRequest.future.timeout(_limit);
    final next = s.load(s.b);
    try {
      await s.secondHalf.future.timeout(_limit);
      s.release.complete();
      await old;
      expect(s.b.read(_provider).status, UgoiraStatus.progress);
      expect(s.parts.map((f) => f.lengthSync()), [_fresh.length ~/ 2]);
    } finally {
      s.finishSecond.complete();
      await next;
    }
    s.expectWinner(s.b);
    expect(s.parts, isEmpty);
  });
  scenario(
    'failed frame extraction preserves the complete ZIP and live frames',
    (s) async {
      s.cache.writeAsBytesSync(_fresh);
      await s.load(s.a);
      s.expectWinner(s.a);
      final before = s.root
          .listSync(recursive: true)
          .map((f) => f.path)
          .toSet();
      s.missingFrame = true;
      s.release.complete();
      await s.load(s.b);
      expect(s.b.read(_provider).status, UgoiraStatus.pre);
      s.expectWinner(s.a);
      expect(
        s.root.listSync(recursive: true).map((f) => f.path).toSet(),
        before,
      );
    },
  );
  scenario('disposed owner cannot publish without a replacement', (s) async {
    final old = s.load(s.a);
    await s.halfWritten.future.timeout(_limit);
    await s.leave();
    s.release.complete();
    await old;
    expect(s.cache.existsSync(), isFalse);
    expect(s.root.listSync(), isEmpty);
  });
  scenario('two cache hits keep private frames and release only their own', (
    s,
  ) async {
    s.cache.writeAsBytesSync(_fresh);
    await s.load(s.a);
    await s.load(s.b);
    final first = s.a
        .read(_provider)
        .drawPool
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('frame.png'));
    final second = s.b
        .read(_provider)
        .drawPool
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('frame.png'));
    expect(first.path, isNot(second.path));
    await s.leave();
    expect(first.existsSync(), isFalse);
    expect(s.downloads, 0);
    s.expectWinner(s.b);
  });
  scenario(
    'bad replacement never publishes, explicit retry repairs a legacy partial cache',
    (s) async {
      expect(s.prior.readAsStringSync(), 'untouched');
      final partial = _old.sublist(0, _old.length ~/ 2);
      s.cache.writeAsBytesSync(partial);
      s.malformed = true;
      s.release.complete();
      await s.load(s.a);
      expect(s.a.read(_provider).status, UgoiraStatus.pre);
      expect(s.cache.readAsBytesSync(), partial);
      expect(s.downloads, 1);
      expect(s.parts, isEmpty);
      s.malformed = false;
      await s.load(s.a);
      expect(s.downloads, 2);
      s.expectWinner(s.a);
      expect(s.prior.readAsStringSync(), 'untouched');
    },
  );
  scenario('a closed but truncated ZIP is never published or played', (
    s,
  ) async {
    s.malformed = true;
    s.release.complete();
    await s.load(s.a);
    expect(s.downloads, 1);
    expect(s.a.read(_provider).status, UgoiraStatus.pre);
    expect(s.root.listSync(), isEmpty);
  });
}
