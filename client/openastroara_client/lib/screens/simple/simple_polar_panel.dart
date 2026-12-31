import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/polar_align.dart';
import '../../services/polar_align_api.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../state/polar_align/polar_align_flow_state.dart';
import '../../state/polar_align/polar_align_routine_state.dart';
import '../../state/polar_align/polar_aligner_state.dart';
import '../../state/profile_management_state.dart';
import '../../state/settings/loaded_section.dart';
import '../../state/settings/polar_align_settings_state.dart';
import '../../widgets/settings/section_load_state.dart';
import '../../widgets/imaging/polar_accuracy.dart';
import '../../widgets/imaging/polar_align_readout.dart';
import '../../widgets/imaging/polar_aligner_block.dart';
import '../../widgets/imaging/polar_flow.dart';
import 'companion_portrait_shell.dart' show simpleSideways, kSidewaysPanelWidth, kSideBarWidth;
import 'phone_sheet.dart';
import 'sideways_routine.dart';
import 'simple_pole_star_question.dart';
import 'simple_preflight.dart'
    show SimplePreflightStep, simplePreflightProvider, simplePreflightNext;
import 'simple_preview_panel.dart'
    show
        SimplePresetTile,
        SimpleShutterButton,
        exposurePresets,
        formatExposure,
        kSimpleText;
import 'simple_shell.dart'
    show
        SimpleSegments,
        kSimpleInset,
        simpleRailScale,
        simpleStackText;
import '../../state/simple_messages_state.dart';
import '../../state/stop_state.dart';
import '../../widgets/equipment/mount_home_question.dart';
import '../../widgets/equipment/stops_mount.dart';

Duration _exposure(PolarAlignSettings s) =>
    Duration(milliseconds: (s.exposureSeconds * 1000).round());

bool _single(PolarAlignSettings s) => s.loopMode == PolarAlignLoopModes.single;

/// "45 s" over "Single": the chip's caption in Polar align, the
/// routine's setup on two lines (one doesn't fit the 60 px chip). Empty while
/// the profile's copy is not in from the rig (ADR 0015). Pure — unit-tested.
String simplePolarSummary(PolarAlignSettings? s, AppLocalizations l10n) {
  if (s == null) return '';
  return '${formatExposure(l10n, _exposure(s))}\n'
      '${_single(s) ? l10n.polarSingle : l10n.polarLoop}';
}

/// The shutter in Polar align: starts the run once the mount is at
/// Home (the panel's Home button gets it there); while a run goes, or the
/// mount goes Home, its square stops it.
class SimplePolarShutter extends ConsumerWidget {
  const SimplePolarShutter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(polarAlignApiProvider);
    final active = ref.watch(polarAlignLiveProvider).isActive;
    // Busy while any panel's call runs: a second press would send a start
    // twice. Stop never waits, as it halts a routine that moves the mount.
    final busy = ref.watch(polarAlignActionProvider).busy;
    final read = ref.watch(polarReadyGateProvider);
    final gate = read.value;
    final goingHome = !active && gate == PolarReadyGate.goingHome;
    // A mount that could not be read: the rig judges the start, as in the panel.
    // Away from Home it still asks: the answer may be to start from here.
    final startable = gate == PolarReadyGate.start ||
        gate == PolarReadyGate.home ||
        (gate == null && read is AsyncError);
    final notify = userNotifier(context, origin: SimpleStatusOrigin.polar);
    final l10n = context.l10n;
    final action = ref.read(polarAlignActionProvider.notifier);
    // #1764 — through the shared module (ADR 0013 rule 3). Its failure goes to
    // a pill only: the panel's line would say it a second time.
    Future<void> run(String verb, Future<void> Function(PolarAlignClient api) op) async {
      String? failure;
      // Item L — a start refused for an unverified mount asks "Is the mount at Home?" here.
      await action.run((api) => retryAfterHomeQuestion(context, MountHomeAction.polarAlign, () => op(api)),
          describe: (e) {
        failure = friendlyError(l10n, e, action: verb);
        return null;
      });
      if (failure != null) notify(failure!, error: true, snackBarRed: false);
    }

    return StopsMount(now: active || goingHome, child: SimpleShutterButton(
      start: true,
      running: active || goingHome,
      label: active || goingHome ? l10n.polarStop : l10n.polarStart,
      whyOff: api == null
          ? l10n.shellRigNotConnected
          : switch (gate) {
              PolarReadyGate.home => l10n.polarHomeHint,
              PolarReadyGate.parked => l10n.refusalPolarAlignMountParked,
              PolarReadyGate.moving => l10n.polarMountMoving,
              PolarReadyGate.noMount => l10n.refusalMountNotConnected,
              _ => l10n.shellMainCameraBusy,
            },
      onPressed: api == null
          ? null
          : active
          ? () => action.stop(ref.read(stopProvider.notifier).polarAlign)
          : goingHome
          ? () => polarStopGoingHome(ref)
          // It turns the mount: never under the main camera's frame.
          : startable && !busy && !ref.watch(mainCameraBusyProvider)
          ? () async {
              final mode = await simpleAskStartMode(context, ref);
              if (mode != null && context.mounted) {
                await polarStartAs(ref, l10n, mode, run);
              }
            }
          : null,
    ));
  }
}

/// Simple's pole-star question for the site's hemisphere (Polaris north of
/// the equator, Sigma Octantis south of it): the start mode, or null.
Future<String?> simpleAskStartMode(BuildContext context, WidgetRef ref) =>
    askPoleStar(
      context,
      southern: (ref.read(siteSettingsProvider).value?.latitudeDeg ?? 0) < 0,
      sideways: simpleSideways(context, ref),
    );

/// The bolts are being turned: sideways the panel takes the whole row.
final simplePolarWideProvider = Provider<bool>(
  (ref) =>
      ref.watch(polarAlignLiveProvider.select(polarFlowStep)) ==
      PolarFlowStep.adjusting,
);

/// What the open panel leaves of the screen for words over the frame, as
/// insets; null where it covers them: upright, and sideways while it is wide.
EdgeInsets? _besidePanel(BuildContext context, WidgetRef ref) {
  if (!simpleSideways(context, ref) || ref.watch(simplePolarWideProvider)) {
    return null;
  }
  // The picture stands in the middle of what a narrow panel leaves.
  final taken =
      (kSidewaysPanelWidth + kSideBarWidth) * simpleRailScale(context) +
      AraSpace.s16 * 3 +
      MediaQuery.paddingOf(context).horizontal;
  return EdgeInsets.symmetric(horizontal: taken / 2);
}

/// Whether the wide panel's title leaves the steps' words room beside it; at
/// large text they stand under it.
bool simplePolarStepsInTitle(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) <= 1.3;

/// Where the alignment stands, on a phone.
class SimplePolarSteps extends ConsumerWidget {
  const SimplePolarSteps({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return PhoneSteps(
      steps: [
        l10n.polarStepHome,
        l10n.polarStepMeasure,
        l10n.polarStepAdjust,
        l10n.polarStepCheck,
      ],
      current: switch (ref.watch(polarAlignLiveProvider.select(polarFlowStep))) {
        PolarFlowStep.ready => 0,
        PolarFlowStep.measuring => 1,
        PolarFlowStep.adjusting => 2,
        PolarFlowStep.goingHome || PolarFlowStep.checking => 3,
        PolarFlowStep.returningHome || PolarFlowStep.result => 4,
      },
    );
  }
}

/// Polar align's panel, one step at a time
/// ([PolarFlowStep]): Home then Start with the routine's settings (exposure,
/// Loop/Single); a calm line while the rig measures; the bullseye, the
/// altitude and azimuth turns, Take frame (Single) and Done (the user's call,
/// whenever they are happy) while the user turns the bolts; then the verdict,
/// with Done and Adjust again. The shutter starts and stops it.
class SimplePolarPanel extends ConsumerStatefulWidget {
  const SimplePolarPanel({super.key});

  @override
  ConsumerState<SimplePolarPanel> createState() => _SimplePolarPanelState();
}

class _SimplePolarPanelState extends ConsumerState<SimplePolarPanel> {
  final _bolt = BoltNudgeTracker();

  /// Sideways while the bolts are turned: the target and the frames' settings
  /// show in place of the two turns.
  bool _frames = false;

  @override
  void initState() {
    super.initState();
    _bolt.track(
      ref.read(polarAlignLiveProvider),
    ); // the first frame is the baseline
    WidgetsBinding.instance.addPostFrameCallback((_) => _hydrate());
  }

  /// The WS stream may have skipped past routine events fired before this
  /// panel opened: seed from REST.
  Future<void> _hydrate() =>
      ref.read(polarAlignFrameProvider.notifier).hydrate();

  // [action] completes "Couldn't <action>".
  /// True when the rig took it.
  Future<bool> _run(
    String action,
    Future<void> Function(PolarAlignClient api) op,
  ) {
    final l10n = context.l10n;
    return ref
        .read(polarAlignActionProvider.notifier)
        .run(
          (api) => retryAfterHomeQuestion(
            context,
            MountHomeAction.polarAlign,
            () => op(api),
          ),
          describe: failureOfPanel(
            context,
            (e) => friendlyError(l10n, e, action: action),
            origin: SimpleStatusOrigin.polar,
          ),
        );
  }

  /// [change] on the rig's copy of the profile section (ADR 0015): refused,
  /// nothing sent, when it is not loaded; a failed save rolls back, and a 412
  /// reloads the rig's copy (this screen has no Reload of its own).
  void _save(PolarAlignSettings Function(PolarAlignSettings) change) {
    final l10n = context.l10n;
    ref
        .read(polarAlignActionProvider.notifier)
        .run(
          (_) => ref
              .read(polarAlignSettingsProvider.notifier)
              .changeAndSave(change),
          describe: (e) =>
              e is SectionNotLoadedException || e is SectionConflictException
              ? e.toString()
              : friendlyError(l10n, e, action: l10n.polarActionSave),
        );
  }

  /// Done on the result: the run is over and the mount is Home, so nothing is
  /// sent. In Preflight it moves on to the next step.
  void _leaveResult(bool inSimplePreflight) {
    ref.read(polarAlignLiveProvider.notifier).dismissResult();
    if (inSimplePreflight) ref.read(simplePreflightProvider.notifier).next();
  }

  String _resultDoneLabel(AppLocalizations l10n, bool inSimplePreflight) =>
      !inSimplePreflight
      ? l10n.polarDone
      : simplePreflightNext(ref, after: SimplePreflightStep.polarAlign) ==
            SimplePreflightStep.guide
      ? l10n.preflightNextGuide
      : l10n.preflightDoneStartImaging;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inSimplePreflight = ref.watch(simplePreflightProvider) == SimplePreflightStep.polarAlign;
    final live = ref.watch(polarAlignLiveProvider);
    ref.listen(
      polarAlignLiveProvider,
      (_, next) => setState(() => _bolt.track(next)),
    );
    // Null until the profile's copy is in from the rig (ADR 0015): the
    // settings say so, with Retry, and no readout is judged against a made-up
    // tolerance.
    final loaded = ref.watch(polarAlignSettingsProvider);
    final settings = loaded.value;
    final command = ref.watch(polarAlignActionProvider);
    final busy = command.busy;
    final southern = (ref.watch(siteSettingsProvider).value?.latitudeDeg ?? 0) < 0;
    final step = polarFlowStep(live);
    final adjusting = step == PolarFlowStep.adjusting;
    final total = live.totalErrorArcmin;
    // #2072 inside the tolerance on the error alone, but not with twice its
    // 1σ: the panel says the measurement cannot confirm it. Done never waits:
    // it is the user's call.
    final shifted = live.shifted;
    final unconfirmed = shifted
        ? null
        : polarUnconfirmedText(l10n, total, live.totalSigmaArcmin, settings?.targetToleranceArcmin);
    // Numbers that count no more have no zone.
    final color = shifted || live.measurementCameraMoves ? AraColors.textSecondary : zoneColor(total);
    // #1971 while the Polar Aligner's motors work, the arrows dim and Done
    // steps aside (user, 2026-11-16).
    final motorsBusy = polarAlignerMotorsBusy(live);
    final aligner = polarAlignerShown(ref.watch(polarAlignerProvider));
    // At large text the settings stack, and go under the readout: the numbers
    // that the bolts are turned by are in view without a scroll.
    final stack = simpleStackText(context);
    final setupLast = stack && settings != null;

    Widget caution(String text, Key key) => Text(
      text,
      key: key,
      style: kSimpleText.copyWith(color: AraColors.accentBusy),
      maxLines: 4,
    );

    // A command the rig did not take, in every step.
    // #1871 — no guide camera: the sky is not why there is no solve.
    final cameraLost = polarCameraLostText(l10n, live, ref.watch(guiderStatusProvider).value);
    final failure = command.error == null
        ? null
        : Text(
            command.error!,
            key: const Key('simple-polar-error'),
            style: kSimpleText.copyWith(color: AraColors.errorText),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          );

    // The settings for the next frame: a row each like the Focus panel's
    // choices (user, 2026-11-04: one row read oddly); side by side while the
    // user adjusts, so the bullseye panel still fits an iPad.
    final sideBySide = adjusting && !stack;
    final notLoaded = settings != null
        ? null
        : SectionNotLoaded(
            key: const Key('simple-polar-setup-not-loaded'),
            section: loaded,
            padding: EdgeInsets.zero,
            onRetry: () {
              final api = ref.read(profileApiProvider);
              if (api != null) {
                ref.read(polarAlignSettingsProvider.notifier).load(api);
              }
            },
          );
    if (PhoneLook.sidewaysOf(context)) {
      return _sideways(
        l10n,
        live: live,
        settings: settings,
        notLoaded: notLoaded,
        failure: command.error,
        busy: busy,
        southern: southern,
        unconfirmed: motorsBusy ? null : unconfirmed,
        motorsBusy: motorsBusy,
        aligner: aligner,
        inPreflight: inSimplePreflight,
      );
    }
    final setup = settings == null
        ? notLoaded!
        : Flex(
            key: const Key('simple-polar-setup'),
            direction: sideBySide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: sideBySide
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children: [
              for (final w in <Widget>[
                _loopMode(l10n, settings),
                _exposureTile(l10n, settings),
              ])
                sideBySide ? Expanded(child: w) : w,
            ],
          );

    final List<Widget> children = switch (step) {
      PolarFlowStep.ready => [
        if (polarReadyNote(l10n, live) case final note?)
          Text(
            note.text,
            key: const Key('simple-polar-ready-note'),
            style: kSimpleText.copyWith(
              color: note.error ? AraColors.errorText : AraColors.textSecondary,
            ),
            // Never cut: its end says what to do.
          ),
        ?failure,
        PolarReadyControl(
          askStartMode: (context) => simpleAskStartMode(context, ref),
          lineStyle: kSimpleCaption,
          // It turns the mount: never under the main camera's frame.
          startBlocked: ref.watch(mainCameraBusyProvider) ? l10n.shellMainCameraBusy : null,
        ),
        const SizedBox(height: AraSpace.s8),
        setup,
        // Its own fixed slot under the settings (user, 2026-11-16).
        if (aligner) const PolarAlignerBlock(),
      ],
      PolarFlowStep.measuring || PolarFlowStep.goingHome || PolarFlowStep.checking => [
        const SizedBox(height: AraSpace.s8),
        PolarWorkingLine(polarFlowLine(l10n, live) ?? '', style: kSimpleText),
        PolarSpreadNote(live: live, style: kSimpleCaption.copyWith(color: AraColors.accentBusy)),
        const SizedBox(height: AraSpace.s8),
        if (cameraLost != null)
          Text(
            cameraLost,
            key: const Key('simple-polar-camera-lost'),
            style: kSimpleText.copyWith(color: AraColors.errorText),
          ),
        ?failure,
        if (aligner && step == PolarFlowStep.measuring) const PolarAlignerBlock(),
      ],
      PolarFlowStep.adjusting => [
        if (shifted) _shiftNotice(l10n, busy: busy),
        if (!setupLast) setup,
        if (aligner) const PolarAlignerBlock(),
        // #2072 the camera sits where the readout reads the altitude bolt poorly.
        if (live.readoutCaution == PolarAlignReadoutCautions.altitudeWeak)
          caution(l10n.polarReadoutCautionAltitudeWeak, const Key('simple-polar-readout-caution')),
        // #2082 a point's frames stayed scattered after their retake: the
        // readout rests on noisy solves.
        if (live.measurementNoisy && !shifted)
          caution(l10n.polarNoisyMeasurement, const Key('simple-polar-noisy')),
        if (live.measurementCameraMoves && !shifted)
          caution(l10n.polarCameraMovesReadout, const Key('simple-polar-camera-moves')),
        if (total != null)
          PhoneLoose(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AraSpace.s8,
              children: [
                for (final part in _readout(l10n, live, southern, color, motorsBusy, stack, settings != null && _single(settings)))
                  PolarStale(live: live, child: part),
              ],
            ),
          ),
        // The full panel's nudge, cut to two lines for the 248 px panel.
        if (_bolt.nudge case final altitude?)
          Text(
            l10n.polarBoltWorse(altitude ? l10n.polarAltitude : l10n.polarAzimuth),
            style: kSimpleText.copyWith(color: AraColors.accentBusy),
          ),
        if (cameraLost != null)
          Text(
            cameraLost,
            key: const Key('simple-polar-camera-lost'),
            style: kSimpleText.copyWith(color: AraColors.errorText),
          )
        else if (live.consecutiveSolveFailures > 0)
          Text(
            l10n.polarNoSolve(live.consecutiveSolveFailures),
            style: kSimpleText.copyWith(color: AraColors.accentBusy),
          ),
        ?failure,
        // #2072 inside the tolerance, but not with twice its uncertainty:
        // the measurement cannot confirm it.
        if (unconfirmed != null && !motorsBusy)
          caution(unconfirmed, const Key('simple-polar-unconfirmed')),
        if (setupLast) setup,
        PanelFoot(child: Row(
          spacing: AraSpace.s8,
          children: [
            // Single waits for a tap before each frame; Loop shoots on its own.
            if (settings != null && _single(settings))
              Expanded(
                child: OutlinedButton(
                  key: const Key('simple-polar-capture'),
                  onPressed: busy
                      ? null
                      : () => _run(l10n.polarActionCapture, (api) => api.requestCapture()),
                  child: Text(l10n.polarTakeFrame),
                ),
              ),
            if (!motorsBusy)
              Expanded(
                child: FilledButton(
                  key: const Key('simple-polar-done'),
                  style: _doneIsQuiet(live) ? PhoneFoot.quietColors : null,
                  onPressed: busy ? null : () => _run(l10n.polarActionComplete, (api) => api.complete()),
                  child: Text(l10n.polarDone),
                ),
              ),
          ],
        )),
      ],
      PolarFlowStep.returningHome => [
        const SizedBox(height: AraSpace.s8),
        PolarVerdictView(result: live.checkResult!, compact: true),
        const SizedBox(height: AraSpace.s8),
        PolarWorkingLine(
          polarFlowLine(l10n, live) ?? l10n.polarReturningHome,
          style: kSimpleCaption,
        ),
        PolarPrecisionView(live: live),
        ?failure,
      ],
      PolarFlowStep.result => [
        const SizedBox(height: AraSpace.s8),
        PolarVerdictView(result: live.checkResult!, compact: true),
        // P4 the repeat test's spread; P5 the guiding drift beside the result.
        PolarPrecisionView(live: live),
        if (live.driftCheck case final drift?) PolarDriftCheckView(drift: drift),
        const SizedBox(height: AraSpace.s8),
        ?failure,
        FilledButton(
          key: const Key('simple-polar-result-done'),
          onPressed: () => _leaveResult(inSimplePreflight),
          child: Text(_resultDoneLabel(l10n, inSimplePreflight)),
        ),
        // A new run: the mount is Home again.
        OutlinedButton(
          key: const Key('simple-polar-adjust-again'),
          onPressed: busy ? null : () => _run(l10n.polarActionStart, (api) => api.start()),
          child: Text(l10n.polarAdjustAgain),
        ),
        // It turns the mount: never under the main camera's frame.
        PolarMeasurePrecisionButton(
          blocked: ref.watch(mainCameraBusyProvider) ? l10n.shellMainCameraBusy : null,
        ),
      ],
    };

    return PanelFrame(
          lines: [
            const PhoneLoose(child: SimplePolarSteps()),
            // On a phone this panel covers the frame that says it.
            if (live.isActive && live.usesMainCamera && _besidePanel(context, ref) == null)
              Text(l10n.paNoPreview, textAlign: TextAlign.center, style: kSimpleCaption),
            ...children,
          ],
    );
  }

  /// Measure again or Resume is the next step then, and the main button: Done
  /// is a quiet one beside it.
  bool _doneIsQuiet(PolarAlignLive live) {
    final run = live.correction;
    return live.shifted ||
        (run?.state == PolarAlignerStates.stopped &&
            run?.cause != PolarAlignerCauses.stopNotConfirmed);
  }

  Widget _shiftNotice(
    AppLocalizations l10n, {
    required bool busy,
    bool sideways = false,
  }) =>
      PolarShiftNotice(
        style: sideways ? kSimpleUnit : kSimpleText,
        buttonStyle: sideways ? RoutineBody.mainStyle : null,
        beside: sideways,
        onMeasureAgain: busy
            ? null
            : () => _run(l10n.polarActionMeasureAgain, (api) => api.measureAgain()),
      );

  Widget _loopMode(AppLocalizations l10n, PolarAlignSettings settings) {
    final options = [
      (PolarAlignLoopModes.loop, l10n.polarLoop, 'loop'),
      (PolarAlignLoopModes.single, l10n.polarSingle, 'single'),
    ];
    void pick(String mode) => _save((s) => s.copyWith(loopMode: mode));
    return PhoneLook.sidewaysOf(context)
        ? RoutineSegments<String>(
            options: options,
            selected: settings.loopMode,
            onPick: pick,
          )
        : SimpleSegments<String>(
            options: options,
            selected: settings.loopMode,
            onPick: pick,
          );
  }

  Widget _exposureTile(AppLocalizations l10n, PolarAlignSettings settings) =>
      SimplePresetTile<Duration>(
        key: const Key('simple-polar-exposure'),
        label: l10n.polarExposure,
        value: _exposure(settings),
        options: exposurePresets(minSec: 0, maxSec: 60),
        format: (d) => formatExposure(l10n, d),
        onSelected: (d) => _save(
          (s) => s.copyWith(exposureSeconds: d.inMilliseconds / 1000),
        ),
      );

  Widget _bullseye(
    PolarAlignLive live,
    double total,
    bool southern,
    double size,
  ) => SizedBox.square(
    key: const Key('simple-polar-bullseye'),
    dimension: size,
    child: CustomPaint(
      painter: BullseyePainter(
        edgeInset: 1,
        dotFraction: bullseyeDotFraction(
          live.azErrorArcmin,
          live.altErrorArcmin,
          bullseyeRangeArcmin(total),
          southern: southern,
        ),
        zoneColor: live.shifted || live.measurementCameraMoves ? AraColors.textSecondary : zoneColor(total),
        reticle: nearPoleReticle(total),
      ),
    ),
  );

  /// On a phone held sideways, a step fills the panel over its buttons. While
  /// the bolts are turned the panel is wide: the two turns, to be read from
  /// beside the mount. Same steps, numbers and words as everywhere.
  Widget _sideways(
    AppLocalizations l10n, {
    required PolarAlignLive live,
    required PolarAlignSettings? settings,
    required Widget? notLoaded,
    required String? failure,
    required bool busy,
    required bool southern,
    required String? unconfirmed,
    required bool motorsBusy,
    required bool aligner,
    required bool inPreflight,
  }) {
    final step = polarFlowStep(live);
    final cameraBusy = ref.watch(mainCameraBusyProvider)
        ? l10n.shellMainCameraBusy
        : null;
    // Its motors move, or no one knows that they stopped: first in the panel,
    // from its top, so that Stop motors is in view without a scroll.
    final run = live.isActive ? live.correction : null;
    final motorsFirst =
        aligner &&
        (motorsBusy ||
            // Stopped: why, and Resume, stay where Stop motors was.
            run?.cause != null ||
            (ref.watch(polarAlignerProvider).value?.moving ?? false));
    final motors = aligner ? const PolarAlignerBlock(stopFirst: true) : null;
    // Preflight has its own steps in the title's row.
    final steps = [
      if (step != PolarFlowStep.adjusting ||
          inPreflight ||
          !simplePolarStepsInTitle(context))
        const SimplePolarSteps(),
    ];
    final failed = failure == null
        ? null
        : PhoneNote(
            failure,
            key: const Key('simple-polar-error'),
            color: AraColors.errorText,
          );
    // #1871 — no guide camera: the sky is not why there is no solve.
    final cameraLost = switch (polarCameraLostText(l10n, live, ref.watch(guiderStatusProvider).value)) {
      final lost? => PhoneNote(
        lost,
        key: const Key('simple-polar-camera-lost'),
        color: AraColors.errorText,
      ),
      null => null,
    };
    PhoneCell line(Widget child) => PhoneCell(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: child,
    );
    final setup = settings == null
        ? [line(notLoaded!)]
        : [
            PhoneRow(
              label: l10n.planFrames,
              trailing: _loopMode(l10n, settings),
            ),
            PhoneCell(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: _exposureTile(l10n, settings),
            ),
          ];
    Widget quiet(Key key, String label, VoidCallback? onPressed) =>
        FilledButton(
          key: key,
          style: RoutineBody.quietStyle,
          onPressed: onPressed,
          child: Text(label),
        );
    // In Preflight's wide panel too, one under the other: the steps first.
    List<Widget> stacked(List<Widget> parts) => [
      PhoneLines(gap: AraSpace.s8, children: parts),
    ];
    // Never waits on another call: it halts a routine that moves the mount.
    void stop() => ref
        .read(polarAlignActionProvider.notifier)
        .stop(ref.read(stopProvider.notifier).polarAlign);

    switch (step) {
      case PolarFlowStep.ready:
        return PolarReadyControl(
          askStartMode: (context) => simpleAskStartMode(context, ref),
          primaryStyle: RoutineBody.mainStyle,
          lineStyle: kSimpleUnit,
          startBlocked: cameraBusy,
          layout: (parts) {
            final given = parts.whereType<ButtonStyleButton>().firstOrNull;
            final button = given?.key == const Key('polar-align-home')
                ? FilledButton(
                    key: given!.key,
                    style: given.style,
                    onPressed: given.onPressed,
                    child: Text(l10n.polarGoHome),
                  )
                : given;
            final told = [
              if (polarReadyNote(l10n, live) case final note?)
                PhoneNote(
                  note.text,
                  key: const Key('simple-polar-ready-note'),
                  color: note.error ? AraColors.errorText : null,
                ),
              failed,
              for (final part in parts)
                if (part is! ButtonStyleButton) line(part),
            ];
            // Preflight's wide panel: the settings beside the steps.
            return PhoneLook.columnsOf(context) > 1
                ? RoutineBody(
                    key: ValueKey(step),
                    fromTop: motorsFirst,
                    children: (_) => [
                      PhoneSplit(
                        left: [
                          ...steps,
                          if (motorsFirst) ?motors,
                          PhoneGroup(rows: told),
                          if (!motorsFirst) ?motors,
                        ],
                        right: [
                          PhoneGroup(rows: setup),
                          if (button != null)
                            PhoneGroup(
                              rows: [
                                Padding(
                                  padding: const EdgeInsets.all(AraSpace.s8),
                                  child: button,
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  )
                : RoutineBody(
                    key: ValueKey(step),
                    fromTop: motorsFirst,
                    main: button,
                    children: (_) => [
                      ...steps,
                      if (motorsFirst) ?motors,
                      PhoneGroup(rows: [...told, ...setup]),
                      if (!motorsFirst) ?motors,
                    ],
                  );
          },
        );
      case PolarFlowStep.measuring ||
          PolarFlowStep.goingHome ||
          PolarFlowStep.checking ||
          PolarFlowStep.returningHome:
        final motorsHere = step == PolarFlowStep.measuring ? motors : null;
        return RoutineBody(
          key: ValueKey(step),
                    fromTop: motorsFirst,
          quiet: [
            StopsMount(
              child: quiet(const Key('simple-polar-stop'), l10n.polarStop, stop),
            ),
          ],
          children: (_) => stacked([
            ...steps,
            if (motorsFirst) ?motorsHere,
            PhoneGroup(
              rows: [
                if (live.checkResult case final result?
                    when step == PolarFlowStep.returningHome)
                  line(PolarVerdictView(result: result, compact: true)),
                line(
                  PolarWorkingLine(
                    polarFlowLine(l10n, live) ?? l10n.polarReturningHome,
                    style: kPhoneText,
                  ),
                ),
                if (step != PolarFlowStep.returningHome)
                  line(
                    PolarSpreadNote(
                      live: live,
                      style: kSimpleUnit.copyWith(color: AraColors.accentBusy),
                    ),
                  )
                else
                  line(PolarPrecisionView(live: live)),
                cameraLost,
                failed,
              ],
            ),
            if (!motorsFirst) ?motorsHere,
          ]),
        );
      case PolarFlowStep.result:
        return RoutineBody(
          key: ValueKey(step),
          quiet: [
            quiet(
              const Key('simple-polar-adjust-again'),
              l10n.polarAdjustAgain,
              // A new run: the mount is Home again.
              busy
                  ? null
                  : () => _run(l10n.polarActionStart, (api) => api.start()),
            ),
          ],
          main: FilledButton(
            key: const Key('simple-polar-result-done'),
            style: RoutineBody.mainStyle,
            onPressed: () => _leaveResult(inPreflight),
            child: Text(_resultDoneLabel(l10n, inPreflight)),
          ),
          children: (_) => stacked([
            ...steps,
            PhoneGroup(
              rows: [
                line(PolarVerdictView(result: live.checkResult!, compact: true)),
                failed,
              ],
            ),
            PhoneGroup(
              rows: [
                line(PolarPrecisionView(live: live)),
                if (live.driftCheck case final drift?)
                  line(PolarDriftCheckView(drift: drift)),
                PhoneCell(child: PolarMeasurePrecisionButton(blocked: cameraBusy)),
              ],
            ),
          ]),
        );
      case PolarFlowStep.adjusting:
        return _turning(
          l10n,
          live: live,
          steps: steps,
          setup: setup,
          single: settings != null && _single(settings),
          southern: southern,
          motorsBusy: motorsBusy,
          motors: motors,
          motorsFirst: motorsFirst,
          busy: busy,
          quiet: quiet,
          stop: stop,
          // What to know before trusting the numbers, or acting on them.
          notes: [
            if (live.shifted) line(_shiftNotice(l10n, busy: busy, sideways: true)),
            cameraLost,
            failed,
            for (final (id, text) in [
              if (live.consecutiveSolveFailures > 0 && cameraLost == null)
                (null, l10n.polarNoSolve(live.consecutiveSolveFailures)),
              if (_bolt.nudge case final altitude?)
                (
                  null,
                  l10n.polarBoltWorse(
                    altitude ? l10n.polarAltitude : l10n.polarAzimuth,
                  ),
                ),
              if (polarInitialErrorText(l10n, live.initialErrorArcmin)
                  case final warning? when !live.shifted)
                ('initial-error', warning),
              if (live.readoutCaution == PolarAlignReadoutCautions.altitudeWeak)
                ('readout-caution', l10n.polarReadoutCautionAltitudeWeak),
              if (live.measurementNoisy && !live.shifted)
                ('noisy', l10n.polarNoisyMeasurement),
              if (live.measurementCameraMoves && !live.shifted)
                ('camera-moves', l10n.polarCameraMovesReadout),
              if (unconfirmed != null) ('unconfirmed', unconfirmed),
            ])
              PhoneNote(
                text,
                key: id == null ? null : Key('simple-polar-$id'),
                color: AraColors.accentBusy,
              ),
          ].nonNulls.toList(),
        );
    }
  }

  /// The total error, and whether the numbers have settled.
  Widget _howFar(
    AppLocalizations l10n,
    PolarAlignLive live,
    double total, {
    required bool single,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.circle,
                  size: 10,
                  color: live.shifted || live.measurementCameraMoves
                      ? AraColors.textSecondary
                      : zoneColor(total),
                ),
              ),
            ),
            TextSpan(
              // #2072 the total with its 1σ, or that it has none.
              text: l10n.polarVerdictTotal(
                polarUnsignedWithSigma(
                  l10n,
                  total,
                  live.totalSigmaArcmin,
                ),
              ),
            ),
          ],
        ),
        key: const Key('simple-polar-total'),
        style: kSimpleUnit.copyWith(color: AraColors.textPrimary),
      ),
      PolarSteadyIndicator(
        live: live,
        single: single,
        fontSize: AraFontSize.simpleCaption,
      ),
    ],
  );

  /// The bolts being turned: which way and how far, as large as the panel
  /// allows, or the target and the frames' settings in their place.
  Widget _turning(
    AppLocalizations l10n, {
    required PolarAlignLive live,
    required List<Widget> steps,
    required List<Widget> setup,
    required bool single,
    required bool southern,
    required bool motorsBusy,
    required Widget? motors,
    required bool motorsFirst,
    required bool busy,
    required Widget Function(Key key, String label, VoidCallback? onPressed)
    quiet,
    required VoidCallback stop,
    required List<Widget> notes,
  }) {
    final total = live.totalErrorArcmin;
    final (altIcon, altWords) = polarAltHint(l10n, live.altErrorArcmin);
    final (azIcon, azWords) = polarAzHint(
      l10n,
      live.azErrorArcmin,
      southern: southern,
    );
    List<Widget> turns(double height) => [
      _TurnCard(
        key: const Key('simple-polar-turn-alt'),
        height: height,
        icon: altIcon,
        words: altWords,
        axis: l10n.polarAltitude,
        value: live.altErrorArcmin,
        sigma: live.altSigmaArcmin,
        dim: motorsBusy || live.shifted,
      ),
      _TurnCard(
        key: const Key('simple-polar-turn-az'),
        height: height,
        icon: azIcon,
        words: azWords,
        // #2083 the azimuth's convention: a true arc, not NINA's angle.
        axis: l10n.polarAzimuth,
        note: l10n.polarAzimuthArc,
        value: live.azErrorArcmin,
        sigma: live.azSigmaArcmin,
        dim: motorsBusy || live.shifted,
      ),
    ];
    final noted = notes.isEmpty ? null : PhoneGroup(rows: notes);
    final far = total == null
        ? null
        : PolarStale(
            live: live,
            child: _howFar(l10n, live, total, single: single),
          );
    // A third button leaves the foot of a small phone no room for the words.
    final text = MediaQuery.textScalerOf(context);
    // This panel covers the frame that says it.
    final unseen = live.usesMainCamera
        ? Text(
            l10n.paNoPreview,
            textAlign: TextAlign.center,
            style: kSimpleCaption,
          )
        : null;
    final under =
        single &&
        MediaQuery.sizeOf(context).width < 800 * math.max(1, text.scale(1));
    return RoutineBody(
      key: ValueKey(_frames),
      fromTop: motorsFirst || live.shifted,
      quiet: [
        quiet(const Key('simple-polar-start-over'), l10n.polarStartOver, stop),
        quiet(
          const Key('simple-polar-frames'),
          _frames ? l10n.simplePreflightBack : l10n.planFrames,
          () => setState(() => _frames = !_frames),
        ),
        // Single waits for a tap before each frame; Loop shoots on its own.
        if (single)
          quiet(
            const Key('simple-polar-capture'),
            l10n.polarTakeFrame,
            busy
                ? null
                : () => _run(
                    l10n.polarActionCapture,
                    (api) => api.requestCapture(),
                  ),
          ),
      ],
      words: under ? null : far,
      // While the Polar Aligner's motors work, Done steps aside.
      main: motorsBusy
          ? null
          : FilledButton(
              key: const Key('simple-polar-done'),
              style: _doneIsQuiet(live)
                  ? RoutineBody.quietStyle
                  : RoutineBody.mainStyle,
              onPressed: busy
                  ? null
                  : () => _run(
                      l10n.polarActionComplete,
                      (api) => api.complete(),
                    ),
              child: Text(l10n.polarDoneCheck),
            ),
      children: (room) {
        final free = room - (steps.isEmpty ? 0 : 42) - (under ? 8 + text.scale(36) : 0) -
            (unseen == null ? 0 : 8 + text.scale(18));
        // At large text one is under the other: the motors that move come first.
        final stacked = PhoneLook.columnsOf(context) < 2;
        // Not when they only wait for Measure again, which the notice offers.
        final over =
            motorsFirst &&
            stacked &&
            live.correction?.cause != PolarAlignerCauses.mountShifted;
        // Side by side at any text size: a card shrinks its words to fit, and
        // a turn below the fold would not be made.
        Widget bothTurns(double height) => Row(
          spacing: AraSpace.s8,
          children: [
            for (final card in turns(height))
              Expanded(child: PolarStale(live: live, child: card)),
          ],
        );
        final List<Widget> shown;
        if (live.shifted && noted != null && !_frames) {
          // What happened and the way on come before numbers that count no
          // more; the motors stand still.
          shown = [
            noted,
            if (!over) ?motors,
            bothTurns(math.max(free - (motors == null ? 140 : 280), 88)),
          ];
        } else if (_frames) {
          final size = math.max(free - AraSpace.s16, 120.0);
          shown = [
            PhoneSplit(
              left: [
                PhoneGroup(
                  rows: [
                    Padding(
                      padding: const EdgeInsets.all(AraSpace.s8),
                      child: Center(
                        child: total == null
                            ? SizedBox(height: size)
                            : _bullseye(live, total, southern, size),
                      ),
                    ),
                  ],
                ),
              ],
              right: [
                if (!over) ?motors,
                PhoneGroup(rows: setup),
                ?noted,
              ],
            ),
          ];
        } else if (motors != null) {
          // The motors, with their Stop, beside the two turns.
          final half = (free - AraSpace.s8) / 2;
          shown = [
            PhoneSplit(
              left: stacked
                  ? [bothTurns(math.max(half, 112))]
                  : turns(math.max(half, 80)),
              right: [if (!over) motors, ?noted],
            ),
          ];
        } else {
          shown = [
            bothTurns(math.max(free - (noted == null ? 0 : 52), 112)),
            ?noted,
          ];
        }
        return [
          PhoneLines(
            gap: AraSpace.s8,
            children: [
              ...steps,
              if (over) ?motors,
              ...shown,
              ?unseen,
              if (under) ?far,
            ],
          ),
        ];
      },
    );
  }

  /// The live readout while the user turns the bolts: the total error with
  /// its zone, the bullseye, and a tile per axis with the turn that closes it.
  List<Widget> _readout(
    AppLocalizations l10n,
    PolarAlignLive live,
    bool southern,
    Color color,
    bool motorsBusy,
    bool stack,
    bool single,
  ) {
    final total = live.totalErrorArcmin!;
    final (altIcon, altWords) = polarAltHint(l10n, live.altErrorArcmin);
    final (azIcon, azWords) = polarAzHint(
      l10n,
      live.azErrorArcmin,
      southern: southern,
    );
    final turns = [
      _TurnTile(
        id: 'alt',
        axis: l10n.polarAltitude,
        value: live.altErrorArcmin,
        sigma: live.altSigmaArcmin,
        icon: altIcon,
        words: altWords,
        dim: motorsBusy || live.shifted,
      ),
      _TurnTile(
        id: 'az',
        // #2083 the azimuth's convention: a true arc, not NINA's angle.
        axis: '${l10n.polarAzimuth} · ${l10n.polarAzimuthArc}',
        value: live.azErrorArcmin,
        sigma: live.azSigmaArcmin,
        icon: azIcon,
        words: azWords,
        dim: motorsBusy || live.shifted,
      ),
    ];
    final summary = [
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: AraSpace.s8,
        children: [
          Icon(Icons.circle, size: 12, color: color),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                // #2072 the total with its 1σ: "0.2′ ± 1.1′".
                live.totalSigmaArcmin == null
                    ? '${l10n.decimal(total, 1)}′'
                    : polarErrorWithSigmaText(l10n, '${l10n.decimal(total, 1)}′', live.totalSigmaArcmin),
                key: const Key('simple-polar-total'),
                style: kSimpleText.copyWith(
                  fontSize: AraFontSize.simpleReadingLarge,
                  fontWeight: FontWeight.w300,
                ),
              ),
            ),
          ),
          // P3 no σ from the rig: the number is not shown as exact.
          if (live.totalSigmaArcmin == null)
            Text(l10n.paAccuracyUnknownShort, key: const Key('polar-accuracy-unknown'), style: kSimpleCaption),
        ],
      ),
      // P3 whether the smoothed readout has settled; in Single, what to do.
      Align(
        alignment: Alignment.centerRight,
        child: PolarSteadyIndicator(live: live, single: single, fontSize: kSimpleCaption.fontSize ?? 14),
      ),
    ];
    final beside = LayoutBuilder(
      builder: (context, box) => Row(
        spacing: AraSpace.s12,
        children: [
          // On a phone it makes room for the numbers beside it.
          _bullseye(
            live,
            total,
            southern,
            (box.maxWidth * 0.43).clamp(96, 180),
          ),
          Expanded(child: Column(spacing: AraSpace.s8, children: turns)),
        ],
      ),
    );
    return [
      if (stack)
        LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children:
                // Large text in a narrow panel leaves the tiles no room beside
                // the bullseye: they go first, at their full width.
                box.maxWidth < MediaQuery.textScalerOf(context).scale(280)
                ? [
                    ...turns,
                    ...summary,
                    Center(child: _bullseye(live, total, southern, 180)),
                  ]
                : [...summary, beside],
          ),
        )
      else ...[
        ...summary,
        beside,
      ],
      if (polarInitialErrorText(l10n, live.initialErrorArcmin) case final warning? when !live.shifted)
        Text(
          warning,
          key: const Key('simple-polar-initial-error'),
          style: kSimpleText.copyWith(color: AraColors.accentBusy),
          maxLines: 4,
        ),
    ];
  }
}

/// One axis's turn as an upright panel shows it: a big arrow, the way in words,
/// and on a line of its own how far, read while the hands are on the bolts.
class _TurnTile extends StatelessWidget {
  const _TurnTile({
    required this.id,
    required this.axis,
    required this.value,
    required this.sigma,
    required this.icon,
    required this.words,
    required this.dim,
  });

  final String id;
  final String axis;
  final double? value;
  final double? sigma;
  final IconData icon;
  final String words;

  /// The Polar Aligner's motors turn it now, not the user.
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      container: true,
      label: _turnSaid(l10n, axis, words, value, sigma),
      excludeSemantics: true,
      child: Container(
        key: Key('simple-polar-turn-$id'),
        constraints: const BoxConstraints(minHeight: 86),
        padding: const EdgeInsets.all(AraSpace.s8),
        decoration: BoxDecoration(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            // Beside a phone's bullseye the axis has the tile's whole width,
            // over a smaller arrow.
            final narrow = box.maxWidth < 180;
            final arrow = narrow ? 40.0 : 70.0;
            final name = FittedBox(
              // One line, scaled down when the convention (#2083) makes it long.
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                axis,
                key: Key('simple-polar-turn-$id-axis'),
                style: AraText.caption,
                maxLines: 1,
              ),
            );
            final turn = Row(
              spacing: AraSpace.s8,
              children: [
                _TurnDisc(icon: icon, value: value, size: arrow, dim: dim),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!narrow) name,
                      Text(words, style: kSimpleText),
                      if (value != null)
                        _far(
                          context,
                          narrow
                              ? AraFontSize.simpleReading
                              : AraFontSize.simpleReadingLarge,
                          box.maxWidth - arrow - AraSpace.s8,
                        ),
                    ],
                  ),
                ),
              ],
            );
            return narrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, turn],
                  )
                : turn;
          },
        ),
      ),
    );
  }

  /// How far; its 1σ after it, unless that is more than the [room].
  Widget _far(BuildContext context, double size, double room) {
    final l10n = context.l10n;
    TextSpan line({required bool whole}) => TextSpan(
      text: '${l10n.decimal(value!.abs(), 1)}′',
      style: kSimpleText.copyWith(
        fontSize: size,
        fontWeight: FontWeight.w700,
        height: 1.1,
      ),
      children: [
        if (whole)
          TextSpan(
            text: ' ± ${formatSigmaArcmin(l10n, sigma!)}',
            style: kSimpleUnit.copyWith(fontWeight: FontWeight.w400),
          ),
      ],
    );
    var whole = sigma != null;
    if (whole) {
      final painter = TextPainter(
        text: TextSpan(
          style: DefaultTextStyle.of(context).style,
          children: [line(whole: true)],
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      whole = painter.width <= room;
      painter.dispose();
    }
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(line(whole: whole), maxLines: 1),
    );
  }
}

/// The way to turn a bolt: an arrow on blue, or a check on green once it is on
/// target.
class _TurnDisc extends StatelessWidget {
  const _TurnDisc({
    required this.icon,
    required this.value,
    required this.size,
    required this.dim,
  });

  final IconData icon;

  /// Null: not measured yet.
  final double? value;
  final double size;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final onTarget = icon == Icons.check;
    return Opacity(
      // 0.3: the approved mock's dimmed arrow.
      opacity: dim ? 0.3 : 1,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: onTarget
              ? AraColors.accentConnected
              : value == null
              ? AraColors.bgInput
              : AraColors.selectionBg,
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: size * 0.62,
          color: onTarget ? AraColors.bgPrimary : AraColors.selectionFg,
        ),
      ),
    );
  }
}

/// A turn as a screen reader says it.
String _turnSaid(
  AppLocalizations l10n,
  String axis,
  String words,
  double? value,
  double? sigma,
) =>
    '$axis: $words'
    '${value == null
        ? ''
        : sigma == null
        ? ' ${l10n.decimal(value.abs(), 1)}′'
        : ' ${polarUnsignedWithSigma(l10n, value, sigma)}'}';

/// One bolt's turn, to be read from beside the mount: the way as an arrow and
/// in words, then how far, as large as [height] allows.
class _TurnCard extends StatelessWidget {
  const _TurnCard({
    super.key,
    required this.height,
    required this.icon,
    required this.words,
    required this.axis,
    this.note,
    required this.value,
    required this.sigma,
    required this.dim,
  });

  /// How the value is measured.
  final String? note;

  final double height;
  final IconData icon;
  final String words;
  final String axis;
  final double? value;
  final double? sigma;

  /// The Polar Aligner's motors turn it now, not the user.
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final far = value == null ? null : '${l10n.decimal(value!.abs(), 1)}′';
    final arrow = math.min(104.0, height - AraSpace.s16);
    return Semantics(
      container: true,
      label: _turnSaid(
        l10n,
        '$axis${note == null ? '' : ' · $note'}',
        words,
        value,
        sigma,
      ),
      excludeSemantics: true,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: AraSpace.s16),
        decoration: BoxDecoration(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(AraRadius.pill),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AraSpace.s16,
            children: [
              _TurnDisc(icon: icon, value: value, size: arrow, dim: dim),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    words,
                    style: kPhoneText.copyWith(
                      fontSize: AraFontSize.simpleReading,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (far != null)
                    Text(
                      far,
                      style: kPhoneText.copyWith(
                        fontSize: 52,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                  Text(
                    sigma == null || value == null
                        ? axis
                        : '± ${formatSigmaArcmin(l10n, sigma!)} · $axis',
                    style: kSimpleUnit,
                  ),
                  if (note != null) Text(note!, style: kSimpleCaption),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The polar-align camera's latest frame filling the image area while the
/// routine runs.
class SimplePolarFrame extends ConsumerWidget {
  const SimplePolarFrame({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The main camera's frames (the profile's camera, #2082): the guider has
    // no picture.
    final mainCamera = ref.watch(
      polarAlignLiveProvider.select((l) => l.usesMainCamera),
    );
    final frame = ref.watch(polarAlignFrameProvider);
    final jpeg = mainCamera ? null : frame;
    return ColoredBox(
      color: AraColors.imageBackdrop,
      child: mainCamera
          ? _noPreview(context, ref)
          : jpeg == null
          ? const SizedBox.expand()
          : Center(child: Image.memory(jpeg, gaplessPlayback: true)),
    );
  }

  /// Clear of the open panel, which says it itself where it leaves no room.
  Widget _noPreview(BuildContext context, WidgetRef ref) => Padding(
    padding: _besidePanel(context, ref) ?? const EdgeInsets.all(kSimpleInset),
    child: Center(
      child: Text(
        context.l10n.paNoPreview,
        textAlign: TextAlign.center,
        style: kSimpleText,
      ),
    ),
  );
}
