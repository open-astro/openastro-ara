import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/polar_align.dart';
import '../../state/polar_align/polar_align_routine_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/simple_messages_state.dart' show SimpleStatusOrigin;
import '../../state/settings/polar_align_settings_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import 'polar_align_readout.dart';
import 'polar_aligner_block.dart' show polarAlignerMotorsBusy;
import '../equipment/mount_home_question.dart';

// How sure a Polar Align number is, drawn the same in the Setup panel and
// Simple Mode (ADR 0013 rule 3): the live readout's steadiness (P3), the
// measurement spread the run used (P1), the repeat test (P4) and the guiding
// drift cross-check (P5).

/// An unsigned error with its 1σ: `0.3′ ± 0.8′`, or the value with "accuracy
/// unknown" when there is no σ. Pure — unit-tested.
String polarUnsignedWithSigma(AppLocalizations l, double arcmin, double? sigma) =>
    polarErrorWithSigmaText(l, '${l.decimal(arcmin.abs(), 1)}′', sigma);

/// "2026-12-17 21:04" in local time.
String polarShortDate(DateTime utc) {
  final t = utc.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// In Single, what the rig waits for the user to do: turn a knob and tap, or
/// only tap once the Polar Aligner's motors have turned. Null while a photo is
/// taken or the motors turn.
String? _singleHint(AppLocalizations l, PolarAlignLive live) {
  if (live.frameInProgress || live.waitingForCapture == false) return null;
  if (!polarAlignerMotorsBusy(live)) return l.paSingleHint;
  return live.correction?.state == PolarAlignerStates.measuring ? l.paSingleTapHint : null;
}

/// P3 the live readout's steadiness, or null outside the live loop and when an
/// older rig does not count its readings. In [single] nothing settles by
/// itself: it says what to do, or that the photo is on its way. Null too on
/// numbers that count no more ([PolarAlignLive.shifted]). Pure — unit-tested.
String? polarSteadyText(AppLocalizations l, PolarAlignLive live, {bool single = false}) {
  if (live.shifted) return null;
  final adjusting = live.phase == PolarAlignStates.adjusting;
  if (single && (adjusting || live.phase == PolarAlignStates.paused)) {
    return _singleHint(l, live) ?? l.paReading;
  }
  if (!adjusting || live.liveSamples == null) return null;
  if (live.steady) return l.paSteady;
  return live.liveSamples == 0 ? l.paReading : l.paSettling;
}

/// P1 the spread a run uses when the rig turned less than the setting, in the
/// app's words; the rig's own sentence when the setting is not in. Null when
/// the run uses the full spread. Pure — unit-tested.
String? polarSpreadCutText(AppLocalizations l, PolarAlignLive live, double? settingDeg) {
  final note = live.turnSpreadNote;
  if (note == null) return null;
  final used = live.turnSpreadDeg;
  if (used == null || settingDeg == null) return note;
  return l.paSpreadCut(used.toStringAsFixed(0), settingDeg.toStringAsFixed(0));
}

/// P4 the working line of a repeat test: which measurement is being taken.
/// Null outside one. Pure — unit-tested.
String? polarPrecisionProgressText(AppLocalizations l, PolarAlignLive live) {
  if (!live.precisionRun || !live.isActive) return null;
  final p = live.precision;
  final count = p?.count ?? 3;
  final current = ((p?.done ?? 0) + 1).clamp(1, count);
  return l.paPrecisionMeasuring(current, count);
}

/// P4 a finished (or partly finished) repeat test in plain words: the spread
/// next to what each measurement said. Null before two measurements. Pure —
/// unit-tested.
String? polarPrecisionResultText(AppLocalizations l, PolarAlignPrecision p) {
  final spread = p.spreadTotalArcmin;
  if (spread == null) return null;
  final stated = p.statedSigmaArcmin;
  return stated == null
      ? l.paPrecisionResultNoStated(formatSigmaArcmin(l, spread))
      : l.paPrecisionResult(formatSigmaArcmin(l, spread), formatSigmaArcmin(l, stated));
}

/// P4 whether the stated ± held up: the real spread over half again the
/// stated one says the measurements claimed too much. Null without both.
/// #2519 when the camera moved, that the results agree proves nothing.
/// Pure — unit-tested.
String? polarPrecisionVerdictText(AppLocalizations l, PolarAlignPrecision p) {
  final spread = p.spreadTotalArcmin;
  final stated = p.statedSigmaArcmin;
  if (!p.finished) return null;
  if (p.cameraMoves) return l.paPrecisionCameraMoves;
  if (spread == null || stated == null) return null;
  return spread > 1.5 * stated ? l.paPrecisionOverclaimed : l.paPrecisionHonest;
}

/// P4 an earlier test, for before/after. Pure — unit-tested.
String polarPrecisionPreviousText(AppLocalizations l, PolarAlignPrecisionSummary s) {
  final date = polarShortDate(s.finishedUtc);
  final mean = '${l.decimal(s.meanTotalArcmin.abs(), 1)}′';
  final spread = s.spreadTotalArcmin;
  return spread == null
      ? l.paPrecisionPreviousNoSpread(date, mean)
      : l.paPrecisionPrevious(date, formatSigmaArcmin(l, spread), mean);
}

/// P5 the drift figure: "at least 2.4′", or "about 2.4′ ± 0.7′ (rough)".
/// Pure — unit-tested.
String polarDriftText(AppLocalizations l, PolarAlignDriftCheck d) {
  final value = '${l.decimal(d.errorArcmin.abs(), 1)}′';
  if (d.lowerBound) return l.paDriftAtLeast(value);
  final sigma = d.sigmaArcmin;
  return sigma == null ? l.paDriftAboutRough(value) : l.paDriftAbout(value, formatSigmaArcmin(l, sigma));
}

/// P5 what the drift says next to Polar Align, in plain words: older than the
/// alignment, more or less than it (with why), or in agreement. Null when
/// there is nothing to compare. Pure — unit-tested.
String? polarDriftExplainText(AppLocalizations l, PolarAlignDriftCheck d) {
  if (d.afterAlignment == false) return l.paDriftOlder;
  return switch (d.agreement) {
    PolarAlignDriftAgreement.driftHigher => switch (d.comparedErrorArcmin) {
      final align? => l.paDriftHigher('${l.decimal(align.abs(), 1)}′'),
      null => l.paDriftHigherNoAlign,
    },
    PolarAlignDriftAgreement.driftLower => l.paDriftLower,
    PolarAlignDriftAgreement.agrees => l.paDriftAgrees,
    _ => null,
  };
}

/// P3 the steady chip under the live readout: "Steady" once the readings
/// agree, "Settling…" while they still move; in Single, what to do next.
class PolarSteadyIndicator extends StatelessWidget {
  const PolarSteadyIndicator({super.key, required this.live, this.single = false, this.fontSize = 14});

  final PolarAlignLive live;

  /// The profile's Loop/Single choice is Single.
  final bool single;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final text = polarSteadyText(context.l10n, live, single: single);
    if (text == null) return const SizedBox.shrink();
    final (icon, color) = single && _singleHint(context.l10n, live) != null
        ? (Icons.touch_app_outlined, AraColors.textSecondary)
        : live.steady && !single
        ? (Icons.check_circle_outline, AraColors.accentConnected)
        : (Icons.hourglass_empty, AraColors.textSecondary);
    return Semantics(
      liveRegion: true,
      child: Row(
        key: const Key('polar-steady'),
        mainAxisSize: MainAxisSize.min,
        spacing: AraSpace.s8,
        children: [
          Icon(icon, size: fontSize + 4, color: color),
          Flexible(child: Text(text, style: TextStyle(fontSize: fontSize, color: color))),
        ],
      ),
    );
  }
}

/// P1 the spread note while a run measures (null-safe: nothing when the run
/// uses its full spread).
class PolarSpreadNote extends ConsumerWidget {
  const PolarSpreadNote({super.key, required this.live, this.style});

  final PolarAlignLive live;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setting = ref.watch(polarAlignSettingsProvider).value?.turnSpreadDeg;
    final text = polarSpreadCutText(context.l10n, live, setting);
    if (text == null) return const SizedBox.shrink();
    return Text(
      text,
      key: const Key('polar-spread-note'),
      textAlign: TextAlign.center,
      style: style ?? const TextStyle(fontSize: 14, color: AraColors.accentBusy, height: 1.4),
    );
  }
}

/// P4 the repeat test's lines: progress, the spread beside the stated ±, and
/// the earlier test for before/after. Nothing when there is nothing to say.
class PolarPrecisionView extends StatelessWidget {
  const PolarPrecisionView({super.key, required this.live, this.fontSize = 14});

  final PolarAlignLive live;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = live.precision;
    final previous = p?.previous ?? (p == null ? live.lastPrecision : null);
    final lines = <(String, Key, Color)>[
      if (p != null) ...[
        if (polarPrecisionResultText(l, p) case final t?) (t, const Key('polar-precision-result'), AraColors.textPrimary),
        if (p.meanTotalArcmin case final mean? when p.finished)
          (l.paPrecisionMean(polarUnsignedWithSigma(l, mean, p.spreadTotalArcmin)), const Key('polar-precision-mean'), AraColors.textPrimary),
        if (polarPrecisionVerdictText(l, p) case final t?) (t, const Key('polar-precision-verdict'), AraColors.textSecondary),
      ],
      if (previous != null)
        (polarPrecisionPreviousText(l, previous), const Key('polar-precision-previous'), AraColors.textSecondary),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('polar-precision'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        if (p != null)
          Text(l.paPrecisionTitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, color: AraColors.textPrimary)),
        for (final (text, key, color) in lines)
          Text(text, key: key, textAlign: TextAlign.center, style: TextStyle(fontSize: fontSize, color: color, height: 1.4)),
      ],
    );
  }
}

/// P4 Measure precision: the verify measurement three times from Home without
/// adjusting, to show how far the results really spread.
class PolarMeasurePrecisionButton extends ConsumerWidget {
  const PolarMeasurePrecisionButton({super.key, this.blocked});

  /// Why it is off on this surface (the main camera is busy); null when not.
  final String? blocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final busy = ref.watch(polarAlignActionProvider).busy;
    return Tooltip(
      message: blocked ?? l.paPrecisionMeasureHint,
      child: OutlinedButton.icon(
        key: const Key('polar-measure-precision'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(44, 48)),
        icon: const Icon(Icons.replay),
        label: Text(l.paPrecisionMeasure),
        onPressed: busy || blocked != null
            ? null
            : () => ref.read(polarAlignActionProvider.notifier).run(
                  // Item L — refused for an unverified mount: ask here, then go again.
                  (api) => retryAfterHomeQuestion(
                    context,
                    MountHomeAction.repeatTest,
                    api.measurePrecision,
                  ),
                  describe: failureOfPanel(
                    context,
                    (e) => friendlyError(l, e, action: l.paActionPrecision),
                    origin: SimpleStatusOrigin.polar,
                  ),
                ),
      ),
    );
  }
}

/// P5 the guiding drift cross-check beside the Polar Align result.
class PolarDriftCheckView extends StatelessWidget {
  const PolarDriftCheckView({super.key, required this.drift, this.fontSize = 14});

  final PolarAlignDriftCheck drift;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final explain = polarDriftExplainText(l, drift);
    return Column(
      key: const Key('polar-drift-check'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        Text(polarDriftText(l, drift),
            key: const Key('polar-drift-value'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: fontSize, color: AraColors.textPrimary, height: 1.4)),
        if (explain != null)
          Text(explain,
              key: const Key('polar-drift-explain'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: fontSize,
                height: 1.4,
                color: drift.agreement == PolarAlignDriftAgreement.driftHigher ||
                        drift.agreement == PolarAlignDriftAgreement.driftLower
                    ? AraColors.accentBusy
                    : AraColors.textSecondary,
              )),
      ],
    );
  }
}
