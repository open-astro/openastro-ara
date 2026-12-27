/// A light frame's guiding while it was exposed and its stars' stretch (the
/// daemon's `FrameGuidingDto`), plus tonight's guiding record from
/// `GET /api/v1/stats/guiding-night`. Snake_case wire; defensive parse.
library;

double? _dbl(Object? v) => v is num ? v.toDouble() : null;

/// Where the stars are stretched on the sky.
enum StretchAxis { ra, dec, between }

StretchAxis? _axis(Object? v) => switch (v) {
  'ra' => StretchAxis.ra,
  'dec' => StretchAxis.dec,
  'between' => StretchAxis.between,
  _ => null,
};

class FrameGuiding {
  /// RMS around the frame's mean, arcseconds (as PHD2 measures it).
  final double? raRms;
  final double? decRms;
  final double? totalRms;

  /// The largest single error from the lock point, arcseconds.
  final double? peak;

  /// The exposure began before guiding settled; null when not known.
  final bool? startedUnsettled;

  /// The stars' common long axis in the picture, degrees 0..180.
  final double? elongationAngle;

  /// That axis on the sky; null while the picture's orientation is unknown.
  final StretchAxis? axis;

  /// Far above the night's median (both 1.5 × and median + 3 × MAD).
  final bool rmsHigh;
  final bool stretchHigh;
  final double? nightMedianRms;

  const FrameGuiding({
    this.raRms,
    this.decRms,
    this.totalRms,
    this.peak,
    this.startedUnsettled,
    this.elongationAngle,
    this.axis,
    this.rmsHigh = false,
    this.stretchHigh = false,
    this.nightMedianRms,
  });

  static FrameGuiding? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return FrameGuiding(
      raRms: _dbl(json['ra_rms_arcsec']),
      decRms: _dbl(json['dec_rms_arcsec']),
      totalRms: _dbl(json['total_rms_arcsec']),
      peak: _dbl(json['peak_arcsec']),
      startedUnsettled: json['started_unsettled'] as bool?,
      elongationAngle: _dbl(json['elongation_angle_deg']),
      axis: _axis(json['elongation_axis']),
      rmsHigh: json['rms_high'] == true,
      stretchHigh: json['elongation_high'] == true,
      nightMedianRms: _dbl(json['night_median_rms_arcsec']),
    );
  }
}

/// One change "Ara tunes guiding" made tonight.
class GuidingTuningChange {
  final DateTime at;

  /// `ra_aggressiveness`, `dec_aggressiveness` (fractions 0..1) or `exposure`
  /// (ms).
  final String setting;
  final double from;
  final double to;

  /// `trial`, `kept` or `reverted`.
  final String outcome;

  /// `stars_rounder`, `guiding_better`, `no_worse` or `worse`; null in trial.
  final String? result;

  const GuidingTuningChange({
    required this.at,
    required this.setting,
    required this.from,
    required this.to,
    required this.outcome,
    this.result,
  });

  static GuidingTuningChange? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final at = DateTime.tryParse('${json['at_utc']}');
    final setting = json['setting'];
    if (at == null || setting is! String) return null;
    return GuidingTuningChange(
      at: at,
      setting: setting,
      from: _dbl(json['from']) ?? 0,
      to: _dbl(json['to']) ?? 0,
      outcome: (json['outcome'] as String?) ?? 'trial',
      result: json['result'] as String?,
    );
  }
}

/// A frame tonight whose guiding or stretch stood out.
class FlaggedFrame {
  final String frameId;
  final DateTime captured;
  final String target;
  final FrameGuiding guiding;
  const FlaggedFrame(this.frameId, this.captured, this.target, this.guiding);
}

/// Tonight's guiding: Ara's changes and the frames that stood out.
class GuidingNight {
  final bool tuningEnabled;
  final List<GuidingTuningChange> changes;
  final int measuredFrames;
  final List<FlaggedFrame> flagged;

  const GuidingNight({
    this.tuningEnabled = true,
    this.changes = const [],
    this.measuredFrames = 0,
    this.flagged = const [],
  });

  factory GuidingNight.fromJson(Map<String, dynamic> json) {
    final changes = json['changes'];
    final flagged = json['flagged_frames'];
    return GuidingNight(
      tuningEnabled: json['tuning_enabled'] != false,
      changes: [
        if (changes is List)
          for (final c in changes) ?GuidingTuningChange.fromJson(c),
      ],
      measuredFrames: (json['measured_frames'] as num?)?.toInt() ?? 0,
      flagged: [
        if (flagged is List)
          for (final f in flagged.whereType<Map<String, dynamic>>())
            if (FrameGuiding.fromJson(f['guiding']) case final g?)
              FlaggedFrame(
                '${f['frame_id']}',
                DateTime.tryParse('${f['captured_utc']}') ?? DateTime(0),
                '${f['target_name'] ?? ''}',
                g,
              ),
      ],
    );
  }
}
