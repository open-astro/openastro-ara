import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/cursor_page.dart';
import 'package:openastroara/models/fault_row.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/models/ws_event_types.dart';
import 'package:openastroara/state/faults/faults_state.dart';
import 'package:openastroara/widgets/status_indicator.dart';

import '../../support/equipment_events.dart';

WsEvent _event(String type, Map<String, dynamic> payload,
        {int seq = 1, DateTime? ts}) =>
    WsEvent(
        type: type,
        ts: ts ?? DateTime.utc(2026, 7, 10, 4),
        seq: seq,
        payload: payload);

WsEvent _fault(String deviceType, String kind, {DateTime? ts}) =>
    _event(WsEventTypes.equipmentFault, equipmentFault(deviceType, kind), ts: ts);

void main() {
  group('faultKindLevel', () {
    test('recovery-tracked kinds are red, everything else amber', () {
      expect(faultKindLevel('disconnected'), StatusLevel.error);
      expect(faultKindLevel('tracking_lost'), StatusLevel.error);
      expect(faultKindLevel('stall_timeout'), StatusLevel.busy);
      expect(faultKindLevel('value_mismatch'), StatusLevel.busy);
      expect(faultKindLevel('op_error'), StatusLevel.busy);
      expect(faultKindLevel('cooling_drift'), StatusLevel.busy);
      expect(faultKindLevel('some_future_kind'), StatusLevel.busy);
    });

    test('degraded is amber but standing: no TTL, cleared by recovered or a connect', () {
      expect(faultKindLevel('degraded'), StatusLevel.busy);
      expect(isStandingFaultKind('degraded'), isTrue);
      expect(isStandingFaultKind('disconnected'), isTrue);
      expect(isStandingFaultKind('op_error'), isFalse);
      expect(isStandingFaultKind('some_future_kind'), isFalse);

      final acc = ActiveFaultsAccumulator();
      final t0 = DateTime.utc(2026, 10, 16, 4);
      acc.apply(_fault('filterwheel', 'degraded', ts: t0));
      expect(acc.prune(t0.add(const Duration(hours: 2))), isNull,
          reason: 'a degraded wheel stays amber until its reads come back');
      expect(acc.snapshot.byDeviceType['filterwheel']!.level, StatusLevel.busy);

      // The device's own recovery (reads back) clears it...
      final recovered = acc.apply(_event(WsEventTypes.equipmentFaultActionTaken, {
        'device_type': 'filterwheel',
        'kind': 'degraded',
        'action': 'recovered',
        'source': 'device_reads',
      }, ts: t0.add(const Duration(minutes: 3))));
      expect(recovered, isNotNull);
      expect(acc.snapshot.byDeviceType, isNot(contains('filterwheel')));

      // A same-rank one-shot on the same device does not displace the standing
      // entry: a filter change failing with op_error mid-outage must not let the
      // TTL prune turn the chip green while the wheel is still broken.
      acc.apply(_fault('filterwheel', 'degraded', ts: t0));
      expect(acc.apply(_fault('filterwheel', 'op_error', ts: t0.add(const Duration(minutes: 1)))), isNull);
      expect(acc.snapshot.byDeviceType['filterwheel']!.kind, 'degraded');
      expect(acc.prune(t0.add(const Duration(minutes: 30))), isNull, reason: 'still standing');
      // A worse fault still takes over, and a standing kind replaces a one-shot of equal rank.
      acc.apply(_fault('filterwheel', 'disconnected', ts: t0.add(const Duration(minutes: 2))));
      expect(acc.snapshot.byDeviceType['filterwheel']!.kind, 'disconnected');
      acc.apply(_event(WsEventTypes.equipmentFaultActionTaken, {'device_type': 'filterwheel', 'action': 'recovered'}, ts: t0.add(const Duration(minutes: 3))));
      acc.apply(_fault('filterwheel', 'op_error', ts: t0.add(const Duration(minutes: 4))));
      expect(acc.apply(_fault('filterwheel', 'degraded', ts: t0.add(const Duration(minutes: 5)))), isNotNull);
      expect(acc.snapshot.byDeviceType['filterwheel']!.kind, 'degraded');
      acc.apply(_event(WsEventTypes.equipmentFaultActionTaken, {'device_type': 'filterwheel', 'action': 'recovered'}, ts: t0.add(const Duration(minutes: 6))));

      // ...and so does a fresh connect (the user reconnected it by hand).
      acc.apply(_fault('camera', 'degraded', ts: t0));
      final connected = acc.apply(_event(WsEventTypes.equipmentConnected, equipmentState('camera'), ts: t0.add(const Duration(minutes: 1))));
      expect(connected, isNotNull);
      expect(acc.snapshot.byDeviceType, isNot(contains('camera')));
    });
  });

  group('blendFaultLevel', () {
    test('worst-of: a fault shows through a healthier base, never softens it',
        () {
      expect(blendFaultLevel(StatusLevel.connected, StatusLevel.error),
          StatusLevel.error);
      expect(blendFaultLevel(StatusLevel.connected, StatusLevel.busy),
          StatusLevel.busy);
      expect(blendFaultLevel(StatusLevel.error, StatusLevel.busy),
          StatusLevel.error);
      expect(blendFaultLevel(StatusLevel.connected, null),
          StatusLevel.connected);
      expect(blendFaultLevel(StatusLevel.disconnected, StatusLevel.error),
          StatusLevel.error);
    });
  });

  group('ActiveFaultsAccumulator', () {
    test('a fault event enters the standing set with its kind level', () {
      final acc = ActiveFaultsAccumulator();
      final snap = acc.apply(_fault('camera', 'disconnected'));
      expect(snap, isNotNull);
      final fault = snap!.byDeviceType['camera'];
      expect(fault, isNotNull);
      expect(fault!.level, StatusLevel.error);
      expect(fault.kind, 'disconnected');
      expect(fault.deviceName, 'Test Device');
      expect(fault.details, '3 probes failed');
    });

    test('non-fault and malformed events do not fold', () {
      final acc = ActiveFaultsAccumulator();
      expect(acc.apply(_event('sequence.progress', {})), isNull);
      expect(acc.apply(_event(WsEventTypes.equipmentFault, {'kind': 'op_error'})),
          isNull, reason: 'device_type-less fault is unattributable');
      expect(acc.apply(_event(WsEventTypes.equipmentFault, {'device_type': 'camera'})),
          isNull, reason: 'kind-less fault is unclassifiable');
    });

    test('a fault or a connect with a field of a wrong type changes nothing', () {
      final acc = ActiveFaultsAccumulator()..apply(_fault('camera', 'disconnected'));
      expect(acc.apply(_event(WsEventTypes.equipmentFault, {...equipmentFault('dome', 'op_error'), 'details': 3})), isNull);
      expect(acc.apply(_event(WsEventTypes.equipmentConnected, {'device_type': 'camera', 'state': 1})), isNull);
      expect(acc.snapshot.byDeviceType.keys, ['camera']);
    });

    test('an advisory never softens a standing red fault', () {
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'disconnected'));
      expect(acc.apply(_fault('camera', 'op_error')), isNull);
      expect(acc.snapshot.byDeviceType['camera']!.level, StatusLevel.error);
    });

    test('a red fault replaces a standing advisory', () {
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'op_error'));
      final snap = acc.apply(_fault('camera', 'disconnected'));
      expect(snap!.byDeviceType['camera']!.level, StatusLevel.error);
    });

    test('only the recovered action clears; in-flight and gave_up keep it', () {
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'disconnected'));
      for (final action in ['sequence_paused', 'reconnecting', 'gave_up']) {
        expect(
            acc.apply(_event(WsEventTypes.equipmentFaultActionTaken,
                {'device_type': 'camera', 'action': action})),
            isNull,
            reason: '$action must not clear the standing fault');
      }
      final snap = acc.apply(_event(WsEventTypes.equipmentFaultActionTaken,
          {'device_type': 'camera', 'action': 'recovered'}));
      expect(snap, isNotNull);
      expect(snap!.byDeviceType, isEmpty);
    });

    test('a released action clears like recovered (the server resolves the row)', () {
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('telescope', 'disconnected'));
      final snap = acc.apply(_event(WsEventTypes.equipmentFaultActionTaken,
          {'device_type': 'telescope', 'action': 'released'}));
      expect(snap, isNotNull);
      expect(snap!.byDeviceType, isEmpty,
          reason: 'a user who disconnected the mount must not keep a red chip');
    });

    test('equipment.connected heals a red fault but leaves an advisory', () {
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'disconnected'));
      acc.apply(_fault('switch', 'value_mismatch'));
      final snap = acc.apply(_event(
          WsEventTypes.equipmentConnected, {'device_type': 'camera', 'state': 'connected'}));
      expect(snap, isNotNull);
      expect(snap!.byDeviceType.containsKey('camera'), isFalse);
      expect(
          acc.apply(_event(WsEventTypes.equipmentConnected,
              {'device_type': 'switch', 'state': 'connected'})),
          isNull,
          reason: 'a reconnect does not retract a port read-back mismatch');
      expect(acc.snapshot.byDeviceType.containsKey('switch'), isTrue);
    });

    test('prune ages out advisories, never red faults', () {
      final t0 = DateTime.utc(2026, 7, 10, 4);
      final acc = ActiveFaultsAccumulator(advisoryTtl: const Duration(minutes: 10));
      acc.apply(_fault('camera', 'disconnected', ts: t0));
      acc.apply(_fault('switch', 'value_mismatch', ts: t0));
      expect(acc.prune(t0.add(const Duration(minutes: 5))), isNull,
          reason: 'nothing old enough yet');
      final snap = acc.prune(t0.add(const Duration(minutes: 11)));
      expect(snap, isNotNull);
      expect(snap!.byDeviceType.containsKey('switch'), isFalse,
          reason: 'the stale advisory ages out');
      expect(snap.byDeviceType.containsKey('camera'), isTrue,
          reason: 'a red fault holds until its clear signal');
    });

    test('seed folds fresh unresolved history and skips stale/resolved rows',
        () {
      final now = DateTime.utc(2026, 7, 10, 4);
      FaultRow row(String type, String kind,
              {Duration age = Duration.zero, DateTime? resolved}) =>
          FaultRow(
            id: 'f-$type-$kind',
            sessionId: null,
            detectedUtc: now.subtract(age),
            equipmentType: type,
            equipmentId: 'dev-1',
            equipmentName: 'Seeded Device',
            faultType: kind,
            details: null,
            actionTaken: null,
            resolvedUtc: resolved,
          );

      final acc = ActiveFaultsAccumulator();
      final snap = acc.seed([
        row('telescope', 'tracking_lost', age: const Duration(hours: 8)),
        row('switch', 'value_mismatch', age: const Duration(minutes: 5)),
        row('dome', 'op_error', age: const Duration(hours: 1)),
        row('focuser', 'disconnected', age: const Duration(days: 3)),
        row('rotator', 'disconnected', resolved: now),
      ], now);

      expect(snap, isNotNull);
      final types = snap!.byDeviceType;
      expect(types['telescope']!.level, StatusLevel.error,
          reason: 'an overnight red fault seeds red');
      expect(types['switch']!.level, StatusLevel.busy,
          reason: 'a fresh advisory seeds amber');
      expect(types.containsKey('dome'), isFalse,
          reason: 'an advisory past its TTL is stale');
      expect(types.containsKey('focuser'), isFalse,
          reason: 'a red row past the stale guard would redden a healthy '
              'chip with no clear signal in sight');
      expect(types.containsKey('rotator'), isFalse,
          reason: 'resolved rows never seed');
    });

    test('a seed racing a live clear never resurrects the fault', () {
      final now = DateTime.utc(2026, 7, 10, 4);
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'disconnected', ts: now));
      acc.apply(_event(WsEventTypes.equipmentFaultActionTaken,
          {'device_type': 'camera', 'action': 'recovered'}));
      // The history read was in flight when `recovered` arrived — its stale
      // unresolved row lands afterwards and must not re-redden the chip.
      final snap = acc.seed([
        FaultRow(
          id: 'f1',
          sessionId: null,
          detectedUtc: now.subtract(const Duration(minutes: 1)),
          equipmentType: 'camera',
          equipmentId: 'dev-1',
          equipmentName: 'Cam',
          faultType: 'disconnected',
          details: null,
          actionTaken: 'reconnecting',
          resolvedUtc: null,
        ),
      ], now);
      expect(snap, isNull);
      expect(acc.snapshot.byDeviceType, isEmpty);
    });

    test('a fault genuinely newer than the clear still seeds', () {
      final now = DateTime.utc(2026, 7, 10, 4);
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'disconnected', ts: now));
      acc.apply(_event(WsEventTypes.equipmentFaultActionTaken,
          {'device_type': 'camera', 'action': 'recovered'}, ts: now));
      // A NEW fault fired while the socket was down (event dropped) — the
      // link-up reseed must still surface it; the clear guard is scoped to
      // rows the clear supersedes, not a permanent per-device flag.
      final later = now.add(const Duration(minutes: 30));
      final snap = acc.seed([
        FaultRow(
          id: 'f2',
          sessionId: null,
          detectedUtc: later,
          equipmentType: 'camera',
          equipmentId: 'dev-1',
          equipmentName: 'Cam',
          faultType: 'disconnected',
          details: null,
          actionTaken: null,
          resolvedUtc: null,
        ),
      ], later.add(const Duration(minutes: 1)));
      expect(snap, isNotNull);
      expect(snap!.byDeviceType['camera']!.level, StatusLevel.error);
    });

    test('live state always wins over a seed', () {
      final now = DateTime.utc(2026, 7, 10, 4);
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('camera', 'disconnected', ts: now));
      final snap = acc.seed([
        FaultRow(
          id: 'f1',
          sessionId: null,
          detectedUtc: now.subtract(const Duration(minutes: 2)),
          equipmentType: 'camera',
          equipmentId: 'dev-1',
          equipmentName: 'Older Seed',
          faultType: 'op_error',
          details: null,
          actionTaken: null,
          resolvedUtc: null,
        ),
      ], now);
      expect(snap, isNull, reason: 'the seed never downgrades a live red');
      expect(acc.snapshot.byDeviceType['camera']!.kind, 'disconnected');
    });

    test('worstFor spans multiple wire tokens and returns null when clean', () {
      final acc = ActiveFaultsAccumulator();
      acc.apply(_fault('flatdevice', 'op_error'));
      final snap = acc.snapshot;
      expect(snap.worstFor(const {'covercalibrator', 'flatdevice'}),
          StatusLevel.busy);
      expect(snap.worstFor(const {'camera'}), isNull);
    });
  });

  group('resync with the rig (#2502)', () {
    final now = DateTime.utc(2026, 7, 10, 5);
    FaultRow row(String type, String kind, Duration ago) => FaultRow.fromJson({
          'id': '$type-$kind',
          'equipment_type': type,
          'fault_type': kind,
          'detected_utc': now.subtract(ago).toIso8601String(),
        });
    ActiveFaultsAccumulator with2Faults() => ActiveFaultsAccumulator()
      ..apply(_fault('focuser', 'disconnected', ts: now.subtract(const Duration(hours: 1))))
      ..apply(_fault('rotator', 'disconnected', ts: now.subtract(const Duration(hours: 2))));
    CursorPage<FaultRow> page(List<FaultRow> rows, {bool more = false}) =>
        CursorPage(items: rows, nextCursor: null, hasMore: more);

    test('a held fault that the rig has resolved goes, one it still has stays', () {
      final acc = with2Faults();
      final snap = acc.resync(
          page([row('rotator', 'disconnected', const Duration(hours: 2))]), now);
      expect(snap!.byDeviceType.keys, ['rotator']);
      expect(
          acc.resync(
              page([row('rotator', 'disconnected', const Duration(hours: 2))]), now),
          isNull,
          reason: 'the same answer changes nothing');
    });

    test('a device that an event just told of stays as it is', () {
      final acc = with2Faults();
      // The event is newer than the answer: its row is not in it yet.
      acc.resync(page(const []), now, live: {('focuser', 'disconnected')});
      expect(acc.snapshot.byDeviceType.keys, ['focuser']);
      // And the row of a fault that just ended is still in it.
      acc.apply(_event(WsEventTypes.equipmentFaultActionTaken,
          {'device_type': 'camera', 'action': 'recovered'}, ts: now));
      acc.resync(page([row('camera', 'disconnected', const Duration(minutes: 1))]), now,
          live: {('focuser', 'disconnected')});
      expect(acc.snapshot.byDeviceType.keys, ['focuser']);
    });

    test('a cut-off page ends no fault that is older than its last row', () {
      final acc = with2Faults();
      acc.resync(page([row('camera', 'op_error', const Duration(minutes: 90))], more: true), now);
      expect(acc.snapshot.byDeviceType.keys, ['rotator']);
    });
  });
}
