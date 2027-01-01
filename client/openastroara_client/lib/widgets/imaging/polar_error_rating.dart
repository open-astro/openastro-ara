import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/pa_residual.dart';
import '../../models/polar_align.dart';
import '../../theme/ara_colors.dart';

/// §45.10 color zones: red > 1°, yellow 10′–1°, green < 10′. Pure — unit-tested.
Color zoneColor(double? totalErrorArcmin) {
  final total = totalErrorArcmin;
  if (total == null) return AraColors.textSecondary;
  if (total >= 60.0) return AraColors.accentError;
  if (total >= 10.0) return AraColors.accentBusy;
  return AraColors.accentConnected;
}

/// Total polar error in the unit people read most easily: arcseconds under
/// 10′ (`48″`), arcminutes under 1° (`24′`), degrees above (`1.5°`), with
/// the unit spelled out. English without [l]. Pure — unit-tested.
(String, String) formatPoleOffset(double arcmin, [AppLocalizations? l]) {
  l ??= lookupAppLocalizations(const Locale('en'));
  final a = arcmin.abs();
  // Compare the ROUNDED figure, so 59.7′ reads 1.0° rather than "60′".
  final arcsec = (a * 60).round();
  if (arcsec < 600) return ('$arcsec″', l.polarOffsetArcseconds);
  final arcminutes = a.round();
  if (arcminutes < 60) return ('$arcminutes′', l.polarOffsetArcminutes);
  return ('${l.decimal(a / 60, 1)}°', l.polarOffsetDegrees);
}

/// Plain-English verdict for a total polar error (label, what it means): the
/// Polar Align quality card's bands, shared with the guiding strip's
/// residual-from-guiding readout. English without [l]. Pure — unit-tested.
(String, String) polarErrorRating(double arcmin, [AppLocalizations? l]) {
  l ??= lookupAppLocalizations(const Locale('en'));
  return switch (polarVerdictFor(arcmin)) {
    'excellent' => (l.polarVerdictExcellent, l.polarVerdictExcellentMeaning),
    'very_good' => (l.polarVerdictVeryGood, l.polarVerdictVeryGoodMeaning),
    'good' => (l.polarVerdictGood, l.polarRatingGoodMeaning),
    'rough' => (l.polarVerdictRough, l.polarRatingRoughMeaning),
    _ => (l.polarVerdictFarOff, l.polarRatingFarOffMeaning),
  };
}

/// The daemon's verdict token for a total error — the same bands as
/// `PolarAlignService.VerdictFor` (`excellent` ≤1′, `very_good` ≤3′, `good`
/// ≤10′, `rough` ≤30′, else `far_off`).
String polarVerdictFor(double arcmin) {
  final a = arcmin.abs();
  if (a <= 1) return 'excellent';
  if (a <= 3) return 'very_good';
  if (a <= 10) return 'good';
  if (a <= 30) return 'rough';
  return 'far_off';
}

/// #2072 what a Polar Align rating rates (Joey, 2026-11-21): the total error
/// plus twice its 1σ, so a noisy "0.2′ ± 1.3′" never reads Excellent. Without a
/// σ (an older daemon) the error alone. Both are taken at 0.01′, as the
/// daemon's `RatedErrorArcmin` takes them, so an unrounded value rates in the
/// daemon's band. Pure — unit-tested.
double polarRatedArcmin(double totalArcmin, double? sigmaArcmin) =>
    _hundredths(totalArcmin.abs()) + 2 * _hundredths(sigmaArcmin ?? 0);

double _hundredths(double arcmin) => (arcmin * 100).round() / 100;

/// #2072 a result's verdict token: with the result's σ, the bands on the
/// error plus twice its σ (the daemon's own rule, `RatedErrorArcmin`); without
/// one, the daemon's token, or the bands on the total for a token this build
/// does not know. Pure — unit-tested.
///
/// #2519 [polarNotRated] when the camera moved while the mount turned.
String polarCheckVerdict(PolarAlignCheckResult r) {
  if (r.cameraMoves) return polarNotRated;
  final sigma = r.totalSigmaArcmin;
  if (sigma != null) return polarVerdictFor(polarRatedArcmin(r.totalErrorArcmin, sigma));
  return _verdicts.contains(r.verdict) ? r.verdict : polarVerdictFor(r.totalErrorArcmin);
}

/// The verdict token of a result that is too rough to rate (#2519).
const polarNotRated = 'not_rated';

const _verdicts = {'excellent', 'very_good', 'good', 'rough', 'far_off'};

/// The icon for [polarErrorRating]'s band.
IconData polarErrorRatingIcon(double arcmin) {
  final a = arcmin.abs();
  if (a <= 1) return Icons.verified_outlined;
  if (a <= 3) return Icons.thumb_up_outlined;
  if (a <= 10) return Icons.check_circle_outline;
  if (a <= 30) return Icons.warning_amber_rounded;
  return Icons.error_outline;
}

String _clock(double seconds) {
  final s = seconds.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String _localTime(DateTime utc) {
  final t = utc.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// #1311 / #2072 — a finished polar-alignment residual in words: what the
/// figure measures (a lower bound from the guide star's Dec drift without Dec
/// corrections, taken after Align) with its uncertainty, the drift and hour angle it came from,
/// and tonight's Polar Align result to compare. When the two disagree, the
/// causes are named. For tooltips.
String paResidualDetail(AppLocalizations l, PaResidual r) {
  final error = formatPoleOffset(r.paErrorMinArcmin ?? 0, l).$1;
  final uncertainty = r.uncertaintyArcmin;
  final duration = _clock(r.sampleSeconds);
  final driftRate = r.driftArcsecPerMin?.abs();
  final drift = driftRate == null ? null : l.decimal(driftRate, 2);
  final ha = r.hourAngleHours;
  final hours = ha == null ? null : '${ha < 0 ? '−' : '+'}${l.decimal(ha.abs(), 1)}';
  final align = r.alignErrorArcmin;
  final alignText = align == null ? null : formatPoleOffset(align, l).$1;
  final lines = <String>[
    uncertainty == null
        ? l.paResidualDetailFigure(duration, error)
        : l.paResidualDetailFigureSigma(duration, error, formatPoleOffset(uncertainty, l).$1),
    if (drift != null && hours != null)
      l.paResidualDetailDriftAtHourAngle(drift, hours)
    else if (drift != null)
      l.paResidualDetailDrift(drift)
    else if (hours != null)
      l.paResidualDetailHourAngle(hours),
    l.paResidualDetailLowerBound,
    // #2072 both figures with their 1σ when Align carries its own.
    if (r.aboveAlign && alignText != null && r.alignSigmaArcmin != null && uncertainty != null)
      l.paResidualDetailDisagreeSigma(
          alignText, formatPoleOffset(r.alignSigmaArcmin!, l).$1, error, formatPoleOffset(uncertainty, l).$1)
    else if (r.aboveAlign && alignText != null)
      l.paResidualDetailDisagree(alignText, error)
    else if (r.backlash)
      l.paResidualDetailBacklash
    else if (!r.reliable)
      l.paResidualDetailNoisy,
    if (alignText != null && r.alignTooRough && !r.aboveAlign)
      l.paResidualDetailAlignRough(alignText, formatPoleOffset(r.alignSigmaArcmin!, l).$1)
    else if (alignText != null)
      r.alignEndedUtc == null
          ? l.paResidualDetailAlign(alignText)
          : l.paResidualDetailAlignAt(alignText, _localTime(r.alignEndedUtc!)),
  ];
  return lines.join('\n');
}

/// What an `unavailable` reason means, in the user's words.
String paResidualReasonText(AppLocalizations l, String? reason) => switch (reason) {
  'lock_shift' => l.paResidualReasonLockShift,
  'ao' => l.paResidualReasonAo,
  'guiding_not_holding' => l.paResidualReasonGuidingNotHolding,
  'settle_failed' => l.paResidualReasonSettleFailed,
  'mount_not_tracking' => l.paResidualReasonMountNotTracking,
  'dec_pulses' => l.paResidualReasonDecPulses,
  'no_calibration' => l.paResidualReasonNoCalibration,
  'no_pixel_scale' => l.paResidualReasonNoPixelScale,
  _ => l.paResidualReasonNoFit,
};

/// "m:ss" for a measurement's progress.
String paResidualClock(double seconds) => _clock(seconds);
