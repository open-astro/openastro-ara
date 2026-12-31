import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/calibration/calibration_models.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../state/calibration/calibration_state.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/equipment/flat_panel_state.dart';
import '../../state/guider/guide_darks_state.dart';
import '../../state/guider/guider_build_activity_state.dart';
import '../../state/guider/guider_calibration_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/settings/safety_policies_state.dart';
import '../../state/simple_calibration_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_run_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../util/sky_flats_note.dart';
import '../../widgets/guider/guide_darks_view.dart';
import '../../widgets/inline_choices.dart' show InlineConfirm;
import 'phone_pick.dart';
import 'phone_sheet.dart';
import 'simple_preview_panel.dart' show SimpleShutterButton, formatExposure;
import 'simple_device_windows.dart' show SimpleWindowButton;
import 'simple_plan_sideways.dart' show SideFoot;
import 'simple_shell.dart' show SimpleSegments, simpleRailScale;
import '../../util/reduce_motion.dart';

TextStyle get _dim => kSimpleText.copyWith(color: AraColors.textSecondary);

String _secs(AppLocalizations l, double s) =>
    formatExposure(l, Duration(milliseconds: (s * 1000).round()));

/// The filters of [session] whose lights have no flats.
List<String> _noFlats(CalibrationSession session) => [
  for (final f in session.filtersUsed)
    if (f.matchingFlatFrames == 0) f.filterName,
];

/// Twilight sky flats: when they start, and that the telescope moves (#1185).
String _skyNote(AppLocalizations l, WidgetRef ref) =>
    '${l.calibrationLightSkyNote} ${skyFlatsMove(l, ref.watch(safetyPoliciesProvider).value)}';

/// The state of the calibration run Simple Mode started for the plan that
/// ended at [endUtc]; null: none, or the rig has not told of it yet. One that
/// started before then was for an earlier plan: the app keeps it as long as it
/// is open.
SequenceRunStateInfo? _ownRun(WidgetRef ref, DateTime endUtc) {
  final run = ref.watch(simpleCalibrationProvider);
  final info = ref.watch(simpleCalibrationRunStateProvider).value;
  if (run == null || info?.sequenceId != run.sequenceId) return null;
  return info?.startedUtc?.isBefore(endUtc) ?? false ? null : info;
}

/// The calibration session of the run from [startUtc] to [endUtc].
CalibrationSession? _nightSession(
  WidgetRef ref,
  DateTime startUtc,
  DateTime endUtc,
) {
  final sessions = ref.watch(simpleCalibrationSessionsProvider);
  return sessions == null
      ? null
      : calibrationSessionWithin(sessions, startUtc, endUtc);
}

/// Night done's buttons: New plan and, while the night's flats are missing,
/// Take flats. That is the main one then, as flats can't wait until the
/// telescope is packed away (#1826).
class SimpleNightFoot extends ConsumerWidget {
  const SimpleNightFoot({
    super.key,
    required this.startUtc,
    required this.endUtc,
  });

  /// The run's start and end, as [SimpleNightCalibration]'s.
  final DateTime? startUtc;
  final DateTime? endUtc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    // Until the rig has said what is missing, or while it can't be read, Take
    // flats is off in its place. Put there later, it would push New plan away
    // from under a finger, and the tap would start the flats.
    var place = false;
    VoidCallback? takeFlats;
    if ((startUtc, endUtc) case (final from?, final to?)) {
      place = ref.watch(simpleCalibrationSessionsProvider) == null;
      final session = _nightSession(ref, from, to);
      final run = _ownRun(ref, to)?.state;
      if (session != null &&
          calibrationNeed(session).flats &&
          !(run?.isActive ?? false) &&
          run != SequenceRunState.completed) {
        final calibration = ref.read(simpleCalibrationProvider.notifier);
        takeFlats = () => calibration.shoot(session, (
          flats: true,
          darks: false,
          bias: false,
        ));
      }
    }
    final sideways = PhoneLook.sidewaysOf(context);
    final (main, quiet) = sideways
        ? (SideFoot.main, SideFoot.quiet)
        : (PhoneFoot.main, PhoneFoot.quiet);
    final buttons = [
      FilledButton(
        key: const Key('simple-run-new-plan'),
        style: takeFlats == null ? main : quiet,
        onPressed: ref.read(simpleRunProvider.notifier).newPlan,
        child: Text(l.planNewPlan),
      ),
      if (place || takeFlats != null)
        FilledButton(
          key: const Key('simple-calibration-take-flats'),
          style: main,
          onPressed: takeFlats,
          child: Text(l.calibrationTakeFlats),
        ),
    ];
    return sideways ? SideFoot(buttons: buttons) : PhoneFoot(children: buttons);
  }
}

/// Night done's calibration rows (#1563, round 2): flats every night (Take
/// flats is in [SimpleNightFoot]), and darks with their button only when the
/// camera's library lacks tonight's, then the run's progress. Nothing when the
/// rig has no calibration session for the run.
class SimpleNightCalibration extends ConsumerWidget {
  const SimpleNightCalibration({
    super.key,
    required this.startUtc,
    required this.endUtc,
  });

  /// The run's start and end: the session whose lights fall in them counts.
  final DateTime startUtc;
  final DateTime endUtc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final session = _nightSession(ref, startUtc, endUtc);
    if (session == null) return const SizedBox.shrink();
    final calibration = ref.read(simpleCalibrationProvider.notifier);
    final run = ref.watch(simpleCalibrationProvider);
    final info = _ownRun(ref, endUtc);
    final ours = run != null && info != null;
    final need = calibrationNeed(session);

    Widget row(String line, String? sub, Widget? action, {Key? key}) => Row(
      key: key,
      spacing: AraSpace.s12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(line, style: kSimpleText),
              if (sub != null) Text(sub, style: _dim),
            ],
          ),
        ),
        ?action,
      ],
    );

    if (ours && (info.state?.isActive ?? false)) {
      return row(
        l.calibrationTaking(info.framesCaptured, run.total),
        null,
        OutlinedButton(
          key: const Key('simple-calibration-stop'),
          onPressed: calibration.stop,
          child: Text(l.deviceStop),
        ),
        key: const Key('simple-calibration'),
      );
    }
    if (ours && info.state == SequenceRunState.completed) {
      return row(
        l.calibrationDone,
        null,
        null,
        key: const Key('simple-calibration'),
      );
    }
    final darks = need.darks || need.bias;
    return Column(
      key: const Key('simple-calibration'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        if (ours)
          Text(
            l.calibrationStopped(info.framesCaptured, run.total),
            style: _dim,
          ),
        if (need.flats) ...[
          row(l.calibrationFlatsMissing, _noFlats(session).join(', '), null),
          // The light picked in Calibration › Flats holds here too, unseen.
          if (ref.watch(simpleFlatLightProvider) == SimpleFlatLight.sky)
            Text(_skyNote(l, ref), style: _dim),
        ] else
          row(l.calibrationFlatsOnFile, null, null),
        if (darks)
          row(
            l.calibrationDarksMissingFromLibrary,
            [
              if (need.darks) l.calibrationDarks,
              if (need.bias) l.calibrationBias,
            ].join(' · '),
            OutlinedButton(
              key: const Key('simple-calibration-take-darks'),
              onPressed: () => calibration.shoot(session, (
                flats: false,
                darks: need.darks,
                bias: need.bias,
              )),
              child: Text(l.calibrationTakeDarks),
            ),
          ),
      ],
    );
  }
}

/// The Calibration mode's tab (#1757): flats, darks and bias, Guide Camera.
enum SimpleCalibrationTab { flats, darks, guide }

final simpleCalibrationTabProvider =
    NotifierProvider<SimpleCalibrationTabNotifier, SimpleCalibrationTab>(
      SimpleCalibrationTabNotifier.new,
    );

class SimpleCalibrationTabNotifier extends Notifier<SimpleCalibrationTab> {
  @override
  SimpleCalibrationTab build() => SimpleCalibrationTab.flats;
  void set(SimpleCalibrationTab t) => state = t;
}

/// The session Calibration works on: the one picked in the Library, else the
/// newest plan's.
CalibrationSession? simpleLatestCalibrationSession(WidgetRef ref) {
  final picked = ref.watch(simpleCalibrationPickProvider);
  if (picked == null) {
    return ref.watch(simpleCalibrationSessionsProvider)?.firstOrNull;
  }
  // Never another night's in its place: the flats would be wrong.
  final session = ref.watch(simplePickedCalibrationSessionProvider).value;
  return session?.id == picked ? session : null;
}

/// The calibration run Simple Mode started, while it runs: frames taken and
/// planned.
({int done, int total})? simpleCalibrationProgress(WidgetRef ref) {
  final run = ref.watch(simpleCalibrationProvider);
  final info = ref.watch(simpleCalibrationRunStateProvider).value;
  if (run == null ||
      info?.sequenceId != run.sequenceId ||
      !(info?.state?.isActive ?? false)) {
    return null;
  }
  return (done: info!.framesCaptured, total: run.total);
}

/// Whether the Plan's own run is going: calibration would have to wait for it.
bool _planRunning(WidgetRef ref) {
  final info = ref.watch(sequenceRunStateProvider).value;
  return (info?.state?.isActive ?? false) &&
      info?.sequenceId == ref.watch(simpleRunProvider).sequenceId;
}

/// What the Calibration mode does on its current tab: the chip's words, the
/// shutter's caption, the [hint] in the middle before the first picture, the
/// action (null: nothing to do, with [whyOff] saying why) and, while the Plan
/// runs, the Queue as the alternative.
typedef SimpleCalibrationJob = ({
  String chip,
  String caption,
  String? hint,
  VoidCallback? run,
  String? whyOff,
  VoidCallback? queue,
});

/// The darks the shutter shoots for a library [cover]: the missing ones, else
/// the old ones again ([refresh]); none when the library covers the plan.
({List<double> exposures, bool refresh}) _darksToShoot(
  ({List<double> missing, List<double> old, bool biasMissing}) cover,
) => cover.missing.isNotEmpty
    ? (exposures: cover.missing, refresh: false)
    : (exposures: cover.old, refresh: cover.old.isNotEmpty);

/// The current tab's job, the same one the shutter and the tab's main button
/// do (round 2 mock, approved 2026-11-12).
SimpleCalibrationJob simpleCalibrationJob(BuildContext context, WidgetRef ref) {
  final l = context.l10n;
  final calibration = ref.read(simpleCalibrationProvider.notifier);
  SimpleCalibrationJob idle(String chip, String why) =>
      (chip: chip, caption: why, hint: null, run: null, whyOff: why, queue: null);
  if (simpleCalibrationProgress(ref) case final p?) {
    return (
      chip: '${p.done} / ${p.total}',
      caption: l.calibrationShutterStop,
      hint: null,
      run: calibration.stop,
      whyOff: null,
      queue: null,
    );
  }
  final camera = ref.watch(cameraStatusProvider).value?.isConnected ?? false;
  switch (ref.watch(simpleCalibrationTabProvider)) {
    case SimpleCalibrationTab.flats:
      final session = simpleLatestCalibrationSession(ref);
      if (session == null) {
        return idle(l.calibrationChipNoLights, l.calibrationNoLightsYet);
      }
      final missing = _noFlats(session).length;
      if (session.matchingFlatsAvailable) {
        return idle(l.calibrationChipReady, l.calibrationNothingMissing);
      }
      if (!camera) {
        return idle(l.calibrationChipMissing(missing), l.calibrationConnectCamera);
      }
      return (
        chip: l.calibrationChipMissing(missing),
        caption: l.calibrationCapShootFlats,
        hint: l.calibrationTapShutterFlats,
        run: () => calibration.shoot(session, (
          flats: true,
          darks: false,
          bias: false,
        )),
        whyOff: null,
        queue: null,
      );
    case SimpleCalibrationTab.darks:
      final need = ref.watch(simpleLibraryNeedProvider);
      final lib = ref.watch(darkLibraryStatusProvider).value;
      if (need == null) {
        return idle(l.calibrationChipNoPlan, l.calibrationLibraryNoPlan);
      }
      if (lib == null) return idle('…', l.calibrationLibraryNoPlan);
      final cover = libraryCover(lib, need, DateTime.now().toUtc());
      final (:exposures, :refresh) = _darksToShoot(cover);
      if (exposures.isEmpty && !cover.biasMissing) {
        return idle(l.calibrationChipReady, l.calibrationNothingMissing);
      }
      final what = [
        if (exposures.isNotEmpty) exposures.map((s) => _secs(l, s)).join(' · '),
        if (cover.biasMissing) l.calibrationBias.toLowerCase(),
      ].join(' + ');
      final chip = cover.missing.isNotEmpty
          ? l.calibrationChipMissing(cover.missing.length)
          : refresh
          ? l.calibrationChipOld(cover.old.length)
          : l.calibrationChipMissing(1);
      if (!camera) return idle(chip, l.calibrationConnectCamera);
      final prompt = l.calibrationLensCapPrompt;
      return (
        chip: chip,
        caption: refresh
            ? l.calibrationCapRefresh(what)
            : l.calibrationCapBuild(what),
        hint: l.calibrationTapShutterDarks,
        run: () => calibration.buildLibrary(
          need,
          exposures,
          bias: cover.biasMissing,
          refresh: refresh,
          lensCapPrompt: prompt,
        ),
        whyOff: null,
        queue: () => calibration.queueLibrary(
          need,
          exposures,
          bias: cover.biasMissing,
          refresh: refresh,
          lensCapPrompt: prompt,
        ),
      );
    case SimpleCalibrationTab.guide:
      final guider = ref.watch(guiderStatusProvider).value;
      if (guider == null || !guider.isConnected) {
        return idle(l.calibrationChipNoGuider, l.calibrationGuideNoGuider);
      }
      final status = ref.watch(guiderCalibrationProvider).value?.status;
      final guideDarks = ref.watch(guideDarksProvider);
      // There, and right for what Ara guides with.
      final darks =
          (status?.darkLibraryExists ?? false) &&
          !(guideDarks.loaded && guideDarks.darks.missing);
      final defects = status?.defectMapExists ?? false;
      if (darks && defects) {
        return idle(l.calibrationChipReady, l.calibrationNothingMissing);
      }
      final chip = l.calibrationChipMissing((darks ? 0 : 1) + (defects ? 0 : 1));
      if (guider.isBusy) return idle(chip, l.calibrationGuideStopFirst);
      final notifier = ref.read(guiderCalibrationProvider.notifier);
      return (
        chip: chip,
        caption: darks
            ? l.calibrationGuideBuildDefects
            : l.calibrationGuideBuildDarks,
        // A build goes on long after its tap.
        hint:
            ref
                .watch(guiderBuildActivityProvider)
                .values
                .any((b) => b.phase == CalibrationBuildPhase.building)
            ? null
            : darks
            ? l.calibrationTapShutterGuideDefects
            : l.calibrationTapShutterGuideDarks,
        run: darks || guideDarks.unsupported
            ? () => _askGuideCover(
                context,
                ref,
                darks ? notifier.buildDefectMap : notifier.buildDarkLibrary,
              )
            : () => _buildGuideDarks(context, ref),
        whyOff: null,
        queue: null,
      );
  }
}

/// The one guide dark build (#2321), in its window: what it takes, the cap, its
/// progress and Stop.
Future<void> _buildGuideDarks(BuildContext context, WidgetRef ref) async {
  await showGuideDarksDialog(context);
  if (context.mounted) await ref.read(guiderCalibrationProvider.notifier).refresh();
}

/// A Guide Camera build shoots darks with the guide scope: covered first.
void _askGuideCover(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function() build,
) {
  final l = context.l10n;
  ref
      .read(simpleMessagesProvider.notifier)
      .show(
        SimpleMessageKind.question,
        l.calibrationGuideCover,
        origin: SimpleStatusOrigin.calibration,
        urgent: true,
        bothLooks: true,
        actions: [
          SimpleMessageAction(l.calibrationNotNow, () {}),
          SimpleMessageAction(l.calibrationGuideCovered, build),
        ],
      );
}

/// Runs [job]. A sequence run goes through the queue (after a running
/// plan's targets), so nothing needs asking first.
void _runJob(BuildContext context, WidgetRef ref, SimpleCalibrationJob job) =>
    job.run?.call();

/// The settings chip: the current tab's state.
String simpleCalibrationSummary(BuildContext context, WidgetRef ref) =>
    simpleCalibrationJob(context, ref).chip;

/// The Calibration mode's shutter: the current tab's job; its red square
/// stops a run. [captioned] false draws no caption under it but makes the
/// job's caption the shutter's tooltip.
class SimpleCalibrationShutter extends ConsumerWidget {
  const SimpleCalibrationShutter({super.key, this.captioned = true});

  final bool captioned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = simpleCalibrationJob(context, ref);
    final running = simpleCalibrationProgress(ref) != null;
    final button = SimpleShutterButton(
      start: true,
      running: running,
      label: job.caption,
      whyOff: job.whyOff,
      onPressed: job.run == null ? null : () => _runJob(context, ref, job),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s4,
      children: [
        // The semantics label already says it; the tooltip is for the eye.
        if (captioned || job.run == null)
          button
        else
          Tooltip(
            message: job.caption,
            excludeFromSemantics: true,
            child: button,
          ),
        // None while idle, so the spacing adds no gap under the button.
        if (captioned && job.run != null)
          const SimpleCalibrationShutterCaption(),
      ],
    );
  }
}

/// What the shutter will do, under it, only when it can: the chip says the
/// state, and a tap on an idle shutter says why in a pill, as the panel does.
class SimpleCalibrationShutterCaption extends ConsumerWidget {
  const SimpleCalibrationShutterCaption({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = simpleCalibrationJob(context, ref);
    if (job.run == null) return const SizedBox.shrink();
    // As wide as the bar's buttons at every text size, so large text wraps the
    // same words to the same lines instead of cutting them.
    return ExcludeSemantics(
      child: SizedBox(
        width: 64 * simpleRailScale(context),
        child: Text(
          job.caption,
          key: const Key('simple-calibration-shutter-caption'),
          textAlign: TextAlign.center,
          style: kSimpleCaption,
        ),
      ),
    );
  }
}

/// The Calibration mode's panel (#1757, round 2): Flats for
/// the night, the camera's Darks & bias library, and the Guide Camera's own.
class SimpleCalibrationPanel extends ConsumerStatefulWidget {
  const SimpleCalibrationPanel({super.key});

  @override
  ConsumerState<SimpleCalibrationPanel> createState() =>
      _SimpleCalibrationPanelState();
}

class _SimpleCalibrationPanelState
    extends ConsumerState<SimpleCalibrationPanel> {
  /// The one frame that the tabs hand to each other, so a screen reader stays
  /// on the tab it pressed and the panel stays where it was scrolled to.
  final _frame = GlobalKey();

  @override
  Widget build(BuildContext context) =>
      switch (ref.watch(simpleCalibrationTabProvider)) {
        SimpleCalibrationTab.flats => _FlatsTab(_frame),
        SimpleCalibrationTab.darks => _DarksTab(_frame),
        SimpleCalibrationTab.guide => _GuideCameraTab(_frame),
      };
}

/// The panel around the current tab: [body] under the tabs. On a phone held
/// sideways, [side] instead, with the tab's buttons in its foot; the tab itself
/// is around both, so what is picked in it stays when the phone turns. [frame]
/// is the same for every tab.
Widget _tabPanel(
  BuildContext context,
  WidgetRef ref, {
  required GlobalKey frame,
  required Widget body,
  required _SideTab Function() side,
}) {
  final l = context.l10n;
  final tab = ref.watch(simpleCalibrationTabProvider);
  final progress = simpleCalibrationProgress(ref);
  final options = [
    (SimpleCalibrationTab.flats, l.calibrationTabFlats, 'flats'),
    (SimpleCalibrationTab.darks, l.calibrationTabDarks, 'darks'),
    (SimpleCalibrationTab.guide, l.calibrationTabGuide, 'guide'),
  ];
  final onTab = ref.read(simpleCalibrationTabProvider.notifier).set;
  if (PhoneLook.sidewaysOf(context)) {
    final (:rows, :groups, :foot) = side();
    // Whatever tab shows: a run is stopped here as on the shutter.
    final buttons = progress == null || tab == SimpleCalibrationTab.guide
        ? foot
        : [
            FilledButton(
              key: _panelStopKey,
              style: phoneFootButton(main: false),
              onPressed: ref.read(simpleCalibrationProvider.notifier).stop,
              child: Text(l.calibrationShutterStop),
            ),
          ];
    return KeyedSubtree(key: frame, child: PanelFrame(
      key: const Key('simple-calibration-panel'),
      lines: [
        PhoneGroup(
          rows: [
            PhonePick(
              keyPrefix: 'simple-calibration-tab',
              group: l.calibrationTabsGroup,
              fill: true,
              options: options,
              selected: tab,
              onPick: onTab,
            ),
            ...rows,
          ],
        ),
        if (progress != null)
          PhoneGroup(
            rows: [
              PhoneCell(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s8,
                  children: [
                    Text(
                      l.calibrationTaking(progress.done, progress.total),
                      style: kPhoneText,
                    ),
                    LinearProgressIndicator(
                      semanticsLabel: l.calibrationTaking(
                        progress.done,
                        progress.total,
                      ),
                      value: progress.total == 0
                          ? null
                          : progress.done / progress.total,
                      // The same bar as the plan's rows: the theme's empty
                      // part is so bright it reads as full.
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(AraRadius.field),
                      color: AraColors.selectionBg,
                      backgroundColor: AraColors.border.withValues(alpha: 0.8),
                    ),
                  ],
                ),
              ),
            ],
          ),
        if (_planRunning(ref))
          PhoneGroup(
            rows: [
              PhoneNote(
                l.calibrationPlanRunningNote,
                color: AraColors.accentInfo,
              ),
            ],
          ),
        ...groups,
        if (buttons.isNotEmpty) PanelFoot(child: PhoneFoot(children: buttons)),
      ],
    ));
  }
  return KeyedSubtree(key: frame, child: PanelFrame(
      key: const Key('simple-calibration-panel'),
          lines: [
            if (progress != null) ...[
              Text(
                l.calibrationTaking(progress.done, progress.total),
                style: kSimpleText,
              ),
              LinearProgressIndicator(
                semanticsLabel: l.calibrationTaking(progress.done, progress.total),
                value: progress.total == 0
                    ? null
                    : progress.done / progress.total,
              ),
            ],
            if (_planRunning(ref))
              Text(
                l.calibrationPlanRunningNote,
                style: kSimpleText.copyWith(color: AraColors.accentInfo),
              ),
            const Divider(),
            SimpleSegments<SimpleCalibrationTab>(
              keyPrefix: 'simple-calibration-tab',
              shrinkToFit: true,
              group: l.calibrationTabsGroup,
              options: options,
              selected: tab,
              onPick: onTab,
            ),
            PhoneLoose(child: body),
          ],
  ));
}

/// A tab on a phone held sideways: [rows] on the tabs' own card, [groups]
/// under it, and the buttons of its foot, the main one last.
typedef _SideTab = ({
  List<Widget> rows,
  List<Widget> groups,
  List<Widget> foot,
});

/// A quiet sentence under a sideways tab's groups: worth a scroll, not the
/// first look.
Widget _sideNote(String text) => PhoneLoose(
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Text(text, style: kSimpleUnit),
  ),
);

/// A sideways group's own buttons side by side, as its last row.
class _SideActions extends StatelessWidget {
  const _SideActions(this.actions);

  /// (key, label, what it does).
  final List<(String, String, VoidCallback?)> actions;

  @override
  Widget build(BuildContext context) => PhoneCell(
    padding: const EdgeInsets.all(AraSpace.s8),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s8,
        children: [
          for (final (id, label, onTap) in actions)
            Expanded(
              child: FilledButton(
                key: Key(id),
                style: phoneFootButton(main: false),
                onPressed: onTap,
                child: Text(label, textAlign: TextAlign.center),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Tonight's filters side by side: how many flats each has, or that it has
/// none, over its name and their day.
class _FlatCells extends StatelessWidget {
  const _FlatCells(this.filters);

  final List<CalibrationFilterSummary> filters;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final across = MediaQuery.textScalerOf(context).scale(1) > 1.3 ? 2 : 3;
    Widget cell(CalibrationFilterSummary f) {
      final has = f.matchingFlatFrames > 0;
      return Semantics(
        key: Key('simple-calibration-flat-${f.filterName}'),
        container: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  has
                      ? l.calibrationFlatsCount(f.matchingFlatFrames)
                      : l.calibrationMissing,
                  maxLines: 1,
                  style: PhoneSheetHeader.titleStyle.copyWith(
                    color: has
                        ? AraColors.accentConnected
                        : AraColors.accentBusy,
                  ),
                ),
              ),
              Text(
                [
                  f.filterName.isEmpty ? '—' : f.filterName,
                  if (f.matchingFlatsNewestUtc case final at? when has)
                    dates.formatShortMonthDay(at.toLocal()),
                ].join(' · '),
                style: kSimpleCaption.copyWith(color: AraColors.textPrimary),
              ),
            ],
          ),
        ),
      );
    }

    return PhoneLines(
      line: true,
      children: [
        for (var i = 0; i < filters.length; i += across)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = i; j < i + across; j++) ...[
                  if (j > i)
                    const VerticalDivider(width: 1, color: AraColors.border),
                  Expanded(
                    child: j < filters.length
                        ? cell(filters[j])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// A section's dim label over its rows (the mock's `.sect`).
Widget _section(String text, {Key? key}) => _Section(text, key: key);

class _Section extends PanelHead {
  const _Section(super.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AraSpace.s8),
    child: Text(text, style: kSimpleCaption),
  );
}

/// [rows] with a hairline between them, as the mock lists its sets.
class _Rows extends StatelessWidget {
  const _Rows(this.rows);

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const Divider(height: 1, color: AraColors.border),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Align(alignment: Alignment.centerLeft, child: rows[i]),
        ),
      ],
    ],
  );
}

/// A set's row: what it is, the line under it and its pill.
Widget _setRow(
  String name,
  String? why, {
  required bool covered,
  String? tag,
  Key? key,
}) => Semantics(
  key: key,
  container: true,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      spacing: AraSpace.s8,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: kSimpleText),
              if (why != null) Text(why, style: _dim),
            ],
          ),
        ),
        SimpleSetTag(covered: covered, label: tag),
      ],
    ),
  ),
);

/// A row with a label and an On / Off pair (DESIGN.md: an on/off is a pair
/// of named segments, never a bare toggle).
Widget _onOffRow(
  AppLocalizations l,
  String label, {
  required String id,
  required bool on,
  required ValueChanged<bool>? onPick,
}) => Row(
  spacing: AraSpace.s8,
  children: [
    Expanded(child: Text(label, style: kSimpleText)),
    PhoneSwitch(
      id: id,
      on: on,
      words: (l.deviceOn, l.deviceOff),
      group: label,
      onChanged: onPick,
    ),
  ],
);

/// A set's Covered or Missing in its state colour, outlined like a pill
/// (mock `design/preview/simple-calibration-mock.html`): the outline, not a
/// fill, so it reads over any frame without competing with the buttons.
class SimpleSetTag extends StatelessWidget {
  const SimpleSetTag({super.key, required this.covered, this.label});

  final bool covered;

  /// Words other than Covered / Missing ("On file", "Old").
  final String? label;

  @override
  Widget build(BuildContext context) {
    final colour = covered ? AraColors.accentConnected : AraColors.accentBusy;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: colour),
        borderRadius: BorderRadius.circular(AraRadius.simplePanel),
      ),
      child: Text(
        label ??
            (covered
                ? context.l10n.calibrationCovered
                : context.l10n.calibrationMissing),
        style: kSimpleCaption.copyWith(color: colour),
      ),
    );
  }
}

/// Calibration actions need the main camera and no calibration run going.
bool _canShoot(WidgetRef ref) =>
    (ref.watch(cameraStatusProvider).value?.isConnected ?? false) &&
    simpleCalibrationProgress(ref) == null;

const _panelStopKey = Key('simple-calibration-panel-stop');

/// Upright, what a tab shows in the place of its main button while a
/// calibration run goes, null while none does: the same Stop as sideways, so a
/// button named Shoot or Build never stops the run (#2465).
Widget? _panelStop(BuildContext context, WidgetRef ref) =>
    simpleCalibrationProgress(ref) == null
    ? null
    : SimpleWindowButton(
        key: _panelStopKey,
        label: context.l10n.calibrationShutterStop,
        onTap: ref.read(simpleCalibrationProvider.notifier).stop,
      );

/// Why the panel's buttons are off, in words (a dimmed button alone tells a
/// screen reader nothing): the camera is not connected.
Widget? _cameraOff(BuildContext context, WidgetRef ref) =>
    (ref.watch(cameraStatusProvider).value?.isConnected ?? false)
    ? null
    : Text(
        context.l10n.calibrationConnectCamera,
        key: const Key('simple-calibration-camera-off'),
        style: _dim,
      );

class _FlatsTab extends ConsumerWidget {
  const _FlatsTab(this.frame);

  final GlobalKey frame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final session = simpleLatestCalibrationSession(ref);
    if (session == null) {
      return _tabPanel(
        context,
        ref,
        frame: frame,
        body: Text(l.calibrationNoLightsYet, style: _dim),
        side: () => (
          rows: [PhoneNote(l.calibrationNoLightsYet)],
          groups: const [],
          foot: const [],
        ),
      );
    }
    final panel = ref.watch(flatPanelProvider).value?.isConnected ?? false;
    final light = ref.watch(simpleFlatLightProvider);
    final missing = _noFlats(session).length;
    final job = simpleCalibrationJob(context, ref);
    final head = ref.watch(simpleCalibrationPickProvider) == null
        ? l.calibrationFlatsForSession(session.targetName)
        : l.calibrationFlatsForNight(
            MaterialLocalizations.of(
              context,
            ).formatShortMonthDay(session.sessionStartUtc.toLocal()),
            session.targetName,
          );
    final lights = [
      (SimpleFlatLight.front, l.calibrationLightFront, 'front'),
      (SimpleFlatLight.sky, l.calibrationLightSky, 'sky'),
    ];
    final onLight = ref.read(simpleFlatLightProvider.notifier).set;
    final sky = light == SimpleFlatLight.sky;
    final lightNote = sky
        ? _skyNote(l, ref)
        : panel
        ? l.calibrationLightPanelNote
        : l.calibrationLightScreenNote;
    final toShoot = missing > 0 && !session.matchingFlatsAvailable;
    final reshoot = _canShoot(ref)
        ? () => ref.read(simpleCalibrationProvider.notifier).shoot(session, (
            flats: true,
            darks: false,
            bias: false,
          ), reshoot: true)
        : null;
    final cameraOff = _cameraOff(context, ref);
    final stop = _panelStop(context, ref);
    return _tabPanel(context, ref, frame: frame, side: () => (
      rows: [
        // What blocks the buttons comes before them.
        if (cameraOff != null)
          PhoneNote(
            l.calibrationConnectCamera,
            key: const Key('simple-calibration-camera-off'),
          ),
        PhonePickRow<SimpleFlatLight>(
          label: l.calibrationLightGroup,
          pick: PhonePick(
            keyPrefix: 'simple-calibration-light',
            group: l.calibrationLightGroup,
            options: lights,
            selected: light,
            onPick: onLight,
          ),
        ),
        // The telescope will move: said under the choice, not after a scroll.
        if (sky) PhoneNote(lightNote),
      ],
      groups: [
        if (session.filtersUsed.isNotEmpty)
          PhoneGroup(
            head: head,
            rows: [
              _FlatCells(session.filtersUsed),
              for (final f in session.filtersUsed)
                if (f.flatsNote case final note?)
                  PhoneNote('${f.filterName} · $note'),
            ],
          ),
        // Clear of the foot, so no half line stands over it at rest.
        const PhoneLoose(child: SizedBox(height: 1)),
        if (!sky) _sideNote(lightNote),
        _sideNote(l.calibrationReshootAllNote),
      ],
      foot: [
        FilledButton(
          key: const Key('simple-calibration-reshoot-flats'),
          style: phoneFootButton(main: false),
          onPressed: reshoot,
          child: Text(l.calibrationReshootAll),
        ),
        if (toShoot)
          FilledButton(
            key: const Key('simple-calibration-shoot-flats'),
            style: phoneFootButton(),
            onPressed: job.run == null ? null : () => _runJob(context, ref, job),
            // How many: the cells above and the chip say it.
            child: Text(l.calibrationCapShootFlats),
          ),
      ],
    ), body: PanelLines(
      lines: [
        _section(head),
        _Rows([
          for (final f in session.filtersUsed)
            _setRow(
              f.filterName.isEmpty ? '—' : f.filterName,
              f.flatsNote ??
                  switch (f.matchingFlatsNewestUtc) {
                    final at? => l.calibrationFlatsFrom(
                      MaterialLocalizations.of(
                        context,
                      ).formatShortMonthDay(at.toLocal()),
                    ),
                    // The Missing pill says it; "No flats" beside it repeats it.
                    null => null,
                  },
              covered: f.matchingFlatFrames > 0,
              key: Key('simple-calibration-flat-${f.filterName}'),
            ),
        ]),
        _section(l.calibrationLightGroup),
        SimpleSegments<SimpleFlatLight>(
          keyPrefix: 'simple-calibration-light',
          group: l.calibrationLightGroup,
          options: lights,
          selected: light,
          onPick: onLight,
        ),
        Text(lightNote, style: _dim),
        if (stop != null)
          stop
        else if (toShoot)
          SimpleWindowButton(
            key: const Key('simple-calibration-shoot-flats'),
            fill: AraColors.selectionBg,
            label: l.calibrationShootMissingFlats(missing),
            onTap: job.run == null ? null : () => _runJob(context, ref, job),
          )
        else ...[
          SimpleWindowButton(
            key: const Key('simple-calibration-reshoot-flats'),
            label: l.calibrationReshootAll,
            onTap: reshoot,
          ),
          Text(l.calibrationReshootAllNote, style: _dim),
        ],
        ?cameraOff,
      ],
    ));
  }
}

/// The camera's library (round 2): darks and bias on file, how old, whether
/// they cover the queued plan, and Build or Refresh. Darks and bias last
/// months and belong to the camera, not the night (user, 2026-11-11).
class _DarksTab extends ConsumerStatefulWidget {
  const _DarksTab(this.frame);

  final GlobalKey frame;

  @override
  ConsumerState<_DarksTab> createState() => _DarksTabState();
}

class _DarksTabState extends ConsumerState<_DarksTab> {
  static const _choices = [30.0, 60.0, 120.0, 180.0, 300.0, 600.0];

  /// The exposures picked by hand; null: what the plan needs.
  Set<double>? _picked;

  /// Bias picked by hand; null: on when the library lacks it (#1790).
  bool? _biasPicked;

  /// The gain and temperature groups opened or closed by hand; the rest
  /// follow the plan (its pair open).
  final _folds = <String, bool>{};

  /// Sideways, what is on file and what to build each open from a row.
  bool _fileOpen = false;
  bool _buildOpen = false;

  String _age(AppLocalizations l, DateTime at) {
    final d = DateTime.now().toUtc().difference(at);
    return d.inDays < 14
        ? l.calibrationAgeDays(d.inDays)
        : d.inDays < 60
        ? l.calibrationAgeWeeks(d.inDays ~/ 7)
        : l.calibrationAgeMonths(d.inDays ~/ 30);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lib = ref.watch(darkLibraryStatusProvider).value;
    final need = ref.watch(simpleLibraryNeedProvider);
    final camera = ref.watch(cameraStatusProvider).value;
    final now = DateTime.now().toUtc();
    final cover = lib == null || need == null
        ? null
        : libraryCover(lib, need, now);
    final job = simpleCalibrationJob(context, ref);
    final darks = lib?.entries ?? const <DarkLibraryEntry>[];
    final bias = lib?.biasEntries ?? const <BiasLibraryEntry>[];
    final planExposures = need?.exposures ?? const <double>[];
    final picked =
        _picked ??
        {
          ...?cover?.missing,
          ...?cover?.old,
          if (cover != null && cover.missing.isEmpty && cover.old.isEmpty)
            ...planExposures,
        };
    final biasOn = _biasPicked ?? cover?.biasMissing ?? true;
    // Nothing picked by hand: the shutter's own job.
    final byHand = _picked != null || _biasPicked != null;
    final canBuild = picked.isNotEmpty || biasOn;
    // Exposures untouched: the shutter's darks, not every chip shown picked;
    // those picked by hand are shot again.
    final work = _picked != null || cover == null
        ? (exposures: picked.toList()..sort(), refresh: _picked != null)
        : _darksToShoot(cover);
    final temp = need?.temperatureC;
    String settings(int? gain, double? t) => [
      if (gain != null) l.calibrationGain(gain),
      if (t != null) '${t.toStringAsFixed(0)} °C',
    ].join(' · ');
    final old = <DarkLibraryEntry>{
      for (final d in darks)
        if (now.difference(d.capturedUtc) > kSimpleLibraryOldAfter) d,
    };
    String pair(int? gain, double? t) =>
        '${gain ?? ''}-${t?.toStringAsFixed(0) ?? ''}';
    // Longest exposure first in each group, as the list was.
    final groups = <String, List<DarkLibraryEntry>>{};
    for (final d in [...darks]
      ..sort((a, b) => b.exposureSeconds.compareTo(a.exposureSeconds))) {
      (groups[pair(d.gain, d.temperatureC)] ??= []).add(d);
    }
    final needed = need == null ? null : pair(need.gain, temp);
    bool isOpen(String id) => _folds[id] ?? id == needed;
    Widget darkRow(String id, DarkLibraryEntry d, {required bool withSettings}) =>
        _setRow(
          [
            _secs(l, d.exposureSeconds),
            if (withSettings) settings(d.gain, d.temperatureC),
          ].where((s) => s.isNotEmpty).join(' · '),
          [
            l.calibrationLibraryAge(_age(l, d.capturedUtc), d.frameCount),
            if (d.camera == null) l.calibrationLibraryNoCamera,
          ].join(' · '),
          covered: !old.contains(d),
          tag: old.contains(d) ? l.calibrationOld : l.calibrationOnFileTag,
          key: Key('simple-calibration-dark-$id-${d.exposureSeconds.round()}'),
        );
    final (String head, String? detail, bool? ok) = switch (cover) {
      null => (l.calibrationLibraryNoPlan, null, null),
      _ when darks.isEmpty && bias.isEmpty => (
        l.calibrationLibraryEmpty,
        l.calibrationLibraryEmptyNote,
        false,
      ),
      (missing: final m, old: _, biasMissing: final b) when m.isNotEmpty || b =>
        (
          l.calibrationLibraryNeeds(
            [
              if (m.isNotEmpty) m.map((s) => _secs(l, s)).join(' · '),
              if (b) l.calibrationBias.toLowerCase(),
            ].join(' + '),
          ),
          settings(need!.gain, temp),
          false,
        ),
      (missing: _, old: final o, biasMissing: _) when o.isNotEmpty => (
        l.calibrationLibraryOld(o.map((s) => _secs(l, s)).join(' · ')),
        l.calibrationLibraryOldNote,
        false,
      ),
      _ => (
        l.calibrationLibraryCovers,
        '${planExposures.map((s) => _secs(l, s)).join(' · ')} · ${settings(need!.gain, temp)}',
        true,
      ),
    };
    // Picked: Plan's solid blue with white words.
    Widget chip(
      Key key,
      String label,
      bool on,
      ValueChanged<bool> onSelected,
    ) => FilterChip(
      key: key,
      label: Text(
        label,
        style: kSimpleText.copyWith(
          color: on ? AraColors.selectionFg : AraColors.textPrimary,
        ),
      ),
      selected: on,
      showCheckmark: false,
      selectedColor: AraColors.selectionBg,
      onSelected: onSelected,
    );
    final owner = l.calibrationLibraryCamera(
      lib?.camera ?? camera?.name ?? l.calibrationTabDarks,
    );
    final headColour = switch (ok) {
      null => AraColors.textSecondary,
      true => AraColors.accentConnected,
      false => AraColors.accentBusy,
    };
    final buildLabel = !byHand ? job.caption : l.calibrationBuildPicked;
    final onBuild = need == null || !_canShoot(ref) || !canBuild
        ? null
        : !byHand
        ? (job.run == null ? null : () => _runJob(context, ref, job))
        : () => ref
              .read(simpleCalibrationProvider.notifier)
              .buildLibrary(
                need,
                work.exposures,
                bias: biasOn,
                refresh: work.refresh,
                lensCapPrompt: l.calibrationLensCapPrompt,
              );
    final onQueue = need == null || !canBuild
        ? null
        : () => ref
              .read(simpleCalibrationProvider.notifier)
              .queueLibrary(
                need,
                work.exposures,
                bias: biasOn,
                refresh: work.refresh,
                lensCapPrompt: l.calibrationLensCapPrompt,
              );
    // One row per gain and temperature (a plan uses one pair), its
    // darks under it once opened; a pair with one dark stays a row.
    final darkRows = [
      for (final MapEntry(key: id, value: sets) in groups.entries)
        if (sets.length == 1)
          darkRow(id, sets.single, withSettings: true)
        else ...[
          InkWell(
            key: Key('simple-calibration-darks-group-$id'),
            onTap: () => setState(() => _folds[id] = !isOpen(id)),
            child: Semantics(
              expanded: isOpen(id),
              child: Row(
                spacing: AraSpace.s8,
                children: [
                  AnimatedRotation(
                    turns: isOpen(id) ? 0.25 : 0,
                    duration: reduceMotionOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    child: const Icon(
                      Icons.chevron_right,
                      color: AraColors.textSecondary,
                    ),
                  ),
                  Expanded(
                    child: _setRow(
                      settings(sets.first.gain, sets.first.temperatureC),
                      [
                        l.calibrationDarkGroupCount(sets.length),
                        '${_secs(l, sets.last.exposureSeconds)}–${_secs(l, sets.first.exposureSeconds)}',
                        _age(l, sets.map((d) => d.capturedUtc).reduce((a, b) => a.isAfter(b) ? a : b)),
                      ].join(' · '),
                      covered: !sets.any(old.contains),
                      tag: sets.any(old.contains)
                          ? l.calibrationOld
                          : l.calibrationOnFileTag,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isOpen(id))
            for (final d in sets)
              Padding(
                padding: const EdgeInsets.only(left: 32),
                child: darkRow(id, d, withSettings: false),
              ),
        ],
    ];
    final biasRows = [
      for (final b in bias)
        _setRow(
          [
            if (b.gain != null) l.calibrationGain(b.gain!),
            if (b.offset != null) l.calibrationOffset(b.offset!),
            '${b.bin}×${b.bin}',
          ].join(' · '),
          [
            l.calibrationLibraryAge(_age(l, b.capturedUtc), b.frameCount),
            if (b.camera == null) l.calibrationLibraryNoCamera,
          ].join(' · '),
          covered: true,
          tag: l.calibrationOnFileTag,
        ),
    ];
    final chips = Wrap(
      spacing: AraSpace.s8,
      runSpacing: AraSpace.s8,
      children: [
        for (final s in {..._choices, ...planExposures}.toList()..sort())
          chip(
            Key('simple-calibration-exposure-${s.round()}'),
            _secs(l, s),
            picked.contains(s),
            (on) => setState(
              () => _picked = on ? {...picked, s} : ({...picked}..remove(s)),
            ),
          ),
        // Bias is shot again on request, even with some on file.
        chip(
          const Key('simple-calibration-bias'),
          l.calibrationBias,
          biasOn,
          (on) => setState(() => _biasPicked = on),
        ),
      ],
    );
    // With nothing picked by hand the Build button's label already says
    // "Connect the camera first."; saying it again would be read twice.
    final cameraOff = byHand || job.caption != l.calibrationConnectCamera
        ? _cameraOff(context, ref)
        : null;
    return _tabPanel(context, ref, frame: widget.frame, side: () => (
      rows: const [],
      groups: [
        PhoneGroup(
          rows: [
            if (need != null && cameraOff != null)
              PhoneNote(
                l.calibrationConnectCamera,
                key: const Key('simple-calibration-camera-off'),
              ),
            PhoneCell(
              key: const Key('simple-calibration-library-cover'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    head,
                    style: kPhoneText.copyWith(
                      fontWeight: FontWeight.w600,
                      color: headColour,
                    ),
                  ),
                  if (detail != null) Text(detail, style: kSimpleUnit),
                ],
              ),
            ),
            if (darks.isNotEmpty || bias.isNotEmpty)
              _SideFold(
                id: 'simple-calibration-on-file',
                label: l.calibrationOnFileTag,
                value:
                    '${l.calibrationDarks} ${darks.length} · '
                    '${l.calibrationBias} ${bias.length}',
                open: _fileOpen,
                onTap: () => setState(() => _fileOpen = !_fileOpen),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      owner,
                      key: const Key('simple-calibration-library-camera'),
                      style: kSimpleUnit,
                    ),
                    _Rows([
                      ...darkRows,
                      for (final row in biasRows)
                        Row(
                          spacing: AraSpace.s12,
                          children: [
                            Text(l.calibrationBias, style: kSimpleText),
                            Expanded(child: row),
                          ],
                        ),
                    ]),
                  ],
                ),
              ),
            if (need != null)
              _SideFold(
                id: 'simple-calibration-build',
                label: l.calibrationLibraryBuildSection,
                value: [
                  ...(picked.toList()..sort()).map((s) => _secs(l, s)),
                  if (biasOn) l.calibrationBias,
                ].join(' · '),
                open: _buildOpen,
                onTap: () => setState(() => _buildOpen = !_buildOpen),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AraSpace.s8,
                  children: [
                    chips,
                    Text(
                      l.calibrationLibraryNote(settings(need.gain, temp)),
                      style: kSimpleUnit,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
      foot: [
        if (need != null) ...[
          FilledButton(
            key: const Key('simple-calibration-queue-library'),
            style: phoneFootButton(main: false),
            onPressed: onQueue,
            child: Text(l.calibrationAddToQueue),
          ),
          FilledButton(
            key: const Key('simple-calibration-build-library'),
            style: phoneFootButton(),
            onPressed: onBuild,
            child: Text(buildLabel, textAlign: TextAlign.center),
          ),
        ],
      ],
    ), body: PanelLines(
      lines: [
        _section(
          owner,
          key: const Key('simple-calibration-library-camera'),
        ),
        Container(
          key: const Key('simple-calibration-library-cover'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: AraColors.border),
            borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                head,
                style: kSimpleText.copyWith(
                  fontWeight: FontWeight.w600,
                  color: headColour,
                ),
              ),
              if (detail != null) Text(detail, style: _dim),
            ],
          ),
        ),
        _section(l.calibrationDarks),
        if (darks.isEmpty)
          Text(l.calibrationLibraryNone, style: _dim)
        else
          _Rows(darkRows),
        _section(l.calibrationBias),
        if (bias.isEmpty)
          Text(l.calibrationLibraryNone, style: _dim)
        else
          _Rows(biasRows),
        if (need != null) ...[
          _section(l.calibrationLibraryBuildSection),
          chips,
          Text(
            l.calibrationLibraryNote(settings(need.gain, temp)),
            style: _dim,
          ),
          Row(
            spacing: AraSpace.s8,
            children: [
              Expanded(
                child:
                    _panelStop(context, ref) ??
                    SimpleWindowButton(
                      key: const Key('simple-calibration-build-library'),
                      fill: AraColors.selectionBg,
                      label: buildLabel,
                      onTap: onBuild,
                    ),
              ),
              Expanded(
                child: SimpleWindowButton(
                  key: const Key('simple-calibration-queue-library'),
                  label: l.calibrationAddToQueue,
                  onTap: onQueue,
                ),
              ),
            ],
          ),
          ?cameraOff,
        ],
      ],
    ));
  }
}

/// A row of a sideways tab that opens [child] under it.
class _SideFold extends StatelessWidget {
  const _SideFold({
    required this.id,
    required this.label,
    required this.value,
    required this.open,
    required this.onTap,
    required this.child,
  });

  final String id;
  final String label;
  final String value;
  final bool open;

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          key: Key(id),
          onTap: onTap,
          child: Row(
            children: [
              Expanded(
                child: PhoneRow(label: label, value: value),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: phoneFoldIcon(open),
              ),
            ],
          ),
        ),
      ),
      if (open)
        PhoneReveal(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: child,
          ),
        ),
    ],
  );
}

/// The Guider's own calibration: its dark library and bad-pixel map, laid
/// out as the mock's Guide Camera tab.
class _GuideCameraTab extends ConsumerStatefulWidget {
  const _GuideCameraTab(this.frame);

  final GlobalKey frame;

  @override
  ConsumerState<_GuideCameraTab> createState() => _GuideCameraTabState();
}

class _GuideCameraTabState extends ConsumerState<_GuideCameraTab> {
  /// The set whose Delete is being asked about ('darks' or 'defects').
  String? _deleteAsk;

  @override
  void initState() {
    super.initState();
    // The status is read once per rig: read it again each time the tab
    // opens, so an old failure doesn't stay up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(guiderCalibrationProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    // A Guider back from a restart: its files read again.
    ref.listen(
      guiderStatusProvider.select((s) => s.value?.isConnected ?? false),
      (was, now) {
        if (now && was == false) {
          ref.read(guiderCalibrationProvider.notifier).refresh();
        }
      },
    );
    final guider = ref.watch(guiderStatusProvider).value;
    if (guider == null || !guider.isConnected) {
      return _tabPanel(
        context,
        ref,
        frame: widget.frame,
        body: Text(l.calibrationGuideNoGuider, style: _dim),
        side: () => (
          rows: [PhoneNote(l.calibrationGuideNoGuider)],
          groups: const [],
          foot: const [],
        ),
      );
    }
    final cal = ref.watch(guiderCalibrationProvider);
    final status = cal.value?.status;
    final notifier = ref.read(guiderCalibrationProvider.notifier);
    final busy = cal.isLoading;
    final guiding = guider.isBusy;
    // No status (still reading, a failed read, or the rig can't reach the
    // Guider, as during its restart) is unknown, never "Not built".
    final unknown = status == null;
    final darks = status?.darkLibraryExists ?? false;
    final defects = status?.defectMapExists ?? false;
    final min = status?.darkMinExposureSecondsLoaded,
        max = status?.darkMaxExposureSecondsLoaded;
    // The guider reports 9999 / -9999 with nothing loaded.
    final ranged = min != null && max != null && min <= max;
    final covers = ranged
        ? l.calibrationGuideCovers(_secs(l, min), _secs(l, max))
        : l.calibrationGuideReady;
    final range = ranged ? '${_secs(l, min)}–${_secs(l, max)}' : null;
    // Building covers the guide scope and shoots with it: never under guiding.
    VoidCallback? build(Future<void> Function() action) => busy || guiding || unknown
        ? null
        : () => _askGuideCover(context, ref, action);
    final guideDarks = ref.watch(guideDarksProvider);
    // Open while it builds: its progress and Stop are there.
    final buildDarks = guideDarks.unsupported
        ? build(notifier.buildDarkLibrary)
        : guideDarks.darks.isRunning || !(busy || guiding || unknown)
        ? () => _buildGuideDarks(context, ref)
        : null;
    // What Ara's record says of them: binnings, exposures and date, and what
    // is wrong with them.
    final record = guideDarks.loaded && !guideDarks.unsupported && (darks || guideDarks.darks.missing)
        ? const GuideDarksLine(offerBuild: false)
        : null;
    // A rebuild takes minutes of frames with the scope covered: Delete asks
    // first, in the block (no popups in Simple Mode).
    Widget deleteAsk(String id, bool darksFile) => InlineConfirm(
      id: 'simple-calibration-guide-delete-$id-ask',
      title: darksFile ? l.calibrationGuideDeleteDarksTitle : l.calibrationGuideDeleteDefectsTitle,
      body: Text(l.calibrationGuideDeleteBody),
      confirmLabel: l.calibrationGuideDelete,
      cancelLabel: l.planCancel,
      deletes: true,
      style: kSimpleText,
      onConfirm: () {
        setState(() => _deleteAsk = null);
        notifier.deleteCalibrationFiles(darks: darksFile, defectmap: !darksFile);
      },
      onCancel: () => setState(() => _deleteAsk = null),
    );
    Widget pair(String id, String rebuild, VoidCallback? onBuild, {required bool exists, required bool darksFile}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AraSpace.s8,
          children: [
            Row(
              spacing: AraSpace.s8,
              children: [
                Expanded(
                  child: SimpleWindowButton(
                    key: Key('simple-calibration-guide-build-$id'),
                    label: rebuild,
                    onTap: onBuild,
                  ),
                ),
                if (exists)
                  Expanded(
                    child: SimpleWindowButton(
                      key: Key('simple-calibration-guide-delete-$id'),
                      label: l.calibrationGuideDelete,
                      onTap: busy ? null : () => setState(() => _deleteAsk = id),
                    ),
                  ),
              ],
            ),
            if (exists && _deleteAsk == id) deleteAsk(id, darksFile),
          ],
        );
    // Sideways: each set on one card, its switch beside its name.
    Widget sideSet({
      required String id,
      required String name,
      required String state,
      required bool exists,
      required bool loaded,
      required ValueChanged<bool> onUse,
      required String buildLabel,
      required VoidCallback? onBuild,
      required bool darksFile,
      Widget? record,
    }) => PhoneGroup(
      rows: [
        PhoneCell(
          key: Key('simple-calibration-guide-$id'),
          padding: EdgeInsets.fromLTRB(14, exists ? 0 : 6, 6, exists ? 0 : 6),
          child: Row(
            spacing: AraSpace.s12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: kPhoneText),
                    Text(
                      exists ? '${l.calibrationGuideUse}$state' : state,
                      style: kSimpleUnit,
                    ),
                  ],
                ),
              ),
              if (exists)
                PhoneSwitch(
                  id: 'simple-calibration-guide-$id-use',
                  on: loaded,
                  words: (l.deviceOn, l.deviceOff),
                  group: '$name, ${l.calibrationGuideUse}',
                  onChanged: busy ? null : onUse,
                ),
            ],
          ),
        ),
        if (record != null)
          PhoneCell(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: record,
          ),
        _SideActions([
          (
            'simple-calibration-guide-build-$id',
            exists ? l.calibrationGuideRebuild : buildLabel,
            onBuild,
          ),
          if (exists)
            (
              'simple-calibration-guide-delete-$id',
              l.calibrationGuideDelete,
              busy ? null : () => setState(() => _deleteAsk = id),
            ),
        ]),
        if (exists && _deleteAsk == id)
          PhoneReveal(
            child: PhoneCell(
              padding: const EdgeInsets.all(AraSpace.s8),
              child: deleteAsk(id, darksFile),
            ),
          ),
      ],
    );
    final note = guiding ? l.calibrationGuideStopFirst : l.calibrationGuideCoverNote;
    final failure = cal.hasError
        ? friendlyError(l, cal.error!, action: l.calibrationActionGuide)
        : null;
    return _tabPanel(context, ref, frame: widget.frame, side: () => (
      rows: [
        if (unknown && busy) PhoneNote(l.calibrationGuideChecking),
        if (failure != null) PhoneNote(failure, color: AraColors.errorText),
        if (guiding) PhoneNote(note, color: AraColors.accentBusy),
      ],
      groups: [
        if (unknown && !busy)
          PhoneGroup(
            rows: [
              PhoneCell(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l.calibrationGuideUnread,
                      style: kPhoneText.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AraColors.accentBusy,
                      ),
                    ),
                    Text(l.calibrationGuideUnreadNote, style: kSimpleUnit),
                  ],
                ),
              ),
              _SideActions([
                (
                  'simple-calibration-guide-retry',
                  l.calibrationGuideRetry,
                  notifier.refresh,
                ),
              ]),
            ],
          ),
        sideSet(
          id: 'darks',
          name: l.calibrationGuideDarks,
          state: darks
              ? (range == null ? '' : ' · $range')
              : unknown
              ? '—'
              : l.calibrationGuideNotBuilt,
          exists: darks,
          loaded: status?.darkLibraryLoaded ?? false,
          onUse: notifier.setDarkLibraryEnabled,
          buildLabel: l.calibrationGuideBuildDarks,
          onBuild: buildDarks,
          record: record,
          darksFile: true,
        ),
        sideSet(
          id: 'defects',
          name: l.calibrationGuideDefect,
          state: defects
              ? ''
              : unknown
              ? '—'
              : l.calibrationGuideNotBuilt,
          exists: defects,
          loaded: status?.defectMapLoaded ?? false,
          onUse: notifier.setDefectMapEnabled,
          buildLabel: l.calibrationGuideBuildDefects,
          onBuild: build(notifier.buildDefectMap),
          darksFile: false,
        ),
        if (!guiding) _sideNote(note),
      ],
      foot: const [],
    ), body: PanelLines(
      lines: [
        if (unknown && busy)
          Text(l.calibrationGuideChecking, style: _dim)
        else if (unknown)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              border: Border.all(color: AraColors.border),
              borderRadius: BorderRadius.circular(AraRadius.simplePanel),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AraSpace.s8,
              children: [
                Text(
                  l.calibrationGuideUnread,
                  style: kSimpleText.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AraColors.accentBusy,
                  ),
                ),
                Text(l.calibrationGuideUnreadNote, style: _dim),
                SimpleWindowButton(
                  key: const Key('simple-calibration-guide-retry'),
                  label: l.calibrationGuideRetry,
                  onTap: notifier.refresh,
                ),
              ],
            ),
          ),
        _section(l.calibrationGuideDarks),
        _Rows([
          _setRow(
            darks ? covers : unknown ? '—' : l.calibrationGuideNotBuilt,
            null,
            covered: darks,
            tag: darks ? l.calibrationOnFileTag : null,
            key: const Key('simple-calibration-guide-darks'),
          ),
          if (darks)
            _onOffRow(
              l,
              l.calibrationGuideUse,
              id: 'simple-calibration-guide-darks-use',
              on: status!.darkLibraryLoaded,
              onPick: busy ? null : notifier.setDarkLibraryEnabled,
            ),
        ]),
        ?record,
        pair(
          'darks',
          darks ? l.calibrationGuideRebuild : l.calibrationGuideBuildDarks,
          buildDarks,
          exists: darks,
          darksFile: true,
        ),
        _section(l.calibrationGuideDefect),
        _Rows([
          _setRow(
            defects
                ? l.calibrationGuideReady
                : unknown
                ? '—'
                : l.calibrationGuideNotBuilt,
            null,
            covered: defects,
            tag: defects ? l.calibrationOnFileTag : null,
            key: const Key('simple-calibration-guide-defects'),
          ),
          if (defects)
            _onOffRow(
              l,
              l.calibrationGuideUse,
              id: 'simple-calibration-guide-defects-use',
              on: status!.defectMapLoaded,
              onPick: busy ? null : notifier.setDefectMapEnabled,
            ),
        ]),
        pair(
          'defects',
          defects ? l.calibrationGuideRebuild : l.calibrationGuideBuildDefects,
          build(notifier.buildDefectMap),
          exists: defects,
          darksFile: false,
        ),
        Text(
          note,
          style: guiding
              ? kSimpleText.copyWith(color: AraColors.accentBusy)
              : _dim,
        ),
        if (failure != null)
          Text(
            failure,
            style: kSimpleText.copyWith(color: AraColors.errorText),
          ),
      ],
    ));
  }
}
