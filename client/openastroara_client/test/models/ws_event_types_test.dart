import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/models/ws_event_types.dart';

// Samples are the JSON the daemon emits (EquipmentEventPublisherTest,
// EquipmentEventWireTest, SlewEventWatchTest, SwitchReadbackWatchTest and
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

  test('equipment.state_changed payload parses a daemon sample, and a flag it does not carry is null', () {
    EquipmentStateChangedPayload read(String more) => EquipmentStateChangedPayload.fromJson(_json(
        '{"device_type":"telescope","device_id":null,"device_name":"EQ6-R","state":"connected"$more}'));
    final p = read('');
    expect((p.deviceType, p.deviceId, p.deviceName, p.state), ('telescope', null, 'EQ6-R', 'connected'));
    expect((p.detailsReady, p.removed), (null, null));
    expect((read(',"details_ready":true').detailsReady, read(',"removed":true').removed), (true, true));
  });

  test('the three connection events parse a daemon sample', () {
    final json = _json('{"device_type":"camera","device_id":"cam-1","device_name":null,"state":"error"}');
    final a = EquipmentConnectedPayload.fromJson(json);
    final b = EquipmentDisconnectedPayload.fromJson(json);
    final c = EquipmentConnectionFailedPayload.fromJson(json);
    const all = ('camera', 'cam-1', null, 'error');
    expect((a.deviceType, a.deviceId, a.deviceName, a.state), all);
    expect((b.deviceType, b.deviceId, b.deviceName, b.state), all);
    expect((c.deviceType, c.deviceId, c.deviceName, c.state), all);
  });

  test('equipment.fault payload parses a daemon sample', () {
    final p = EquipmentFaultPayload.fromJson(_json(
        '{"device_type":"camera","device_id":"cam-1","device_name":"ASI2600","kind":"tracking_lost",'
        '"details":null,"detected_utc":"2026-07-10T04:00:00.0000000Z"}'));
    expect((p.deviceType, p.deviceId, p.deviceName), ('camera', 'cam-1', 'ASI2600'));
    expect((p.kind, p.details, p.detectedUtc), ('tracking_lost', null, '2026-07-10T04:00:00.0000000Z'));
  });

  test('equipment.filter_wheel.manual_swap payload parses a daemon sample', () {
    final p = FilterWheelManualSwapPayload.fromJson(_json(
        '{"device_type":"filterwheel","pending_slot":null,"pending_name":null,"current_slot":1,"current_name":"Ha"}'));
    expect((p.deviceType, p.pendingSlot, p.pendingName, p.currentSlot, p.currentName), ('filterwheel', null, null, 1, 'Ha'));
  });

  test('switch.value_mismatch payload parses a daemon sample', () {
    final p = SwitchValueMismatchPayload.fromJson(_json(
        '{"device_id":"switch-under-test","device_name":"Bench Power Box","port_id":0,"port_name":"Heater",'
        '"commanded":1,"read_back":0,"tolerance_pct":5}'));
    expect((p.deviceId, p.deviceName, p.portId, p.portName), ('switch-under-test', 'Bench Power Box', 0, 'Heater'));
    expect((p.commanded, p.readBack, p.tolerancePct), (1.0, 0.0, 5.0));
  });

  test('telescope slew payloads parse a daemon sample, with and without a position', () {
    final s = TelescopeSlewStartedPayload.fromJson(
        _json('{"target_ra_hours":9.925881,"target_dec_degrees":69,"ra_hours":5.5,"dec_degrees":-20}'));
    expect((s.targetRaHours, s.targetDecDegrees, s.raHours, s.decDegrees), (9.925881, 69.0, 5.5, -20.0));
    final c = TelescopeSlewCompletePayload.fromJson(
        _json('{"final_ra_hours":5.5,"final_dec_degrees":-20,"duration_seconds":23.456}'));
    expect((c.finalRaHours, c.finalDecDegrees, c.durationSeconds), (5.5, -20.0, 23.456));
    final a = TelescopeSlewAbortedPayload.fromJson(
        _json('{"halted_ra_hours":null,"halted_dec_degrees":null,"reason":"user_request"}'));
    expect((a.haltedRaHours, a.haltedDecDegrees, a.reason), (null, null, 'user_request'));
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
