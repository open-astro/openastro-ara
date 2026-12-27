import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guide_darks.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guide_darks_api.dart';

/// Answers every call with an idle state, or [status], and keeps what was
/// asked.
class _StubAdapter implements HttpClientAdapter {
  RequestOptions? last;
  int status = 200;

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
      jsonEncode({'state': 'idle'}),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  test('a build sends the choice, and no body without one', () async {
    final adapter = _StubAdapter();
    final api = GuideDarksApi(
      const AraServer(hostname: 'x', port: 80),
      dio: Dio()..httpClientAdapter = adapter,
    );
    await api.build(const GuideDarksChoice(1000, 2000, [2]));
    expect(adapter.last!.path, endsWith('/guide-darks/build'));
    expect(adapter.last!.data, {
      'min_exposure_ms': 1000,
      'max_exposure_ms': 2000,
      'binnings': [2],
    });
    await api.build();
    expect(adapter.last!.data, isNull);
  });

  test('a server without guide darks is told apart from a failed call', () async {
    final adapter = _StubAdapter()..status = 404;
    final api = GuideDarksApi(
      const AraServer(hostname: 'x', port: 80),
      dio: Dio()..httpClientAdapter = adapter,
    );
    final calls = [api.get, api.build, api.continueBuild, api.stop];
    for (final call in calls) {
      await expectLater(call(), throwsA(isA<GuideDarksUnsupported>()));
    }
    adapter.status = 409;
    for (final call in calls) {
      await expectLater(call(), throwsA(isA<DioException>()));
    }
  });
}
