import '../services/mount_pose_reason.dart';
import '../util/slew_rates.dart';
import 'mount_spec_sheet.dart';
import 'equipment_device_status.dart';

/// Mount (telescope) capabilities (read once on connect, nullable until then):
/// which actions the device supports, so the panel enables only the controls
/// that will work.
class MountCapabilities {
  final bool canSlew;
  final bool canSync;
  final bool canPark;
  final bool canUnpark;
  final bool canSetTracking;
  final bool canFindHome;
  final bool canMoveAxis;

  /// #2173 — the driver says its Find Home is a real home-sensor search
  /// (AlpacaBridge's `findhomeissensorsearch`, read once per connect): a Home
  /// seen to run that ends at Home then clears an unverified position by
  /// itself, for every reason. False when the daemon or driver does not say.
  final bool homeIsSensorSearch;

  /// The drive rates the mount offers, by their ASCOM names ("Sidereal",
  /// "Lunar", "Solar", "King"); empty when it didn't say (#1649).
  final List<String> trackingRates;

  /// Legacy endpoint list of the pad's MoveAxis rate bands (deg/sec,
  /// ascending): both ends of every band, a zero minimum dropped. Kept for
  /// daemons that predate [axisRateBands]; read through [padRateBands].
  final List<double> axisRatesDegPerSec;

  /// The pad's MoveAxis rate bands (#1126): the non-empty intersections of the
  /// primary axis's AxisRates `[min, max]` bands with the secondary axis's
  /// (#1230), ascending, so one picked rate is honoured as given on both axes.
  /// A discrete rate is `min == max`; "any speed up to max" has `min` 0. Empty
  /// when the mount reports none or the daemon predates the field.
  final List<SlewRateBand> axisRateBands;

  /// #1264 — the bridge's spec sheet for this mount, when the driver ships one.
  final MountSpecSheet? specs;

  /// The telescope the driver reports, in mm; null when it doesn't (most
  /// mounts NotImplement FocalLength / ApertureDiameter).
  final double? focalLengthMm;
  final double? apertureMm;

  const MountCapabilities({
    required this.canSlew,
    required this.canSync,
    required this.canPark,
    required this.canUnpark,
    required this.canSetTracking,
    required this.canFindHome,
    this.canMoveAxis = false,
    this.homeIsSensorSearch = false,
    this.trackingRates = const [],
    this.axisRatesDegPerSec = const [],
    this.axisRateBands = const [],
    this.specs,
    this.focalLengthMm,
    this.apertureMm,
  });

  /// The bands the speed picker is built from: [axisRateBands] when the daemon
  /// sent them, else the legacy endpoint list read the way it always was (one
  /// rate is "up to max", two are one band, three or more are discrete steps).
  List<SlewRateBand> get padRateBands => axisRateBands.isNotEmpty
      ? axisRateBands
      : slewRateBandsFromLegacyRates(axisRatesDegPerSec);

  static double? _mm(Object? v) => v is num && v > 0 ? v.toDouble() : null;

  factory MountCapabilities.fromJson(Map<String, dynamic> json) => MountCapabilities(
        canSlew: json['can_slew'] as bool? ?? false,
        canSync: json['can_sync'] as bool? ?? false,
        canPark: json['can_park'] as bool? ?? false,
        canUnpark: json['can_unpark'] as bool? ?? false,
        canSetTracking: json['can_set_tracking'] as bool? ?? false,
        canFindHome: json['can_find_home'] as bool? ?? false,
        canMoveAxis: json['can_move_axis'] as bool? ?? false,
        homeIsSensorSearch: json['home_is_sensor_search'] as bool? ?? false,
        trackingRates: [
          for (final r in json['supported_sidereal_rates'] as List<dynamic>? ?? const [])
            if (r is String) r,
        ],
        specs: MountSpecSheet.fromJson(json['mount_specs']),
        focalLengthMm: _mm(json['focal_length_mm']),
        apertureMm: _mm(json['aperture_diameter_mm']),
        axisRatesDegPerSec: (json['move_axis_rates_deg_per_sec'] as List<dynamic>?)
                ?.map((e) {
                  if (e is! num) {
                    throw FormatException(
                        'mount "move_axis_rates_deg_per_sec" element is not a num (${e.runtimeType})');
                  }
                  return e.toDouble();
                })
                .toList() ??
            const [],
        axisRateBands: (json['move_axis_rate_bands_deg_per_sec'] as List<dynamic>?)
                ?.map((e) {
                  if (e is! Map<String, dynamic>) {
                    throw FormatException(
                        'mount "move_axis_rate_bands_deg_per_sec" element is not an object (${e.runtimeType})');
                  }
                  final min = e['min'];
                  final max = e['max'];
                  if (min is! num || max is! num) {
                    throw const FormatException(
                        'mount "move_axis_rate_bands_deg_per_sec" band needs numeric "min" and "max"');
                  }
                  return SlewRateBand(min.toDouble(), max.toDouble());
                })
                .toList() ??
            const [],
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MountCapabilities &&
          other.canSlew == canSlew &&
          other.canSync == canSync &&
          other.canPark == canPark &&
          other.canUnpark == canUnpark &&
          other.canSetTracking == canSetTracking &&
          other.canFindHome == canFindHome &&
          other.canMoveAxis == canMoveAxis &&
          other.homeIsSensorSearch == homeIsSensorSearch &&
          _listEq(other.trackingRates, trackingRates) &&
          _listEq(other.axisRatesDegPerSec, axisRatesDegPerSec) &&
          _listEq(other.axisRateBands, axisRateBands) &&
          other.specs == specs);

  static bool _listEq<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(canSlew, canSync, canPark, canUnpark,
      canSetTracking, canFindHome, canMoveAxis, homeIsSensorSearch,
      Object.hashAll(trackingRates),
      Object.hashAll(axisRatesDegPerSec),
      Object.hashAll(axisRateBands), specs);
}

/// Live status of the connected ASCOM Telescope
/// (`GET /api/v1/equipment/telescope` → `TelescopeDto`). `runtimeState` is the
/// device activity (idle / slewing / tracking / parked / unparking / error),
/// distinct from the connection [connectionState].
class MountStatus extends EquipmentDeviceStatus {
  final String deviceId;
  @override
  final String name;
  @override
  final EquipmentConnectionState connectionState;

  final MountCapabilities? capabilities;
  final String runtimeState;
  final double? rightAscensionHours;
  final double? declinationDegrees;
  /// The destination of the last equatorial slew/sync — the mount's own
  /// TargetRA/TargetDec bookkeeping (null when the mount can't report it or
  /// no target has been commanded yet).
  final double? targetRightAscensionHours;
  final double? targetDeclinationDegrees;

  /// The frame of these coordinates: the mount's own, 'J2000' or 'JNOW'
  /// (#2367). Null while the rig has not read it, and from an older rig.
  final String? mountEpoch;
  final bool tracking;
  final bool parked;
  final bool atHome;

  /// The drive rate now ("Sidereal", "Lunar", …); null when the mount can't
  /// say (#1649).
  final String? trackingRate;

  /// The rig does not trust the mount's reported position (#2070): it reported
  /// Home right after it connected, as a mount without absolute encoders does
  /// after a power loss wherever it points, or its position jumped with nothing
  /// commanded. GoTo, Park and Polar Align are refused until Home is confirmed
  /// by eye (#2173: after an unconfirmed stop only, a Home search that ends at
  /// Home is enough). Home itself stays allowed on any mount that can find Home.
  final bool positionUnverified;

  /// Why [positionUnverified] (`at_home_on_connect`, `pose_jump_on_reconnect`,
  /// `at_home_without_command`, `pose_jump_in_session`, `stop_unconfirmed`);
  /// null when trusted.
  final String? positionUnverifiedReason;

  /// [positionUnverifiedReason], decoded (ADR 0022 rule 5); null when trusted.
  MountPoseReason? get poseReason => positionUnverified
      ? MountPoseReason.fromToken(positionUnverifiedReason) ??
            MountPoseReason.poseJumpInSession
      : null;

  /// Item L — where the mount points on the sky, from the rig: altitude and
  /// azimuth (degrees, azimuth from north through east; null without a site),
  /// and the pier side ('east' | 'west'; null when the mount cannot say).
  final double? altitudeDegrees;
  final double? azimuthDegrees;
  final String? sideOfPier;

  /// #2066: the position is unverified because polar alignment could not
  /// confirm the mount stopped (or the mount reconnected while it ran), not
  /// because of a power loss.
  bool get positionUnverifiedByStop =>
      positionUnverifiedReason == stopUnconfirmedReason;

  /// The `position_unverified_reason` a polar alignment's unconfirmed stop
  /// sets (#2066).
  static const stopUnconfirmedReason = 'stop_unconfirmed';

  MountStatus({
    required this.deviceId,
    required this.name,
    required this.connectionState,
    required this.capabilities,
    required this.runtimeState,
    required this.rightAscensionHours,
    required this.declinationDegrees,
    this.targetRightAscensionHours,
    this.targetDeclinationDegrees,
    this.mountEpoch,
    required this.tracking,
    required this.parked,
    required this.atHome,
    this.trackingRate,
    this.positionUnverified = false,
    this.positionUnverifiedReason,
    this.altitudeDegrees,
    this.azimuthDegrees,
    this.sideOfPier,
  });

  /// The mount is mid-slew (the only long-running motion; tracking is steady).
  @override
  bool get isBusy => runtimeState == 'slewing' || runtimeState == 'unparking';

  factory MountStatus.fromJson(Map<String, dynamic> json) {
    final caps = json['capabilities'];
    final runtime = json['runtime'];
    final r = runtime is Map<String, dynamic> ? runtime : const <String, dynamic>{};
    return MountStatus(
      deviceId: json['device_id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      connectionState: equipmentConnectionStateOf(json),
      capabilities:
          caps is Map<String, dynamic> ? MountCapabilities.fromJson(caps) : null,
      runtimeState: r['state'] as String? ?? '',
      rightAscensionHours: (r['right_ascension_hours'] as num?)?.toDouble(),
      declinationDegrees: (r['declination_degrees'] as num?)?.toDouble(),
      targetRightAscensionHours:
          (r['target_right_ascension_hours'] as num?)?.toDouble(),
      targetDeclinationDegrees:
          (r['target_declination_degrees'] as num?)?.toDouble(),
      mountEpoch: r['mount_epoch'] as String?,
      tracking: r['tracking'] as bool? ?? false,
      parked: r['parked'] as bool? ?? false,
      atHome: r['at_home'] as bool? ?? false,
      trackingRate: r['tracking_rate'] as String?,
      positionUnverified: r['position_unverified'] as bool? ?? false,
      positionUnverifiedReason: r['position_unverified_reason'] as String?,
      altitudeDegrees: (r['altitude_degrees'] as num?)?.toDouble(),
      azimuthDegrees: (r['azimuth_degrees'] as num?)?.toDouble(),
      sideOfPier: r['side_of_pier'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MountStatus &&
          other.deviceId == deviceId &&
          other.name == name &&
          other.connectionState == connectionState &&
          other.capabilities == capabilities &&
          other.runtimeState == runtimeState &&
          other.rightAscensionHours == rightAscensionHours &&
          other.declinationDegrees == declinationDegrees &&
          other.targetRightAscensionHours == targetRightAscensionHours &&
          other.targetDeclinationDegrees == targetDeclinationDegrees &&
          other.mountEpoch == mountEpoch &&
          other.tracking == tracking &&
          other.parked == parked &&
          other.atHome == atHome &&
          other.trackingRate == trackingRate &&
          other.positionUnverified == positionUnverified &&
          other.positionUnverifiedReason == positionUnverifiedReason &&
          other.altitudeDegrees == altitudeDegrees &&
          other.azimuthDegrees == azimuthDegrees &&
          other.sideOfPier == sideOfPier);

  @override
  int get hashCode => Object.hash(deviceId, name, connectionState, capabilities,
      runtimeState, rightAscensionHours, declinationDegrees,
      targetRightAscensionHours, targetDeclinationDegrees, mountEpoch,
      tracking, parked, atHome, trackingRate, positionUnverified, positionUnverifiedReason,
      altitudeDegrees, azimuthDegrees, sideOfPier);
}

/// Format right ascension (decimal hours, [0, 24)) as `HHh MMm SSs`. Clamped to
/// the ASCOM range so a bad sensor read can't produce negative components.
String formatRaHours(double? hours) {
  if (hours == null) return '—';
  final totalSeconds = (hours.clamp(0.0, 24.0) * 3600).round();
  final h = (totalSeconds ~/ 3600) % 24;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  return '${_two(h)}h ${_two(m)}m ${_two(s)}s';
}

/// Format declination (decimal degrees, [-90, 90]) as `±DD° MM′ SS″` — same
/// arcsecond resolution as [formatRaHours]. Clamped to the ASCOM range.
String formatDecDegrees(double? degrees) {
  if (degrees == null) return '—';
  final clamped = degrees.clamp(-90.0, 90.0);
  final sign = clamped < 0 ? '-' : '+';
  final totalArcsec = (clamped.abs() * 3600).round();
  final d = totalArcsec ~/ 3600;
  final m = (totalArcsec % 3600) ~/ 60;
  final s = totalArcsec % 60;
  return '$sign${_two(d)}° ${_two(m)}′ ${_two(s)}″';
}

String _two(int v) => v.toString().padLeft(2, '0');
