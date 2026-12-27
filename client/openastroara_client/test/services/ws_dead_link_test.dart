import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/ws_event_stream.dart';

/// A rig on a real local port. It says hello and then nothing; it answers
/// pings only while [answers].
class _Rig {
  _Rig(this._server, this.answers) {
    _server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      // dart:io reads a socket, and so answers its pings, only while someone
      // listens to it.
      if (answers) socket.listen((_) {});
      socket.add('{"resumed":false}');
    });
  }

  static Future<_Rig> start({required bool answers}) async =>
      _Rig(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), answers);

  final HttpServer _server;
  final bool answers;
  final sockets = <WebSocket>[];

  Future<List<WsConnectionState>> watchedFor(Duration time) async {
    const every = Duration(milliseconds: 100);
    // No session is claimed: a second device, without the control slot.
    final stream = WsEventStream(
      AraServer(hostname: '127.0.0.1', port: _server.port),
      connect: (url, headers) =>
          defaultWsConnect(url, headers, pingInterval: every),
      backoff: const [Duration(milliseconds: 20)],
    );
    final states = <WsConnectionState>[];
    final sub = stream.connectionStates.listen(states.add);
    stream.connect();
    await Future<void>.delayed(time);
    await sub.cancel();
    await stream.dispose();
    await _server.close(force: true);
    return states;
  }
}

void main() {
  test('a rig that stops answering is noticed without the control slot, and dialled again', () async {
    final rig = await _Rig.start(answers: false);
    final states = await rig.watchedFor(const Duration(seconds: 1));
    expect(states.take(4), [
      WsConnectionState.connecting,
      WsConnectionState.connected,
      WsConnectionState.reconnecting,
      WsConnectionState.connected,
    ]);
    expect(rig.sockets.length, greaterThan(1));
  });

  test('a rig that has nothing to say but answers keeps its one connection', () async {
    final rig = await _Rig.start(answers: true);
    final states = await rig.watchedFor(const Duration(seconds: 1));
    expect(states, [WsConnectionState.connecting, WsConnectionState.connected]);
    expect(rig.sockets, hasLength(1));
  });
}
