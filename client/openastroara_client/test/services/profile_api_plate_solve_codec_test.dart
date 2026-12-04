import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/profile_api.dart';

import '../support/fake_section_rig.dart';
import '../support/settings_values.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.jsonBody);
  final Map<String, dynamic> jsonBody;
  Object? lastBody;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastBody = options.data;
    // A PUT is echoed whole, as the daemon does.
    final reply = options.method == 'PUT'
        ? {...jsonBody, ...options.data as Map<String, dynamic>}
        : jsonBody;
    return ResponseBody.fromString(
      jsonEncode(reply),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  // #1589 — the wait between plate-solve tries survives the wire both ways.
  test('retry_delay_sec is read from GET and sent on PUT', () async {
    final adapter = _StubAdapter({
      ...rigDefaults['plate-solve']!,
      'retry_delay_sec': 45,
    });
    final api = ProfileApi(
      const AraServer(hostname: 'x', port: 80),
      dio: Dio()..httpClientAdapter = adapter,
    );
    expect((await api.getPlateSolveSection()).value.retryDelaySec, 45);

    await api.putPlateSolveSection(
      const TestPlateSolveSettings(retryDelaySec: 90),
      ifMatch: '"t"',
    );
    expect((adapter.lastBody as Map<String, dynamic>)['retry_delay_sec'], 90);
  });
}
