import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/server_api.dart';

/// Canned HTTP layer: scripts one response per request and records what the
/// API sent, so the §27 wire shapes are tested without a daemon.
class _CannedAdapter implements HttpClientAdapter {
  final int statusCode;
  final Object? body;
  RequestOptions? lastRequest;
  String? lastBody;

  _CannedAdapter(this.statusCode, this.body);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    if (requestStream != null) {
      final bytes = await requestStream.expand<int>((c) => c).toList();
      lastBody = utf8.decode(bytes);
    }
    return ResponseBody.fromString(
      body == null ? '' : jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const server = AraServer(hostname: 'host-a', port: 5555);

  ServerApi apiWith(_CannedAdapter adapter) {
    final dio = Dio(
      BaseOptions(
        baseUrl: server.baseUrl,
        // 4xx must surface as DioException like the production BaseOptions.
        validateStatus: (code) => code != null && code < 400,
      ),
    );
    dio.httpClientAdapter = adapter;
    return ServerApi(server, dio: dio);
  }

  test('whether the rig may be updated is one clear yes, or a no that says why', () async {
    Future<RigUse> use(int status, Object? body) =>
        apiWith(_CannedAdapter(status, body)).use();
    expect(await use(200, {'busy': false, 'reason': null}), RigUse.free);
    expect(await use(200, {'busy': true, 'reason': 'tracking'}), RigUse.tracking);
    expect(await use(200, {'busy': true, 'reason': 'exposure'}), RigUse.busy);
    expect(await use(200, {'busy': true, 'reason': 'other'}), RigUse.busyOther);
    // One from before it could say, one that fails, and one that says nothing.
    expect(await use(404, {'busy': false}), RigUse.unclear);
    expect(await use(503, {'busy': false}), RigUse.unclear);
    expect(await use(200, {'busy': 'no'}), RigUse.unclear);
    expect(await use(200, null), RigUse.unclear);
  });

  test('a port where nobody listens is no Ara Server, one that stays silent may be', () async {
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    final nobody = ServerApi(AraServer(hostname: '127.0.0.1', port: port));
    expect(await nobody.use(), RigUse.nobody);

    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    silent.listen((socket) => socket.destroy());
    final hangsUp = ServerApi(
      AraServer(hostname: '127.0.0.1', port: silent.port),
    );
    expect(await hangsUp.use(), RigUse.unclear);
  });

  // #1911 — the daemon's worst case: 13 rungs and 12 routines, 10 s each
  // (EmergencyStopService's RungTimeout comment). Giving up before it would
  // say "failed" of a stop that is still at work.
  test('Emergency Stop waits longer than the daemon can take: 250 s', () async {
    final adapter = _CannedAdapter(200, const <String, dynamic>{});
    await apiWith(adapter).emergencyStop();
    expect(adapter.lastRequest!.receiveTimeout, greaterThan(const Duration(seconds: 250)));
  });

  group('ServerApi §27 connect/disconnect', () {
    test(
      'a 200 with a session id is granted, and the body carries hostname + prior id',
      () async {
        final adapter = _CannedAdapter(200, {
          'session_id': 'sid-1',
          'hostname': 'mac.local',
          'connected_at': '2026-07-06T02:00:00Z',
        });
        final claim = await apiWith(
          adapter,
        ).connectClient(hostname: 'mac.local', sessionId: 'sid-old');

        expect(claim.granted, isTrue);
        expect(claim.sessionId, 'sid-1');
        expect(adapter.lastRequest?.path, '/api/v1/server/connect');
        expect(jsonDecode(adapter.lastBody!), {
          'hostname': 'mac.local',
          'session_id': 'sid-old',
        });
      },
    );

    test('a first claim omits session_id from the body', () async {
      final adapter = _CannedAdapter(200, {'session_id': 'sid-1'});
      await apiWith(adapter).connectClient(hostname: 'mac.local');

      expect(jsonDecode(adapter.lastBody!), {'hostname': 'mac.local'});
    });

    test(
      'a malformed 200 without a session id is denied, not granted',
      () async {
        final adapter = _CannedAdapter(200, {'hostname': 'mac.local'});
        final claim = await apiWith(
          adapter,
        ).connectClient(hostname: 'mac.local');

        expect(
          claim.granted,
          isFalse,
          reason: 'an empty session id must never bind X-Ara-Session',
        );
        expect(claim.deniedReason, contains('no session id'));
      },
    );

    test('a 409 maps to denied with the server problem detail', () async {
      final adapter = _CannedAdapter(409, {
        'title': 'Connection rejected',
        'detail': 'Server in use by ipad.local.',
      });
      final claim = await apiWith(adapter).connectClient(hostname: 'mac.local');

      expect(claim.granted, isFalse);
      expect(claim.deniedReason, 'Server in use by ipad.local.');
    });

    test(
      'a 404 (older daemon without §27) throws for the caller to degrade on',
      () {
        final adapter = _CannedAdapter(404, null);
        expect(
          () => apiWith(adapter).connectClient(hostname: 'mac.local'),
          throwsA(isA<DioException>()),
        );
      },
    );

    test('disconnect: 204 → true, 404 (already gone) → false', () async {
      expect(
        await apiWith(_CannedAdapter(204, null)).disconnectClient('sid-1'),
        isTrue,
      );
      expect(
        await apiWith(_CannedAdapter(404, null)).disconnectClient('sid-1'),
        isFalse,
      );
    });
  });
}
