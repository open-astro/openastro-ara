import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guider_status.dart' show guideStartReason;
import '../../models/guiding_tune.dart';
import '../../state/guider/guider_state.dart';
import '../../state/guider/guiding_tune_state.dart';
import '../equipment/mount_home_question.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../page_with_stop.dart' show AraPageRoute;
import '../imaging/guide_camera_panel.dart'
    show GuideCameraView, showGuideCameraDialog;
import '../imaging/guider_advanced_dialog.dart';
import '../../widgets/imaging/guide_calibration_panel.dart' show CalibrationStepsPainter;
import '../imaging/guiding_strip.dart'
    show GuideGraphArea, GuidingStrip, watchGuideGraphModel;
import '../../state/guider/live_guiding_state.dart';
import '../../state/simple_messages_state.dart' show SimpleStatusOrigin;
import '../../state/guider/guider_live_state.dart';
import 'guide_darks_view.dart' show GuideScopeCapNote, guideDarksMissingNow, showGuideDarksDialog;

/// Which part of the Guiding step a [GuidingStepCard] shows.
enum GuidingStepShow {
  /// Everything: the Checklist's Guiding pane (Standard).
  all,

  /// Until guiding is ready tonight (and while it runs): the top of Simple's
  /// Guider section.
  untilReady,

  /// Only once it is ready tonight: Simple's Guider Tools tab.
  whenReady,
}

/// The Checklist's Guiding step, in both looks: one Start moves the mount to
/// the tuning spot (after the person's "Move the mount"), calibrates the
/// guider there, then runs the Guiding Assistant; the daemon applies what it
/// works out, and the card says what in one line, with Undo and Details.
/// The daemon runs the parts ([guidingTuneProvider] polls it).
class GuidingStepCard extends ConsumerWidget {
  final GuidingStepShow show;

  /// Standard's pane title and intro; Simple's card title and intro otherwise.
  final bool standard;
  const GuidingStepCard({
    super.key,
    this.show = GuidingStepShow.all,
    this.standard = false,
    this.wide = false,
  });

  /// In a wide low panel (a phone held sideways): while it runs, the pictures
  /// stand beside the steps and Stop.
  final bool wide;

  /// The 44 px touch target both looks keep on a phone.
  static const minTap = Size(64, 44);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(guidingTuneProvider);
    final tune = s.tune;
    final g = ref.watch(guiderStatusProvider).value;
    final connected = g != null && g.isConnected;
    final ready = tune.readyTonight && !tune.isRunning;
    switch (show) {
      case GuidingStepShow.untilReady:
        if (!s.loaded || !connected || ready) return const SizedBox.shrink();
      case GuidingStepShow.whenReady:
        if (!s.loaded || !connected || !ready) return const SizedBox.shrink();
      case GuidingStepShow.all:
        break;
    }
    final caption = AraText.caption.copyWith(color: AraColors.textSecondary);
    final body = <Widget>[];
    if (tune.isRunning) {
      body.add(_Running(tune: tune, standard: standard, wide: wide));
    } else if (ready) {
      body.add(
        _Ready(
          tune: tune,
          busy: s.busy,
          connected: connected,
          standard: standard,
        ),
      );
    } else {
      body.add(_Parts(tune: tune));
      final problem = tune.state == 'failed'
          ? l10n.gsFailed(guideStartReason(l10n, tune.error ?? ''))
          : tune.state == 'stopped'
          ? l10n.gsStopped
          : null;
      if (problem != null) body.add(_Line(problem, warn: true));
      body.add(const GuideScopeCapNote());
      body.add(_Checks(tune: tune));
      if (!connected) {
        body.add(_Line(l10n.gsConnectGuider, warn: true));
      } else if (tune.spot == null && tune.spotRefusal != null) {
        body.add(_Line(tune.spotRefusal!, warn: true));
      }
      // A skipped or failed guide dark build is offered again here.
      if (connected && tune.darksMissing) {
        body.add(_Line(guideDarksMissingNow(l10n, ref), warn: true));
        body.add(
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: const Key('guiding-step-darks'),
              style: OutlinedButton.styleFrom(minimumSize: minTap),
              onPressed: () => showGuideDarksDialog(context),
              child: Text(l10n.darksBuild),
            ),
          ),
        );
      }
      body.add(
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const Key('guiding-step-start'),
            style: FilledButton.styleFrom(minimumSize: minTap),
            onPressed: connected && tune.spot != null && !s.busy
                ? () => askThenStart(context, ref, assistant: 'auto')
                : null,
            child: Text(l10n.gsStart),
          ),
        ),
      );
    }
    if (s.error != null) {
      body.add(_Line(failureReason(l10n, s.error!), warn: true));
    }
    return Container(
      key: const Key('guiding-step-card'),
      padding: const EdgeInsets.all(AraSpace.s12),
      decoration: BoxDecoration(
        // Simple's grey buttons have the input fill: on a card of that fill
        // only their outline would show.
        color: standard ? AraColors.bgInput : AraColors.bgPanel,
        border: Border.all(color: AraColors.border),
        borderRadius: BorderRadius.circular(AraRadius.card),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s8,
        children: [
          if (!ready) ...[
            Text(
              standard ? l10n.gsTitle : l10n.gsCardTitle,
              style: AraText.section,
            ),
            Text(standard ? l10n.gsIntro : l10n.gsCardIntro, style: caption),
          ],
          ...body,
        ],
      ),
    );
  }

  /// Ask first, then start: the step moves the mount, and never without the
  /// person's press. [assistant]: auto, always (Run assistant) or skip
  /// (Calibrate again).
  static Future<void> askThenStart(
    BuildContext context,
    WidgetRef ref, {
    required String assistant,
  }) async {
    final l10n = context.l10n;
    final spot = ref.read(guidingTuneProvider).tune.spot;
    if (spot == null) return;
    final notifier = ref.read(guidingTuneProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final told = failureOfPanel(
      context,
      (e) => failureReason(l10n, e),
      origin: SimpleStatusOrigin.guide,
    );
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('guiding-step-ask'),
        content: Text(
          l10n.gsAsk(
            spot.azimuthDeg > 90 && spot.azimuthDeg < 270 ? 'south' : 'north',
            formatDec(spot.decDeg),
            '${spot.altitudeDeg.round()}°',
          ),
        ),
        actions: [
          TextButton(
            key: const Key('guiding-step-ask-cancel'),
            style: TextButton.styleFrom(minimumSize: minTap),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.deviceCancel),
          ),
          FilledButton(
            key: const Key('guiding-step-ask-move'),
            style: FilledButton.styleFrom(minimumSize: minTap),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.gsMoveTheMount),
          ),
        ],
      ),
    );
    if (go != true) return;
    // Kept while it asks: the panel with this step may be closed meanwhile.
    final tune = container.listen(guidingTuneProvider, (_, _) {});
    try {
      await notifier.start(assistant: assistant);
      // Item L — refused for an unverified mount: ask "Is the mount at Home?"
      // here, then start once more after a yes.
      final error = tune.read().error;
      if (error != null &&
          context.mounted &&
          await askMountHome(context, error, action: MountHomeAction.guiding)) {
        await notifier.start(assistant: assistant);
      }
      if (tune.read().error case final left?) told(left);
    } finally {
      tune.close();
    }
  }

  /// A Dec in whole degrees with its sign: "+3°", "0°", "-12°".
  static String formatDec(double? dec) {
    if (dec == null) return '—';
    final d = dec.round();
    return '${d > 0 ? '+' : ''}$d°';
  }

  /// The Checklist row's line for this step (Standard).
  static String rowSubtitle(AppLocalizations l10n, GuidingTune tune) =>
      tune.isRunning
      ? l10n.gsRowRunning(tune.part ?? 1)
      : tune.readyTonight
      ? l10n.gsRowReady
      : l10n.gsRowNotReady;
}

String _date(BuildContext context, DateTime at) =>
    DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(at);

class _Line extends StatelessWidget {
  final String text;
  final bool warn;
  const _Line(this.text, {this.warn = false});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AraText.caption.copyWith(
      color: warn ? AraColors.accentWarning : AraColors.textSecondary,
    ),
  );
}

/// One of the parts: its number (or a check once done), name and line.
class _Part extends StatelessWidget {
  final int n;
  final String title;
  final String? detail;
  final bool done;
  final bool active;
  const _Part(
    this.n,
    this.title,
    this.detail, {
    this.done = false,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final colour = done
        ? AraColors.accentConnected
        : active
        ? AraColors.accentInfo
        : AraColors.textSecondary;
    return Row(
      key: Key('guiding-step-part-$n'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: colour),
          ),
          child: done
              ? Icon(Icons.check, size: 14, color: colour)
              : Text('$n', style: AraText.caption.copyWith(color: colour)),
        ),
        const SizedBox(width: AraSpace.s8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AraText.body),
              if (detail != null)
                Text(
                  detail!,
                  style: AraText.caption.copyWith(
                    color: AraColors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Before a Start: the three parts and what each will do tonight.
class _Parts extends StatelessWidget {
  final GuidingTune tune;
  const _Parts({required this.tune});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final spot = tune.spot;
    final cal = tune.calibratedTonight;
    final last = tune.assistantLastRun;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        _Part(
          1,
          l10n.gsPart1,
          spot == null
              ? null
              : l10n.gsPart1What(
                  GuidingStepCard.formatDec(spot.decDeg),
                  '${spot.altitudeDeg.round()}°',
                ),
        ),
        _Part(
          2,
          l10n.gsPart2,
          cal == null
              ? l10n.gsPart2What
              : l10n.gsPart2Last(
                  _date(context, cal.at),
                  GuidingStepCard.formatDec(cal.decDeg),
                ),
        ),
        _Part(
          3,
          l10n.gsPart3,
          tune.assistantNeeded || last == null
              ? l10n.gsPart3Needed
              : l10n.gsPart3Skipped(_date(context, last.at)),
        ),
        if (tune.assistantNeeded || last == null)
          _Part(4, l10n.gsPart4, l10n.gsPart4What),
      ],
    );
  }
}

/// While a part runs: the parts done so far, the one running, Stop.
class _Running extends ConsumerWidget {
  final GuidingTune tune;

  /// Standard also gets Live's guide camera button (a window; Simple has none).
  final bool standard;
  const _Running({required this.tune, this.standard = false, this.wide = false});

  /// [GuidingStepCard.wide].
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final busy = ref.watch(guidingTuneProvider.select((s) => s.busy));
    final part = tune.part ?? 1;
    final spot = tune.spot;
    final assistant = tune.assistant;
    final progress = assistant?.progress;
    final left = assistant?.durationSec != null && assistant?.elapsedSec != null
        ? (assistant!.durationSec! - assistant.elapsedSec!).clamp(0, 36000)
        : null;
    final leftText = left == null
        ? null
        : '${left ~/ 60}:${(left.round() % 60).toString().padLeft(2, '0')}';
    final steps = <Widget>[
        _Part(
          1,
          part > 1 ? l10n.gsMoved : l10n.gsMoving,
          spot == null
              ? null
              : l10n.gsMovedAt(
                  GuidingStepCard.formatDec(spot.decDeg),
                  '${spot.altitudeDeg.round()}°',
                ),
          done: part > 1,
          active: part == 1,
        ),
        _Part(
          2,
          part > 2 ? l10n.gsCalibrated : l10n.gsPart2,
          part > 2
              ? l10n.gsCalibratedAt(
                  GuidingStepCard.formatDec(tune.calibratedTonight?.decDeg),
                )
              : part == 2
              ? l10n.gsCalibrating
              : null,
          done: part > 2,
          active: part == 2,
        ),
        if (tune.assistantThisRun)
          _Part(
            3,
            l10n.gsPart3,
            part < 3
                ? null
                : assistant?.state == 'measuring_backlash'
                ? l10n.gsMeasuringBacklash
                : leftText != null
                ? l10n.gsMeasuring(leftText)
                : l10n.gsMeasuringStart,
            done: part > 3,
            active: part == 3,
          ),
        if (tune.assistantThisRun)
          _Part(
            4,
            l10n.gsPart4,
            part == 4 ? l10n.gsChecking : l10n.gsPart4What,
            active: part == 4,
          ),
        if (part == 3 && assistant?.state != 'measuring_backlash') ...[
          LinearProgressIndicator(
            key: const Key('guiding-step-progress'),
            value: progress,
          ),
          _Line(l10n.gsBacklashNext),
        ],
        Wrap(
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: null,
              child: Text(l10n.gsRunning),
            ),
            if (standard)
              OutlinedButton.icon(
                key: const Key('guiding-step-guide-camera'),
                style: OutlinedButton.styleFrom(
                  minimumSize: GuidingStepCard.minTap,
                ),
                icon: const Icon(Icons.camera_outlined, size: 18),
                onPressed: () => showGuideCameraDialog(context),
                label: Text(l10n.gsGuideCamera),
              ),
            // It stops a mount that moves.
            FilledButton(
              key: const Key('guiding-step-stop'),
              style: FilledButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
                backgroundColor: AraColors.emergencyStop,
                foregroundColor: AraColors.onEmergencyStop,
              ),
              onPressed: busy
                  ? null
                  : ref.read(guidingTuneProvider.notifier).stop,
              child: Text(l10n.gsStop),
            ),
          ],
        ),
    ];
    // Calibration: the star stepping out and back on each axis (from part 2
    // on, so its result stays in view); then the guide graph once the guider
    // corrects (the Guiding Assistant and the guided check).
    final plots = <Widget>[
      if (part >= 2) const _CalibrationPlot(),
      if (part >= 3) const _GuideGraph(),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        // Standard on a wide window: one screen, no scrolling — the steps and
        // Stop on the left, the guide picture large on the right with the
        // calibration plot and the guide graph side by side under it.
        if (standard && box.maxWidth >= wideMinWidth) {
          final pictureHeight = (MediaQuery.sizeOf(context).height - 420)
              .clamp(220.0, 640.0);
          return Row(
            key: const Key('guiding-step-wide'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s16,
            children: [
              SizedBox(
                width: 340,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s8,
                  children: steps,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s8,
                  children: [
                    _GuidePicture(maxHeight: pictureHeight),
                    if (plots.isNotEmpty)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: AraSpace.s12,
                        children: [
                          for (final p in plots) Expanded(child: p),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          );
        }
        if (wide && box.maxWidth >= 440) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s16,
            children: [
              for (final part in [
                steps,
                [const _GuidePicture(maxHeight: 160), ...plots],
              ])
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: AraSpace.s8,
                    children: part,
                  ),
                ),
            ],
          );
        }
        // Stacked (Simple, a phone, a narrow window): the pictures below Stop,
        // so Stop stays in reach.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AraSpace.s8,
          children: [...steps, const _GuidePicture(), ...plots],
        );
      },
    );
  }

  /// The card width from which Standard lays the running step out side by side.
  static const wideMinWidth = 900.0;
}

/// The one-line summary of what the step set on its own, e.g. "Guiding tuned
/// for this rig: 1 s exposures, Dec north only, backlash 420 ms". The
/// exposure is always in it when the step set one. Pure — tested.
String guidingStepSummary(AppLocalizations l10n, GuidingTuneApplied a) {
  if (a.undone) return l10n.stepUndone;
  final ms = a.exposureMs;
  final mode = a.decGuideMode?.trim().toLowerCase();
  final items = [
    if (ms != null)
      l10n.stepExposure(
        l10n.decimal(ms / 1000, ms % 1000 == 0 ? 0 : 1),
      ),
    if (mode != null)
      switch (mode) {
        'north' => l10n.stepDecNorth,
        'south' => l10n.stepDecSouth,
        'off' => l10n.stepDecOff,
        _ => l10n.stepDecBoth,
      },
    if (a.backlashEnabled == true && a.backlashPulseMs != null)
      l10n.stepBacklash('${a.backlashPulseMs}'),
    if (a.backlashEnabled == false) l10n.stepBacklashOff,
    if (a.ditherRaOnly) l10n.stepDitherRaOnly,
    if (a.guidedRmsArcsec case final rms?)
      l10n.stepGuidedRms(l10n.decimal(rms, 1)),
    if (a.settleArcsec case final s?) l10n.stepSettle(l10n.decimal(s, 1)),
    if (a.raAggressiveness case final r?)
      l10n.stepRaAggressiveness('${(r * 100).round()}'),
    if (a.decAggressiveness case final d?)
      l10n.stepDecAggressiveness('${(d * 100).round()}'),
    if (a.ditherMainPx case final px?) l10n.stepDitherPx('${px.round()}'),
    if (a.ditherEveryNFrames case final n?) l10n.stepDitherEvery(n),
  ];
  return items.isEmpty
      ? l10n.stepTunedNothing
      : l10n.stepTuned(items.join(', '));
}

/// One plain warning line for a check the step made; null for an unknown id.
/// Pure — tested.
String? guidingStepCheckText(AppLocalizations l10n, GuidingTuneCheck c) {
  String n(double? v) => v == null
      ? '—'
      : l10n.decimal(
          v,
          v == v.roundToDouble()
              ? 0
              : v < 1
              ? 2
              : 1,
        );
  return switch (c.id) {
    'guide_rate_set' => l10n.stepCheckGuideRateSet(n(c.value)),
    'guide_rate' => l10n.stepCheckGuideRate(n(c.value)),
    'binning_set' => l10n.stepCheckBinningSet(n(c.value)),
    'binning_no_darks' => l10n.stepCheckBinningNoDarks(n(c.value)),
    'calibration_step_set' => l10n.stepCheckCalStepSet(n(c.value)),
    'calibration_steps_few' =>
      c.suggested == null
          ? l10n.stepCheckCalFew(n(c.value))
          : '${l10n.stepCheckCalFew(n(c.value))} ${l10n.stepCheckCalStep(n(c.suggested))}',
    'calibration_steps_many' =>
      c.suggested == null
          ? l10n.stepCheckCalMany(n(c.value))
          : '${l10n.stepCheckCalMany(n(c.value))} ${l10n.stepCheckCalStep(n(c.suggested))}',
    'snr_low' => l10n.stepCheckSnr(n(c.value)),
    _ => null,
  };
}

/// The step's findings as warning lines, then the mount-backlash tip.
class _Checks extends StatelessWidget {
  final GuidingTune tune;
  final bool tip;
  const _Checks({required this.tune, this.tip = false});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lines = [
      for (final c in tune.checks) ?guidingStepCheckText(l10n, c),
    ];
    if (lines.isEmpty && !tip) return const SizedBox.shrink();
    return Column(
      key: const Key('guiding-step-checks'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        for (final line in lines) _Line(line, warn: true),
        if (tip) _Line(l10n.stepTipMountBacklash),
      ],
    );
  }
}

/// Opens the guider's expert settings: Standard's dialog, or in Simple the
/// same panel as a page (the link Simple uses for expert settings).
void openGuiderSettings(BuildContext context, {required bool standard}) {
  if (standard) {
    unawaited(showGuiderAdvancedDialog(context));
    return;
  }
  unawaited(
    Navigator.of(context).push(
      AraPageRoute<void>(
        builder: (_) => const Scaffold(
          body: SafeArea(
            child: Center(
              child: SizedBox(width: 760, child: GuiderAdvancedPanel()),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Ready tonight: when it calibrated, the assistant's last run, and the two
/// ways to run a part again.
class _Ready extends ConsumerWidget {
  final GuidingTune tune;
  final bool busy;
  final bool connected;
  final bool standard;
  const _Ready({
    required this.tune,
    required this.busy,
    required this.connected,
    required this.standard,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final cal = tune.calibratedTonight;
    final last = tune.assistantLastRun;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = DateTime.now();
    final lastTonight =
        last != null && today.difference(last.at) < const Duration(hours: 18);
    final canStart = connected && tune.spot != null && !busy;
    final applied = tune.applied;
    return Column(
      key: const Key('guiding-step-ready'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Row(
          children: [
            const Icon(
              Icons.check_circle,
              size: 18,
              color: AraColors.accentConnected,
            ),
            const SizedBox(width: AraSpace.s8),
            Expanded(child: Text(l10n.gsReadyTitle, style: AraText.section)),
          ],
        ),
        if (cal != null)
          _Line(
            l10n.gsReadyCalibrated(
              DateFormat.Hm(locale).format(cal.at),
              GuidingStepCard.formatDec(cal.decDeg),
            ),
          ),
        if (last != null)
          _Line(
            lastTonight
                ? l10n.gsReadyAssistantTonight
                : l10n.gsReadyAssistantSkipped(_date(context, last.at)),
          ),
        if (applied != null) ...[
          Text(
            guidingStepSummary(l10n, applied),
            key: const Key('guiding-step-summary'),
            style: AraText.body,
          ),
          Wrap(
            spacing: AraSpace.s8,
            runSpacing: AraSpace.s8,
            children: [
              if (applied.canUndo)
                OutlinedButton(
                  key: const Key('guiding-step-undo'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: GuidingStepCard.minTap,
                  ),
                  onPressed: busy
                      ? null
                      : ref.read(guidingTuneProvider.notifier).undo,
                  child: Text(l10n.stepUndo),
                ),
              TextButton(
                key: const Key('guiding-step-details'),
                style: TextButton.styleFrom(
                  minimumSize: GuidingStepCard.minTap,
                ),
                onPressed: () =>
                    openGuiderSettings(context, standard: standard),
                child: Text(l10n.stepDetails),
              ),
            ],
          ),
        ],
        _Checks(tune: tune, tip: applied != null && !applied.undone),
        if (tune.state == 'done') _Line(l10n.gsThen),
        Wrap(
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: [
            OutlinedButton(
              key: const Key('guiding-step-calibrate-again'),
              style: OutlinedButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: canStart
                  ? () => GuidingStepCard.askThenStart(
                      context,
                      ref,
                      assistant: 'skip',
                    )
                  : null,
              child: Text(l10n.gsCalibrateAgain),
            ),
            OutlinedButton(
              key: const Key('guiding-step-run-assistant'),
              style: OutlinedButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: canStart
                  ? () => GuidingStepCard.askThenStart(
                      context,
                      ref,
                      assistant: 'always',
                    )
                  : null,
              child: Text(l10n.gsRunAssistant),
            ),
          ],
        ),
      ],
    );
  }
}

/// The guide camera's live picture with the guider's marks, inside the
/// running Guiding step in both looks (no taps: the step picks its own star).
class _GuidePicture extends ConsumerWidget {
  const _GuidePicture({this.maxHeight = 360});

  final double maxHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(guiderLiveProvider);
    final live = s.live;
    final aspect = live.hasFrameSize
        ? live.frameWidth! / live.frameHeight!
        : 4 / 3;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: AspectRatio(
        key: const Key('guiding-step-guide-picture'),
        aspectRatio: aspect,
        child: GuideCameraView(frame: s.frame, live: live),
      ),
    );
  }
}

/// Live's guide graph and RMS line under the picture: RA and Dec as the
/// guider corrects (the Guiding Assistant's run and the guided check), with
/// the RMS per axis and in total, from the same state as Live's strip.
class _GuideGraph extends ConsumerWidget {
  const _GuideGraph();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Keeps the guider's 2 s status poll alive while the graph shows.
    ref.watch(liveGuidingRmsProvider);
    final status = ref.watch(guiderStatusProvider).asData?.value;
    final model = watchGuideGraphModel(ref);
    final s = model.stats;
    final u = model.unitSuffix;
    return Column(
      key: const Key('guiding-step-guide-graph'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        Wrap(
          spacing: AraSpace.s12,
          runSpacing: AraSpace.s4,
          children: [
            Text(
              l10n.shellGuidingRms(l10n.decimalSign(GuidingStrip.fmt(s.rmsTotal, u))),
              key: const Key('guiding-step-rms'),
              style: AraText.caption.copyWith(color: AraColors.textPrimary),
            ),
            Text(
              '— ${l10n.shellRa} ${l10n.decimalSign(GuidingStrip.fmt(s.rmsRa, u))}',
              style: AraText.caption.copyWith(color: AraColors.accentInfo),
            ),
            Text(
              '— ${l10n.shellDec} ${l10n.decimalSign(GuidingStrip.fmt(s.rmsDec, u))}',
              style: AraText.caption.copyWith(color: AraColors.errorText),
            ),
          ],
        ),
        SizedBox(
          height: 120,
          child: GuideGraphArea(model: model, status: status),
        ),
      ],
    );
  }
}

/// The calibration as it runs: each step's star position, RA legs in blue and
/// Dec in red, the same plot as Simple's guider panel.
class _CalibrationPlot extends ConsumerWidget {
  const _CalibrationPlot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final steps = ref.watch(
      guiderLiveProvider.select((s) => s.calibration.steps),
    );
    Widget dot(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s4,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        Text(label, style: AraText.caption),
      ],
    );
    return Column(
      key: const Key('guiding-step-calibration-plot'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        SizedBox(
          height: 160,
          child: Semantics(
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
            dot(AraColors.accentInfo, l10n.guideCalibrationKeyRa),
            dot(AraColors.accentError, l10n.guideCalibrationKeyDec),
          ],
        ),
      ],
    );
  }
}
