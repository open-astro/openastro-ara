import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/models/ws_event_types.dart';

// Samples are the JSON the daemon emits (EquipmentEventPublisherTest and
// FrameEventWireTest pin the same bytes on the C# side).
Map<String, dynamic> _json(String s) => jsonDecode(s) as Map<String, dynamic>;

void main() {
  test('camera.exposure_started payload parses a daemon sample', () {
    final p = CameraExposureStartedPayload.fromJson(_json(
        '{"frame_id":"0b9d3c0e-5a41-4c1e-9f0a-6d2f7c1a8e55","exposure_sec":120.5,'
        '"started_utc":"2026-10-04T21:30:15.2500000Z","kind":"light","filter_name":"Ha"}'));
    expect(p.frameId, '0b9d3c0e-5a41-4c1e-9f0a-6d2f7c1a8e55');
    expect(p.exposureSec, 120.5);
    expect(p.startedUtc, '2026-10-04T21:30:15.2500000Z');
    expect(p.kind, 'light');
    expect(p.filterName, 'Ha');
  });

  test('camera.exposure_started payload takes a null filter and a whole-number exposure', () {
    final p = CameraExposureStartedPayload.fromJson(_json(
        '{"frame_id":"f","exposure_sec":2,"started_utc":"t","kind":"analysis","filter_name":null}'));
    expect(p.exposureSec, 2.0);
    expect(p.filterName, isNull);
  });

  test('camera.exposure_complete payload parses a daemon sample', () {
    final p = CameraExposureCompletePayload.fromJson(_json(
        '{"frame_id":"f","exposure_sec":30,"started_utc":"t","kind":"flat","elapsed_ms":31250}'));
    expect(p.elapsedMs, 31250);
    expect(p.kind, 'flat');
  });

  test('camera.exposure_failed payload parses a daemon sample', () {
    final p = CameraExposureFailedPayload.fromJson(
        _json('{"frame_id":"f","kind":"light","reason":"cancelled"}'));
    expect(p.reason, 'cancelled');
  });

  test('frame.complete payload parses a daemon sample, with and without a filter', () {
    final p = FrameCompletePayload.fromJson(_json(
        '{"frame_id":"f","session_id":"s","frame_type":"darkflat","filter_name":"7\\u0022 Ha"}'));
    expect((p.frameId, p.sessionId, p.frameType, p.filterName), ('f', 's', 'darkflat', '7" Ha'));
    expect(
        FrameCompletePayload.fromJson(_json(
                '{"frame_id":"f","session_id":"s","frame_type":"dark","filter_name":null}'))
            .filterName,
        isNull);
  });

  test('frame.analyzed payload parses a daemon sample, whole HFR or not', () {
    FrameAnalyzedPayload read(String hfr) => FrameAnalyzedPayload.fromJson(
        _json('{"frame_id":"f","hfr":$hfr,"star_count":128}'));
    expect((read('2.3457').hfr, read('2').hfr, read('2').starCount), (2.3457, 2.0, 128));
  });

  test('frame.preview.variant.evicted payload parses a daemon sample', () {
    final p = FramePreviewVariantEvictedPayload.fromJson(_json(
        '{"frame_path":"/store/a.fits","stretch_id":"manual","reason":"lru_eviction"}'));
    expect((p.framePath, p.stretchId, p.reason), ('/store/a.fits', 'manual', 'lru_eviction'));
  });

  test('payloadAs gives the typed payload, and null for a malformed one', () {
    WsEvent event(Map<String, dynamic> payload) => WsEvent(
        type: WsEventTypes.cameraExposureFailed, ts: DateTime.utc(2026), seq: 1, payload: payload);
    final good = {'frame_id': 'f', 'kind': 'light', 'reason': 'cancelled'};
    expect(event(good).payloadAs(CameraExposureFailedPayload.fromJson)?.reason, 'cancelled');
    expect(event({...good, 'reason': 3}).payloadAs(CameraExposureFailedPayload.fromJson), isNull);
    expect(event(const {}).payloadAs(CameraExposureFailedPayload.fromJson), isNull);
  });

  test('a payload missing a required field throws a TypeError', () {
    expect(() => CameraExposureFailedPayload.fromJson(_json('{"frame_id":"f"}')),
        throwsA(isA<TypeError>()));
  });
}
