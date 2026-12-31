import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';

void main() {
  for (final kind in ['advancing', 'silent', 'empty chunks']) {
    test('body inactivity: $kind', () async {
      final clock = FakeAsync();
      var requests = 0;
      late CancelToken token;
      final bytes = <int>[];
      Object? error;
      var done = false;
      clock.run((clock) {
        final stream = StreamController<Uint8List>();
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                requests++;
                token = options.cancelToken!;
                handler.resolve(
                  Response<ResponseBody>(
                    requestOptions: options,
                    statusCode: 200,
                    headers: Headers.fromMap({
                      'content-length': ['3'],
                    }),
                    data: ResponseBody(stream.stream, 200),
                  ),
                );
              },
            ),
          );
        ImageFileService(dio)
            .get('https://media.invalid/slow')
            .then((response) {
              response.content.listen(
                bytes.addAll,
                onError: (Object e) {
                  error = e;
                },
                onDone: () {
                  done = true;
                  dio.close();
                },
              );
            });
        void send(List<int> chunk) {
          stream.add(Uint8List.fromList(chunk));
          clock.elapse(Duration.zero);
        }

        send([1]);
        expect(bytes, [1]);
        clock.elapse(const Duration(seconds: 13));
        if (kind != 'silent') send(kind == 'advancing' ? [2] : []);
        clock.elapse(const Duration(seconds: 11));
        expect(token.isCancelled, isFalse);
        clock.elapse(const Duration(seconds: 2));
        if (kind == 'advancing') send([3]);
        expect(token.isCancelled, kind != 'advancing');
        stream.close();
      });
      // Stream cancellation can complete in the root zone.
      for (var i = 0; i < 5 && !done; i++) {
        clock.flushMicrotasks();
        await Future<void>.delayed(Duration.zero);
      }
      expect(error, kind == 'advancing' ? isNull : isA<TimeoutException>());
      expect(bytes, kind == 'advancing' ? [1, 2, 3] : [1]);
      expect(done, isTrue);
      expect(requests, 1);
    });
  }
}
