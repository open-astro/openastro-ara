import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guider_logs_api.dart';

class _Rig implements HttpClientAdapter {
  _Rig(this.body, {this.status = 200, this.type = Headers.jsonContentType});

  final String body;
  final int status;
  final String type;
  RequestOptions? last;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [type],
      },
    );
  }
}

GuiderLogsApi _api(HttpClientAdapter rig) => GuiderLogsApi(
  const AraServer(hostname: 'x', port: 80),
  dio: Dio()..httpClientAdapter = rig,
);

const _name = 'PHD2_GuideLog_2026-10-03_205800.txt';

void main() {
  test('the list keeps what the rig says, in its order', () async {
    final rig = _Rig(
      jsonEncode([
        {
          'name': _name,
          'size_bytes': 1234,
          'modified_utc': '2026-10-04T03:10:00+00:00',
        },
        {'name': 'no time', 'size_bytes': 1},
        {
          'name': 'PHD2_GuideLog_odd.txt',
          'size_bytes': '7',
          'modified_utc': '2026-10-01T00:00:00Z',
        },
      ]),
    );
    final logs = await _api(rig).list();
    expect(rig.last!.path, '/api/v1/equipment/guider/logs');
    expect(logs.map((l) => l.name), [_name, 'PHD2_GuideLog_odd.txt']);
    expect(logs.first.sizeBytes, 1234);
    expect(logs.last.sizeBytes, 7);
    expect(logs.first.modifiedUtc, DateTime.utc(2026, 10, 4, 3, 10));
    // The rig's own clock, whatever zone this device is in.
    expect(logs.first.startedAt, DateTime(2026, 10, 3, 20, 58));
    expect(logs.last.startedAt, isNull);
  });

  test('a log comes as its text, its name safe in the address', () async {
    final rig = _Rig('Guiding Begins\n[1]', type: 'text/plain; charset=utf-8');
    expect(await _api(rig).read('a/../b c.txt'), 'Guiding Begins\n[1]');
    expect(rig.last!.path, '/api/v1/equipment/guider/logs/a%2F..%2Fb%20c.txt');
  });

  test('a log that the rig packs with gzip is unpacked', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final asked = request.headers.value('accept-encoding') ?? '';
      expect(asked, contains('gzip'));
      request.response.headers
        ..set('content-type', 'text/plain; charset=utf-8')
        ..set('content-encoding', 'gzip');
      request.response.add(gzip.encode(utf8.encode('1,8.4,"Mount" ″\n')));
      await request.response.close();
    });
    final api = GuiderLogsApi(
      AraServer(hostname: '127.0.0.1', port: server.port),
    );
    addTearDown(api.close);
    expect(await api.read(_name), '1,8.4,"Mount" ″\n');
  });

  test('a folder the rig may not read is told apart from other faults', () {
    final body = jsonEncode({
      'type': 'https://openastro.net/errors/guide-logs-unreadable',
      'title': 'The guide logs could not be read',
      'status': 500,
    });
    const type = 'application/problem+json';
    expect(
      _api(_Rig(body, status: 500, type: type)).list(),
      throwsA(isA<GuideLogsUnreadable>()),
    );
    expect(
      _api(_Rig(body, status: 500, type: type)).read(_name),
      throwsA(isA<GuideLogsUnreadable>()),
    );
    expect(
      _api(_Rig('{}', status: 500, type: type)).list(),
      throwsA(isA<DioException>()),
    );
  });
}
