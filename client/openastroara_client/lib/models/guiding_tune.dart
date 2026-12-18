import 'guiding_assistant.dart';

/// The Checklist's Guiding step (`GET /api/v1/equipment/guider/tuning`): one
/// Start moves the mount to the tuning spot, calibrates the guider there,
/// then runs the Guiding Assistant. The daemon runs the parts; the client
/// shows them.
class GuidingTune {
  /// idle | moving | calibrating | assistant | review | done | failed | stopped.
  final String state;

  /// This run includes the Guiding Assistant.
  final bool assistantThisRun;
  final GuidingTuneSpot? spot;

  /// Why there is no tuning spot now.
  final String? spotRefusal;
  final GuidingTuneRecord? calibratedTonight;
  final GuidingTuneRecord? assistantLastRun;

  /// The assistant has not run on this guide rig, so it runs tonight.
  final bool assistantNeeded;

  /// Calibrated tonight and the assistant has run on this rig.
  final bool readyTonight;
  final String? error;
  final GuidingTuneNow now;
  final GuidingAssistantStatus? assistant;

  /// The guide darks Ara may guide with are not all built: the card offers
  /// the build.
  final bool darksMissing;

  const GuidingTune({
    this.state = 'idle',
    this.assistantThisRun = false,
    this.spot,
    this.spotRefusal,
    this.calibratedTonight,
    this.assistantLastRun,
    this.assistantNeeded = true,
    this.readyTonight = false,
    this.error,
    this.now = const GuidingTuneNow(),
    this.assistant,
    this.darksMissing = false,
  });

  static const empty = GuidingTune();

  bool get isRunning =>
      state == 'moving' || state == 'calibrating' || state == 'assistant';
  bool get inReview => state == 'review';

  /// 1, 2 or 3 while a part runs (or waits for review: part 3).
  int? get part => switch (state) {
    'moving' => 1,
    'calibrating' => 2,
    'assistant' || 'review' => 3,
    _ => null,
  };

  factory GuidingTune.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic>? obj(String k) => json[k] is Map<String, dynamic>
        ? json[k] as Map<String, dynamic>
        : null;
    String? str(String k) => json[k] is String && (json[k] as String).isNotEmpty
        ? json[k] as String
        : null;
    final spot = obj('spot');
    final cal = obj('calibrated_tonight');
    final last = obj('assistant_last_run');
    final now = obj('now');
    final assistant = obj('assistant');
    return GuidingTune(
      state: str('state') ?? 'idle',
      assistantThisRun: json['assistant_this_run'] == true,
      spot: spot == null ? null : GuidingTuneSpot.fromJson(spot),
      spotRefusal: str('spot_refusal'),
      calibratedTonight: cal == null ? null : GuidingTuneRecord.fromJson(cal),
      assistantLastRun: last == null ? null : GuidingTuneRecord.fromJson(last),
      assistantNeeded: json['assistant_needed'] != false,
      readyTonight: json['ready_tonight'] == true,
      error: str('error'),
      now: now == null ? const GuidingTuneNow() : GuidingTuneNow.fromJson(now),
      assistant: assistant == null
          ? null
          : GuidingAssistantStatus.fromJson(assistant),
      darksMissing: json['darks_missing'] == true,
    );
  }
}

double? _num(Map<String, dynamic> json, String k) {
  final v = json[k];
  return v is num && v.isFinite ? v.toDouble() : null;
}

/// Where the step moves the mount: near the meridian, close to Dec 0.
class GuidingTuneSpot {
  final double raHours;
  final double decDeg;
  final double altitudeDeg;
  final double azimuthDeg;
  const GuidingTuneSpot(
    this.raHours,
    this.decDeg,
    this.altitudeDeg,
    this.azimuthDeg,
  );

  factory GuidingTuneSpot.fromJson(Map<String, dynamic> json) =>
      GuidingTuneSpot(
        _num(json, 'ra_hours') ?? 0,
        _num(json, 'dec_deg') ?? 0,
        _num(json, 'altitude_deg') ?? 0,
        _num(json, 'azimuth_deg') ?? 0,
      );
}

/// A calibration or an assistant run: when, and at which Dec.
class GuidingTuneRecord {
  final DateTime at;
  final double? decDeg;
  const GuidingTuneRecord(this.at, this.decDeg);

  factory GuidingTuneRecord.fromJson(Map<String, dynamic> json) =>
      GuidingTuneRecord(
        DateTime.tryParse(json['at_utc'] as String? ?? '')?.toLocal() ??
            DateTime.fromMillisecondsSinceEpoch(0),
        _num(json, 'dec_deg'),
      );
}

/// The guider settings as the profile holds them now: the "Now" column.
class GuidingTuneNow {
  final int? exposureMs;
  final double? minMoveRaPx;
  final double? minMoveDecPx;
  final String? decGuideMode;
  final bool? backlashEnabled;
  final int? backlashPulseMs;
  final String? decAlgorithm;
  final bool? ditherRaOnly;
  const GuidingTuneNow({
    this.exposureMs,
    this.minMoveRaPx,
    this.minMoveDecPx,
    this.decGuideMode,
    this.backlashEnabled,
    this.backlashPulseMs,
    this.decAlgorithm,
    this.ditherRaOnly,
  });

  factory GuidingTuneNow.fromJson(Map<String, dynamic> json) => GuidingTuneNow(
    exposureMs: _num(json, 'exposure_ms')?.round(),
    minMoveRaPx: _num(json, 'min_move_ra_px'),
    minMoveDecPx: _num(json, 'min_move_dec_px'),
    decGuideMode: json['dec_guide_mode'] is String
        ? json['dec_guide_mode'] as String
        : null,
    backlashEnabled: json['backlash_enabled'] is bool
        ? json['backlash_enabled'] as bool
        : null,
    backlashPulseMs: _num(json, 'backlash_pulse_ms')?.round(),
    decAlgorithm: json['dec_algorithm'] is String
        ? json['dec_algorithm'] as String
        : null,
    ditherRaOnly: json['dither_ra_only'] is bool
        ? json['dither_ra_only'] as bool
        : null,
  );
}
