import 'package:intl/intl.dart' show NumberFormat;

import '../l10n/l10n.dart';

/// A figure with [digits] decimals, with the decimal mark of the text around it:
/// plain Portuguese ('pt', not 'pt_BR') reads English (see l10n.yaml).
String _decimal(AppLocalizations l, double value, int digits) =>
    NumberFormat('0.${'0' * digits}', l.localeName == 'pt' ? 'en' : l.localeName).format(value);

/// A position as Stop Mount and its position check write it ("RA 9.92h, Dec
/// +69.1°"); null when either figure is missing.
String? positionText(
  AppLocalizations l,
  double? raHours,
  double? decDegrees, {
  required int decDigits,
}) => raHours == null || decDegrees == null
    ? null
    : l.poseCheckPosition(
        '${_decimal(l, raHours, 2)}h',
        '${decDegrees >= 0 ? '+' : ''}${_decimal(l, decDegrees, decDigits)}°',
      );

/// §57.4 — `POST /api/v1/platesolve/verify-position`: where the mount actually
/// points after a Stop Mount. The solve beside what the mount reports and where
/// the last slew was aimed; separations in arcminutes.
class VerifyPositionResult {
  final bool success;
  final double? solvedRaHours;
  final double? solvedDecDegrees;
  final double? mountRaHours;
  final double? mountDecDegrees;
  final double? intendedRaHours;
  final double? intendedDecDegrees;
  final double? solvedToMountArcmin;
  final double? solvedToIntendedArcmin;
  final double exposureSeconds;
  final String? note;

  /// The frame the mount's figures are in ("J2000" or "JNOW"); the solve is
  /// J2000. The offsets already account for it; the raw lines say so.
  final String? mountEpoch;

  /// The solve's position angle (degrees), and the angle a still rotator was
  /// synced to by this check; null when none (#1650).
  final double? positionAngleDegrees;
  final double? rotatorSyncedDegrees;

  const VerifyPositionResult({
    required this.success,
    this.solvedRaHours,
    this.solvedDecDegrees,
    this.mountRaHours,
    this.mountDecDegrees,
    this.intendedRaHours,
    this.intendedDecDegrees,
    this.solvedToMountArcmin,
    this.solvedToIntendedArcmin,
    required this.exposureSeconds,
    this.note,
    this.mountEpoch,
    this.positionAngleDegrees,
    this.rotatorSyncedDegrees,
  });

  factory VerifyPositionResult.fromJson(Map<String, dynamic> json) {
    double? d(String k) => (json[k] as num?)?.toDouble();
    return VerifyPositionResult(
      success: json['success'] == true,
      solvedRaHours: d('solved_ra_hours'),
      solvedDecDegrees: d('solved_dec_degrees'),
      mountRaHours: d('mount_ra_hours'),
      mountDecDegrees: d('mount_dec_degrees'),
      intendedRaHours: d('intended_ra_hours'),
      intendedDecDegrees: d('intended_dec_degrees'),
      solvedToMountArcmin: d('solved_to_mount_arcmin'),
      solvedToIntendedArcmin: d('solved_to_intended_arcmin'),
      exposureSeconds: d('exposure_seconds') ?? 0,
      note: json['note'] as String?,
      mountEpoch: json['mount_epoch'] as String?,
      positionAngleDegrees: d('position_angle_degrees'),
      rotatorSyncedDegrees: d('rotator_synced_degrees'),
    );
  }

  /// The lines the post-stop modal shows, in order: first whether the image
  /// solved. [note] is the daemon's own words. Pure — unit-tested.
  List<String> lines(AppLocalizations l) {
    String pos(double? ra, double? dec) =>
        positionText(l, ra, dec, decDigits: 2) ?? l.verifyUnknown;
    // The mount's frame, when it is not the solve's J2000: the raw lines can
    // differ by ~20′ of precession next to a tiny offset.
    final frame = mountEpoch == 'JNOW' ? ' (JNow)' : '';
    String compared(double? ra, double? dec, double? arcmin) {
      final position = '${pos(ra, dec)}$frame';
      // Offsets only make sense against a solve.
      if (!success || arcmin == null) return position;
      return l.verifyOffset(
        position,
        arcmin < 1
            ? '${(arcmin * 60).round()}″'
            : arcmin < 120
            ? '${_decimal(l, arcmin, 1)}′'
            : '${_decimal(l, arcmin / 60, 1)}°',
      );
    }

    return [
      success
          ? l.verifySolved(pos(solvedRaHours, solvedDecDegrees))
          : l.verifyNotSolved,
      l.verifyMountReports(
        compared(mountRaHours, mountDecDegrees, solvedToMountArcmin),
      ),
      if (intendedRaHours != null)
        l.verifyAimedAt(
          compared(intendedRaHours, intendedDecDegrees, solvedToIntendedArcmin),
        ),
      ?note,
    ];
  }
}
