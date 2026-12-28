import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/services/mount_pose_reason.dart';
import 'package:openastroara/util/slew_rates.dart';

void main() {
  test('fromJson reads the TelescopeDto envelope (caps + runtime)', () {
    final m = MountStatus.fromJson(const {
      'device_id': 'mount-0',
      'name': 'EQ6-R',
      'state': 'connected',
      'capabilities': {
        'can_slew': true,
        'can_sync': true,
        'can_park': true,
        'can_unpark': true,
        'can_set_tracking': true,
        'can_pulse_guide': true,
        'can_find_home': false,
        'supported_sidereal_rates': ['sidereal', 'lunar'],
      },
      'runtime': {
        'state': 'slewing',
        'right_ascension_hours': 5.5,
        'declination_degrees': -12.25,
        'tracking': true,
        'parked': false,
        'at_home': false,
      },
    });
    expect(m.connectionState, EquipmentConnectionState.connected);
    expect(m.capabilities!.canPark, isTrue);
    expect(m.capabilities!.canFindHome, isFalse);
    expect(m.rightAscensionHours, 5.5);
    expect(m.declinationDegrees, -12.25);
    expect(m.tracking, isTrue);
    expect(m.isBusy, isTrue); // slewing
  });

  test('reads an unverified position and its reason; absent means trusted (#2070)', () {
    final m = MountStatus.fromJson(const {
      'state': 'connected',
      'runtime': {
        'state': 'idle',
        'at_home': true,
        'position_unverified': true,
        'position_unverified_reason': 'at_home_on_connect',
      },
    });
    expect(m.positionUnverified, isTrue);
    expect(m.positionUnverifiedReason, 'at_home_on_connect');
    final older = MountStatus.fromJson(const {
      'state': 'connected',
      'runtime': {'state': 'idle'},
    });
    expect(older.positionUnverified, isFalse, reason: 'an older daemon');
    expect(older == m, isFalse);
  });

  test('absent caps parse null; parked runtime is not busy', () {
    final parked = MountStatus.fromJson(const {
      'state': 'connected',
      'runtime': {'state': 'parked', 'tracking': false, 'parked': true},
    });
    expect(parked.capabilities, isNull);
    expect(parked.parked, isTrue);
    expect(parked.isBusy, isFalse);
    expect(parked.rightAscensionHours, isNull);

    final preConnect = MountStatus.fromJson(const {'state': 'connecting'});
    expect(preConnect.capabilities, isNull);
  });

  test('reads the MoveAxis rate bands beside the legacy endpoint list (#1126)',
      () {
    final m = MountStatus.fromJson(const {
      'state': 'connected',
      'capabilities': {
        'can_move_axis': true,
        'move_axis_rates_deg_per_sec': [6.0],
        'move_axis_rate_bands_deg_per_sec': [
          {'min': 0.0, 'max': 6.0},
        ],
      },
      'runtime': {'state': 'idle'},
    });
    expect(m.capabilities!.axisRatesDegPerSec, [6.0]);
    expect(m.capabilities!.axisRateBands, [const SlewRateBand(0.0, 6.0)]);
    expect(m.capabilities!.padRateBands, [const SlewRateBand(0.0, 6.0)]);

    // An older daemon sends only the endpoint list: the pad bands derive from it.
    final legacy = MountStatus.fromJson(const {
      'state': 'connected',
      'capabilities': {
        'can_move_axis': true,
        'move_axis_rates_deg_per_sec': [2.0, 6.0],
      },
      'runtime': {'state': 'idle'},
    });
    expect(legacy.capabilities!.axisRateBands, isEmpty);
    expect(legacy.capabilities!.padRateBands, [const SlewRateBand(2.0, 6.0)]);

    // Bands take part in equality so a reconnect to different hardware re-seeds
    // the picker.
    final discrete = MountStatus.fromJson(const {
      'state': 'connected',
      'capabilities': {
        'can_move_axis': true,
        'move_axis_rates_deg_per_sec': [6.0],
        'move_axis_rate_bands_deg_per_sec': [
          {'min': 6.0, 'max': 6.0},
        ],
      },
      'runtime': {'state': 'idle'},
    });
    expect(discrete.capabilities, isNot(equals(m.capabilities)));
  });

  test('RA/Dec sexagesimal formatters', () {
    expect(formatRaHours(5.5), '05h 30m 00s');
    expect(formatRaHours(0), '00h 00m 00s');
    expect(formatRaHours(null), '—');
    expect(formatRaHours(-0.5), '00h 00m 00s'); // clamped to [0, 24)
    expect(formatDecDegrees(-12.25), '-12° 15′ 00″');
    expect(formatDecDegrees(45.5), '+45° 30′ 00″');
    expect(formatDecDegrees(null), '—');
    expect(formatDecDegrees(120), '+90° 00′ 00″'); // clamped to [-90, 90]
  });

  // #2367 — an older rig, and one that has not read it yet, say nothing.
  test('reads which frame the mount counts its coordinates in', () {
    MountStatus read(String? epoch) => MountStatus.fromJson({
      'state': 'connected',
      'runtime': {'state': 'idle', 'mount_epoch': ?epoch},
    });
    expect(read('J2000').mountEpoch, 'J2000');
    expect(read(null).mountEpoch, isNull);
    expect(read('J2000'), isNot(read('JNOW')));
  });

  // Item L — where the mount points on the sky, and its pier side.
  test("reads the mount's Alt/Az, pier side and the decoded reason", () {
    final m = MountStatus.fromJson(const {
      'state': 'connected',
      'runtime': {
        'state': 'idle',
        'altitude_degrees': 40.04,
        'azimuth_degrees': 0.02,
        'side_of_pier': 'west',
        'position_unverified': true,
        'position_unverified_reason': 'at_home_on_connect',
      },
    });
    expect(m.altitudeDegrees, 40.04);
    expect(m.azimuthDegrees, 0.02);
    expect(m.sideOfPier, 'west');
    expect(m.poseReason, MountPoseReason.atHomeOnConnect);
  });
}
