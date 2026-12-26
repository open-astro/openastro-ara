import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../status_indicator.dart' show StatusBlink;
import '../../l10n/l10n.dart';

import '../../models/bahtinov_focus.dart';
import '../../models/equipment_device_status.dart';
import '../../state/equipment/focuser_state.dart';
import '../../state/focus/autofocus_live_state.dart';
import '../../state/focus/bahtinov_focus_state.dart';
import '../../state/settings/autofocus_settings_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../fit_pane.dart';
import 'focus_section.dart';
import 'guide_focus_card.dart' show GuideFocusHint, TurnAdvice, TurnHint;
import '../../util/friendly_error.dart';
import '../adaptive_dialog.dart';
import '../adaptive_controls.dart';

/// Setup → Smart Focus → Main telescope with "Bahtinov mask" picked (#1299):
/// the user fits the mask, points at a bright star and turns the focuser while
/// the daemon measures the spikes on every frame. The card shows the star crop
/// with the three fitted lines, the central spike's signed offset from the X as
/// the big number, advice relative to the last move, and the trend; Finish asks
/// for the mask to come off before anything else uses the camera.
class BahtinovFocusCard extends ConsumerStatefulWidget {
  /// The Autofocus | Bahtinov mask picker, drawn in the title row.
  final Widget methodSelector;

  /// #1542 — the nudge and Stop, so the readout can be watched while focusing.
  final Widget? manualFocus;
  const BahtinovFocusCard({super.key, required this.methodSelector, this.manualFocus});

  @override
  ConsumerState<BahtinovFocusCard> createState() => _BahtinovFocusCardState();

  /// The card's headline and its colour. Pure — unit-tested.
  static (String, Color) headlineFor(AppLocalizations l, BahtinovFocusLive live) {
    final status = live.status;
    final latest = status.steady;
    if (live.finished) {
      return status.hasMeasurement && status.lastSteady?.withinZone == true
          ? (l.bahtinovInFocusMaskOff, AraColors.accentConnected)
          : (l.bahtinovMaskOff, AraColors.textPrimary);
    }
    if (status.state == BahtinovFocusStates.error) {
      return (l.bahtinovCameraError, AraColors.accentError);
    }
    if (status.active) {
      if (latest == null) return (l.bahtinovWaitingFirst, AraColors.textPrimary);
      if (!latest.detected) return (bahtinovHint(l, status).title, AraColors.accentWarning);
      final px = formatOffset(l, latest.offsetPx!.abs());
      if (latest.withinZone) return (l.bahtinovInFocusPx(px), AraColors.accentConnected);
      final hint = bahtinovHint(l, status);
      return (
        l.bahtinovHintPx(hint.title, px),
        hint.advice == TurnAdvice.turnBack ? AraColors.accentWarning : AraColors.textPrimary,
      );
    }
    if (status.lastSteady case final last?) {
      return (l.bahtinovStoppedLast(formatOffset(l, last.offsetPx!.abs())), AraColors.textPrimary);
    }
    return (l.bahtinovFitMask, AraColors.textPrimary);
  }
}

class _BahtinovFocusCardState extends ConsumerState<BahtinovFocusCard> {
  // Null until a segment is picked: the daemon then takes the profile's autofocus
  // exposure, so the card sends no default of its own (#1544).
  double? _exposureSec;
  // Up to 8 s: on a small image scale the spikes are faint (a 2 s RedCat 51
  // frame put the weakest one at the detector's limit), and the exposure is
  // the cleanest gain in signal.
  static const _exposures = [0.5, 1.0, 2.0, 4.0, 8.0];
  // 2× by default: a 256-px crop in a ~400-px box shows a short-spike pattern
  // (a few dozen px) too small to judge; long spikes can go back to 1×.
  int _zoom = 2;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final live = ref.watch(bahtinovFocusProvider);
    final focuser = ref.watch(focuserProvider).asData?.value;
    final focuserConnected = focuser?.connectionState == EquipmentConnectionState.connected;
    final autofocusRunning = ref.watch(autofocusLiveProvider.select((s) => s.run.isRunning));
    final status = live.status;
    final active = status.active;
    // The steadied (median) reading drives the headline, the hero and the
    // Finish verdict; the per-frame value is on the picture and the trend.
    final latest = status.steady;
    final hasData = live.frame != null || latest != null;
    final measured = status.hasMeasurement;
    final (headline, headlineColor) = BahtinovFocusCard.headlineFor(l10n, live);

    // Null until the profile's copy is in from the rig: the line leaves it out.
    final exposure = active && status.exposureSec > 0
        ? status.exposureSec
        : _exposureSec ?? ref.watch(autofocusSettingsProvider.select((s) => s.value?.exposureSeconds))?.toDouble();
    final subhead = [
      if (focuserConnected && focuser != null) ...[
        l10n.focusFocuserAt('${focuser.position ?? '—'}'),
        focuser.name,
      ] else
        l10n.bahtinovManualFocuser,
      l10n.focusMethodBahtinov,
      if (exposure != null) l10n.bahtinovFrameLength(_seconds(l10n, exposure)),
    ].join(' · ');

    final busySpinner = const SizedBox(
        width: 14, height: 14, child: AdaptiveProgressIndicator(strokeWidth: 2));
    final startStop = active
        ? FilledButton.tonalIcon(
            onPressed: live.busy ? null : () => ref.read(bahtinovFocusProvider.notifier).stop(),
            icon: live.busy ? busySpinner : const Icon(Icons.stop_rounded, size: 18),
            label: Text(l10n.focusNudgeStop),
          )
        : FilledButton.icon(
            onPressed: live.busy || autofocusRunning
                ? null
                : () => ref.read(bahtinovFocusProvider.notifier).start(exposureSec: _exposureSec),
            icon: live.busy ? busySpinner : const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(hasData ? l10n.focusStartAgain : l10n.gsStart),
          );
    final canFinish = measured && !live.finished;
    final within = active && latest?.withinZone == true;
    final finish = !canFinish
        ? null
        : within
            ? FilledButton.icon(
                onPressed: live.busy ? null : () => _finish(context),
                style: FilledButton.styleFrom(
                  backgroundColor: AraColors.accentConnected,
                  foregroundColor: AraColors.onBrightFill,
                ),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: Text(l10n.bahtinovFinish),
              )
            : OutlinedButton.icon(
                onPressed: live.busy ? null : () => _finish(context),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: Text(l10n.bahtinovFinish),
              );

    return FocusSection(
      title: l10n.focusMainTelescope,
      helpKey: 'setup.focusing.bahtinov',
      titleTrailing: widget.methodSelector,
      headline: headline,
      headlineColor: headlineColor,
      subhead: subhead,
      action: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [?finish, startStop],
      ),
      secondaryAction: SegmentedButton<double>(
        segments: [
          for (final e in _exposures) ButtonSegment(value: e, label: Text(_seconds(l10n, e))),
        ],
        selected: {?_exposureSec},
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        // Tapping the picked segment again goes back to the autofocus exposure.
        onSelectionChanged: active ? null : (s) => setState(() => _exposureSec = s.isEmpty ? null : s.first),
      ),
      child: FitColumn(
        children: [
          if (widget.manualFocus case final manual?) ...[
            manual,
            const SizedBox(height: 16),
          ],
          if (live.error != null || status.error != null) ...[
            InlineNotice.error(
                live.error == null ? status.error! : failureReason(l10n, live.error!)),
            const SizedBox(height: 16),
          ],
          if (autofocusRunning && !active) ...[
            InlineNotice.info(l10n.bahtinovAutofocusRunning),
            const SizedBox(height: 16),
          ],
          if (live.finished) ...[
            InlineNotice.info(status.lastSteady?.withinZone == true
                ? l10n.bahtinovFinishedInFocus
                : l10n.bahtinovFinishedNotInFocus),
            const SizedBox(height: 16),
          ] else if (measured && !status.zoneFromOptics) ...[
            InlineNotice.info(
                // One line on a laptop screen, so the readout keeps its height.
                l10n.bahtinovZoneNoOptics(formatOffset(l10n, status.zonePx))),
            const SizedBox(height: 16),
          ],
          if (!hasData)
            FitFill(child: EmptyState(
              icon: Icons.flare,
              title: l10n.bahtinovFitMask,
              message: l10n.bahtinovStartDetail,
            ))
          else ...[
            FitFill(child: FitBand(builder: (context, width, height) {
              // The trend keeps a fixed strip; the picture and the readout
              // take the rest of the height the window leaves.
              final short = AraBreakpoints.isShort(context);
              final trendHeight = short ? 100.0 : (width * 0.11).clamp(140.0, 200.0);
              final trend = SizedBox(height: trendHeight, child: BahtinovTrendChart(status: status));
              Widget frame(double h) => BahtinovFrameView(
                frame: live.frame,
                overlay: live.overlay,
                offsetPx: status.latest?.offsetPx,
                live: active,
                frameWidth: status.frameWidth,
                frameHeight: status.frameHeight,
                crop: status.frameCrop,
                picked: status.hasPick,
                onPick: active ? (x, y) => unawaited(ref.read(bahtinovFocusProvider.notifier).pick(x, y)) : null,
                onClearPick: active && status.hasPick ? () => unawaited(ref.read(bahtinovFocusProvider.notifier).clearPick()) : null,
                zoom: _zoom,
                onZoom: (z) => setState(() => _zoom = z),
                caption: latest == null
                    ? null
                    : [
                        l10n.focusFrameNumber('${latest.seq}'),
                        if (latest.peakAdu > 0) l10n.bahtinovPeakAdu('${l10n.decimal(latest.peakAdu / 1000, 1)}k'),
                      ].join(' · '),
                height: h,
              );
              final hero = _Hero(status: status);
              if (short && width >= AraBreakpoints.sideBySide(context)) {
                // A laptop screen: the readout takes the full height on the
                // right so its hint and facts stay in view; the picture and
                // the trend share the left column.
                final total = math.max(height, 240.0);
                return SizedBox(
                  height: total,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: (width - 16) * 5 / 8,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [frame(total - trendHeight - 12), const SizedBox(height: 12), trend],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: hero),
                    ],
                  ),
                );
              }
              if (width >= AraBreakpoints.sideBySide(context)) {
                // The frame stays 4:3 and takes up to 5/8 of the width; the
                // readout gets the rest. Past that the band stops growing.
                final band = math.max(height - trendHeight - 16, short ? 136.0 : 200.0);
                final frameWidth = math.min(band * 4 / 3, (width - 16) * 5 / 8);
                final h = math.min(band, frameWidth * 0.75);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: h,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: frameWidth, child: frame(h)),
                          const SizedBox(width: 16),
                          Expanded(child: hero),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    trend,
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  frame((width * 0.75).clamp(220.0, 480.0)),
                  const SizedBox(height: 12),
                  hero,
                  const SizedBox(height: 16),
                  trend,
                ],
              );
            })),
          ],
        ],
      ),
    );
  }

  Future<void> _finish(BuildContext context) async {
    if (await confirmMaskRemoved(context) && mounted) {
      await ref.read(bahtinovFocusProvider.notifier).finish();
    }
  }
}

/// Ask the user to take the mask off. True once they say it is off. Shown by
/// Finish and before switching the card back to Autofocus.
Future<bool> confirmMaskRemoved(BuildContext context) async {
  final ok = await showAdaptiveAlert<bool>(
    context: context,
    builder: (context) => adaptiveAlertDialog(
      icon: const Icon(Icons.flare, color: AraColors.accentWarning),
      title: Text(context.l10n.bahtinovRemoveMask),
      content: Text(context.l10n.bahtinovMaskQuestionDetail),
      actions: [
        adaptiveDialogAction(
          context,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.l10n.bahtinovNotYet),
        ),
        adaptiveDialogAction(
          context,
          filled: true,
          isDefault: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.l10n.bahtinovMaskRemoved),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// The Autofocus | Bahtinov mask picker in the main telescope card's title row.
/// Locked while either method runs; leaving Bahtinov with a session that never
/// finished asks for the mask to come off first.
class MainFocusMethodSelector extends ConsumerWidget {
  final MainFocusMethod method;
  const MainFocusMethodSelector({super.key, required this.method});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final autofocusRunning = ref.watch(autofocusLiveProvider.select((s) => s.run.isRunning));
    final bahtinov = ref.watch(bahtinovFocusProvider);
    final locked = autofocusRunning || bahtinov.status.active || bahtinov.busy;
    return Tooltip(
      message: locked ? context.l10n.focusMethodLocked : '',
      child: SegmentedButton<MainFocusMethod>(
        segments: [
          // Each label stays on one line: on a narrow card it shrinks, and is not cut.
          for (final (value, label) in [
            (MainFocusMethod.autofocus, context.l10n.focusAutofocus),
            (MainFocusMethod.bahtinov, context.l10n.focusMethodBahtinov),
          ])
            ButtonSegment(value: value, label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, softWrap: false))),
        ],
        selected: {method},
        // The check mark would take the room of the picked label.
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          // Material gives a locked pick no fill, and then nothing says which method runs.
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
              states.containsAll(const {WidgetState.selected, WidgetState.disabled})
                  ? AraColors.textSecondary.withValues(alpha: 0.24)
                  : null),
        ),
        onSelectionChanged: locked
            ? null
            : (s) async {
                final next = s.first;
                if (next == MainFocusMethod.autofocus &&
                    bahtinov.status.hasMeasurement &&
                    !bahtinov.finished) {
                  if (!await confirmMaskRemoved(context)) return;
                  await ref.read(bahtinovFocusProvider.notifier).finish();
                }
                ref.read(mainFocusMethodProvider.notifier).pick(next);
              },
      ),
    );
  }
}

/// The next 1–2–5 step at or above [v] (an axis limit that labels cleanly).
double _niceCeil(double v) {
  final magnitude = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
  for (final step in const [1.0, 2.0, 5.0, 10.0]) {
    if (step * magnitude >= v - 1e-9) return step * magnitude;
  }
  return 10 * magnitude;
}

/// The offset with a true minus sign and two decimals ("−1.80").
String formatOffset(AppLocalizations l, double px, {bool signed = false}) {
  final text = l.decimal(px.abs(), 2);
  if (!signed || px.abs() < 0.005) return text;
  return px < 0 ? '−$text' : '+$text';
}

String _seconds(AppLocalizations l, double s) => s == s.roundToDouble() ? '${s.round()} s' : '${l.decimalSign('$s')} s';

/// What to do with the focuser next. The offset's sign says which side of
/// focus the star is on, but which way that is on the focuser depends on how
/// the mask sits and how the image is flipped — so, as on the guide camera, the
/// advice is relative to the user's LAST move. The offset is linear in
/// defocus, so the size of the next move follows from the last one.
///
/// Pure — unit-tested. Compares a 3-frame median with the plateau before the
/// last move: the latest earlier 3-frame median that differs by more than the
/// noise allowance. Comparing with a fixed number of frames back instead
/// forgot the move after a couple of seconds of fast frames and said
/// "Holding" while the user was still deciding where to turn next.
GuideFocusHint bahtinovHint(AppLocalizations l, BahtinovFocusStatus status, {int lookback = 3}) {
  final latest = status.latest;
  if (latest == null) {
    return GuideFocusHint(TurnAdvice.wait, l.bahtinovWaiting, l.bahtinovWaitingDetail);
  }
  if (!latest.detected) {
    return switch (latest.problem) {
      BahtinovProblems.noStar => GuideFocusHint(TurnAdvice.noStars, l.bahtinovNoStar, l.bahtinovNoStarDetail),
      BahtinovProblems.nearEdge => GuideFocusHint(TurnAdvice.noStars, l.bahtinovNearEdge, l.bahtinovNearEdgeDetail),
      _ => GuideFocusHint(TurnAdvice.noStars, l.bahtinovNoSpikes, l.bahtinovNoSpikesDetail),
    };
  }
  final zone = status.zonePx;
  if (latest.withinZone) {
    return GuideFocusHint(TurnAdvice.atBest, l.bahtinovInFocus,
        status.zoneUm != null
            ? l.bahtinovInFocusZoneDetail(status.zoneUm!.toStringAsFixed(0))
            : l.bahtinovInFocusDetail);
  }
  final offsets = [
    for (final s in status.recent)
      if (s.detected && s.offsetPx != null) s.offsetPx!,
  ];
  final firstMove = GuideFocusHint(TurnAdvice.hold, l.bahtinovMakeMove, l.bahtinovMakeMoveDetail);
  if (offsets.length <= lookback) return firstMove;
  final now = _medianEndingAt(offsets, offsets.length - 1);
  final tolerance = math.max(zone / 2, 0.15);
  double? earlier;
  for (var end = offsets.length - 1 - lookback; end >= 2; end--) {
    final m = _medianEndingAt(offsets, end);
    // A plateau, not a frame taken while the focuser was still turning:
    // sizing the next move from a mid-move reading said "twice" for "a third".
    if ((m - now).abs() > tolerance && _spreadEndingAt(offsets, end) <= 2 * tolerance) {
      earlier = m;
      break;
    }
  }
  if (earlier == null) return firstMove;
  final moved = now - earlier;
  if (now.sign != earlier.sign && earlier.abs() > zone) {
    return GuideFocusHint(TurnAdvice.turnBack, l.bahtinovGoBack,
        l.bahtinovPassedDetail(_moveSize(l, now.abs() / moved.abs())));
  }
  if (now.abs() < earlier.abs()) {
    return GuideFocusHint(TurnAdvice.keepGoing, l.bahtinovKeepGoing,
        l.bahtinovKeepGoingDetail(_moveSize(l, now.abs() / moved.abs())));
  }
  return GuideFocusHint(TurnAdvice.turnBack, l.bahtinovGoBack, l.bahtinovWrongWayDetail);
}

/// A move as a multiple of the last one, in words.
String _moveSize(AppLocalizations l, double r) {
  if (r < 0.29) return l.bahtinovMoveQuarter;
  if (r < 0.42) return l.bahtinovMoveThird;
  if (r < 0.65) return l.bahtinovMoveHalf;
  if (r < 0.85) return l.bahtinovMoveThreeQuarters;
  if (r < 1.25) return l.bahtinovMoveSame;
  if (r < 1.75) return l.bahtinovMoveOneAndHalf;
  if (r < 2.5) return l.bahtinovMoveTwice;
  return l.bahtinovMoveSeveral;
}

double _spreadEndingAt(List<double> values, int end) {
  final window = values.sublist(end - 2, end + 1);
  return window.reduce(math.max) - window.reduce(math.min);
}

double _medianEndingAt(List<double> values, int end) {
  final start = end - 2 < 0 ? 0 : end - 2;
  final window = [for (var i = start; i <= end; i++) values[i]]..sort();
  final n = window.length;
  return n.isOdd ? window[n ~/ 2] : (window[n ~/ 2 - 1] + window[n ~/ 2]) / 2;
}

const double _heroFont = 88;
// A short window keeps the readout's caption in view under the figure.
const double _heroFontShort = 52;
const double _statFont = 24;
const double _statFontShort = 20;
const double _textFont = 14;
const _tabular = [FontFeature.tabularFigures()];

/// The signed offset as the big number, the zone under it, the advice capsule,
/// then the session facts.
class _Hero extends StatelessWidget {
  final BahtinovFocusStatus status;
  const _Hero({required this.status});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final latest = status.steady;
    final offset = latest?.detected == true ? latest!.offsetPx : null;
    final within = latest?.withinZone == true;
    final zone = formatOffset(l10n, status.zonePx);
    final defocus = latest?.defocusUm;
    final sub = [
      'px',
      if (offset != null && defocus != null) l10n.bahtinovUmFromFocus(defocus.abs().toStringAsFixed(0)),
      l10n.focusInFocusWithin(zone),
    ].join(' · ');
    final best = status.bestOffsetPx;
    // A short window tightens the spacing so the facts row stays in view.
    final short = AraBreakpoints.isShort(context);
    return Container(
      padding: EdgeInsets.fromLTRB(20, short ? 10 : 16, 20, short ? 10 : 16),
      decoration: BoxDecoration(
        color: AraColors.bgPanelAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(l10n.bahtinovSpikeOffset, textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary, letterSpacing: 1.1)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    offset == null ? '—' : formatOffset(l10n, offset, signed: true),
                    style: TextStyle(
                      fontSize: short ? _heroFontShort : _heroFont,
                      fontWeight: FontWeight.w300,
                      height: 1.05,
                      color: within ? AraColors.accentConnected : AraColors.textPrimary,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(sub, textAlign: TextAlign.center,
                    style: TextStyle(fontSize: short ? 14 : 16, color: AraColors.textSecondary, fontFeatures: _tabular)),
                if (status.active) ...[
                  SizedBox(height: short ? 8 : 14),
                  TurnHint(hint: bahtinovHint(l10n, status)),
                ],
                SizedBox(height: short ? 10 : 18),
                const Divider(height: 1, color: AraColors.frameDivider),
                SizedBox(height: short ? 8 : 14),
                Row(
                  children: [
                    Expanded(child: _Fact(label: l10n.bahtinovBest, value: best == null ? '—' : formatOffset(l10n, best, signed: true))),
                    Expanded(child: _Fact(
                        label: l10n.bahtinovZone,
                        value: status.zoneUm != null ? '±${status.zoneUm!.toStringAsFixed(0)}µm' : '≤${zone}px')),
                    Expanded(child: _Fact(
                        label: l10n.focusPeak,
                        value: latest == null || latest.peakAdu <= 0 ? '—' : '${l10n.decimal(latest.peakAdu / 1000, 1)}k')),
                    Expanded(child: _Fact(label: l10n.focusFrames, value: '${status.seq}')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  final String label;
  final String value;
  const _Fact({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value,
              style: TextStyle(
                  fontSize: AraBreakpoints.isShort(context) ? _statFontShort : _statFont,
                  fontWeight: FontWeight.w600,
                  fontFeatures: _tabular)),
        ),
      ],
    );
  }
}

/// The star crop with the fitted spikes drawn over it: the X dashed amber, the
/// central spike solid blue, the crossing ringed, and a bracket from the
/// crossing to the central spike labelled with the offset. With no overlay
/// (nothing measured) the daemon sends the whole frame and nothing is drawn.
class BahtinovFrameView extends StatelessWidget {
  final Uint8List? frame;
  final BahtinovOverlay? overlay;
  final double? offsetPx;
  final bool live;
  final String? caption;
  final double height;
  /// The analysed frame's size in frame pixels (0 when unknown) and what the
  /// picture covers when it is a crop. Together they map a tap on the picture
  /// to a frame pixel for [onPick].
  final int frameWidth;
  final int frameHeight;
  final BahtinovFrameCrop? crop;
  /// A star is locked by the user; shows the way back to the whole frame.
  final bool picked;
  /// A tap on the picture, in frame pixels. Null: the picture is not tappable.
  final void Function(int x, int y)? onPick;
  final VoidCallback? onClearPick;
  /// Magnification of the crop about its centre (1, 2 or 4): a short-spike
  /// pattern on a small image scale is a few dozen pixels across, invisible
  /// at 1×. The whole frame is never zoomed.
  final int zoom;
  final ValueChanged<int>? onZoom;
  static const zooms = [1, 2, 4];

  const BahtinovFrameView({
    super.key,
    required this.frame,
    this.overlay,
    this.offsetPx,
    this.live = false,
    this.caption,
    this.height = 300,
    this.frameWidth = 0,
    this.frameHeight = 0,
    this.crop,
    this.picked = false,
    this.onPick,
    this.onClearPick,
    this.zoom = 1,
    this.onZoom,
  });

  /// Where a tap at [tap] inside a [box] showing the picture lands in frame
  /// pixels, or null off the picture or without a frame size. The picture is
  /// the [crop] square when one is given, else the whole [frameWidth] ×
  /// [frameHeight] frame, drawn BoxFit.contain; a crop is then magnified by
  /// [zoom] about the box centre and clipped to the BOX — so in a box wider
  /// than tall the zoomed crop shows more than a central square, and a tap
  /// anywhere on it maps through the magnified rect. Pure — unit-tested.
  static ({int x, int y})? tapToFramePixel({
    required Size box,
    required Offset tap,
    required int frameWidth,
    required int frameHeight,
    BahtinovFrameCrop? crop,
    int zoom = 1,
  }) {
    final imgW = crop?.size ?? frameWidth;
    final imgH = crop?.size ?? frameHeight;
    if (imgW <= 0 || imgH <= 0 || box.width <= 0 || box.height <= 0) return null;
    if (tap.dx < 0 || tap.dy < 0 || tap.dx > box.width || tap.dy > box.height) return null;
    final magnify = crop != null && zoom > 1 ? zoom : 1;
    final scale = math.min(box.width / imgW, box.height / imgH) * magnify;
    final u = (tap.dx - (box.width - imgW * scale) / 2) / scale;
    final v = (tap.dy - (box.height - imgH * scale) / 2) / scale;
    if (u < 0 || u >= imgW || v < 0 || v >= imgH) return null;
    final x = (crop?.left ?? 0) + u.floor();
    final y = (crop?.top ?? 0) + v.floor();
    return (x: x.clamp(0, frameWidth - 1), y: y.clamp(0, frameHeight - 1));
  }

  @override
  Widget build(BuildContext context) {
    final jpeg = frame;
    final small = Theme.of(context).textTheme.bodySmall;
    final tappable = jpeg != null && onPick != null && frameWidth > 0 && frameHeight > 0;
    // The short picture of a laptop window has no height for large text: its
    // labels stay at their normal size, and its frame number takes the place of
    // the legend when there is none.
    final short = height < 200;
    final maxTextScale = short ? 1.0 : double.infinity;
    final note = caption != null && jpeg != null ? _note(caption!) : null;
    final noteOnTop = short && overlay == null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: height,
        width: double.infinity,
        color: AraColors.frameBackdrop,
        child: Stack(
          children: [
            Positioned.fill(
              child: jpeg == null
                  ? Center(
                      child: Text(context.l10n.bahtinovFrameWaiting,
                          style: small?.copyWith(color: AraColors.textSecondary)),
                    )
                  : BahtinovPicture(
                      frame: jpeg,
                      overlay: overlay,
                      offsetPx: offsetPx,
                      frameWidth: frameWidth,
                      frameHeight: frameHeight,
                      crop: crop,
                      onPick: onPick,
                      zoom: zoom,
                    ),
            ),
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: _PictureLabels(maxTextScale: maxTextScale, [
                // LIVE is the camera working: blinking green (DESIGN.md status rule).
                if (jpeg != null)
                  StatusBlink(
                    on: live,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: (live ? AraColors.accentConnected : AraColors.textSecondary).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(live ? context.l10n.focusBadgeLive : context.l10n.focusBadgeLast,
                          style: TextStyle(
                            color: live ? AraColors.accentConnected : AraColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                          )),
                    ),
                  ),
                if (overlay != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AraColors.onImageChip,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _LegendSwatch(color: AraColors.accentBusy, dashed: true),
                        const SizedBox(width: 6),
                        Text(context.l10n.bahtinovXSpikes, style: const TextStyle(fontSize: 12, color: AraColors.onFrameText)),
                        const SizedBox(width: 12),
                        const _LegendSwatch(color: AraColors.accentInfo),
                        const SizedBox(width: 6),
                        Text(context.l10n.bahtinovCenterSpike, style: const TextStyle(fontSize: 12, color: AraColors.onFrameText)),
                      ],
                    ),
                  ),
                if (noteOnTop) ?note,
              ]),
            ),
            Positioned(
              bottom: 8,
              left: 12,
              right: 8,
              child: _PictureLabels(maxTextScale: maxTextScale, align: WrapCrossAlignment.end, noteFirst: note != null && !noteOnTop, [
                if (!noteOnTop) ?note,
                if (tappable && overlay == null && crop == null) _note(context.l10n.bahtinovTapStar),
                if (jpeg != null && (crop != null || picked))
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (crop != null && onZoom != null)
                        Container(
                          decoration: BoxDecoration(
                            color: AraColors.onImageChip,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final z in zooms)
                                TextButton(
                                  onPressed: () => onZoom!(z),
                                  style: TextButton.styleFrom(
                                    foregroundColor: z == zoom ? AraColors.onImageText : AraColors.onFrameTextQuiet,
                                    visualDensity: VisualDensity.compact,
                                    minimumSize: const Size(36, 32),
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                  ),
                                  child: Text('$z×',
                                      style: TextStyle(
                                          fontSize: 12, fontWeight: z == zoom ? FontWeight.w700 : FontWeight.w400)),
                                ),
                            ],
                          ),
                        ),
                      if (picked && onClearPick != null) ...[
                        const SizedBox(width: 6),
                        TextButton.icon(
                          onPressed: onClearPick,
                          style: TextButton.styleFrom(
                            backgroundColor: AraColors.onImageChip,
                            foregroundColor: AraColors.onFrameText,
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.zoom_out_map, size: 16),
                          label: Text(context.l10n.bahtinovWholeFrame, style: const TextStyle(fontSize: 12)),
                        ),
                      ],
                    ],
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(String text) => Container(
        // The room a button beside it keeps around itself for a finger.
        margin: const EdgeInsets.fromLTRB(0, 4, 4, 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AraColors.onImageChip,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text, style: const TextStyle(fontSize: 12, color: AraColors.onFrameText)),
      );
}

/// Labels along one edge of the picture: spread over it, or one under the other
/// when it has no room for all, so none covers another. One wider than the
/// picture gets smaller. A hint or button alone, with no note before it, keeps
/// its place at the right.
class _PictureLabels extends StatelessWidget {
  final List<Widget> labels;
  final WrapCrossAlignment align;
  final double maxTextScale;
  final bool noteFirst;
  const _PictureLabels(this.labels,
      {this.align = WrapCrossAlignment.start, required this.maxTextScale, this.noteFirst = true});

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: maxTextScale,
        child: Wrap(
          alignment: labels.length == 1 && !noteFirst ? WrapAlignment.end : WrapAlignment.spaceBetween,
          crossAxisAlignment: align,
          spacing: 8,
          runSpacing: 4,
          children: [for (final label in labels) FittedBox(fit: BoxFit.scaleDown, child: label)],
        ),
      );
}

/// The picture itself: the frame with the fitted spikes over it, and a tap on it
/// in frame pixels for [onPick]. Simple Mode fills the screen with it.
class BahtinovPicture extends StatelessWidget {
  final Uint8List frame;
  final BahtinovOverlay? overlay;
  final double? offsetPx;
  final int frameWidth;
  final int frameHeight;
  final BahtinovFrameCrop? crop;
  final void Function(int x, int y)? onPick;

  /// See [BahtinovFrameView.zoom].
  final int zoom;

  const BahtinovPicture({
    super.key,
    required this.frame,
    this.overlay,
    this.offsetPx,
    this.frameWidth = 0,
    this.frameHeight = 0,
    this.crop,
    this.onPick,
    this.zoom = 1,
  });

  @override
  Widget build(BuildContext context) {
    final magnify = crop != null && zoom > 1 ? zoom.toDouble() : 1.0;
    Widget magnified(Widget child) => magnify == 1 ? child : ClipRect(child: Transform.scale(scale: magnify, child: child));
    return Stack(
      fit: StackFit.expand,
      children: [
        magnified(Image.memory(frame,
            gaplessPlayback: true, fit: BoxFit.contain, filterQuality: FilterQuality.medium)),
        if (onPick != null && frameWidth > 0 && frameHeight > 0)
          LayoutBuilder(builder: (context, constraints) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                final p = BahtinovFrameView.tapToFramePixel(
                  box: constraints.biggest,
                  tap: d.localPosition,
                  frameWidth: frameWidth,
                  frameHeight: frameHeight,
                  crop: crop,
                  zoom: zoom,
                );
                if (p != null) onPick!(p.x, p.y);
              },
              child: const MouseRegion(cursor: SystemMouseCursors.precise),
            );
          }),
        if (overlay != null)
          // Drawn only: a CustomPaint is hit everywhere by default, and on top of
          // the tap layer it swallowed every tap once a pattern fitted (review of
          // #1365).
          IgnorePointer(child: magnified(CustomPaint(
            painter: _SpikePainter(overlay!, offsetPx == null ? null : '${formatOffset(context.l10n, offsetPx!)} px'),
          ))),
      ],
    );
  }
}

class _LegendSwatch extends StatelessWidget {
  final Color color;
  final bool dashed;
  const _LegendSwatch({required this.color, this.dashed = false});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 16,
        height: 2,
        child: dashed
            ? Row(children: [
                Expanded(child: ColoredBox(color: color)),
                const SizedBox(width: 2),
                Expanded(child: ColoredBox(color: color)),
                const SizedBox(width: 2),
                Expanded(child: ColoredBox(color: color)),
              ])
            : ColoredBox(color: color),
      );
}

class _SpikePainter extends CustomPainter {
  final BahtinovOverlay overlay;
  /// Beside the bracket: how far the central spike is off.
  final String? offset;
  _SpikePainter(this.overlay, this.offset);

  @override
  void paint(Canvas canvas, Size size) {
    // The crop is square and drawn with BoxFit.contain: centred, side = the
    // shorter of the box's sides.
    final side = math.min(size.width, size.height);
    final scale = side / overlay.cropSize;
    final origin = Offset((size.width - side) / 2, (size.height - side) / 2);
    Offset at(double x, double y) => origin + Offset(x * scale, y * scale);

    final outerPaint = Paint()
      ..color = AraColors.accentBusy.withValues(alpha: 0.85)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final centralPaint = Paint()
      ..color = AraColors.accentInfo.withValues(alpha: 0.85)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    BahtinovLine? central;
    for (final line in overlay.lines) {
      final a = at(line.x1, line.y1);
      final b = at(line.x2, line.y2);
      if (line.isCentral) {
        central = line;
        canvas.drawLine(a, b, centralPaint);
      } else {
        _dashed(canvas, a, b, outerPaint);
      }
    }
    final cross = at(overlay.intersectionX, overlay.intersectionY);
    canvas.drawCircle(cross, 5, outerPaint);

    // The offset: from the crossing to its foot on the central line.
    if (central != null) {
      final p1 = Offset(central.x1, central.y1);
      final d = Offset(central.x2, central.y2) - p1;
      final len2 = d.dx * d.dx + d.dy * d.dy;
      if (len2 > 0) {
        final i = Offset(overlay.intersectionX, overlay.intersectionY);
        final t = ((i - p1).dx * d.dx + (i - p1).dy * d.dy) / len2;
        final foot = at(p1.dx + d.dx * t, p1.dy + d.dy * t);
        final bracket = Paint()
          ..color = AraColors.textPrimary
          ..strokeWidth = 1.2;
        canvas.drawLine(cross, foot, bracket);
        if (offset != null) {
          final tp = TextPainter(
            text: TextSpan(
              text: offset,
              style: const TextStyle(color: AraColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          final mid = Offset((cross.dx + foot.dx) / 2, (cross.dy + foot.dy) / 2);
          tp.paint(canvas, mid + const Offset(10, 6));
        }
      }
    }
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 6.0, gap = 5.0;
    final total = (b - a).distance;
    if (total <= 0) return;
    final dir = (b - a) / total;
    for (var s = 0.0; s < total; s += dash + gap) {
      canvas.drawLine(a + dir * s, a + dir * math.min(s + dash, total), paint);
    }
  }

  @override
  bool shouldRepaint(_SpikePainter old) => old.overlay != overlay || old.offset != offset;
}

/// The offset per frame (newest right) around zero, with the focus zone as a
/// green band. Frames with no measurement leave a gap.
class BahtinovTrendChart extends StatelessWidget {
  final BahtinovFocusStatus status;
  const BahtinovTrendChart({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final samples = status.recent;
    final spots = <FlSpot>[
      for (var i = 0; i < samples.length; i++)
        if (samples[i].detected && samples[i].offsetPx != null) FlSpot(i.toDouble(), samples[i].offsetPx!),
    ];
    if (spots.length < 2) {
      return Container(
        decoration: BoxDecoration(color: AraColors.bgPanelAlt, borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: Text(
          l10n.bahtinovTrendEmpty,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
        ),
      );
    }
    final zone = status.zonePx;
    final peak = spots.fold<double>(0, (m, s) => math.max(m, s.y.abs()));
    final limit = _niceCeil(math.max(math.max(peak * 1.15, zone * 3), 1.0));
    return Container(
      decoration: BoxDecoration(color: AraColors.bgPanelAlt, borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 8),
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: (samples.length - 1).clamp(1, 1 << 20).toDouble(),
          minY: -limit,
          maxY: limit,
          borderData: FlBorderData(show: false),
          gridData: const FlGridData(show: false),
          rangeAnnotations: RangeAnnotations(horizontalRangeAnnotations: [
            HorizontalRangeAnnotation(
              y1: -zone,
              y2: zone,
              color: AraColors.accentConnected.withValues(alpha: 0.22),
            ),
          ]),
          extraLinesData: ExtraLinesData(horizontalLines: [
            HorizontalLine(y: 0, color: AraColors.textDisabled, strokeWidth: 1),
          ]),
          titlesData: FlTitlesData(
            leftTitles: AxisTitles(
              axisNameWidget: Text(l10n.bahtinovTrendOffset, style: const TextStyle(fontSize: 11)),
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                interval: limit,
                getTitlesWidget: (value, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(
                    value == 0 ? '0' : formatOffset(l10n, value, signed: true).replaceFirst(RegExp(r'[.,]?0+$'), ''),
                    style: const TextStyle(fontSize: 11, color: AraColors.textSecondary),
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              axisNameWidget: Text(l10n.bahtinovTrendFrames, style: const TextStyle(fontSize: 11)),
            ),
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
          ),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              color: AraColors.bahtinovChart,
              barWidth: 2,
              dotData: FlDotData(
                show: true,
                getDotPainter: (spot, _, _, index) => FlDotCirclePainter(
                  radius: index == spots.length - 1 ? 5 : 3,
                  color: index == spots.length - 1 ? AraColors.accentBusy : AraColors.bahtinovChart,
                  strokeWidth: 0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
