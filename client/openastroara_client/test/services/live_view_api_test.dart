import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/live_view_api.dart';

/// Sends the headers at once, then a part of the body every [gap].
class _Slow implements HttpClientAdapter {
  _Slow(this.gap, this.status);
  final int status;
  final Duration gap;
  RequestOptions? last;

  Stream<Uint8List> _parts() async* {
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(gap);
      yield Uint8List.fromList([i]);
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody(
      _parts(),
      status,
      headers: {
        'x-frame-seq': ['3'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

(LiveViewApi, _Slow) _api(Duration gap, {int status = 200}) {
  final slow = _Slow(gap, status);
  final dio = Dio(BaseOptions(receiveTimeout: const Duration(seconds: 30)))
    ..httpClientAdapter = slow;
  const server = AraServer(hostname: '192.0.2.10', port: 5555);
  return (LiveViewApi(server, dio: dio), slow);
}

void main() {
  test('a slow picture comes in whole and each part is heard; a gap of 5 s ends the read', () {
    fakeAsync((async) {
      var parts = 0;
      LiveFrame? frame;
      final (slow, _) = _api(const Duration(seconds: 4));
      unawaited(slow.fetchFrame(onBytes: () => parts++).then((f) => frame = f));
      async.elapse(const Duration(seconds: 17));
      expect(frame?.bytes, [0, 1, 2, 3], reason: '16 s in all');
      expect(frame?.seq, 3);
      expect(parts, 4);

      for (final read in [(LiveViewApi api) => api.fetchFrame(), (LiveViewApi api) => api.isActive()]) {
        Object? why;
        final (stuck, _) = _api(const Duration(minutes: 1));
        unawaited(read(stuck).then<void>((_) {}, onError: (Object e) => why = e));
        async.elapse(const Duration(milliseconds: 4900));
        expect(why, isNull);
        async.elapse(const Duration(milliseconds: 200));
        expect((why! as DioException).type, DioExceptionType.receiveTimeout);
      }
    });
  });

  test('Stop waits as long as the rig needs to end an exposure', () {
    fakeAsync((async) {
      final (api, slow) = _api(const Duration(seconds: 1));
      unawaited(api.stop());
      async.elapse(const Duration(seconds: 5));
      expect(slow.last!.receiveTimeout, const Duration(seconds: 30));
    });
  });

  test('an error answer ends the read at once, and its text is no part of a picture', () {
    fakeAsync((async) {
      for (final read in [
        (LiveViewApi api, void Function() heard) => api.fetchFrame(onBytes: heard),
        (LiveViewApi api, void Function() heard) => api.isActive(),
      ]) {
        var parts = 0;
        Object? why;
        final (api, _) = _api(const Duration(seconds: 1), status: 500);
        unawaited(read(api, () => parts++).then<void>((_) {}, onError: (Object e) => why = e));
        async.elapse(const Duration(milliseconds: 100));
        expect((why as DioException?)?.response?.statusCode, 500);
        async.elapse(const Duration(seconds: 10));
        expect(parts, 0);
      }
    });
  });
}
