import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/guider/guiding_assistant_state.dart';
import '../../state/guider/guiding_tune_state.dart';
import '../../state/guider/guider_live_state.dart';
import '../../models/guiding_assistant.dart';
import '../../models/guider_status.dart';
import '../../state/guider/guider_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/settings/phd2_settings_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import '../../widgets/guiding_assistant_tip_listener.dart' show guidingAssistantTipText;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/equipment/guider_chip.dart' show guiderStatusLevel;
import '../../widgets/equipment/old_reading_text.dart';
import 'simple_no_reading.dart';
import '../../state/simple_run_state.dart';
import '../../state/stop_state.dart';
import '../../widgets/guider/paused_run_notice.dart';
import '../../widgets/status_indicator.dart'
    show StatusBlink, StatusDot;
import '../../util/friendly_error.dart';
import 'phone_sheet.dart';
import 'sideways_routine.dart';
import 'simple_preflight.dart'
    show SimplePreflightStep, simplePreflightProvider, simplePreflightNext;
import 'simple_device_windows.dart'
    show
        simpleSaveGuider,
        simpleWindowRow,
        simpleWindowStepper;
import 'simple_preview_panel.dart'
    show
        SimpleShutterButton,
        formatExposure,
        kSimpleText;
import 'simple_shell.dart' show SimpleSegments;
import '../../widgets/imaging/guide_calibration_panel.dart' show CalibrationStepsPainter;
import '../../widgets/guider/guide_darks_view.dart' show GuideDarksLine, GuideScopeCapNote, guideDarksMissingNow;
import '../../widgets/guider/guide_suggestion_text.dart';
import '../../widgets/guider/guide_darks_view.dart' show showGuideDarksDialog;
import '../../widgets/guider/guiding_step_card.dart';
import '../../widgets/imaging/guiding_strip.dart' show GuideGraphPainter, watchGuideGraphModel;

/// Guide mode: the guider's routine (loop, pick a star, calibrate when
/// needed, settle, guide) runs from the shutter; its red square stops it.

String _arcsec(AppLocalizations l10n, double v) => '${l10n.decimal(v, 2)}″';

/// A Start (true) or Stop (false) asked for and not shown by the guider yet:
/// said at once, since the guider takes seconds (a stop waits out its frame).
class SimpleGuiderPending extends Notifier<bool?> {
  @override
  bool? build() => null;
  void set(bool? v) => state = v;
}

final simpleGuiderPendingProvider =
    NotifierProvider<SimpleGuiderPending, bool?>(SimpleGuiderPending.new);

/// The Guider panel's open tab: 0 Guide, 1 Tools (#1722). Guiding's numbers
/// are Ara's to set (the Checklist's Guiding step), so Simple has no Tuning tab.
class SimpleGuiderTab extends Notifier<int> {
  @override
  int build() => 0;
  void set(int v) => state = v;
}

final simpleGuiderTabProvider =
    NotifierProvider<SimpleGuiderTab, int>(SimpleGuiderTab.new);

/// The guider's dot: the top bar's colour (a lost star amber, settling blue),
/// grey without a guider.
Color simpleGuiderColour(GuiderStatus? g) => g == null || !g.isConnected
    ? AraColors.textDisabled
    : guiderStatusLevel(g).color;

/// The caption by the shutter in Guide mode: the RMS while it guides, else Off;
/// a dash when nobody knows.
String simpleGuideSummary(WidgetRef ref) {
  final reading = ref.watchReading(guiderStatusProvider);
  if (reading.old != null) return '—';
  final g = reading.current;
  final rms = g?.rmsTotalArcsec;
  return (g?.isCorrecting ?? false) && rms != null
      ? _arcsec(ref.context.l10n, rms)
      : ref.context.l10n.deviceOff;
}

/// What the Guider's panel shows on a phone held sideways.
enum SimpleGuiderView {
  /// No guider is connected.
  none,

  /// Guiding is not ready tonight: the few lines that get it ready.
  ready,

  /// The Guiding step runs.
  tuning,

  /// The numbers, the graph and the controls.
  guiding,

  /// The Tools tab.
  tools;

  /// It takes the whole row; the others leave the picture beside them.
  bool get wide => this != none && this != ready;
}

final simpleGuiderViewProvider = Provider.autoDispose<SimpleGuiderView>((ref) {
  final (connected, busy) = ref.watch(
    guiderStatusProvider.select(
      (g) => (g.value?.isConnected ?? false, g.value?.isBusy ?? false),
    ),
  );
  if (ref.watch(simpleGuiderTabProvider) != 0) return SimpleGuiderView.tools;
  if (!connected) return SimpleGuiderView.none;
  final (running, ready) = ref.watch(
    guidingTuneProvider.select(
      (s) => (s.tune.isRunning, !s.loaded || s.tune.readyTonight),
    ),
  );
  return running
      ? SimpleGuiderView.tuning
      : busy || ready
      ? SimpleGuiderView.guiding
      : SimpleGuiderView.ready;
});

class SimpleGuideShutter extends ConsumerWidget {
  const SimpleGuideShutter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = ref.watch(guiderStatusProvider).value;
    final pending = ref.watch(simpleGuiderPendingProvider);
    // An ask in flight shows as done already, and takes no second tap.
    final active = pending ?? (g?.isBusy ?? false);
    final cameraBusy = ref.watch(mainCameraTakingFramesProvider);
    // The Guiding step moves the mount and starts guiding itself; the rig
    // refuses a start under it.
    final stepRuns = ref.watch(
      guidingTuneProvider.select((s) => s.tune.isRunning),
    );
    final l10n = context.l10n;
    return SimpleShutterButton(
      start: true,
      running: active,
      label: pending != null
          ? (pending ? l10n.guideStarting : l10n.guideStopping)
          : active
          ? l10n.guideStop
          : l10n.guideStart,
      whyOff: pending != null
          ? null
          : g == null || !g.isConnected
          ? l10n.guideConnectFirst
          : stepRuns
          ? l10n.refusalAnotherRoutineRunning('guiding_step')
          : l10n.shellMainCameraBusy,
      // Calibration turns the mount: no start under a main-camera frame.
      onPressed:
          g == null ||
              !g.isConnected ||
              pending != null ||
              (!active && (cameraBusy || stepRuns))
          ? null
          : () => simpleGuideRun(context, start: !active),
    );
  }
}

/// Starts (the whole routine) or stops guiding; a refusal says why in a pill.
Future<void> simpleGuideRun(
  BuildContext context, {
  required bool start,
}) async {
  final notify = userNotifier(context, origin: SimpleStatusOrigin.guide);
  final l10n = context.l10n;
  // The container, not ref or context: a mode change unmounts the shutter
  // mid-ask, and the pending state must still clear.
  final container = ProviderScope.containerOf(context, listen: false);
  final guider = container.read(guiderStatusProvider.notifier);
  final stops = container.read(stopProvider.notifier);
  final pending = container.read(simpleGuiderPendingProvider.notifier);
  pending.set(start);
  try {
    if (start) {
      await guider.startGuidingTracked();
    } else if (!await stops.guiding()) {
      return; // it has said so
    }
    // The guider answers the ask at once and acts a moment later: read again
    // every half second until it shows, 10 s at most.
    for (var i = 0; i < 20; i++) {
      if ((container.read(guiderStatusProvider).value?.isBusy ?? false) ==
          start) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await guider.refresh();
    }
    // The rig accepts a Stop and may then refuse it (ALP-5018): say so, or the
    // shutter just flips back to running.
    final g = container.read(guiderStatusProvider).value;
    if (!start && (g?.isBusy ?? false)) {
      stops.failed(
        StopOf.guiding,
        guider.stopGuiding,
        // Lower case inside the sentence, as the guiding strip writes the phase.
        StateError(l10n.guideStopRefused(guiderRuntimeText(l10n, g!.runtimeState).toLowerCase())),
      );
    }
  } catch (e) {
    notify(
      friendlyError(
        l10n,
        e,
        action: l10n.guideActionStart,
      ),
      error: true,
      snackBarRed: false,
    );
  } finally {
    pending.set(null);
  }
}

/// A run images already (a paused one too); one that waits for dark has not
/// started.
bool _imaging(WidgetRef ref) => ref.watch(
  simpleRunProvider.select(
    (r) =>
        r.started && !(r.startAt?.isAfter(ref.read(clockProvider)()) ?? false),
  ),
);

/// Preflight's Guide step before imaging: the plan starts guiding at its
/// target, so nothing there asks the person to.
bool simplePlanStartsGuiding(WidgetRef ref) =>
    ref.watch(simplePreflightProvider) == SimplePreflightStep.guide &&
    !_imaging(ref) &&
    // What the queue holds, not Plan's switch for the next target.
    ref.watch(
      simpleRunProvider.select(
        (r) => r.targets.where((t) => !t.calibration).firstOrNull?.guide ?? true,
      ),
    );

/// Guide mode's panel: what the guider is doing, the RMS, and how often
/// the plans dither.
class SimpleGuidePanel extends ConsumerWidget {
  const SimpleGuidePanel({super.key, this.onExpertSettings});

  /// Opens Standard's guider settings page, where the guiding numbers are.
  final VoidCallback? onExpertSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final reading = ref.watchReading(guiderStatusProvider);
    final g = reading.current;
    final connected = g != null && g.isConnected;
    // An old reading ends nothing, so Done does not come up under it.
    final active = reading.last?.isBusy ?? false;
    final guiding = g?.isCorrecting ?? false;
    final calibrating = connected && g.runtimeState == GuiderRuntimeState.calibrating;
    final pending = ref.watch(simpleGuiderPendingProvider);
    // Not in from the rig yet: no value shows (ADR 0015: "—"). A change
    // loads the rig's copy first and steps from it, never from the shown
    // value, or is refused when that load fails too.
    final phd2 = ref.watch(phd2SettingsProvider).value;
    final tab = ref.watch(simpleGuiderTabProvider);
    final every = phd2 == null
        ? null
        : phd2.ditherEnabled
        ? math.max(1, phd2.ditherEveryNFrames)
        : 0;
    final total = guiding ? g!.rmsTotalArcsec : null;
    final ra = guiding ? g!.rmsRaArcsec : null;
    final dec = guiding ? g!.rmsDecArcsec : null;
    // Preflight's Guide step, the last before imaging: its Done starts it, and
    // the plan then starts guiding. Not over a calibration under way, and not
    // over a run that already images: that start is past.
    final byItself = simplePlanStartsGuiding(ref);
    final tuning = ref.watch(
      guidingTuneProvider.select((s) => s.tune.isRunning),
    );
    final preflightDone =
        ref.watch(simplePreflightProvider) == SimplePreflightStep.guide &&
        (guiding || (!active && !_imaging(ref))) &&
        pending == null &&
        !tuning &&
        simplePreflightNext(ref, after: SimplePreflightStep.guide) == null;
    // Getting guiding ready is the next step while its Start can be pressed,
    // and the main button: Done is a quiet one beside it.
    final doneIsQuiet =
        connected &&
        ref.watch(
          guidingTuneProvider.select(
            (s) => s.loaded && !s.tune.readyTonight && s.tune.spot != null,
          ),
        );
    // Before it runs, once connected: what comes next, or what is wrong. The
    // Guiding step's own card says what that does.
    // Without its guide camera nothing else counts (#1871).
    final line = guideCameraNote(l10n, g) ?? (connected && !active && pending == null
        ? g.outOfStepReason ??
              (byItself
                  ? l10n.preflightGuidingWithImaging
                  : tuning
                  ? null
                  : l10n.guideTapShutter)
        : null);
    if (PhoneLook.sidewaysOf(context)) {
      return _Sideways(
        key: const Key('simple-guide-panel'),
        onExpertSettings: onExpertSettings,
        onResume: () => _resume(ref),
        every: every,
        onDither: (by) => _stepDither(context, ref, by),
        line: line,
        preflightDone: preflightDone
            ? FilledButton(
                key: const Key('simple-guide-preflight-done'),
                style: doneIsQuiet
                    ? RoutineBody.quietStyle
                    : RoutineBody.mainStyle,
                onPressed: ref.read(simplePreflightProvider.notifier).next,
                child: Text(l10n.preflightDoneStartImaging),
              )
            : null,
      );
    }
    return PanelFrame(
      key: const Key('simple-guide-panel'),
          lines: [
            PausedRunNotice(
              busy: ref.watch(simpleRunProvider.select((r) => r.controlsBusy)),
              onResume: () => _resume(ref),
            ),
            if (line != null) Text(line, style: AraText.caption),
            if (reading.old != null)
              SimpleNoReading(EquipmentDeviceType.guider, old: reading.old)
            else if (!connected)
              Text(l10n.guideConnectFirst, style: AraText.caption),
            if (preflightDone)
              FilledButton(
                key: const Key('simple-guide-preflight-done'),
                style: doneIsQuiet ? PhoneFoot.quietColors : null,
                onPressed: ref.read(simplePreflightProvider.notifier).next,
                child: Text(l10n.preflightDoneStartImaging),
              ),
            // The Checklist's Guiding step, until guiding is ready tonight.
            const PhoneLoose(
              child: GuidingStepCard(show: GuidingStepShow.untilReady),
            ),
            const Divider(),
            PhoneCell.choice(
              child: _SimpleGuiderTabs(selected: tab),
            ),
            switch (tab) {
              1 => const PhoneLoose(child: _SimpleGuiderTools()),
              _ => PanelLines(
                  lines: [
            if (!calibrating)
              PhoneFacts(
                big: true,
                facts: [
                  (total == null ? '—' : _arcsec(l10n, total), l10n.deviceRms),
                  (ra == null ? '—' : _arcsec(l10n, ra), l10n.guideAxisRa),
                  (dec == null ? '—' : _arcsec(l10n, dec), l10n.guideAxisDec),
                ],
                // As their lines in the graph.
                colors: const [
                  null,
                  AraColors.accentInfo,
                  AraColors.errorText,
                ],
              )
            else
              const _SimpleCalibrationPlot(
                key: Key('simple-guider-calibration-plot'),
              ),
            simpleWindowRow(
              l10n.deviceDither,
              id: 'Dither',
              simpleWindowStepper(
                id: 'simple-guider-dither',
                text: switch (every) {
                  null => '—',
                  0 => l10n.deviceOff,
                  _ => l10n.deviceDitherEveryFrames(every),
                },
                onLess: () => _stepDither(context, ref, -1),
                onMore: () => _stepDither(context, ref, 1),
              ),
            ),
            // Guiding just works: no sliders here (maintainer, 2026-12-17);
            // an expert's numbers are on Standard's guider page (ADR 0027).
            SimpleGuidingExpertLine(onOpen: onExpertSettings),
                  ],
                ),
            },
          ],
    );
  }

  /// The shutter's Resume: it re-centers first, except at a calibration block,
  /// where the lens is capped or a screen is in front of it.
  static Future<void> _resume(WidgetRef ref) {
    final run = ref.read(simpleRunProvider);
    final info = ref.read(sequenceRunStateProvider).value;
    final targets = run.targets;
    final calibration =
        info?.sequenceId == run.sequenceId &&
        targets.isNotEmpty &&
        targets[simpleCurrentTarget(targets, info?.framesCaptured ?? 0)].calibration;
    return ref.read(simpleRunProvider.notifier).resume(recenter: !calibration);
  }

  /// One step from the rig's copy: 0 turns dithering off; 1 and up dithers
  /// every that many frames.
  static void _stepDither(BuildContext context, WidgetRef ref, int by) {
    _save(context, ref, (p) {
      final n = (p.ditherEnabled ? math.max(1, p.ditherEveryNFrames) : 0) + by;
      if (n < 0 || n > 20) return p;
      return p.copyWith(
        ditherEnabled: n > 0,
        ditherEveryNFrames: n > 0 ? n : null,
      );
    });
  }

  static Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    Phd2Settings Function(Phd2Settings) change,
  ) => simpleSaveGuider(context, ref, change);
}

/// The Guider on a phone held sideways ([SimpleGuiderView]): everything the
/// upright panel has, with what is watched on the left and what is set on the
/// right.
class _Sideways extends ConsumerWidget {
  const _Sideways({
    super.key,
    required this.onExpertSettings,
    required this.onResume,
    required this.every,
    required this.onDither,
    required this.line,
    required this.preflightDone,
  });

  final VoidCallback? onExpertSettings;
  final Future<void> Function() onResume;

  /// Dither every this many frames; 0 off, null not known yet.
  final int? every;
  final ValueChanged<int> onDither;
  final String? line;
  final Widget? preflightDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = ref.watch(simpleGuiderViewProvider);
    final old = ref.watchReading(guiderStatusProvider).old;
    final paused = PausedRunNotice(
      busy: ref.watch(simpleRunProvider.select((r) => r.controlsBusy)),
      onResume: onResume,
    );
    void open(int tab) => ref.read(simpleGuiderTabProvider.notifier).set(tab);
    final dither = PhoneRow(
      label: (every ?? 0) > 0 ? l10n.guiderDitherEvery : l10n.deviceDither,
      // Narrow, for its words: only a number stands in it.
      trailing: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 100 + MediaQuery.textScalerOf(context).scale(36),
        ),
        child: simpleWindowStepper(
          id: 'simple-guider-dither',
          text: switch (every) {
            null => '—',
            0 => l10n.deviceOff,
            final n => '$n',
          },
          name: l10n.deviceDither,
          onLess: () => onDither(-1),
          onMore: () => onDither(1),
        ),
      ),
    );
    final tools = PhoneRow(
      key: const Key('simple-guider-tab-tools'),
      label: l10n.guideTabTools,
      onTap: () => open(1),
    );
    final expert = onExpertSettings == null
        ? null
        : PhoneRow(
            key: const Key('simple-guide-expert-settings'),
            label: l10n.simpleGuideExpertSettings,
            onTap: onExpertSettings,
          );
    switch (view) {
      case SimpleGuiderView.tools:
        return RoutineBody(
          key: ValueKey(view),
          main: preflightDone,
          children: (_) => [
            PhoneLines(
              gap: AraSpace.s8,
              children: [
                paused,
                Row(
                  spacing: AraSpace.s8,
                  children: [
                    IconButton(
                      key: const Key('simple-guider-tab-guide'),
                      tooltip: l10n.simplePreflightBack,
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () => open(0),
                    ),
                    Expanded(
                      child: Text(
                        l10n.guideTabTools,
                        style: kSimpleText.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const GuidingStepCard(
                  show: GuidingStepShow.untilReady,
                  wide: true,
                ),
                const _SimpleGuiderTools(),
              ],
            ),
          ],
        );
      case SimpleGuiderView.none:
        return RoutineBody(
          key: ValueKey(view),
          main: preflightDone,
          children: (_) => [
            paused,
            PhoneGroup(
              rows: [
                PhoneNote(
                  old == null
                      ? l10n.guideConnectFirst
                      : oldReadingText(l10n, old, EquipmentDeviceType.guider),
                ),
              ],
            ),
            PhoneGroup(rows: [dither, tools, expert]),
          ],
        );
      case SimpleGuiderView.tuning:
        return RoutineBody(
          key: ValueKey(view),
          main: preflightDone,
          children: (_) => [
            PhoneLines(
              gap: AraSpace.s8,
              children: [
                paused,
                const GuidingStepCard(
                  show: GuidingStepShow.untilReady,
                  wide: true,
                ),
                PhoneGroup(rows: [dither, tools, expert]),
              ],
            ),
          ],
        );
      case SimpleGuiderView.ready:
        return _ready(context, ref, paused, [dither, tools, expert]);
      case SimpleGuiderView.guiding:
        final tune = ref.watch(guidingTuneProvider);
        final ready = !tune.loaded || tune.tune.readyTonight;
        final last = tune.tune.assistantLastRun;
        final locale = Localizations.localeOf(context).toLanguageTag();
        final top = 26 + MediaQuery.textScalerOf(context).scale(40);
        return RoutineBody(
          key: ValueKey(view),
          main: preflightDone,
          children: (room) => [
            PhoneLines(
              gap: AraSpace.s8,
              children: [
                paused,
                PhoneSplit(
                  leftFlex: 3,
                  rightFlex: 2,
                  left: [_watch(context, ref, math.max(room - top, 120))],
                  right: [
                    PhoneGroup(
                      rows: [
                        dither,
                        if (ready) ...[
                          PhoneRow(
                            key: const Key('simple-guider-calibration'),
                            label: l10n.guideToolCalibration,
                            value: switch (tune.tune.calibratedTonight) {
                              final cal? => DateFormat.Hm(
                                locale,
                              ).format(cal.at),
                              null => '—',
                            },
                            onTap: () => open(1),
                          ),
                          PhoneRow(
                            key: const Key('simple-guider-assistant-row'),
                            label: l10n.guideToolAssistant,
                            value: last == null
                                ? '—'
                                : DateFormat.MMMd(locale).format(last.at),
                            onTap: () => open(1),
                          ),
                        ] else
                          PhoneRow(
                            key: const Key('simple-guider-get-ready'),
                            label: l10n.gsCardTitle,
                            onTap: () => open(1),
                          ),
                        tools,
                        expert,
                      ],
                    ),
                    if (line != null) PhoneGroup(rows: [PhoneNote(line!)]),
                  ],
                ),
              ],
            ),
          ],
        );
    }
  }

  /// The numbers and the live graph; while it calibrates, its steps.
  Widget _watch(BuildContext context, WidgetRef ref, double height) {
    final l10n = context.l10n;
    final reading = ref.watchReading(guiderStatusProvider);
    final g = reading.current;
    if (g?.runtimeState == GuiderRuntimeState.calibrating) {
      return PhoneGroup(
        rows: [
          PhoneCell(
            padding: const EdgeInsets.all(AraSpace.s12),
            child: _SimpleCalibrationPlot(
              key: const Key('simple-guider-calibration-plot'),
              // Without its key and its margins.
              height: math.max(height + 16, 120),
            ),
          ),
        ],
      );
    }
    final guiding = g?.isCorrecting ?? false;
    String shown(double? v) => guiding && v != null ? _arcsec(l10n, v) : '—';
    final model = watchGuideGraphModel(ref);
    return PhoneGroup(
      rows: [
        RoutineNumbers([
          (shown(g?.rmsTotalArcsec), l10n.deviceRms, null),
          (shown(g?.rmsRaArcsec), l10n.guideAxisRa, AraColors.accentInfo),
          (shown(g?.rmsDecArcsec), l10n.guideAxisDec, AraColors.errorText),
        ]),
        RoutineGraph(
          key: const Key('simple-guide-live-graph'),
          height: height,
          left: l10n.guideGraphLines,
          right: '±${_plain(l10n, model.yHalfRange)}${model.unitSuffix}',
          empty: model.visible.isNotEmpty
              ? null
              : guiding
              ? l10n.focusChartFirstProbe
              : reading.old != null
              ? oldReadingText(l10n, reading.old!, EquipmentDeviceType.guider)
              : g?.phaseText(l10n) ?? guiderRuntimeText(l10n, GuiderRuntimeState.unknown),
          // Its lines alone: the bigger graph has the corrections.
          painter: GuideGraphPainter(
            model,
            compact: true,
            corrections: false,
            labelStyle: AraText.caption,
          ),
        ),
      ],
    );
  }

  static String _plain(AppLocalizations l10n, double v) =>
      l10n.decimal(v, v == v.roundToDouble() ? 0 : 1);

  /// The Guiding step's card in a line for each part, and its Start, which
  /// asks before the mount moves.
  Widget _ready(
    BuildContext context,
    WidgetRef ref,
    Widget paused,
    List<Widget?> more,
  ) {
    final l10n = context.l10n;
    final s = ref.watch(guidingTuneProvider);
    final tune = s.tune;
    // There the foot's button starts the imaging: this one says what it does.
    final inPreflight = ref.watch(simplePreflightProvider) != null;
    final assistant = tune.assistantNeeded || tune.assistantLastRun == null;
    final parts = [
      (
        l10n.gsPart1,
        tune.spot == null
            ? null
            : l10n.planAltitudeUp(tune.spot!.altitudeDeg.round()),
      ),
      (l10n.gsPart2, l10n.deviceMinutesShort(2)),
      if (assistant) ...[
        (l10n.gsPart3, l10n.deviceMinutesShort(12)),
        (l10n.gsPart4, l10n.deviceMinutesShort(3)),
      ],
    ];
    final list = PhoneGroup(
      rows: [
        for (final (i, (part, takes)) in parts.indexed)
          PhoneRow(
            key: Key('guiding-step-part-${i + 1}'),
            label: '${i + 1}  $part',
            value: takes,
          ),
      ],
    );
    final notes = [
      if (tune.state == 'failed')
        l10n.gsFailed(guideStartReason(l10n, tune.error ?? ''))
      else if (tune.state == 'stopped')
        l10n.gsStopped,
      if (s.error != null) failureReason(l10n, s.error!),
      if (tune.spot == null) ?tune.spotRefusal,
      for (final c in tune.checks) ?guidingStepCheckText(l10n, c),
      if (tune.darksMissing) guideDarksMissingNow(l10n, ref),
    ];
    // #2438 — the cap from the guide darks: guiding needs it off.
    final capped = ref.watch(
      guiderStatusProvider.select((g) => g.value?.asksAboutCap ?? false),
    );
    final warnings = notes.isEmpty && !capped
        ? null
        : PhoneGroup(
            rows: [
              for (final n in notes)
                PhoneNote(n, color: AraColors.accentWarning),
              if (capped)
                const Padding(
                  padding: EdgeInsets.all(AraSpace.s8),
                  child: GuideScopeCapNote(),
                ),
              if (tune.darksMissing)
                Padding(
                  padding: const EdgeInsets.all(AraSpace.s8),
                  child: FilledButton(
                    key: const Key('guiding-step-darks'),
                    style: RoutineBody.quietStyle,
                    onPressed: () => showGuideDarksDialog(context),
                    child: Text(l10n.darksBuild),
                  ),
                ),
            ],
          );
    final start = FilledButton(
      key: const Key('guiding-step-start'),
      style: RoutineBody.mainStyle,
      onPressed: tune.spot != null && !s.busy
          ? () => GuidingStepCard.askThenStart(context, ref, assistant: 'auto')
          : null,
      child: Text(inPreflight ? l10n.gsCardTitle : l10n.gsStart),
    );
    final [dither, tools, expert] = more;
    // In Preflight's wide panel Start stands beside the list, and the foot is
    // Preflight's own.
    if (inPreflight) {
      return RoutineBody(
        main: preflightDone,
        children: (_) => [
          PhoneLines(
            gap: AraSpace.s8,
            children: [
              paused,
              PhoneSplit(
                leftFlex: 11,
                rightFlex: 10,
                left: [list, ?warnings],
                right: [
                  PhoneGroup(
                    rows: [
                      if (line != null) PhoneNote(line!),
                      Padding(
                        padding: const EdgeInsets.all(AraSpace.s8),
                        child: start,
                      ),
                    ],
                  ),
                  PhoneGroup(rows: [dither, tools, expert]),
                ],
              ),
            ],
          ),
        ],
      );
    }
    return RoutineBody(
      quiet: [
        FilledButton(
          key: const Key('simple-guider-tab-tools'),
          style: RoutineBody.quietStyle,
          onPressed: () => ref.read(simpleGuiderTabProvider.notifier).set(1),
          child: Text(l10n.guideTabTools),
        ),
      ],
      main: start,
      children: (_) => [
        paused,
        ?warnings,
        list,
        PhoneGroup(
          rows: [if (line != null) PhoneNote(line!), dither, expert],
        ),
      ],
    );
  }
}

/// Beside the Guider's name on a phone held sideways: what it does, or that
/// getting it ready is once a night.
class SimpleGuiderState extends ConsumerWidget {
  const SimpleGuiderState({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final reading = ref.watchReading(guiderStatusProvider);
    final g = reading.current;
    return Text(
      ref.watch(simpleGuiderViewProvider) == SimpleGuiderView.ready
          ? l10n.gsOnceANight
          : reading.old == OldReading.readFailed
          ? l10n.shellFailed
          : reading.old != null
          ? oldReadingText(l10n, reading.old!, EquipmentDeviceType.guider)
          : g == null || !g.isConnected
          ? l10n.guiderStateNotConnected
          : g.phaseText(l10n),
    );
  }
}

/// The guider's calibration steps as it reports them: Advanced Mode's plot,
/// its colour key, and a wait line before the first step (#1884 audit).
class _SimpleCalibrationPlot extends ConsumerWidget {
  const _SimpleCalibrationPlot({super.key, this.height = 160});

  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final steps = ref.watch(guiderLiveProvider.select((s) => s.calibration.steps));
    Widget key(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        Text(label, style: AraText.caption),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        SizedBox(
          height: height,
          child: Semantics(
            key: const Key('simple-guider-calibration-steps'),
            label: l10n.guideCalibrationPlot(steps.length),
            image: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AraRadius.container),
              child: ColoredBox(
                color: AraColors.frameBackdrop,
                child: steps.isEmpty
                    ? Center(
                        child: Text(
                          l10n.guideCalibrationWaiting,
                          style: AraText.caption,
                          textAlign: TextAlign.center,
                        ),
                      )
                    : CustomPaint(painter: CalibrationStepsPainter(steps)),
              ),
            ),
          ),
        ),
        Wrap(
          spacing: AraSpace.s12,
          children: [
            key(AraColors.accentInfo, l10n.guideCalibrationKeyRa),
            key(AraColors.accentError, l10n.guideCalibrationKeyDec),
          ],
        ),
      ],
    );
  }
}

class _SimpleGuiderTabs extends ConsumerWidget {
  const _SimpleGuiderTabs({required this.selected});

  final int selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return SimpleSegments<int>(
      keyPrefix: 'simple-guider-tab',
      shrinkToFit: true,
      group: l10n.guideTabsGroup,
      options: [
        (0, l10n.guideTabGuide, 'guide'),
        (1, l10n.guideTabTools, 'tools'),
      ],
      selected: selected,
      onPick: ref.read(simpleGuiderTabProvider.notifier).set,
    );
  }
}

/// Recalibrate and the Guiding Assistant: one row each (name, what it does,
/// where it stands, a quiet button).
class _SimpleGuiderTools extends ConsumerStatefulWidget {
  const _SimpleGuiderTools();

  @override
  ConsumerState<_SimpleGuiderTools> createState() => _SimpleGuiderToolsState();
}

class _SimpleGuiderToolsState extends ConsumerState<_SimpleGuiderTools> {
  // Forgetting a calibration or picking a star takes seconds, before the
  // guider's own state shows anything: a second tap must wait.
  bool _preparing = false;
  // The waiting suggestions the user unticked; a new run ticks them all again.
  final Set<String> _unticked = {};

  Future<void> _recalibrate() async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.guide);
    final container = ProviderScope.containerOf(context, listen: false);
    // Held across the await: nothing else watches it here, so autoDispose would lose the error.
    final keep = container.listen(guiderLiveProvider, (_, _) {});
    setState(() => _preparing = true);
    final l10n = context.l10n;
    try {
      await container.read(guiderLiveProvider.notifier).clearCalibration();
      if (container.read(guiderLiveProvider).error case final error?) {
        notify(failureReason(l10n, error), error: true, snackBarRed: false);
        return;
      }
    } finally {
      keep.close();
      if (mounted) setState(() => _preparing = false);
    }
    if (mounted) await simpleGuideRun(context, start: true);
  }

  /// The assistant needs a calibration and a star held in a loop; the shutter
  /// never stops at that state, so this tap gets there itself.
  Future<void> _runAssistant() async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.guide);
    final l10n = context.l10n;
    final container = ProviderScope.containerOf(context, listen: false);
    final keep = container.listen(guiderLiveProvider, (_, _) {});
    setState(() => _preparing = true);
    GuiderLiveState live() => container.read(guiderLiveProvider);
    bool starHeld() => live().live.isLooping && live().live.hasLock;
    try {
      final notifier = container.read(guiderLiveProvider.notifier);
      await notifier.refresh();
      if (live().calibration.data?.calibrated != true) {
        notify(l10n.guideAssistantCalibrateFirst, error: true, snackBarRed: false);
        return;
      }
      if (!starHeld()) {
        await notifier.findStar();
        await notifier.refresh();
      }
      if (!starHeld()) {
        notify(guiderLiveFailure(l10n, live()) ?? l10n.guideAssistantNoStar,
            error: true, snackBarRed: false);
        return;
      }
      await container.read(guidingAssistantProvider.notifier).start(measureBacklash: true);
    } finally {
      keep.close();
      if (mounted) setState(() => _preparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen(guidingAssistantProvider, (previous, next) {
      if (next.status.isRunning || (next.status.isDone && previous?.status.isDone != true)) {
        _unticked.clear();
      }
      // A run failing now, not the last run's result found on opening this tab.
      final runFailed = previous != null && previous.status.isRunning && next.status.isFailed;
      final problem = next.error != null && next.error != previous?.error
          ? failureReason(l10n, next.error!)
          : runFailed
          ? next.status.error
          : null;
      if (problem != null) {
        userNotifier(context, origin: SimpleStatusOrigin.guide)(problem, error: true, snackBarRed: false);
      }
    });
    final g = ref.watch(guiderStatusProvider).value;
    final connected = g != null && g.isConnected;
    final active = g?.isBusy ?? false;
    final guiding = g?.stopEndsPhase ?? false;
    final pending = ref.watch(simpleGuiderPendingProvider);
    final cameraBusy = ref.watch(mainCameraTakingFramesProvider);
    // A run that waits for Resume is not in the way: the panel's line says it
    // waits, and the tools are how the user gets it going again (#1589).
    final planRunning = ref.watch(
      sequenceRunStateProvider.select(
        (s) => (s.value?.state?.isActive ?? false) && !s.value!.waitsForResume,
      ),
    );
    // Recalibrate forgets the calibration first, and the rig then refuses the
    // start: it would be lost for nothing.
    final stepRuns = ref.watch(
      guidingTuneProvider.select((s) => s.tune.isRunning),
    );
    final assistant = ref.watch(guidingAssistantProvider);
    final notifier = ref.read(guidingAssistantProvider.notifier);
    final status = assistant.status;
    final done = ref.watch(guidingAssistantAppliedProvider);
    final suggestions = [
      if (status.isDone)
        for (final s in status.recommendations?.suggestions ?? const <GuidingAssistantSuggestion>[])
          if (!done.contains(s.key)) s,
    ];
    final ticked = [
      for (final s in suggestions)
        if (!_unticked.contains(s.key)) s.key,
    ];
    final calibration = ref.watch(
      guiderLiveProvider.select((s) => s.calibration.data),
    );
    final calibrated = calibration?.calibrated == true;
    // One reason that blocks both tools shows once, above the rows.
    final shared = planRunning
        ? l10n.guideStopPlanFirst
        : stepRuns
        ? l10n.refusalAnotherRoutineRunning('guiding_step')
        : cameraBusy
        ? l10n.shellMainCameraBusy
        : guiding
        ? l10n.guideStopGuidingFirst
        : null;
    final measuring = status.isRunning;
    // A loop stops Recalibrate only: the Assistant needs one, so it goes on that row.
    // While the Assistant measures the runtime is busy too, but stopping it would end the run.
    final loop = shared == null && active && !measuring ? l10n.guideStopLoopFirst : null;
    final canRun = connected && shared == null && pending == null;
    final dec = calibration?.declinationDeg;
    final calibrationLine = !calibrated
        ? l10n.guideToolNotCalibrated
        : dec == null
        ? l10n.guideToolCalibrated
        // Sign from the rounded value, so -0.4 reads 0°, not -0°.
        : l10n.guideToolCalibratedAt(
            '${dec.round() > 0 ? '+' : ''}${dec.round()}°',
          );
    final waiting = suggestions.length;
    // What Ara cannot apply (focus the guide scope…): tips under the row, kept for this run.
    final tips = status.isDone
        ? status.recommendations?.tips ?? const <GuidingAssistantTip>[]
        : const <GuidingAssistantTip>[];
    final failed = status.isFailed;
    final String assistantLine = measuring
        ? l10n.guideToolMeasuring
        : failed
        ? l10n.guideToolFailed(
            status.error ?? l10n.guideAssistantFailedNoReason,
          )
        : status.isDone
        ? l10n.guideToolDone(waiting)
        : !calibrated
        ? l10n.guideToolCalibrateFirst
        : l10n.guideToolNotRun;
    return PanelLines(
      lines: [
        // Ready tonight: when it calibrated, and Calibrate again / Run assistant.
        const PhoneLoose(
          child: GuidingStepCard(show: GuidingStepShow.whenReady),
        ),
        // What guide darks exist, and their build.
        const PhoneLoose(child: GuideDarksLine()),
        if (shared != null)
          PhoneLoose(
            child: SimpleToolStatus(
              key: const Key('simple-guider-tools-refusal'),
              color: AraColors.accentWarning,
              text: shared,
              warning: true,
              // Its end says what to do.
              whole: true,
            ),
          ),
        SimpleToolRow(
          title: l10n.guideToolCalibration,
          what: l10n.guideToolCalibrationWhat,
          statusText: calibrationLine,
          button: simpleToolButton(
            key: const Key('simple-guider-recalibrate'),
            label: l10n.guideToolRecalibrate,
            semantics: l10n.guideRecalibrateNow,
            onPressed: canRun && !active && !_preparing && !measuring
                ? _recalibrate
                : null,
          ),
          status: SimpleToolStatus(
            key: const Key('simple-guider-calibration-status'),
            color: calibrated
                ? AraColors.accentConnected
                : AraColors.accentInfo,
            ring: !calibrated,
            text: calibrationLine,
          ),
          extra: loop == null
              ? null
              : SimpleToolStatus(
                  color: AraColors.accentWarning,
                  text: loop,
                  warning: true,
                ),
        ),
        const Divider(height: 1, thickness: 1, color: AraColors.border),
        SimpleToolRow(
          title: l10n.guideToolAssistant,
          what: l10n.guideToolAssistantWhat,
          statusText: assistantLine,
          button: simpleToolButton(
            key: const Key('simple-guider-assistant'),
            label: measuring
                ? l10n.guideToolStop
                : status.isDone || failed
                ? l10n.guideToolRunAgain
                : l10n.guideToolRun,
            semantics: measuring
                ? l10n.guideStopAssistant
                : l10n.guideRunAssistant,
            onPressed: measuring
                ? notifier.stop
                : assistant.busy
                ? null
                : canRun && !guiding && !_preparing && calibrated
                ? _runAssistant
                : null,
          ),
          status: SimpleToolStatus(
            key: const Key('simple-guider-assistant-status'),
            color: measuring || status.isDone
                ? AraColors.accentConnected
                : failed || !calibrated
                ? AraColors.accentWarning
                : AraColors.accentInfo,
            ring: !measuring && !status.isDone && !failed && calibrated,
            blink: measuring,
            warning: failed || (!calibrated && !measuring && !status.isDone),
            // Stays while the last run's failure stands, so leaving the tab mid-run loses nothing.
            expandable: failed,
            text: assistantLine,
          ),
          extra: waiting == 0 && tips.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final tip in tips)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AraSpace.s4),
                        child: SimpleToolStatus(
                          key: Key('simple-guider-assistant-tip-${tip.name}'),
                          color: AraColors.accentInfo,
                          text: guidingAssistantTipText(
                            l10n,
                            tip,
                            status: status,
                            alignArcmin: tip == GuidingAssistantTip.polarAlign ? ref.watch(lastPolarCheckProvider).value : null,
                          ),
                        ),
                      ),
                    for (final s in suggestions)
                      // Its own ink layer: the panel paints a background over the nearest Material.
                      Material(
                        type: MaterialType.transparency,
                        child: CheckboxListTile(
                          key: Key('ga-suggest-${s.key}'),
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          activeColor: AraColors.accentConnected,
                          checkColor: AraColors.bgPrimary,
                          value: !_unticked.contains(s.key),
                          onChanged: assistant.busy
                              ? null
                              : (v) => setState(() {
                                  if (v == true) {
                                    _unticked.remove(s.key);
                                  } else {
                                    _unticked.add(s.key);
                                  }
                                }),
                          title: Text(guideSuggestionName(l10n, s), style: kSimpleText),
                          secondary: Text(guideSuggestionValue(l10n, s), style: kSimpleText),
                        ),
                      ),
                    if (waiting > 0)
                      FilledButton(
                        onPressed: assistant.busy || ticked.isEmpty
                            ? null
                            : () => notifier.apply(ticked),
                        child: Text(l10n.guideAssistantApply(ticked.length)),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// One tool: its name and quiet button, what it does, where it stands (and
/// anything extra under it, such as a refusal, or the suggestions and Apply).
/// [what] and [status] are optional (Focus's tools have no [what]).
class SimpleToolRow extends StatelessWidget {
  const SimpleToolRow({
    super.key,
    required this.title,
    this.what,
    this.button,
    this.openKey,
    this.onOpen,
    this.status,
    this.statusText = '',
    this.extra,
  });

  final String title;
  final String? what;
  final String statusText;

  /// At the title's end; none on a row that opens a view ([openKey]).
  final Widget? button;
  final Widget? status;
  final Widget? extra;

  /// A tool with a view of its own: the whole row opens it; [onOpen] is null
  /// while it can't.
  final Key? openKey;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => openKey == null ? _row() : _link();

  Widget _link() => InkWell(
    key: openKey,
    onTap: onOpen,
    child: Semantics(
      button: true,
      label: '$title. $statusText',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          spacing: AraSpace.s8,
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: onOpen == null
                        ? kPhoneText.copyWith(color: AraColors.textDisabled)
                        : kPhoneText,
                  ),
                  ?status,
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right,
              size: 20,
              color: AraColors.textTertiary,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _row() => Padding(
    padding: const EdgeInsets.symmetric(vertical: AraSpace.s8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        // One spoken node per row (name, what it does, where it stands) on the
        // title; the lines below are drawn but left out of the tree.
        Row(
          spacing: AraSpace.s12,
          children: [
            Expanded(
              child: Semantics(
                container: true,
                header: true,
                label: '$title.${what == null ? '' : ' $what'} $statusText'
                    .trim(),
                excludeSemantics: true,
                child: Text(
                  title,
                  style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            ?button,
          ],
        ),
        if (what != null)
          ExcludeSemantics(child: Text(what!, style: AraText.caption)),
        if (status != null) ExcludeSemantics(child: status!),
        if (extra != null)
          Padding(
            padding: const EdgeInsets.only(top: AraSpace.s4),
            child: extra,
          ),
      ],
    ),
  );
}

/// A tool's quiet button, 44 pt tall. The
/// spoken name is the whole action, since "Run" alone says nothing.
Widget simpleToolButton({
  required Key key,
  required String label,
  required String semantics,
  required VoidCallback? onPressed,
}) => OutlinedButton(
  key: key,
  style: OutlinedButton.styleFrom(
    minimumSize: const Size(104, 44),
  ),
  onPressed: onPressed,
  child: Semantics(label: semantics, excludeSemantics: true, child: Text(label)),
);

/// A status line: a dot (a ring for blue, blinking while a tool works) and the
/// words, two lines at most so Tools keeps Guide's height. [expandable] shows
/// the rest in place on a tap; [whole] shows all of them from the start;
/// [warning] writes the words in amber.
class SimpleToolStatus extends StatefulWidget {
  const SimpleToolStatus({
    super.key,
    required this.color,
    required this.text,
    this.ring = false,
    this.blink = false,
    this.warning = false,
    this.expandable = false,
    this.whole = false,
  });

  final Color color;
  final String text;
  final bool ring;
  final bool blink;
  final bool warning;
  final bool expandable;
  final bool whole;

  @override
  State<SimpleToolStatus> createState() => _ToolStatusState();
}

class _ToolStatusState extends State<SimpleToolStatus> {
  bool _opened = false;

  @override
  Widget build(BuildContext context) {
    final whole = widget.whole || _opened;
    final line = Row(
      spacing: AraSpace.s8,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: StatusBlink(
            on: widget.blink,
            child: StatusDot(color: widget.color, ring: widget.ring),
          ),
        ),
        Expanded(
          child: Text(
            widget.text,
            maxLines: whole ? null : 2,
            overflow: whole ? null : TextOverflow.ellipsis,
            style: AraText.caption.copyWith(
              color: widget.warning ? widget.color : AraColors.textPrimary,
            ),
          ),
        ),
      ],
    );
    if (!widget.expandable) return line;
    // Sighted tap only: the row's one semantics label already reads the whole reason.
    return InkWell(
      key: const Key('simple-guider-assistant-failed'),
      borderRadius: BorderRadius.circular(AraRadius.container),
      onTap: () => setState(() => _opened = !_opened),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: line,
      ),
    );
  }
}

/// "2 s", or "The guider's own" while none is set: the guider's exposure as
/// Simple Mode writes it.
/// "—" while the guider settings are not loaded (null).
String simpleGuiderExposureText(AppLocalizations l10n, int? ms) => ms == null
    ? '—'
    : ms <= 0
    ? l10n.guideExposureOwn
    : formatExposure(l10n, Duration(milliseconds: ms));

/// Where Simple's guiding numbers went: one plain line, and a link to
/// Standard's guider settings page for an expert (ADR 0027: in Simple a rare
/// expert feature is a link to the page Full uses). No link without a way to
/// open that page.
class SimpleGuidingExpertLine extends StatelessWidget {
  const SimpleGuidingExpertLine({super.key, required this.onOpen});

  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // The line, then the link under it: side by side, a wide font or large
    // text would squeeze the line to a column of single words.
    return Column(
      key: const Key('simple-guide-sets-itself'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.simpleGuideSetsItself, style: AraText.caption),
        if (onOpen != null)
          TextButton.icon(
            key: const Key('simple-guide-expert-settings'),
            // White with a chevron, as the row that it is sideways.
            icon: const Icon(Icons.chevron_right, size: 20),
            iconAlignment: IconAlignment.end,
            style: TextButton.styleFrom(
              foregroundColor: AraColors.textPrimary,
              iconColor: AraColors.textTertiary,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
            ),
            onPressed: onOpen,
            label: Text(l10n.simpleGuideExpertSettings),
          ),
      ],
    );
  }
}
