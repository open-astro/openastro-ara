import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/autofocus_run.dart';
import '../../models/equipment_device_status.dart';
import '../../models/filter_offset_calibration.dart';
import '../../models/filter_wheel_status.dart';
import '../../state/equipment/focuser_state.dart';
import '../../state/focus/autofocus_live_state.dart';
import '../../state/focus/bahtinov_focus_state.dart';
import '../../state/focus/filter_offset_calibration_state.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/equipment/filter_wheel_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/settings/autofocus_settings_state.dart';
import '../../state/settings/loaded_section.dart';
import '../../state/simple_messages_state.dart'
    show SimpleStatusOrigin, userNotifier;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../models/focuser_status.dart';
import '../../widgets/focus/bahtinov_focus_card.dart'
    show BahtinovFocusCard, bahtinovHint, formatOffset;
import '../../widgets/focus/focusing_pane.dart' show MainFocusCard;
import '../../state/focus/guide_focus_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/settings/phd2_settings_state.dart';
import '../../widgets/focus/guide_focus_card.dart'
    show GuideFocusCard, TurnAdvice, guideFocusBlocker, guideFocusHint;
import '../../widgets/focus/v_curve_chart.dart';
import '../../state/setup/setup_readiness.dart';
import '../../state/simple_preflight_state.dart';
import 'phone_sheet.dart';
import 'simple_focus_frame.dart' show simpleMaskZoomProvider;
import 'simple_preview_panel.dart' show SimpleShutterButton, kSimpleText;
import 'simple_guide_panel.dart'
    show SimpleToolRow, SimpleToolStatus, simpleToolButton;
import 'simple_device_windows.dart' show simpleCelsius, simpleSigned;
import 'simple_shell.dart'
    show SimpleSegments, kSimpleGoStyle, simpleStackText;
import '../../util/friendly_error.dart';
import 'sideways_routine.dart';

/// The HFR to show big: the confirmed one after a run, the latest kept probe
/// while one runs, else nothing. Pure — unit-tested.
double? simpleFocusHfr(AutofocusRun run) {
  if (run.isComplete && (run.finalHfr ?? 0) > 0) return run.finalHfr;
  final kept = run.sweepProbes.where((p) => p.kept && p.hfr > 0);
  return kept.isEmpty ? null : kept.last.hfr;
}

/// "Auto", "Manual", "Offsets" or "Guide": the rail chip's caption in Focus
/// mode. For the main telescope the method is the one Smart Focus would use:
/// the user's pick, else autofocus with a focuser connected, by hand without
/// (as `MainFocusCard` decides).
String simpleFocusSummary(WidgetRef ref) =>
    ref.watch(simpleFocusScopeProvider) == SimpleFocusScope.guide
    ? ref.context.l10n.focusGuide
    : ref.watch(simpleFocusOffsetsProvider)
    ? ref.context.l10n.focusOffsets
    : ref.watch(effectiveFocusMethodProvider) == MainFocusMethod.autofocus
    ? ref.context.l10n.focusAuto
    : ref.context.l10n.focusManual;

/// Which camera Focus focuses: the main telescope's, or the guide camera's
/// (always by hand, watching its HFR). Session only; the main one to start.
enum SimpleFocusScope { main, guide }

class SimpleFocusScopeNotifier extends Notifier<SimpleFocusScope> {
  @override
  SimpleFocusScope build() {
    // A guide loop outlives the app: found running, Focus goes where its stop
    // is (the choice is locked while it reads, so Main would strand it).
    ref.listen(guideFocusProvider.select((g) => g.status.active), (_, active) {
      if (active) state = SimpleFocusScope.guide;
    });
    return ref.read(guideFocusProvider).status.active
        ? SimpleFocusScope.guide
        : SimpleFocusScope.main;
  }

  void set(SimpleFocusScope scope) => state = scope;
}

final simpleFocusScopeProvider =
    NotifierProvider<SimpleFocusScopeNotifier, SimpleFocusScope>(
      SimpleFocusScopeNotifier.new,
    );

/// Whether the Offsets routine is picked (session only; off to start). A
/// calibration found on the rig, running or with results waiting, picks it.
class SimpleFocusOffsetsNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(
      filterOffsetCalibrationProvider.select((l) => l.calibration != null),
      (_, found) {
        if (found) state = true;
      },
    );
    return ref.read(filterOffsetCalibrationProvider).calibration != null;
  }

  void set(bool picked) => state = picked;
}

final simpleFocusOffsetsProvider =
    NotifierProvider<SimpleFocusOffsetsNotifier, bool>(
      SimpleFocusOffsetsNotifier.new,
    );

/// Search's Focus offsets hit: the main telescope's Offsets routine, unless
/// a focus routine runs (the row is locked then).
void simpleOpenFocusOffsets(WidgetRef ref) {
  final busy =
      ref.read(autofocusLiveProvider).run.isRunning ||
      ref.read(bahtinovFocusProvider).status.active ||
      ref.read(guideFocusProvider).status.active;
  if (busy) return;
  ref.read(simpleFocusScopeProvider.notifier).set(SimpleFocusScope.main);
  ref.read(simpleFocusOffsetsProvider.notifier).set(true);
}

/// The filters the calibration will measure: the user's picks, else the
/// daemon's defaults, always with the reference (which can't be unticked).
/// Returns the picks and the reference slot (null with no named slot).
(Set<int>, int?) simpleOffsetPicks(WidgetRef ref) {
  final slots = ref.watch(filterWheelProvider).value?.slots ?? const [];
  final picks =
      ref.watch(filterOffsetCalibrationProvider.select((l) => l.picks)) ??
      defaultOffsetPicks(slots);
  final reference = offsetReference(
    slots,
    picks,
    // Not loaded yet: no AF filter, so the L or Lum slot, as the daemon
    // picks with none set.
    ref.watch(autofocusSettingsProvider.select((s) => s.value?.afFilter)) ??
        '',
  );
  return ({...picks, ?reference}, reference);
}

/// Why the Offsets routine can't start now, in words; null when it can. A
/// plan or another focus routine first, then a missing or unsuitable device,
/// then the picks (the daemon checks the same and says why on a 409).
String? simpleOffsetsBlocker(WidgetRef ref, AppLocalizations l10n) {
  final plan =
      ref.watch(sequenceRunStateProvider).value?.state?.isActive ?? false;
  if (plan) return l10n.focusOffsetsPlanRunning;
  final focusing =
      ref.watch(autofocusLiveProvider.select((l) => l.run.isRunning)) ||
      ref.watch(bahtinovFocusProvider.select((b) => b.status.active)) ||
      ref.watch(guideFocusProvider.select((g) => g.status.active));
  if (focusing) return l10n.focusOffsetsFocusBusy;
  final camera = ref.watch(cameraStatusProvider).value;
  if (!(camera?.isConnected ?? false)) return l10n.focusOffsetsNeedsCamera;
  final focuser = ref.watch(focuserProvider).value;
  if (!(focuser?.isConnected ?? false)) return l10n.focusOffsetsNeedsFocuser;
  final wheel = ref.watch(filterWheelProvider).value;
  if (!(wheel?.isConnected ?? false)) return l10n.focusOffsetsNeedsWheel;
  if (wheel!.manual) return l10n.focusOffsetsNeedsMotorisedWheel;
  if (!(focuser!.capabilities?.absoluteFocuser ?? false)) {
    return l10n.focusOffsetsNeedsAbsoluteFocuser;
  }
  final (picks, reference) = simpleOffsetPicks(ref);
  if (reference == null || picks.length < 2) return l10n.focusOffsetsPickOne;
  return null;
}

/// The autofocus exposures Simple Mode offers (seconds); the profile default
/// is 5.
const kSimpleAutofocusExposures = [2, 5, 10, 15];

/// The guide camera's live-focus exposures, and the one picked, as the full
/// UI's card offers them. Null until one is picked: the daemon then takes the
/// profile's autofocus exposure, so Simple Mode sends no default of its own.
const kSimpleGuideExposures = [1.0, 2.0, 3.0, 5.0];

class SimpleGuideExposure extends Notifier<double?> {
  @override
  double? build() => null;

  void set(double seconds) => state = seconds;
}

final simpleGuideExposureProvider =
    NotifierProvider<SimpleGuideExposure, double?>(SimpleGuideExposure.new);

/// The exposure a Focus row highlights: the one picked, else the profile's
/// autofocus exposure (what the daemon uses when the request leaves it out).
double? simpleFocusExposureShown(WidgetRef ref, double? picked) =>
    picked ??
    ref
        .watch(autofocusSettingsProvider.select((s) => s.value?.exposureSeconds))
        ?.toDouble();

/// Whether the focus run's frame, its measured stars circled, fills the screen
/// behind Focus's panels (session only; off to start).
class SimpleFocusStarsShown extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool shown) => state = shown;
}

final simpleFocusStarsShownProvider =
    NotifierProvider<SimpleFocusStarsShown, bool>(SimpleFocusStarsShown.new);

/// The Bahtinov readout's exposures in Simple Mode, and the one picked
/// (shared by the panel and the shutter). Null until one is picked: the daemon
/// then takes the profile's autofocus exposure.
const kSimpleBahtinovExposures = [1.0, 2.0, 4.0, 8.0];

class SimpleBahtinovExposure extends Notifier<double?> {
  @override
  double? build() => null;

  void set(double seconds) => state = seconds;
}

final simpleBahtinovExposureProvider =
    NotifierProvider<SimpleBahtinovExposure, double?>(
      SimpleBahtinovExposure.new,
    );

/// What starts and stops the routine that shows, for the shutter and for the
/// main button of a sideways phone's panel: [whyOff] says why neither can.
typedef SimpleFocusAction = ({
  bool running,
  String label,
  String? whyOff,
  VoidCallback? onPressed,
});

/// Focus's routine follows the chip: on Auto it starts autofocus and cancels
/// it; on Manual it starts and stops the Bahtinov readout.
SimpleFocusAction simpleFocusAction(BuildContext context, WidgetRef ref) {
  final l10n = context.l10n;
  final cameraBusy = ref.watch(mainCameraBusyProvider);
  if (ref.watch(simpleFocusScopeProvider) == SimpleFocusScope.guide) {
    return simpleGuideLiveAction(context, ref);
  }
  if (ref.watch(simpleFocusOffsetsProvider)) {
    // Offsets: starts the calibration; its square cancels it.
    final offsets = ref.watch(filterOffsetCalibrationProvider);
    final running = offsets.isRunning;
    final notifier = ref.read(filterOffsetCalibrationProvider.notifier);
    final blocker = simpleOffsetsBlocker(ref, l10n);
    final (picks, _) = simpleOffsetPicks(ref);
    return (
      running: running,
      label: running ? l10n.focusOffsetsCancel : l10n.focusOffsetsStart,
      whyOff: offsets.busy ? null : blocker ?? l10n.shellMainCameraBusy,
      onPressed: offsets.busy || (!running && (blocker != null || cameraBusy))
          ? null
          : running
          ? notifier.cancel
          : () => notifier.start(picks.toList()..sort()),
    );
  }
  if (ref.watch(effectiveFocusMethodProvider) != MainFocusMethod.autofocus) {
    // Manual: starts and stops the Bahtinov readout.
    final bahtinov = ref.watch(bahtinovFocusProvider);
    final active = bahtinov.status.active;
    final notifier = ref.read(bahtinovFocusProvider.notifier);
    return (
      running: active,
      label: active ? l10n.focusStopBahtinov : l10n.focusStartBahtinov,
      whyOff: bahtinov.busy ? null : l10n.shellMainCameraBusy,
      onPressed: bahtinov.busy || (!active && cameraBusy)
          ? null
          : active
          ? notifier.stop
          : () => notifier.start(
              exposureSec: ref.read(simpleBahtinovExposureProvider),
            ),
    );
  }
  final live = ref.watch(autofocusLiveProvider);
  final connected =
      ref.watch(focuserProvider).asData?.value?.connectionState ==
      EquipmentConnectionState.connected;
  final running = live.run.isRunning;
  final notifier = ref.read(autofocusLiveProvider.notifier);
  return (
    running: running,
    label: running ? l10n.focusCancelAutofocus : l10n.focusAutofocus,
    onPressed: live.busy || !(running || connected) || (!running && cameraBusy)
        ? null
        : running
        ? notifier.cancel
        : notifier.start,
    whyOff: live.busy
        ? null
        : !connected
        ? l10n.focusNeedsFocuser
        : l10n.shellMainCameraBusy,
  );
}

/// The guide camera's live frames, started and stopped through the guider,
/// once it can.
SimpleFocusAction simpleGuideLiveAction(BuildContext context, WidgetRef ref) {
  final l10n = context.l10n;
  final guide = ref.watch(guideFocusProvider);
  final active = guide.status.active;
  final notifier = ref.read(guideFocusProvider.notifier);
  final blocker = guideFocusBlocker(
    l10n,
    ref.watch(guiderStatusProvider).asData?.value,
    active: active,
  );
  final gated =
      ref.watch(
        phd2SettingsProvider.select((p) => p.value?.guiderSetupType == 'oag'),
      ) &&
      !ref.watch(autofocusLiveProvider.select((s) => s.focusedThisSession));
  return (
    running: active,
    label: active ? l10n.focusStopGuide : l10n.focusStartGuide,
    whyOff: guide.busy
        ? null
        : gated
        ? l10n.guideFocusWaitingMain
        : blocker,
    onPressed: guide.busy || (!active && (blocker != null || gated))
        ? null
        : active
        ? notifier.stop
        : () => notifier.start(
            exposureSec: ref.read(simpleGuideExposureProvider),
          ),
  );
}

SimpleShutterButton _shutter(SimpleFocusAction action) => SimpleShutterButton(
  start: true,
  running: action.running,
  label: action.label,
  whyOff: action.whyOff,
  onPressed: action.onPressed,
);

/// The rail's shutter in Focus ([simpleFocusAction]).
class SimpleFocusShutter extends ConsumerWidget {
  const SimpleFocusShutter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      _shutter(simpleFocusAction(context, ref));
}

/// The guide camera's shutter, in Focus and Preview ([simpleGuideLiveAction]).
class SimpleGuideLiveShutter extends ConsumerWidget {
  const SimpleGuideLiveShutter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      _shutter(simpleGuideLiveAction(context, ref));
}

/// The mask-off question, asked in the panel (Simple Mode has no popups): by
/// Finish, or by leaving Manual before finishing, which happens once the mask
/// is off. Null while it isn't asked; gone with the panel.
class SimpleMaskQuestion extends Notifier<({VoidCallback? then})?> {
  @override
  ({VoidCallback? then})? build() => null;

  void ask([VoidCallback? then]) => state = (then: then);
  void close() => state = null;

  /// Leaving Manual with a measurement not finished asks first.
  void leaveManual(VoidCallback leave) {
    final bahtinov = ref.read(bahtinovFocusProvider);
    bahtinov.status.hasMeasurement && !bahtinov.finished ? ask(leave) : leave();
  }
}

final simpleMaskQuestionProvider =
    NotifierProvider.autoDispose<SimpleMaskQuestion, ({VoidCallback? then})?>(
      SimpleMaskQuestion.new,
    );

/// A routine of the main telescope's runs: its choices are locked.
bool _focusLocked(WidgetRef ref) =>
    ref.watch(autofocusLiveProvider.select((l) => l.run.isRunning)) ||
    ref.watch(
      bahtinovFocusProvider.select((b) => b.status.active || b.busy),
    ) ||
    ref.watch(
      filterOffsetCalibrationProvider.select((o) => o.isRunning || o.busy),
    );

/// Which camera Focus focuses: at the top of its panel, or in the title of a
/// sideways phone's ([expand] off).
class SimpleFocusScopePicker extends ConsumerWidget {
  const SimpleFocusScopePicker({super.key, this.expand = true});

  final bool expand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final running =
        _focusLocked(ref) ||
        ref.watch(guideFocusProvider.select((g) => g.status.active || g.busy));
    final scope = ref.read(simpleFocusScopeProvider.notifier);
    final options = [
      (SimpleFocusScope.main, l10n.focusScopeMain, 'main'),
      (SimpleFocusScope.guide, l10n.focusScopeGuide, 'guide'),
    ];
    final selected = ref.watch(simpleFocusScopeProvider);
    final onPick = running
        ? null
        : (SimpleFocusScope sc) =>
              sc == SimpleFocusScope.guide &&
                  ref.read(effectiveFocusMethodProvider) ==
                      MainFocusMethod.bahtinov
              ? ref
                    .read(simpleMaskQuestionProvider.notifier)
                    .leaveManual(() => scope.set(sc))
              : scope.set(sc);
    return expand
        ? SimpleSegments<SimpleFocusScope>(
            keyPrefix: 'simple-focus-scope',
            options: options,
            selected: selected,
            onPick: onPick,
          )
        : RoutineSegments<SimpleFocusScope>(
            keyPrefix: 'simple-focus-scope',
            options: options,
            selected: selected,
            onPick: onPick,
          );
  }
}

/// Focus mode's panel beside the right rail: where the run stands, the HFR,
/// the V-curve once there are probes and the focuser position (the Focuser
/// window's dial moves it). The shutter starts autofocus.
class SimpleFocusPanel extends ConsumerStatefulWidget {
  const SimpleFocusPanel({super.key});

  @override
  ConsumerState<SimpleFocusPanel> createState() => _SimpleFocusPanelState();
}

class _SimpleFocusPanelState extends ConsumerState<SimpleFocusPanel> {
  /// Sideways, the two tools under the Focus tools row.
  bool _tools = false;
  final _lastTool = GlobalKey();

  /// Opens or closes them; opened, both are in view.
  void _openTools() {
    setState(() => _tools = !_tools);
    if (!_tools) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final last = _lastTool.currentContext;
      if (last != null) {
        Scrollable.ensureVisible(
          last,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(autofocusLiveProvider);
    final bahtinov = ref.watch(bahtinovFocusProvider);
    final method = ref.watch(effectiveFocusMethodProvider);
    final guide = ref.watch(guideFocusProvider);
    final scope = ref.watch(simpleFocusScopeProvider);
    final offsets = ref.watch(filterOffsetCalibrationProvider);
    final offsetsPicked = ref.watch(simpleFocusOffsetsProvider);
    final locked = _focusLocked(ref);
    final askMask = ref.watch(simpleMaskQuestionProvider) != null;
    final run = live.run;
    final focuser = ref.watch(focuserProvider).asData?.value;
    final connected =
        focuser?.connectionState == EquipmentConnectionState.connected;
    final (headline, headlineColor) = MainFocusCard.headlineFor(
      context.l10n,
      run,
    );
    final hfr = simpleFocusHfr(run);
    final l10n = context.l10n;
    final fit = run.fit;
    final best = run.finalPosition ?? fit?.bestPosition.round();
    // The full UI's verdict, cut to what to do (the panel has no room for
    // the why).
    final weak = MainFocusCard.weakFitText(l10n, run) == null
        ? null
        : l10n.focusWeakFitShort(fit!.rSquared.toStringAsFixed(2));
    final ended = run.isComplete || run.isFailed;
    final starsShown = ref.watch(simpleFocusStarsShownProvider);
    final error = live.error != null
        ? failureReason(l10n, live.error!)
        : (run.isFailed ? MainFocusCard.failureText(context.l10n, run) : null);
    // Measured stars On / Off: the run's frame, stars circled, full screen.
    final stars = SimpleSegments<bool>(
      keyPrefix: 'simple-focus-stars',
      expand: false,
      options: [(true, l10n.deviceOn, 'on'), (false, l10n.deviceOff, 'off')],
      selected: starsShown,
      onPick: (on) => ref.read(simpleFocusStarsShownProvider.notifier).set(on),
    );
    // Preflight with focus the last step (a permanent pier, or aligned
    // already): its Done starts imaging, never the run's end on its own.
    // Auto or Manual, whichever focused.
    // Its room is kept until then, so the panel holds one height through the run.
    final sideways = PhoneLook.sidewaysOf(context);
    final focused = ref.watch(nightFocusStateProvider) == SetupStepState.done;
    Widget done() => FilledButton(
      key: const Key('simple-focus-preflight-done'),
      style: sideways ? RoutineBody.mainStyle : kSimpleGoStyle,
      onPressed: ref.read(simplePreflightProvider.notifier).next,
      child: Text(l10n.preflightDoneStartImaging),
    );
    final preflightDone =
        ref.watch(simplePreflightProvider) == SimplePreflightStep.focus &&
            simplePreflightNext(ref, after: SimplePreflightStep.focus) == null
        ? sideways
              ? (focused ? done() : null)
              : _keepRoom(visible: focused, child: done())
        : null;
    final phone = PhoneLook.of(context);
    if (sideways) {
      final autofocus =
          scope == SimpleFocusScope.main &&
          !askMask &&
          !offsetsPicked &&
          method != MainFocusMethod.bahtinov;
      return _sideways(
        l10n,
        run: run,
        focuser: connected ? focuser : null,
        autofocus: autofocus,
        locked: locked,
        other: autofocus
            ? const []
            : scope == SimpleFocusScope.guide
            ? _guide(l10n, guide)
            : askMask
            ? _maskQuestion(l10n)
            : offsetsPicked
            ? _offsets(l10n, offsets, run)
            : _bahtinov(l10n, bahtinov, connected ? focuser : null),
        error: error,
        weak: weak,
        preflightDone: preflightDone,
      );
    }
    return PanelFrame(
      // 12 above and below, and 4 between rows (6 before 2026-11-04): with
      // the Exposure and Tools rows under Autofocus it still fits an iPad.
      padding: const EdgeInsets.symmetric(
        horizontal: AraSpace.s16,
        vertical: AraSpace.s12,
      ),
      width: 400,
      spacing: 4,
          lines: [
            // Which camera; for the main one, Back to Autofocus from a tool view (the
            // guide camera has no focuser: no Back row).
            PanelLines(
              lines: [
                if (phone)
                  const PhoneCell.choice(child: SimpleFocusScopePicker())
                else
                  const SimpleFocusScopePicker(),
                // Focus by hand and Filter offsets open in place (Tools rows
                // under Autofocus, #1875); Back returns to Autofocus. Locked
                // while a run goes.
                if (scope == SimpleFocusScope.main &&
                    (offsetsPicked || method == MainFocusMethod.bahtinov))
                  _toolTitle(l10n, offsetsPicked, locked),
              ],
            ),
            if (phone) const Divider(),
            if (scope == SimpleFocusScope.guide)
              ..._guide(l10n, guide)
            else if (askMask)
              ..._maskQuestion(l10n)
            else if (offsetsPicked)
              ..._offsets(l10n, offsets, live.run)
            else if (method == MainFocusMethod.bahtinov) ...[
              ..._bahtinov(l10n, bahtinov, connected ? focuser : null),
              ?preflightDone,
            ] else ...[
              // The headline shares its row with Measured stars when there is
              // room, so the panel still fits an iPad under its two choice rows.
              if (live.frame != null && !simpleStackText(context))
                Row(
                  spacing: AraSpace.s8,
                  children: [
                    Expanded(
                      child: _twoLines(
                        headline,
                        kSimpleText.copyWith(color: headlineColor),
                      ),
                    ),
                    Text(l10n.focusMeasuredStars, style: AraText.caption),
                    stars,
                  ],
                )
              else
                _twoLines(
                  headline,
                  kSimpleText.copyWith(color: headlineColor),
                ),
              if (phone)
                PhoneFacts(
                  facts: run.isComplete
                      ? [
                          (best == null ? '—' : '$best', l10n.focusBestPosition),
                          ('${run.finalStars ?? '—'}', l10n.focusStars),
                          (
                            fit == null ? '—' : fit.rSquared.toStringAsFixed(2),
                            l10n.focusFitR2,
                          ),
                        ]
                      : [
                          (hfr?.toStringAsFixed(2) ?? '—', l10n.previewHfr),
                          ('${focuser?.position ?? '—'}', l10n.deviceFocuser),
                          (
                            focuser?.temperature == null
                                ? '—'
                                : simpleCelsius(focuser!.temperature!),
                            l10n.deviceTemperature,
                          ),
                        ],
                )
              else
              // One slot, so the run's end swaps the HFR for its figures in place.
              _slot(context, _kFocusReadoutHeight, [
                // A finished run's Best position tile says where it is.
                if (connected && focuser != null && !run.isComplete)
                  Text(
                    [
                      if (focuser.position != null)
                        l10n.focusFocuserAt('${focuser.position}'),
                      if (focuser.temperature != null)
                        simpleCelsius(focuser.temperature!),
                      if (focuser.name.isNotEmpty) focuser.name,
                    ].join(' · '),
                    style: AraText.caption,
                  ),
                // A finished run's headline already says its HFR.
                if (!run.isComplete)
                  Text(
                    context.l10n.focusHfr(hfr?.toStringAsFixed(2) ?? '—'),
                    style: kSimpleText.copyWith(
                      fontSize: AraFontSize.simpleReadingLarge,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                // A finished run's figures, all on view (Simple Mode folds
                // nothing away).
                if (run.isComplete)
                  Row(
                    spacing: AraSpace.s4,
                    children: [
                      _figure(
                        l10n.focusBestPosition,
                        best == null ? '—' : '$best',
                      ),
                      _figure(
                        l10n.focusStars,
                        run.finalStars == null ? '—' : '${run.finalStars}',
                      ),
                      _figure(
                        l10n.focusFitR2,
                        fit == null ? '—' : fit.rSquared.toStringAsFixed(2),
                      ),
                    ],
                  ),
              ]),
              ?preflightDone,
              // There from the start, with its waiting text; one size from the
              // start to the last probe (#1898), low enough that the Tools rows
              // fit an iPad without scrolling. A finished or failed run gives up
              // more height to its note.
              SizedBox(
                height: ended ? _kFocusChartDoneHeight : _kFocusChartHeight,
                child: VCurveChart(run: run, simple: true),
              ),
              if (phone) ...[
                    if (weak != null && error == null)
                      Container(
                        key: const Key('simple-focus-weak-fit'),
                        padding: const EdgeInsets.all(AraSpace.s8),
                        decoration: BoxDecoration(
                          color: AraColors.accentWarning.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: AraSpace.s8,
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: AraColors.accentWarning,
                            ),
                            Expanded(
                              child: Text(
                                weak,
                                style: AraText.caption.copyWith(
                                  color: AraColors.accentWarning,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                if (error != null)
                  Text(
                    error,
                    style: kSimpleText.copyWith(color: AraColors.errorText),
                  ),
              ] else
              // A warning or an error: a slot of their own under the chart.
              SizedBox(
                height: MediaQuery.textScalerOf(context)
                    .scale(ended ? _kFocusNoteDoneHeight : _kFocusNoteHeight),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Icon + colour + text (DESIGN.md): the tint alone all but
                    // vanishes in night mode.
                    if (weak != null && error == null)
                      Container(
                        key: const Key('simple-focus-weak-fit'),
                        padding: const EdgeInsets.all(AraSpace.s8),
                        decoration: BoxDecoration(
                          color: AraColors.accentWarning.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: AraSpace.s8,
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: AraColors.accentWarning,
                            ),
                            Expanded(
                              child: Text(
                                weak,
                                style: AraText.caption.copyWith(
                                  color: AraColors.accentWarning,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    // Whole, however long: it scrolls in the slot.
                    if (error != null)
                      Expanded(
                        child: SingleChildScrollView(
                          child: Text(
                            error,
                            style: kSimpleText.copyWith(
                              color: AraColors.errorText,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // The run's frame with its measured stars circled, full screen
              // behind the panels; off to start.
              if (simpleStackText(context))
                _keepRoom(
                  visible: live.frame != null,
                  child: Row(
                  spacing: AraSpace.s12,
                  children: [
                    Expanded(
                      child: Text(l10n.focusMeasuredStars, style: kSimpleText),
                    ),
                    stars,
                  ],
                  ),
                ),
              // The Focuser window's dial moves it; nothing to nudge here.
              if (!connected)
                Text(
                  context.l10n.focusNoFocuser,
                  style: kSimpleText.copyWith(color: AraColors.textSecondary),
                ),
              if (phone) const Divider(),
              ..._autofocusExtras(l10n, locked),
            ],
          ],
    );
  }

  /// The name of the tool that shows, with the way back to Autofocus.
  Widget _toolTitle(AppLocalizations l10n, bool offsets, bool locked) => Row(
    spacing: AraSpace.s8,
    children: [
      IconButton(
        key: const Key('simple-focus-back'),
        tooltip: l10n.focusBackToAutofocus,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: const Icon(Icons.arrow_back),
        onPressed: locked
            ? null
            : () {
                void back() {
                  ref.read(simpleFocusOffsetsProvider.notifier).set(false);
                  ref
                      .read(mainFocusMethodProvider.notifier)
                      .pick(MainFocusMethod.autofocus);
                }

                offsets
                    ? back()
                    : ref
                          .read(simpleMaskQuestionProvider.notifier)
                          .leaveManual(back);
              },
      ),
      Expanded(
        child: Text(
          offsets ? l10n.focusToolOffsets : l10n.focusToolManual,
          style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );

  /// On a phone held sideways: the readings, the curve once there is one, the
  /// next run's exposure and the tools, over the button that starts and stops
  /// what shows. Preflight's wide panel has them side by side.
  Widget _sideways(
    AppLocalizations l10n, {
    required AutofocusRun run,
    required FocuserStatus? focuser,
    required bool autofocus,
    required bool locked,
    required List<Widget> other,
    required String? error,
    required String? weak,
    required Widget? preflightDone,
  }) {
    final action = simpleFocusAction(context, ref);
    final asking = ref.watch(simpleMaskQuestionProvider) != null;
    final scope = ref.watch(simpleFocusScopeProvider);
    final inPreflight = ref.watch(simplePreflightProvider) != null;
    final wide = PhoneLook.columnsOf(context) > 1;
    final camera = inPreflight
        ? PhoneRow(
            label: l10n.previewCamera,
            trailing: const SimpleFocusScopePicker(expand: false),
          )
        : null;
    // In few words, as the shutter beside it has none.
    final start = FilledButton(
      key: const Key('simple-focus-go'),
      style: action.running ? RoutineBody.quietStyle : RoutineBody.mainStyle,
      onPressed: action.onPressed,
      child: Semantics(
        label: action.label,
        excludeSemantics: true,
        child: Text(
          autofocus
              ? action.label
              : action.running
              ? l10n.previewStop
              : l10n.gsStart,
        ),
      ),
    );
    if (!autofocus) {
      final bahtinov = ref.watch(bahtinovFocusProvider);
      final offsets = ref.watch(filterOffsetCalibrationProvider);
      final manual =
          scope == SimpleFocusScope.main &&
          !ref.watch(simpleFocusOffsetsProvider);
      final results =
          scope == SimpleFocusScope.main && !manual && !offsets.isRunning
          ? offsets.calibration
          : null;
      final (List<Widget> quiet, Widget? main) = switch (null) {
        _ when asking => (
          [_maskNotYet(l10n, RoutineBody.quietStyle)],
          _maskRemoved(l10n, RoutineBody.mainStyle),
        ),
        _ when results != null => (
          [
            FilledButton(
              key: const Key('simple-offsets-discard'),
              style: RoutineBody.quietStyle,
              onPressed: offsets.busy
                  ? null
                  : ref.read(filterOffsetCalibrationProvider.notifier).discard,
              child: Text(l10n.focusOffsetsDiscard),
            ),
          ],
          _offsetsToSave(results)
              ? _saveOffsets(l10n, offsets, RoutineBody.mainStyle)
              : null,
        ),
        _ when manual &&
              bahtinov.status.hasMeasurement &&
              !bahtinov.finished => (
          [start],
          _finish(l10n, bahtinov, RoutineBody.mainStyle),
        ),
        _ when action.running => ([start], null),
        _ => (const <Widget>[], start),
      };
      return RoutineBody(
        // Each opens at its top.
        key: ValueKey(
          asking
              ? 'mask'
              : scope == SimpleFocusScope.guide
              ? 'guide'
              : manual
              ? 'manual'
              : 'offsets',
        ),
        quiet: quiet,
        main: main ?? (quiet.isEmpty ? null : preflightDone),
        children: (_) => phoneGroups([
          if (camera != null) ...[camera, const Divider()],
          if (scope == SimpleFocusScope.main && !asking)
            PhoneLoose(child: _toolTitle(l10n, !manual, locked)),
          ...other,
          if (preflightDone != null && (main != null || quiet.isEmpty))
            preflightDone,
        ]),
      );
    }

    final (headline, headlineColor) = MainFocusCard.headlineFor(l10n, run);
    final hfr = simpleFocusHfr(run);
    final live = ref.watch(autofocusLiveProvider);
    final best = run.finalPosition ?? run.fit?.bestPosition.round();
    final facts = RoutineNumbers(
      run.isComplete
          ? [
              (best == null ? '—' : '$best', l10n.focusBestPosition, null),
              ('${run.finalStars ?? '—'}', l10n.focusStars, null),
              (
                run.fit?.rSquared.toStringAsFixed(2) ?? '—',
                l10n.focusFitR2,
                null,
              ),
            ]
          : [
              (hfr?.toStringAsFixed(2) ?? '—', l10n.previewHfr, null),
              ('${focuser?.position ?? '—'}', l10n.deviceFocuser, null),
              (
                focuser?.temperature == null
                    ? '—'
                    : simpleCelsius(focuser!.temperature!),
                l10n.deviceTemperature,
                null,
              ),
            ],
      size: 19,
    );
    final notes = [
      if (error != null)
        PhoneNote(error, color: AraColors.errorText)
      else if (weak != null)
        PhoneCell(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: _warning(const Key('simple-focus-weak-fit'), weak),
        ),
      if (action.onPressed == null && action.whyOff != null)
        PhoneNote(action.whyOff!, color: AraColors.accentBusy),
    ];
    final stars = live.frame == null
        ? null
        : PhoneRow(
            label: l10n.focusMeasuredStars,
            trailing: PhoneSwitch(
              id: 'simple-focus-stars',
              on: ref.watch(simpleFocusStarsShownProvider),
              words: (l10n.deviceOn, l10n.deviceOff),
              onChanged: ref.read(simpleFocusStarsShownProvider.notifier).set,
            ),
          );
    final choices = PhoneGroup(
      rows: [
        camera,
        if (!run.isRunning) ...[
          // Larger text leaves Preflight's column no room for both in a row.
          if (wide && MediaQuery.textScalerOf(context).scale(1) > 1.1)
            PhoneCell(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AraSpace.s4,
                children: [
                  Text(l10n.bahtinovExposure, style: kPhoneText),
                  _exposure(locked),
                ],
              ),
            )
          else
            PhoneRow(label: l10n.bahtinovExposure, trailing: _exposure(locked)),
          PhoneRow(
            key: const Key('simple-focus-tools'),
            label: l10n.focusToolsRow,
            chevron: false,
            // 8 on the right: in line with the arrows of the other rows.
            trailing: Padding(
              padding: const EdgeInsets.only(right: AraSpace.s8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AraSpace.s4,
                children: [
                  // Preflight's rows are too narrow for it.
                  if (!_tools && !wide)
                    Flexible(
                      child: Text(
                        l10n.focusToolsRowHint,
                        textAlign: TextAlign.right,
                        style: kPhoneText.copyWith(
                          color: AraColors.textSecondary,
                        ),
                      ),
                    ),
                  Icon(
                    _tools ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: AraColors.textTertiary,
                  ),
                ],
              ),
            ),
            onTap: _openTools,
          ),
          if (_tools)
            for (final (i, tool) in _focusTools(l10n, locked).indexed)
              PhoneCell(key: i == 1 ? _lastTool : null, child: tool),
        ],
        stars,
      ],
    );
    final headlined = run.isRunning || run.isComplete || run.isCancelled;
    Widget readings(double room) => PhoneGroup(
      rows: [
        facts,
        FocusCurve(
          run: run,
          height: room,
          caption: headlined
              ? Text(
                  headline,
                  style: kSimpleUnit.copyWith(color: headlineColor),
                )
              : null,
        ),
      ],
    );
    // The facts' own height, which the text's size sets.
    final text = MediaQuery.textScalerOf(context);
    final top = 24 + text.scale(38);
    // A curve that still shows its shape, between its two lines of words.
    final least = 56 + text.scale(40);
    if (wide) {
      return RoutineBody(
        main: preflightDone,
        children: (room) => [
          PhoneSplit(
            leftFlex: 11,
            rightFlex: 10,
            left: [readings(math.max(room - top, least))],
            right: [
              choices,
              if (notes.isNotEmpty) PhoneGroup(rows: notes),
              PhoneGroup(
                rows: [
                  Padding(padding: const EdgeInsets.all(AraSpace.s8), child: start),
                ],
              ),
            ],
          ),
        ],
      );
    }
    return RoutineBody(
      quiet: run.isRunning ? [start] : const [],
      main: run.isRunning ? null : start,
      children: (room) => [
        // Why it failed, before the numbers it failed with.
        if (error != null) PhoneGroup(rows: notes),
        if (run.isRunning)
          readings(math.max(room - top - (stars == null ? 0 : 52), least))
        else if (FocusCurve.drawn(run))
          readings(least)
        else
          PhoneGroup(rows: [facts]),
        if (error == null && notes.isNotEmpty) PhoneGroup(rows: notes),
        choices,
        ?preflightDone,
      ],
    );
  }

  /// Saves the pick to the profile, as the daemon reads the next run's
  /// exposure from there (it is not sent with the run).
  /// Not loaded from the rig: one more load first, else refused with nothing
  /// sent, and says why. Refused as stale: the rig's newer copy shows.
  Future<void> _setExposure(int seconds) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.focus);
    final l10n = context.l10n;
    try {
      await ref
          .read(autofocusSettingsProvider.notifier)
          .changeAndSave((s) => s.copyWith(exposureSeconds: seconds));
    } catch (e) {
      notify(
        l10n.deviceCouldntSaveThat,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : failureReason(l10n, e),
        error: true,
      );
    }
  }

  Widget _exposure(bool locked) {
    // Null until the profile's copy is in from the rig: no chip is picked.
    final seconds = ref.watch(
      autofocusSettingsProvider.select((s) => s.value?.exposureSeconds),
    );
    // A profile value outside the four shows as its own chip, never rewritten
    // until the user picks one of the four.
    final choices = {...kSimpleAutofocusExposures, ?seconds}.toList()..sort();
    final options = [for (final s in choices) (s, '$s s', '$s')];
    final onPick = locked ? null : _setExposure;
    return PhoneLook.sidewaysOf(context)
        ? RoutineSegments<int>(
            keyPrefix: 'simple-focus-af-exposure',
            options: options,
            selected: seconds,
            onPick: onPick,
          )
        : SimpleSegments<int>(
            keyPrefix: 'simple-focus-af-exposure',
            expand: false,
            options: options,
            selected: seconds,
            onPick: onPick,
          );
  }

  /// Under Autofocus: the next run's exposure (the profile's autofocus
  /// exposure, the same setting Advanced Mode edits; Steps and Step size stay
  /// there) and the Tools rows that open Focus by hand and Filter offsets:
  /// heading, pills and buttons, without the mock's one-line descriptions (no
  /// room for them on an iPad beside the chart).
  List<Widget> _autofocusExtras(AppLocalizations l10n, bool locked) {
    final [manual, offsets] = _focusTools(l10n, locked);
    return [
      Row(
        spacing: AraSpace.s12,
        children: [
          Expanded(child: Text(l10n.bahtinovExposure, style: kSimpleText)),
          _exposure(locked),
        ],
      ),
      PanelHead(
        l10n.focusToolsHeading,
        style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
      ),
      manual,
      if (!PhoneLook.of(context))
        const Divider(height: 1, thickness: 1, color: AraColors.border),
      offsets,
    ];
  }

  /// Focus by hand and Filter offsets, a row each.
  List<Widget> _focusTools(AppLocalizations l10n, bool locked) {
    final wheel = ref.watch(filterWheelProvider).value;
    final hasWheel = wheel?.isConnected ?? false;
    final (picks, reference) = simpleOffsetPicks(ref);
    // Only the slots the calibration measures (named, not dark, not the
    // reference). Offset 0 is also what the wheel holds for "not measured".
    final toMeasure = (wheel?.slots ?? const [])
        .where(
          (f) =>
              picks.contains(f.position) &&
              f.position != reference &&
              f.focusOffset == 0,
        )
        .length;
    final offsetsLine = !hasWheel
        ? l10n.focusToolOffsetsNoWheel
        : toMeasure == 0
        ? l10n.focusToolOffsetsAllMeasured
        : l10n.focusToolOffsetsToMeasure(toMeasure);
    return [
      SimpleToolRow(
        title: l10n.focusToolManual,
        statusText: l10n.focusToolManualStatus,
        status: SimpleToolStatus(
          key: const Key('simple-focus-tool-manual-status'),
          color: AraColors.accentInfo,
          ring: true,
          text: l10n.focusToolManualStatus,
        ),
        openKey: const Key('simple-focus-tool-manual'),
        onOpen: locked
            ? null
            : () => ref
                  .read(mainFocusMethodProvider.notifier)
                  .pick(MainFocusMethod.bahtinov),
        button: simpleToolButton(
          key: const Key('simple-focus-tool-manual'),
          label: l10n.focusToolManualOpen,
          semantics: l10n.focusToolManualOpenSemantics,
          onPressed: locked
              ? null
              : () => ref
                    .read(mainFocusMethodProvider.notifier)
                    .pick(MainFocusMethod.bahtinov),
        ),
      ),
      SimpleToolRow(
        title: l10n.focusToolOffsets,
        statusText: offsetsLine,
        status: SimpleToolStatus(
          key: const Key('simple-focus-tool-offsets-status'),
          color: !hasWheel
              ? AraColors.accentInfo
              : toMeasure == 0
              ? AraColors.accentConnected
              : AraColors.accentWarning,
          ring: !hasWheel || toMeasure != 0,
          text: offsetsLine,
        ),
        openKey: const Key('simple-focus-tool-offsets'),
        onOpen: locked
            ? null
            : () => ref.read(simpleFocusOffsetsProvider.notifier).set(true),
        button: simpleToolButton(
          key: const Key('simple-focus-tool-offsets'),
          label: l10n.focusToolOffsetsOpen,
          semantics: l10n.focusToolOffsetsOpenSemantics,
          onPressed: locked
              ? null
              : () => ref.read(simpleFocusOffsetsProvider.notifier).set(true),
        ),
      ),
    ];
  }

  /// Offsets (#1675): before a run, the reference and the filter picker; while
  /// it runs, the filter being measured and its live curve; once it ends, the
  /// results with Save and Discard. The shutter starts and stops it.
  List<Widget> _offsets(
    AppLocalizations l10n,
    FilterOffsetLive live,
    AutofocusRun run,
  ) {
    final cal = live.calibration;
    final error = live.error == null ? null : failureReason(l10n, live.error!);
    final errorText = error == null
        ? null
        : Text(error, style: kSimpleText.copyWith(color: AraColors.errorText));
    if (cal != null && cal.isRunning) {
      final name = cal.currentName ??
          (cal.currentPosition == null ? null : l10n.deviceSlot(cal.currentPosition!));
      return [
        _twoLines(
          name == null || cal.runIndex == 0
              ? l10n.focusOffsetsStarting
              : l10n.focusOffsetsMeasuring(name, cal.runIndex, cal.runCount),
          kSimpleText.copyWith(color: AraColors.accentConnected),
        ),
        LinearProgressIndicator(
          value: cal.runCount == 0
              ? null
              : ((cal.runIndex - 1).clamp(0, cal.runCount) / cal.runCount),
        ),
        SizedBox(
          height: _kOffsetsChartHeight,
          child: VCurveChart(run: run, simple: true),
        ),
        ?errorText,
      ];
    }
    if (cal != null) {
      final drift = cal.referenceFirstPosition != null &&
              cal.referenceSecondPosition != null
          ? (cal.referenceFirstPosition! - cal.referenceSecondPosition!).abs()
          : null;
      return [
        Text(
          switch (cal.state) {
            'complete' => l10n.focusOffsetsResults,
            'cancelled' => l10n.focusOffsetsStopped,
            _ => l10n.focusOffsetsFailed,
          },
          style: kSimpleText.copyWith(
            color: cal.state == 'failed' ? AraColors.errorText : null,
          ),
        ),
        if (cal.reason case final reason? when reason.isNotEmpty)
          Text(reason, style: kSimpleText.copyWith(color: AraColors.errorText)),
        _offsetTable(l10n, cal),
        if (cal.isComplete && cal.driftWarning && drift != null && cal.cfzSteps != null)
          _warning(
            const Key('simple-offsets-drift'),
            l10n.focusOffsetsDrift(drift, cal.cfzSteps!),
          )
        else if (cal.isComplete && !cal.driftChecked)
          Text(l10n.focusOffsetsDriftNotChecked, style: AraText.caption),
        ?errorText,
        if (!PhoneLook.sidewaysOf(context))
          Row(
            spacing: AraSpace.s8,
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('simple-offsets-discard'),
                  onPressed: live.busy
                      ? null
                      : ref.read(filterOffsetCalibrationProvider.notifier).discard,
                  child: Text(l10n.focusOffsetsDiscard),
                ),
              ),
              if (_offsetsToSave(cal))
                Expanded(child: _saveOffsets(l10n, live, kSimpleGoStyle)),
            ],
          ),
      ];
    }
    // Before a run: what it does, the reference, the picks, and why not yet.
    final wheel = ref.watch(filterWheelProvider).value;
    final slots = wheel?.slots ?? const <FilterSlot>[];
    final (picks, reference) = simpleOffsetPicks(ref);
    final blocker = simpleOffsetsBlocker(ref, l10n);
    String named(FilterSlot s) =>
        s.name.isEmpty ? l10n.deviceSlot(s.position) : s.name;
    final referenceSlot =
        slots.where((s) => s.position == reference).firstOrNull;
    return [
      if (live.saved)
        Text(
          l10n.focusOffsetsSaved,
          key: const Key('simple-offsets-saved'),
          style: kSimpleText.copyWith(color: AraColors.accentConnected),
        ),
      Text(l10n.focusOffsetsIntro, style: AraText.caption),
      if (referenceSlot != null)
        Text(l10n.focusOffsetsReference(named(referenceSlot)), style: kSimpleText),
      if (slots.isNotEmpty) ...[
        Text(l10n.focusOffsetsPicker, style: AraText.caption),
        Wrap(
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: [
            for (final s in slots)
              FilterChip(
                key: Key('simple-offsets-pick-${s.position}'),
                // Picked: Plan's solid blue with white words and tick.
                label: Text(
                  s.position == reference
                      ? l10n.focusOffsetsReferenceChip(named(s))
                      : named(s),
                  style: kSimpleText.copyWith(
                    color: picks.contains(s.position)
                        ? AraColors.selectionFg
                        : AraColors.textPrimary,
                  ),
                ),
                selected: picks.contains(s.position),
                selectedColor: AraColors.selectionBg,
                checkmarkColor: AraColors.selectionFg,
                // The reference is always measured.
                onSelected: s.position == reference || live.busy
                    ? null
                    : (on) => ref
                          .read(filterOffsetCalibrationProvider.notifier)
                          .setPicks(
                            on
                                ? {...picks, s.position}
                                : ({...picks}..remove(s.position)),
                          ),
              ),
          ],
        ),
      ],
      if (blocker != null)
        Text(
          blocker,
          key: const Key('simple-offsets-blocker'),
          style: kSimpleText.copyWith(color: AraColors.accentBusy),
        ),
      ?errorText,
    ];
  }

  /// A stopped or failed run leaves the saved offsets as they were.
  static bool _offsetsToSave(FilterOffsetCalibration cal) =>
      cal.isComplete &&
      cal.filters.any(
        (f) => f.isMeasured && f.position != cal.referencePosition,
      );

  Widget _saveOffsets(
    AppLocalizations l10n,
    FilterOffsetLive live,
    ButtonStyle style,
  ) => FilledButton(
    key: const Key('simple-offsets-save'),
    style: style,
    onPressed: live.busy
        ? null
        : ref.read(filterOffsetCalibrationProvider.notifier).save,
    child: Text(l10n.focusOffsetsSave),
  );

  /// The results: filter, offset, fit R² and the offset saved before, one row
  /// per filter, each read out whole; a weak fit and a failure say so under it.
  Widget _offsetTable(AppLocalizations l10n, FilterOffsetCalibration cal) {
    Widget cells(List<String> texts, TextStyle style) => Row(
      spacing: AraSpace.s8,
      children: [
        for (final (i, t) in texts.indexed)
          Expanded(
            flex: i == 0 ? 3 : 2,
            child: Text(t, style: style, textAlign: i == 0 ? null : TextAlign.end),
          ),
      ],
    );
    return Column(
      key: const Key('simple-offsets-table'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        ExcludeSemantics(
          child: cells([
            l10n.focusOffsetsColFilter,
            l10n.focusOffsetsColOffset,
            l10n.focusFitR2,
            l10n.focusOffsetsColPrevious,
          ], AraText.caption),
        ),
        for (final f in cal.filters)
          () {
            final filter = f.name.isEmpty ? l10n.deviceSlot(f.position) : f.name;
            final name = f.position == cal.referencePosition
                ? l10n.focusOffsetsReferenceChip(filter)
                : filter;
            final offset = switch (f.status) {
              'measured' => f.offset == null ? '—' : simpleSigned(f.offset!),
              'failed' => l10n.focusOffsetsRowFailed,
              'skipped' => l10n.focusOffsetsRowSkipped,
              _ => l10n.focusOffsetsRowPending,
            };
            final r2 = f.rSquared?.toStringAsFixed(2) ?? '—';
            final previous = simpleSigned(f.previousOffset);
            return Semantics(
              key: Key('simple-offsets-row-${f.position}'),
              container: true,
              label: '$name, ${l10n.focusOffsetsColOffset} $offset, '
                  '${l10n.focusFitR2} $r2, ${l10n.focusOffsetsColPrevious} $previous'
                  '${f.isWeak ? '. ${l10n.focusOffsetsWeakFit(r2)}' : ''}'
                  '${f.isFailed && f.failureReason != null ? '. ${f.failureReason}' : ''}',
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  cells(
                    [name, offset, r2, previous],
                    kSimpleText.copyWith(
                      color: f.isFailed ? AraColors.errorText : null,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (f.isWeak) _warning(null, l10n.focusOffsetsWeakFit(r2)),
                  if (f.isFailed && f.failureReason != null)
                    Text(
                      f.failureReason!,
                      style: AraText.caption.copyWith(color: AraColors.errorText),
                    ),
                ],
              ),
            );
          }(),
      ],
    );
  }

  /// Icon + colour + text (DESIGN.md): the tint alone all but vanishes in
  /// night mode.
  Widget _warning(Key? key, String text) => Row(
    key: key,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s8,
    children: [
      const Icon(Icons.warning_amber_rounded, size: 18, color: AraColors.accentWarning),
      Expanded(
        child: Text(
          text,
          style: AraText.caption.copyWith(color: AraColors.accentWarning),
        ),
      ),
    ],
  );

  List<Widget> _maskQuestion(AppLocalizations l10n) => [
    Text(l10n.bahtinovMaskQuestion, style: kSimpleText),
    Text(l10n.bahtinovMaskQuestionDetail, style: AraText.caption),
    if (!PhoneLook.sidewaysOf(context))
      Row(
        spacing: AraSpace.s8,
        children: [
          Expanded(child: _maskNotYet(l10n)),
          Expanded(child: _maskRemoved(l10n, kSimpleGoStyle)),
        ],
      ),
  ];

  Widget _maskNotYet(AppLocalizations l10n, [ButtonStyle? quiet]) {
    void close() => ref.read(simpleMaskQuestionProvider.notifier).close();
    final label = Text(l10n.bahtinovNotYet);
    return quiet == null
        ? OutlinedButton(onPressed: close, child: label)
        : FilledButton(style: quiet, onPressed: close, child: label);
  }

  Widget _maskRemoved(AppLocalizations l10n, ButtonStyle style) => FilledButton(
    style: style,
    onPressed: () async {
      final then = ref.read(simpleMaskQuestionProvider)?.then;
      ref.read(simpleMaskQuestionProvider.notifier).close();
      await ref.read(bahtinovFocusProvider.notifier).finish();
      if (mounted) then?.call();
    },
    child: Text(l10n.bahtinovMaskRemoved),
  );

  /// Manual: the full UI's Bahtinov readout, flat. The shutter starts and
  /// stops it; the Focuser window's dial (or the hand) turns the focuser.
  List<Widget> _bahtinov(
    AppLocalizations l10n,
    BahtinovFocusLive live,
    FocuserStatus? focuser,
  ) {
    final status = live.status;
    final (headline, colour) = BahtinovFocusCard.headlineFor(l10n, live);
    final steady = status.steady;
    final reading = status.active && steady != null && steady.detected;
    final hint = status.active ? bahtinovHint(l10n, status) : null;
    final exposure = simpleFocusExposureShown(
      ref,
      ref.watch(simpleBahtinovExposureProvider),
    );
    final measured = status.hasMeasurement && !live.finished;
    return [
      _twoLines(headline, kSimpleText.copyWith(color: colour)),
      if (focuser != null)
        Text(
          [
            if (focuser.position != null)
              l10n.focusFocuserAt('${focuser.position}'),
            if (focuser.name.isNotEmpty) focuser.name,
          ].join(' · '),
          style: AraText.caption,
        ),
      _slot(context, _kFocusManualReadoutHeight, [
      if (!status.active && !status.hasMeasurement && !live.finished)
        Text(l10n.bahtinovFitMaskDetail, style: AraText.caption),
      if (reading) ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          spacing: AraSpace.s8,
          children: [
            Text(
              formatOffset(steady.offsetPx!.abs()),
              style: kSimpleText.copyWith(
                fontSize: 40,
                fontWeight: FontWeight.w300,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(l10n.bahtinovPxFromFocus, style: AraText.caption),
          ],
        ),
      ],
      if (hint != null) ...[
        Text(
          hint.title,
          textAlign: TextAlign.center,
          style: kSimpleText.copyWith(
            fontWeight: FontWeight.w600,
            color: switch (hint.advice) {
              TurnAdvice.atBest => AraColors.accentConnected,
              TurnAdvice.turnBack => AraColors.accentBusy,
              _ => AraColors.textPrimary,
            },
          ),
        ),
        Text(hint.detail, textAlign: TextAlign.center, style: AraText.caption),
      ],
      if (live.error != null)
        Text(
          failureReason(context.l10n, live.error!),
          style: kSimpleText.copyWith(color: AraColors.errorText),
          maxLines: 3,
        ),
      ]),
      _keepRoom(
        visible: !live.finished,
        child: Row(
          spacing: AraSpace.s12,
          children: [
            Expanded(child: Text(l10n.bahtinovExposure, style: kSimpleText)),
            SimpleSegments<double>(
              keyPrefix: 'simple-bahtinov-exposure',
              expand: false,
              options: [
                for (final s in kSimpleBahtinovExposures)
                  (s, '${s.round()} s', '${s.round()}'),
              ],
              selected: exposure,
              // A running readout keeps its exposure; Start again takes the
              // new one.
              onPick: status.active
                  ? null
                  : (s) => ref
                        .read(simpleBahtinovExposureProvider.notifier)
                        .set(s),
            ),
          ],
        ),
      ),
      _keepRoom(
        visible: live.frame != null && !live.finished,
        child: Row(
          spacing: AraSpace.s12,
          children: [
            Expanded(
              child: status.active && status.hasPick
                  ? OutlinedButton(
                      key: const Key('simple-bahtinov-whole-frame'),
                      onPressed: live.busy
                          ? null
                          : () => unawaited(
                              ref
                                  .read(bahtinovFocusProvider.notifier)
                                  .clearPick(),
                            ),
                      child: Text(l10n.bahtinovWholeFrame),
                    )
                  : Text(l10n.bahtinovZoom, style: kSimpleText),
            ),
            SimpleSegments<double>(
              keyPrefix: 'simple-bahtinov-zoom',
              group: l10n.bahtinovZoom,
              expand: false,
              options: const [(1, '1×', '1'), (2, '2×', '2'), (4, '4×', '4')],
              selected: ref.watch(simpleMaskZoomProvider),
              onPick: ref.read(simpleMaskZoomProvider.notifier).set,
            ),
          ],
        ),
      ),
      if (!PhoneLook.sidewaysOf(context))
        _keepRoom(
          visible: measured,
          child: _finish(
            l10n,
            live,
            steady?.withinZone == true ? kSimpleGoStyle : null,
          ),
        ),
    ];
  }

  Widget _finish(AppLocalizations l10n, BahtinovFocusLive live, ButtonStyle? style) =>
      FilledButton(
        key: const Key('simple-bahtinov-finish'),
        style: style,
        onPressed: live.busy
            ? null
            : ref.read(simpleMaskQuestionProvider.notifier).ask,
        child: Text(l10n.bahtinovFinish),
      );

  /// The guide camera, focused by hand: the full UI's guide-focus readout,
  /// flat. The shutter starts and stops it; its frames fill the screen.
  List<Widget> _guide(AppLocalizations l10n, GuideFocusLive live) {
    final status = live.status;
    final guider = ref.watch(guiderStatusProvider).asData?.value;
    final oag = ref.watch(
      phd2SettingsProvider.select((p) => p.value?.guiderSetupType == 'oag'),
    );
    final gated =
        oag &&
        !ref.watch(autofocusLiveProvider.select((s) => s.focusedThisSession));
    final blocker = guideFocusBlocker(l10n, guider, active: status.active);
    final (headline, colour) = GuideFocusCard.headlineFor(
      l10n,
      status,
      gated: gated,
      blocked: blocker != null,
    );
    final latest = status.latest;
    final hint = status.active ? guideFocusHint(l10n, status) : null;
    final exposure = simpleFocusExposureShown(
      ref,
      ref.watch(simpleGuideExposureProvider),
    );
    return [
      _twoLines(headline, kSimpleText.copyWith(color: colour)),
      Text(
        oag ? l10n.focusGuideOag : l10n.focusGuideScope,
        style: AraText.caption,
      ),
      _slot(context, _kFocusGuideReadoutHeight, [
      if (gated && !status.active) ...[
        Text(l10n.focusGuideMainFirst, style: AraText.caption),
        OutlinedButton(
          key: const Key('simple-guide-already-focused'),
          onPressed: () =>
              ref.read(autofocusLiveProvider.notifier).markFocusedManually(),
          child: Text(l10n.focusAlreadyInFocus),
        ),
      ],
      if (blocker != null) Text(blocker, style: AraText.caption),
      if (latest != null)
        Row(
          spacing: AraSpace.s4,
          children: [
            _figure(l10n.focusStars, '${latest.stars}'),
            _figure(l10n.focusFrames, '${status.seq}'),
          ],
        ),
      if (hint != null) ...[
        Text(
          hint.title,
          textAlign: TextAlign.center,
          style: kSimpleText.copyWith(
            fontWeight: FontWeight.w600,
            color: switch (hint.advice) {
              TurnAdvice.atBest => AraColors.accentConnected,
              TurnAdvice.turnBack => AraColors.accentBusy,
              _ => AraColors.textPrimary,
            },
          ),
        ),
        Text(hint.detail, textAlign: TextAlign.center, style: AraText.caption),
      ],
      if ((live.error == null ? status.error : failureReason(context.l10n, live.error!))
          case final error?)
        Text(
          error,
          style: kSimpleText.copyWith(color: AraColors.errorText),
          maxLines: 3,
        ),
      ]),
      Row(
        spacing: AraSpace.s12,
        children: [
          Expanded(child: Text(l10n.bahtinovExposure, style: kSimpleText)),
          SimpleSegments<double>(
            keyPrefix: 'simple-guide-exposure',
            expand: false,
            options: [
              for (final s in kSimpleGuideExposures)
                (s, '${s.round()} s', '${s.round()}'),
            ],
            selected: exposure,
            onPick: status.active
                ? null
                : (s) => ref.read(simpleGuideExposureProvider.notifier).set(s),
          ),
        ],
      ),
    ];
  }
}

// One height from a run's start to its end (#1717): each view keeps a slot for
// what changes. Heights at 1.0x text; the slot scales with it.
const double _kFocusReadoutHeight = 72;
const double _kFocusChartHeight = 86;
const double _kOffsetsChartHeight = 160;
const double _kFocusChartDoneHeight = 72;
const double _kFocusNoteHeight = 52;
const double _kFocusNoteDoneHeight = 36;
const double _kFocusManualReadoutHeight = 124;
const double _kFocusGuideReadoutHeight = 132;

/// Holds [child]'s room while hidden; hidden, it takes no tap and is not read
/// out. An upright phone's sheet has no room to hold: it closes up.
Widget _keepRoom({required bool visible, required Widget child}) => Builder(
  builder: (context) => PhoneLook.of(context)
      ? (visible ? child : const SizedBox.shrink())
      : Visibility(
          visible: visible,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: child,
        ),
);

/// A status line with room for two lines, however short it is.
Widget _twoLines(String text, TextStyle style) => Stack(
  children: [
    _keepRoom(
      visible: false,
      child: Text('\n', style: style),
    ),
    Text(text, style: style, maxLines: 2),
  ],
);

/// A slot of one height: what fills it can change without moving the window.
/// shortcut: grows past its height for text too long for it (large text in a
/// long language), so nothing is cut; raise the heights if that shows.
Widget _slot(BuildContext context, double height, List<Widget> children) =>
    ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: PhoneLook.of(context)
            ? 0
            : MediaQuery.textScalerOf(context).scale(height),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: children,
      ),
    );

/// A figure tile: its label over its value, sharing a row with its siblings
/// (a finished run's best position / stars / fit R², the guide camera's
/// stars and frames).
Widget _figure(String label, String value) => Expanded(
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: AraColors.tileFill,
      borderRadius: BorderRadius.circular(AraRadius.simplePanel),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AraText.caption, maxLines: 1),
        Text(value, style: kSimpleText),
      ],
    ),
  ),
);
