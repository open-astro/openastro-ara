import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/polar_align_api.dart';
import 'package:openastroara/services/refusal.dart';

/// #2048 — the routine's client against a stub daemon that records each
/// request's receive timeout.
class _Daemon implements HttpClientAdapter {
  final seen = <(String, Duration?)>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    seen.add(('${options.method} ${options.path}', options.receiveTimeout));
    return ResponseBody.fromString('', 202);
  }
}

/// A stub daemon that records each request's body, and refuses when told to.
class _StartDaemon implements HttpClientAdapter {
  _StartDaemon({this.refusal});

  /// A 409 problem body to answer with; null = 202.
  final String? refusal;
  final bodies = <Object?>[];
  final queries = <Map<String, dynamic>>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    bodies.add(options.data);
    queries.add(options.queryParameters);
    if (refusal case final body?) {
      return ResponseBody.fromString(body, 409, headers: {
        Headers.contentTypeHeader: ['application/problem+json'],
      });
    }
    return ResponseBody.fromString('', 202);
  }
}

void main() {
  test('a start posts no body: no stage, confirmation, direction or plan goes with it', () async {
    final d = _StartDaemon();
    final api = PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d);
    await api.start();
    expect(d.bodies, [null]);
  });

  test('a start from here names its mode in the query, still with no body; a plain start names none', () async {
    final d = _StartDaemon();
    final api = PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d);
    await api.start(mode: 'here');
    await api.start();
    expect(d.bodies, [null, null]);
    expect(d.queries, [
      {'mode': 'here'},
      <String, dynamic>{},
    ]);
  });

  test('a start the rig refuses as not safe from here is the polar-align-not-safe-here Refusal with its risks', () async {
    final d = _StartDaemon(
      refusal: '{"type":"about:blank","title":"Polar Align cannot turn the mount safely from here","status":409,'
          '"detail":"…","reason":"polar-align-not-safe-here","risks":"horizon"}',
    );
    final api = PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d);
    await expectLater(
      api.start(mode: 'here'),
      throwsA(isA<Refusal>()
          .having((r) => r.cause, 'cause', RefusalCause.polarAlignNotSafeHere)
          .having((r) => r.parameters['risks'], 'risks', 'horizon')),
    );
  });

  test('a start the rig refuses for a mount away from Home is the polar-align-not-home Refusal', () async {
    final d = _StartDaemon(
      refusal: '{"type":"about:blank","title":"The mount is not at Home","status":409,'
          '"detail":"Send the mount Home first","reason":"polar-align-not-home"}',
    );
    final api = PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d);
    await expectLater(
      api.start(),
      throwsA(isA<Refusal>().having((r) => r.cause, 'cause', RefusalCause.polarAlignNotHome)),
    );
  });

  test('Measure again asks the rig to measure afresh, and a refusal of its turn is the Refusal with its risks', () async {
    final d = _Daemon();
    await PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d).measureAgain();
    expect(d.seen, [('POST /api/v1/equipment/polaralign/remeasure', null)]);

    final refusing = _StartDaemon(
      refusal: '{"type":"about:blank","title":"Polar Align cannot turn the mount safely from here","status":409,'
          '"detail":"…","reason":"polar-align-not-safe-here","risks":"horizon"}',
    );
    await expectLater(
      PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = refusing).measureAgain(),
      throwsA(isA<Refusal>()
          .having((r) => r.cause, 'cause', RefusalCause.polarAlignNotSafeHere)
          .having((r) => r.parameters['risks'], 'risks', 'horizon')),
    );
  });

  test('Stop waits past the 5 s default for the confirmed stop (#2048); Done answers at once on the default', () async {
    final d = _Daemon();
    final api = PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d);
    await api.stop();
    await api.complete();
    await api.requestCapture();
    expect(d.seen, [
      ('POST /api/v1/equipment/polaralign/stop', PolarAlignApi.endTimeout),
      ('POST /api/v1/equipment/polaralign/complete', null),
      ('POST /api/v1/equipment/polaralign/capture', null),
    ]);
  });

  test("the end timeout outlasts the daemon's slowest end, a stuck run (#2048)", () {
    // The daemon's defaults (PolarAlignService.MountStop.cs EndWorstCase): each stop command or read 3 s, three
    // commands a round, the 15 s unwind grace, and the end's own confirmation (8 s window, 250 ms poll, two reads,
    // one more round).
    const command = Duration(seconds: 3);
    final round = command * 3;
    final confirmedStop = const Duration(seconds: 8) + const Duration(milliseconds: 250) + command * 2 + round;
    final worstCase = round + const Duration(seconds: 15) + confirmedStop;
    expect(worstCase, const Duration(milliseconds: 47250));
    // Ten seconds at least for tracking off, the session row and the camera release after the stop.
    expect(PolarAlignApi.endTimeout - worstCase, greaterThanOrEqualTo(const Duration(seconds: 10)));
  });
}
