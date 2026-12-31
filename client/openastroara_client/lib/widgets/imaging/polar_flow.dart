import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/guider_status.dart';
import '../../models/polar_align.dart';
import '../../services/polar_align_api.dart' show PolarAlignClient;
import '../../state/equipment/mount_home_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/night_mode_state.dart';
import '../../state/polar_align/polar_align_flow_state.dart';
import '../../state/polar_align/polar_align_routine_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/simple_messages_state.dart' show SimpleStatusOrigin;
import '../../state/settings/polar_align_settings_state.dart';
import '../../state/stop_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../util/polar_align_error_text.dart';
import '../adaptive_controls.dart';
import 'polar_accuracy.dart';
import 'polar_align_readout.dart';
import '../equipment/mount_home_question.dart';

// The Polar Align flow's shared pieces, drawn the same in the Setup panel and
// Simple Mode (ADR 0013 rule 3): the words for each step, the Ready step's
// Home / Start control and the verdict.

/// The calm line of a running step ("Measuring — point 2 of 3", "Going
/// Home…"); null on Ready and on the result. Pure — unit-tested.
String? polarFlowLine(AppLocalizations l, PolarAlignLive live) =>
    switch (polarFlowStep(live)) {
      PolarFlowStep.measuring || PolarFlowStep.goingHome || PolarFlowStep.checking || PolarFlowStep.returningHome
          when live.waitingForMount =>
        l.polarWaitingForMount,
      PolarFlowStep.measuring when live.phase == PolarAlignStates.homing =>
        l.polarPhaseHoming,
      PolarFlowStep.measuring => switch (live.measuringPoint) {
        final point? => l.polarMeasuringPoint(point, 3),
        null => l.polarMeasuring,
      },
      PolarFlowStep.adjusting =>
        live.phase == PolarAlignStates.paused
            ? l.polarPhasePaused
            : l.polarPhaseAdjusting,
      PolarFlowStep.goingHome => _withPrecision(l, live, l.polarPhaseHoming),
      // The solve being taken, not the count behind it.
      PolarFlowStep.checking => _withPrecision(
        l,
        live,
        l.polarPhaseChecking(
          math.min(live.checkSolvesDone + 1, live.checkSolvesTotal),
          live.checkSolvesTotal,
        ),
      ),
      PolarFlowStep.returningHome => _withPrecision(l, live, l.polarReturningHome),
      PolarFlowStep.ready || PolarFlowStep.result => null,
    };

/// #1871 — why the run waits for its guide camera; null while it has it, and
/// for a run that shoots the main camera. Pure — unit-tested.
String? polarCameraLostText(AppLocalizations l, PolarAlignLive live, GuiderStatus? guider) =>
    live.isActive && live.camera != PolarAlignCameras.main ? guideCameraLostText(l, guider, next: l.guideCameraLostGoesOn) : null;

/// P4 a repeat test's step: which measurement, then what it does now.
String _withPrecision(AppLocalizations l, PolarAlignLive live, String line) =>
    switch (polarPrecisionProgressText(l, live)) {
      final precision? => '$precision · $line',
      null => line,
    };

String _axisWithSigma(AppLocalizations l, double value, double? sigma) =>
    sigma == null ? formatArcmin(l, value) : polarErrorWithSigmaText(l, formatArcmin(l, value), sigma);

/// A verdict token's word (`excellent` … `far_off`).
String polarVerdictLabel(AppLocalizations l, String token) => switch (token) {
  'excellent' => l.polarVerdictExcellent,
  'very_good' => l.polarVerdictVeryGood,
  'good' => l.polarVerdictGood,
  'rough' => l.polarVerdictRough,
  polarNotRated => l.polarVerdictNotRated,
  _ => l.polarVerdictFarOff,
};

/// What a verdict means for the night, in one sentence.
String polarVerdictMeaning(AppLocalizations l, String token) => switch (token) {
  'excellent' => l.polarVerdictExcellentMeaning,
  'very_good' => l.polarVerdictVeryGoodMeaning,
  'good' => l.polarVerdictGoodMeaning,
  'rough' => l.polarVerdictRoughMeaning,
  polarNotRated => l.polarVerdictNotRatedMeaning,
  _ => l.polarVerdictFarOffMeaning,
};

/// A result's total with its 1σ, unsigned: `0.5′ ± 0.6′`.
String polarVerdictTotal(AppLocalizations l, PolarAlignCheckResult r) =>
    polarErrorWithSigmaText(
      l,
      '${l.decimal(r.totalErrorArcmin.abs(), 1)}′',
      r.totalSigmaArcmin,
    );

/// What the last run left to say on the Ready step: why it failed, that it
/// was stopped, or the result the user left with Done. Null before any run.
/// Pure — unit-tested.
({String text, bool error})? polarReadyNote(
  AppLocalizations l,
  PolarAlignLive live,
) => switch (live.phase) {
  PolarAlignStates.failed => (
    text: polarAlignErrorText(l, live) ?? l.polarPhaseFailed,
    error: true,
  ),
  PolarAlignStates.stopped => (text: l.polarStoppedLine, error: false),
  PolarAlignStates.checked => switch (live.checkResult) {
    final r? => (
      text: l.polarLastResult(
        polarVerdictLabel(l, polarCheckVerdict(r)),
        polarVerdictTotal(l, r),
      ),
      error: false,
    ),
    null => null,
  },
  _ => null,
};

/// Stop while the mount goes Home: the Mount tab's own stop (abort the slew).
/// The step stays, with its Stop, until one works.
Future<void> polarStopGoingHome(WidgetRef ref) async {
  final home = ref.read(mountHomeProvider.notifier);
  if (await ref.read(stopProvider.notifier).mount()) home.clear();
}

/// A run started the chosen way ([PolarAlignStartModes]; null = the
/// profile's last choice): from Home on a mount that can find Home and is not
/// there, Home first (its Start comes once it is there); otherwise the start.
/// [run] is the caller's command runner, which words a failure.
Future<void> polarStartAs(
  WidgetRef ref,
  AppLocalizations l10n,
  String? mode,
  Future<void> Function(String verb, Future<void> Function(PolarAlignClient api) op) run,
) {
  final mount = ref.read(mountProvider).value;
  // Read first: the panel may be gone when "Is the mount at Home?" is answered.
  final mountHome = ref.read(mountHomeProvider.notifier);
  final awayFromHome =
      (mount?.capabilities?.canFindHome ?? false) && !(mount?.atHome ?? true);
  if (mode == PolarAlignStartModes.home && awayFromHome) {
    return run(
      l10n.polarActionHome,
      (_) => mountHome.home(),
    );
  }
  return run(l10n.polarActionStart, (api) => api.start(mode: mode));
}

/// The Ready step's one action and its one quiet line: Home while the mount
/// can find Home and is not there and the run starts from Home (Going Home…
/// with Stop while it moves), then Start Polar Alignment. A failure shows as
/// the routine's action error ([polarAlignActionProvider]), where the panel
/// around this says it.
///
/// [askStartMode] (Simple): Home and Start ask first where the run starts
/// (the pole-star question), and go the way chosen; null asks nothing and
/// starts the profile's way (Standard: its own From Home / From here choice).
class PolarReadyControl extends ConsumerWidget {
  const PolarReadyControl({
    super.key,
    this.primaryStyle,
    this.lineStyle = const TextStyle(
      fontSize: 14,
      color: AraColors.textSecondary,
      height: 1.4,
    ),
    this.startBlocked,
    this.askStartMode,
    this.layout,
  });

  /// Places its parts where the panel wants them (a phone held sideways: the
  /// button at the foot, its line above the settings); null stacks them.
  final Widget Function(List<Widget> parts)? layout;

  /// Asks where the run starts ([PolarAlignStartModes]); null = cancelled.
  final Future<String?> Function(BuildContext context)? askStartMode;

  /// The primary button's style; the theme's filled button when null.
  final ButtonStyle? primaryStyle;
  final TextStyle lineStyle;

  /// Why Start is off on this surface (Simple Mode: the main camera is busy);
  /// null when nothing here holds it.
  final String? startBlocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final stack = layout ?? _stack;
    final busy = ref.watch(polarAlignActionProvider).busy;
    // Read now: this may be gone when "Is the mount at Home?" is answered.
    final mountHome = ref.read(mountHomeProvider.notifier);
    // The profile's own turn: unsaid until it is in from the rig (ADR 0015).
    final settings = ref.watch(polarAlignSettingsProvider).value;
    final turn = settings?.turnSpreadDeg;

    Future<void> run(
      String verb,
      Future<void> Function(PolarAlignClient api) op,
    ) => ref
        .read(polarAlignActionProvider.notifier)
        // Item L — a start refused for an unverified mount asks "Is the mount at Home?" here.
        .run(
          (api) => retryAfterHomeQuestion(
            context,
            MountHomeAction.polarAlign,
            () => op(api),
          ),
          describe: failureOfPanel(
            context,
            (e) => friendlyError(l10n, e, action: verb),
            origin: SimpleStatusOrigin.polar,
          ),
        );

    // Simple asks first; Standard starts its own choice.
    Future<void> go(VoidCallback orHome) async {
      final ask = askStartMode;
      if (ask == null) {
        orHome();
        return;
      }
      final mode = await ask(context);
      if (mode == null || !context.mounted) return;
      await polarStartAs(ref, l10n, mode, run);
    }

    Widget primary(Key key, String label, VoidCallback? onPressed) =>
        FilledButton(
          key: key,
          style: primaryStyle,
          onPressed: onPressed,
          child: Text(label),
        );

    Widget line(String text) => Text(
      text,
      key: const Key('polar-align-ready-line'),
      textAlign: TextAlign.center,
      style: lineStyle,
    );

    Widget start({required bool enabled, String? why}) => stack([
      primary(
        const Key('polar-align-start'),
        l10n.polarStart,
        enabled && !busy && startBlocked == null
            ? () => go(
                () => run(
                  l10n.polarActionStart,
                  (api) => api.start(mode: settings?.startMode),
                ),
              )
            : null,
      ),
      if (why ?? startBlocked case final text?)
        line(text)
      // Its words are a run from Home's.
      else if (turn != null && settings?.startMode != PolarAlignStartModes.here)
        line(l10n.paStartHint(turn.toStringAsFixed(0))),
    ]);

    return switch (ref.watch(polarReadyGateProvider)) {
      AsyncValue(:final value?) => switch (value) {
        PolarReadyGate.noMount => start(
          enabled: false,
          why: l10n.refusalMountNotConnected,
        ),
        PolarReadyGate.moving => start(
          enabled: false,
          why: l10n.polarMountMoving,
        ),
        PolarReadyGate.start => start(enabled: true),
        PolarReadyGate.parked => stack([
          primary(
            const Key('polar-align-unpark'),
            l10n.polarUnpark,
            busy
                ? null
                : () => run(
                    l10n.polarActionUnpark,
                    (_) => ref.read(mountProvider.notifier).unpark(),
                  ),
          ),
          line(l10n.refusalPolarAlignMountParked),
        ]),
        PolarReadyGate.home => stack([
          primary(
            const Key('polar-align-home'),
            l10n.polarHome,
            busy
                ? null
                : () => go(
                    () => run(
                      l10n.polarActionHome,
                      (_) => mountHome.home(),
                    ),
                  ),
          ),
          line(l10n.polarHomeHint),
        ]),
        PolarReadyGate.goingHome => stack([
          PolarWorkingLine(l10n.polarPhaseHoming, style: lineStyle),
          OutlinedButton(
            key: const Key('polar-align-home-stop'),
            // Stop never waits on another call: it halts a moving mount.
            onPressed: () => polarStopGoingHome(ref),
            child: Text(l10n.polarStop),
          ),
        ]),
      },
      // The mount could not be read: say so, and let the rig judge a Start.
      AsyncError(:final error) => start(
        enabled: true,
        why: friendlyError(l10n, error, action: l10n.polarActionReadMount),
      ),
      _ => (layout ?? (parts) => parts.single)(const [
        Center(
          child: SizedBox.square(
            dimension: 24,
            child: AdaptiveProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      ]),
    };
  }

  static Widget _stack(List<Widget> children) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AraSpace.s12,
    children: children,
  );
}

/// A running step's calm line beside a spinner, read out when it changes.
class PolarWorkingLine extends StatelessWidget {
  const PolarWorkingLine(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: AraSpace.s12,
      children: [
        const SizedBox.square(
          dimension: 18,
          child: AdaptiveProgressIndicator(strokeWidth: 2),
        ),
        Flexible(
          child: Text(
            text,
            key: const Key('polar-align-working'),
            style: style,
          ),
        ),
      ],
    ),
  );
}

/// Numbers that count no more ([PolarAlignLive.shifted]) stay in view, faded.
class PolarStale extends StatelessWidget {
  const PolarStale({super.key, required this.live, required this.child});

  final PolarAlignLive live;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      live.shifted ? Opacity(opacity: 0.4, child: child) : child;
}

/// More than the knobs moved ([PolarAlignLive.shifted]): what may have
/// happened, that the numbers count no more, and Measure again. The mount
/// moves only on that tap: hands are on the knobs.
class PolarShiftNotice extends StatelessWidget {
  const PolarShiftNotice({
    super.key,
    required this.onMeasureAgain,
    required this.style,
    this.buttonStyle,
    this.beside = false,
  });

  /// The button beside the words, for a wide and low panel.
  final bool beside;

  /// Null while a command is on its way.
  final VoidCallback? onMeasureAgain;
  final TextStyle style;
  final ButtonStyle? buttonStyle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final words = Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s4,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s8,
            children: [
              const Icon(
                Icons.warning_amber_outlined,
                size: 20,
                color: AraColors.accentBusy,
              ),
              Expanded(
                child: Text(
                  l10n.polarShiftTitle,
                  style: style.copyWith(
                    color: AraColors.accentBusy,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          Text(
            l10n.polarShiftBody,
            style: style.copyWith(color: AraColors.textPrimary),
          ),
        ],
      ),
    );
    final button = FilledButton(
      key: const Key('polar-align-measure-again'),
      style: buttonStyle,
      onPressed: onMeasureAgain,
      child: Text(l10n.polarMeasureAgain, textAlign: TextAlign.center),
    );
    return beside
        ? Row(
            key: const Key('polar-align-shifted'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s12,
            children: [
              Expanded(flex: 3, child: words),
              Expanded(child: button),
            ],
          )
        : Column(
            key: const Key('polar-align-shifted'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children: [words, button],
          );
  }
}

/// The verdict of a run: the rating, the measured error with its 1σ, what it
/// means, and both axes. #2072 the rating is on the error plus twice its 1σ,
/// so a noisy measurement never reads Excellent. [compact] is Simple Mode's
/// panel; the Setup panel draws it large.
class PolarVerdictView extends ConsumerWidget {
  const PolarVerdictView({
    super.key,
    required this.result,
    this.compact = false,
  });

  final PolarAlignCheckResult result;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Night mode's red filter keeps only luminance: the zone hue would be the
    // dimmest thing on screen, so the words carry the meaning at full brightness.
    final night = switch (ref.watch(nightModeProvider)) {
      AsyncData(:final value) => value,
      _ => false,
    };
    final color = night
        ? AraColors.textPrimary
        : result.cameraMoves
        ? AraColors.accentBusy
        : zoneColor(result.totalErrorArcmin);
    final token = polarCheckVerdict(result);
    final rated = polarRatedArcmin(
      result.totalErrorArcmin,
      result.totalSigmaArcmin,
    );
    final ratingSize = compact ? AraFontSize.simpleReadingLarge : 44.0;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        key: const Key('polar-align-verdict'),
        mainAxisSize: MainAxisSize.min,
        spacing: compact ? AraSpace.s8 : AraSpace.s12,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AraSpace.s12,
              children: [
                Icon(
                  result.cameraMoves ? Icons.warning_amber_rounded : polarErrorRatingIcon(rated),
                  size: ratingSize,
                  color: color,
                ),
                Text(
                  polarVerdictLabel(l10n, token),
                  key: const Key('polar-align-verdict-rating'),
                  style: TextStyle(
                    fontSize: ratingSize,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              l10n.polarVerdictTotal(polarVerdictTotal(l10n, result)),
              key: const Key('polar-align-verdict-total'),
              style: TextStyle(
                fontSize: compact ? AraFontSize.simpleReading : 28,
                fontWeight: FontWeight.w300,
                color: AraColors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Text(
            polarVerdictMeaning(l10n, token),
            key: const Key('polar-align-verdict-meaning'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 14 : 16,
              color: AraColors.textPrimary,
              height: 1.4,
            ),
          ),
          Text(
            // P3 each axis with its 1σ too, when the rig gave one (the total
            // above says when it did not).
            l10n.polarVerdictAxes(
              _axisWithSigma(l10n, result.altErrorArcmin, result.altSigmaArcmin),
              _axisWithSigma(l10n, result.azErrorArcmin, result.azSigmaArcmin),
            ),
            key: const Key('polar-align-verdict-axes'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              color: AraColors.textSecondary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          for (final (id, note) in [
            // Something gave way while the check turned the mount.
            if (result.turnNotClean) ('not-clean', l10n.polarTurnNotClean),
            // #2082 a point of the measurement stayed scattered after its retake.
            if (result.noisy) ('noisy', l10n.polarNoisyMeasurement),
          ])
            Text(
              note,
              key: Key('polar-align-verdict-$id'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: AraColors.accentBusy,
                height: 1.4,
              ),
            ),
        ],
      ),
    );
  }
}
