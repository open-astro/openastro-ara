import 'dart:async';

import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sequence/imaging_run_body.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/equipment/rotator_state.dart';
import '../../state/planning/sky_model_calibration_state.dart';
import '../../state/sequencer/create_imaging_run.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/sequencer/rig_capabilities_state.dart' show guiderConfigured;
import '../../state/settings/phd2_settings_state.dart';
import '../../state/settings/filter_set_state.dart';
import '../../state/setup/setup_readiness.dart';
import '../../state/imaging/exposure_state.dart';
import '../../state/simple_live_stack_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/app_locale_state.dart';
import '../../state/simple_mode_state.dart';
import '../../state/simple_run_state.dart';
import '../../state/plate_solve/plate_solve_api_state.dart';
import '../../util/coord_parse.dart' show looksLikeCoordinates;
import '../../util/friendly_error.dart';
import '../../util/tonight_sky_local.dart' show oneRowPerTarget;
export '../../state/simple_run_state.dart';
import '../../state/settings/imaging_defaults_state.dart';
import '../../state/settings/settings_nav.dart';
import '../../state/settings/site_settings_state.dart';
import '../../services/dso_catalog_service.dart'
    show
        DsoSuggestion,
        PlanningDso,
        bestCatalogDesignation,
        designationKey,
        designationWithName,
        isCatalogDesignation,
        objectTitle,
        searchSuggestions,
        suggestionDesignation,
        suggestionTitle;
import '../../state/album/album_art.dart';
import '../../state/album/album_matching.dart' show skyPickArt;
import '../../state/sky_atlas/dso_catalog_state.dart'
    show bundledCatalogProvider;
import '../../services/tonight_sky_api.dart';
import '../../state/sky_atlas/custom_targets_state.dart';
import '../../state/sky_atlas/plan_framing_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/sky_atlas_state.dart'
    show planetariumCommandProvider;
import '../../state/sky_atlas/tonight_sky_state.dart';
import '../../widgets/sky_atlas/rotation_assist_panel.dart';
import '../../widgets/sky_atlas/target_coordinates_form.dart';
import '../../widgets/sky_atlas/target_preview.dart'
    show SurveyThumb, surveyPicture;
import '../../state/simple_recent_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../l10n/l10n.dart';
import 'phone_sheet.dart';
import 'sideways_rows.dart' show SideRevealed, WholeWords;
import 'simple_live_stack_row.dart';
import 'simple_night_plan.dart';
import 'simple_plan_sideways.dart';
import '../../util/sky_tonight.dart'
    show altitudeDegAt, hoursAboveInSpan, kRankMinAltDeg,
        maxAltitudeDeg, restOfNightSpan;
import '../../widgets/settings/section_load_state.dart';
import '../../widgets/platform_context_menu.dart';
import '../../widgets/sequencer/target_plan_dialog.dart'
    show suggestedSubSeconds;
import '../../widgets/emergency_stop_button.dart' show EmergencyStopHold;
import '../../widgets/sequencer/run_completion_sheet.dart'
    show runFramesPerFilter;
import '../../state/simple_preflight_state.dart';
import 'simple_calibration.dart' show SimpleNightCalibration;
import 'simple_device_windows.dart' show SimpleGainSlider;
import 'simple_preview_panel.dart'
    show
        SimpleCountField,
        SimplePresetTile,
        SimpleWheelKeys,
        exposurePresets,
        formatExposure,
        simpleSayWhy,
        kSimpleText;
import 'simple_shell.dart'
    show
        simpleArtCredit,
        SimplePanel,
        SimpleSegments,
        simpleFrost,
        kSimpleGoStyle,
        kSimpleRailWidth,
        simpleRailScale;
import '../../widgets/adaptive_controls.dart';

/// The plan's one-line hint: the suggested sub length of every row that
/// differs from it, rows sharing a length together ("L 120 s · GB 180 s",
/// "Ha/OIII 300 s"); null when every row already matches. Pure —
/// unit-tested.
String? simpleRunSuggestion(
  List<FilterPlanStep> steps,
  List<double> suggested,
) {
  final byLength = <double, List<String>>{};
  for (var i = 0; i < steps.length; i++) {
    if (suggested[i] == steps[i].exposureSeconds) continue;
    (byLength[suggested[i]] ??= []).add(steps[i].filterName);
  }
  if (byLength.isEmpty) return null;
  String len(double s) =>
      formatExposure(Duration(milliseconds: (s * 1000).round()));
  return byLength.entries
      .map((e) {
        final names = e.value.where((n) => n.isNotEmpty).toList();
        final joined = names.join(names.every((n) => n.length == 1) ? '' : '/');
        return joined.isEmpty ? len(e.key) : '$joined ${len(e.key)}';
      })
      .join(' · ');
}

/// "6 h 20 min", "45 min". Pure — unit-tested.
String simpleRunDuration(double seconds) {
  final min = (seconds / 60).round();
  return min >= 60 ? '${min ~/ 60} h ${min % 60} min' : '$min min';
}

/// The rail chip in Plan: the plan's total imaging time, the created plan's
/// once there is one, else the sheet's rows; hours over minutes, as P.A.'s
/// chip takes two lines in 60 px. Pure — unit-tested.
String simpleRunChip(SimpleRun run, List<FilterPlanStep> rows) =>
    simpleRunDuration(
      (run.steps.isEmpty ? rows : run.steps).fold(
        0.0,
        (t, s) => t + s.exposureSeconds * s.frameCount,
      ),
    ).replaceFirst(' h ', ' h\n');

/// [simpleRunDuration] without minutes that are none: "3 h". Pure —
/// unit-tested.
String simpleRunShort(double seconds) =>
    simpleRunDuration(seconds).replaceFirst(RegExp(r' h 0 min$'), ' h');

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Where the selection stands, in words: "62° up · max 74°", "Below your
/// horizon · rises 22:40", "Never rises here". Pure — unit-tested.
String simpleTargetStatus(PlanetariumSelection s, AppLocalizations l) {
  if (s.neverRises) return l.planNeverRises;
  if (s.belowHorizon) {
    final rise = s.rise;
    return rise == null
        ? l.planBelowHorizon
        : l.planBelowHorizonRises(_hhmm(rise));
  }
  return l.planAltitudeUpMax((s.altDeg ?? 0).round(), s.maxAltDeg.round());
}

/// A suggestion's second line: its type, then its altitude now or when it
/// rises. Pure — unit-tested.
String simpleSuggestionLine(AppLocalizations l, TonightSkyObject o) {
  final rise = o.windowStartUtc?.toLocal();
  final where = o.altitudeDeg > 0
      ? l.planAltitudeUp(o.altitudeDeg.round())
      : rise == null
      ? l.planBelowTheHorizon
      : l.planRisesAt(_hhmm(rise));
  return [if (o.type.isNotEmpty) o.type, where].join(' · ');
}

/// [all] with [first] in front: the designation the object was picked by, so
/// the plan header names what the row or Card showed. [all] when null.
List<String> _pickedFirst(String? first, List<String> all) => first == null
    ? all
    : [first, ...all.where((d) => designationKey(d) != designationKey(first))];

/// A suggestion as the planetarium's selection, so the plan takes it as if
/// tapped in the sky; [designation] as in [simpleSelectionOfDso]. Pure —
/// unit-tested.
// shortcut: the ranker's position is J2000 and stands in for JNOW too; only
// the plan (J2000) reads it, the planetarium isn't pointed at it.
PlanetariumSelection simpleSelectionOf(
  TonightSkyObject o, {
  String? designation,
}) => PlanetariumSelection(
  name: o.name,
  kind: o.type,
  raHours: o.raDeg / 15,
  decDeg: o.decDeg,
  raJ2000Hours: o.raDeg / 15,
  decJ2000Deg: o.decDeg,
  altDeg: o.altitudeDeg,
  maxAltDeg: o.maxAltitudeDeg,
  rise: o.windowStartUtc?.toLocal(),
  designations: _pickedFirst(
    designation ?? bestCatalogDesignation([o.id, ...o.aliases]),
    [o.id, ...o.aliases],
  ),
);

/// A picked catalog object as the selection, at the site and time now;
/// [designation] as in [simpleSelectionOfDso]. [typed]: [d] is at a position
/// somebody typed, so no ranked object of the same name takes its place.
PlanetariumSelection simplePickDso(
  WidgetRef ref,
  PlanningDso d, {
  String? designation,
  bool typed = false,
}) {
  // A site not loaded reads as the unset 0, 0 (ADR 0015: no client default).
  final site = ref.read(siteSettingsProvider).value;
  final unset =
      site == null || (site.latitudeDeg == 0 && site.longitudeDeg == 0);
  return simpleSelectionOfDso(
    d,
    typed ? const [] : ref.read(tonightSkyProvider).value ?? const [],
    latitudeDeg: site?.latitudeDeg ?? 0,
    // 0, 0 is the unset site (as tonight_sky_state reads it): no altitude from a made-up position.
    longitudeDeg: unset ? null : site.longitudeDeg,
    utc: ref.read(clockProvider)().toUtc(),
    designation: designation,
  );
}

/// A Recent target as a pick: at its own saved position, with the catalog
/// [row]'s type and other names when that position is the row's (a typed
/// target may carry an object's name a degree or more away). The flag: the
/// position is not the row's own. Pure — unit-tested.
(PlanningDso, bool) simpleRecentPick(RecentTarget r, PlanningDso? row) {
  double? off;
  if (row != null) {
    final dRa = ((row.raDeg - r.raDeg + 540) % 360 - 180).abs();
    off = math.max(
      dRa * math.cos(r.decDeg * math.pi / 180),
      (row.decDeg - r.decDeg).abs(),
    );
    if (off <= 1 / 60) return (row, false);
  }
  final near = off != null && off < 1;
  return (
    PlanningDso(
      id: near ? row!.id : r.name,
      name: near ? row!.name : r.name,
      type: near ? row!.type : '',
      magnitude: near ? row!.magnitude : null,
      raDeg: r.raDeg,
      decDeg: r.decDeg,
      aliases: near ? row!.aliases : const [],
    ),
    row != null,
  );
}

/// A catalog object (a Sky Album card) as the selection: the ranker's row
/// when it lists the object under any designation, so altitude and rise come
/// with it; else the catalog position, with the altitude computed when
/// [longitudeDeg] and [utc] are given and the transit altitude from
/// [latitudeDeg]. [designation], the one it was picked by (a search row's or
/// a Card's), leads its designations. Pure — unit-tested.
PlanetariumSelection simpleSelectionOfDso(
  PlanningDso d,
  List<TonightSkyObject> ranked, {
  required double latitudeDeg,
  double? longitudeDeg,
  DateTime? utc,
  String? designation,
}) {
  final keys = {for (final n in [d.id, ...d.aliases]) designationKey(n)};
  final row = ranked
      .where(
        (o) => [o.id, ...o.aliases].any((n) => keys.contains(designationKey(n))),
      )
      .firstOrNull;
  if (row != null) return simpleSelectionOf(row, designation: designation);
  return PlanetariumSelection(
    name: d.name,
    kind: d.type,
    raHours: d.raDeg / 15,
    decDeg: d.decDeg,
    raJ2000Hours: d.raDeg / 15,
    decJ2000Deg: d.decDeg,
    altDeg: longitudeDeg == null || utc == null
        ? null
        : altitudeDegAt(
            d.raDeg,
            d.decDeg,
            latitudeDeg: latitudeDeg,
            longitudeDeg: longitudeDeg,
            utc: utc,
          ),
    maxAltDeg: maxAltitudeDeg(d.decDeg, latitudeDeg),
    designations: _pickedFirst(designation, [d.id, ...d.aliases]),
  );
}

/// A paused plan's colour (DESIGN.md status rule): paused by Ara (a star
/// lost, safety, a flip) is on its way back, blue; paused waiting for the
/// user needs a look, amber.
Color simplePausedColour(WidgetRef ref) =>
    ref.watch(
      sequenceRunStateProvider.select(
        (s) => s.value?.state == SequenceRunState.pausedAwaitingUser,
      ),
    )
    ? AraColors.accentBusy
    : AraColors.accentInfo;

/// The row the run is on (the first not yet full), by the plan order.
int _current(List<FilterPlanStep> steps, List<int> done) {
  for (var i = 0; i < steps.length; i++) {
    if (done[i] < steps[i].frameCount) return i;
  }
  return steps.length - 1;
}

String _sub(FilterPlanStep s) {
  final len = formatExposure(
    Duration(milliseconds: (s.exposureSeconds * 1000).round()),
  );
  return s.filterName.isEmpty ? len : '${s.filterName} · $len';
}

/// The plan squares in every Screen's bottom-right corner (the shell places
/// them, #1789), for the queue's whole life, right to left in queue order:
/// each target's tag, frames done of its total, the filter and sub length in
/// hand, and the time (total before it starts, left while imaging). The
/// target in hand is green ready, blue imaging, amber paused; the others
/// green. A target the run failed short of its frames is red "Failed".
/// Nothing without a plan. A tap on any square opens the queue panel.
class SimpleRunTracker extends ConsumerStatefulWidget {
  const SimpleRunTracker({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  ConsumerState<SimpleRunTracker> createState() => _SimpleRunTrackerState();
}

class _SimpleRunTrackerState extends ConsumerState<SimpleRunTracker> {
  @override
  Widget build(BuildContext context) {
    final run = ref.watch(simpleRunProvider);
    final info = ref.watch(sequenceRunStateProvider).value;
    final phase = simpleRunPhase(run, info);
    if (phase == SimpleRunPhase.none) return const SizedBox.shrink();
    final ours = run.sequenceId != null && info?.sequenceId == run.sequenceId;
    final captured = ours || !run.started ? (info?.framesCaptured ?? 0) : 0;
    final known =
        run.targets.isNotEmpty && (ours || phase == SimpleRunPhase.ready);
    // 2026-12-03 — the run ended with a failed step (a go-to refused) or on an
    // error: not a clean finish, so no green "Done".
    final failed =
        phase == SimpleRunPhase.done && simpleRunEndedWithErrors(info);
    final active = switch (phase) {
      SimpleRunPhase.done when failed => AraColors.accentError,
      SimpleRunPhase.ready || SimpleRunPhase.done => AraColors.accentConnected,
      SimpleRunPhase.paused => simplePausedColour(ref),
      _ => AraColors.selectionBg,
    };
    String? stateWord() => switch (phase) {
      // #1747: no frame in hand while the rig waits out the meridian.
      SimpleRunPhase.imaging when info?.meridianWaitLeft != null =>
        context.l10n.planWaitingForFlip,
      SimpleRunPhase.pausing when run.pausingAfterFrame =>
        context.l10n.planPausingAfterFrame,
      SimpleRunPhase.pausing => context.l10n.planPausing,
      SimpleRunPhase.paused => context.l10n.planPaused,
      SimpleRunPhase.done when failed => context.l10n.planSquareFailed,
      SimpleRunPhase.done => context.l10n.planDone,
      _ => null,
    };
    if (!known) {
      // A run picked up from the daemon: what it reports.
      return _PlanSquare(
        key: const Key('simple-run-tracker'),
        name: info?.currentTargetName ?? '',
        frames: '$captured',
        last:
            stateWord() ??
            (info?.estimatedRemainingSeconds == null
                ? ''
                : simpleRunDuration(info!.estimatedRemainingSeconds!)),
        color: active,
        failed: failed,
        onTap: widget.onTap,
      );
    }
    final frames = phase == SimpleRunPhase.ready ? 0 : captured;
    final (rows: progress, current: cur) = simpleProgress(
      run.targets,
      frames,
      block: info?.currentBlockName,
      done: frames == 0 ? null : ref.watch(simplePlanFramesProvider).value,
    );
    final now = DateTime.now();
    // #1560 — Simple Mode's queue parks the mount after its last target.
    final parks = phase == SimpleRunPhase.done
        ? null
        : context.l10n.planSquareParks;
    Widget square(int i, {String? foot}) {
      final t = run.targets[i];
      final done = progress[i];
      final got = done.fold(0, (a, b) => a + b);
      final total = simplePlanTotal(t.steps);
      final finished = phase == SimpleRunPhase.done || i < cur;
      final inHand = i == cur && !finished;
      // A target short of its frames when the run failed did not finish.
      final fell = failed && got < total;
      final left = [
        for (var r = 0; r < t.steps.length; r++)
          (t.steps[r].frameCount - done[r]) * t.steps[r].exposureSeconds,
      ].fold(0.0, (a, b) => a + b);
      final last = fell
          ? context.l10n.planSquareFailed
          : finished
          ? context.l10n.planDone
          : t.waiting(now) && (!inHand || phase == SimpleRunPhase.ready)
          ? context.l10n.planRisesAt(_hhmm(t.rise!.toLocal()))
          : inHand
          ? stateWord() ??
                simpleRunDuration(
                  run.targets.length == 1
                      ? info?.estimatedRemainingSeconds ?? left
                      : left,
                )
          : simpleRunDuration(left);
      return _PlanSquare(
        name: t.tag ?? t.name,
        label: t.name,
        frames: '$got / $total',
        sub: t.steps.isEmpty ? null : _sub(t.steps[_current(t.steps, done)]),
        last: last,
        paused: inHand && phase == SimpleRunPhase.paused,
        failed: fell,
        color: fell
            ? AraColors.accentError
            : inHand
            ? active
            : AraColors.accentConnected,
        fraction: inHand && phase != SimpleRunPhase.ready && total > 0
            ? got / total
            : null,
        foot: foot,
        onTap: widget.onTap,
      );
    }

    // As many squares as fit the room the shell gives; past that, the target
    // in hand and those after it, then one "+N" square for the rest
    // (finished targets drop out first).
    return LayoutBuilder(
      builder: (context, box) {
        final fit = math.max(
          1,
          ((box.maxWidth + _kSquareGap) /
                  (kSimpleRailWidth * simpleRailScale(context) + _kSquareGap))
              .floor(),
        );
        final all = run.targets.length;
        final shown = all <= fit
            ? [for (var i = 0; i < all; i++) i]
            : [for (var i = cur; i < math.min(all, cur + fit - 1); i++) i];
        final rest = [
          for (var i = shown.isEmpty ? 0 : shown.last + 1; i < all; i++) i,
        ];
        return Row(
          key: const Key('simple-run-tracker'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: _kSquareGap,
          children: [
            if (all > fit && rest.isNotEmpty)
              _PlanSquare(
                name: '+${rest.length}',
                label: context.l10n.planMoreInQueue(rest.length),
                frames: context.l10n.planQueued,
                last: simpleRunDuration(
                  rest.fold(
                    0.0,
                    (t, i) =>
                        t +
                        run.targets[i].steps.fold(
                          0.0,
                          (u, s) => u + s.exposureSeconds * s.frameCount,
                        ),
                  ),
                ),
                color: AraColors.accentConnected,
                foot: parks,
                onTap: widget.onTap,
              ),
            // The queue runs right to left: the first target sits in the corner.
            for (final i in shown.reversed)
              square(i, foot: rest.isEmpty && i == all - 1 ? parks : null),
          ],
        );
      },
    );
  }
}

const double _kSquareGap = 6;

/// A plan square's height (Plan's sheet starts below the squares).
const double kSimplePlanSquareHeight = 100;

/// One plan square: the target's tag, frames, filter · sub and time, a bar
/// filling while it images.
class _PlanSquare extends StatelessWidget {
  const _PlanSquare({
    super.key,
    required this.name,
    this.label,
    required this.frames,
    this.sub,
    required this.last,
    required this.color,
    this.paused = false,
    this.failed = false,
    this.fraction,
    this.foot,
    required this.onTap,
  });

  final String name;

  /// The whole name, for screen readers ([name] may be the tag).
  final String? label;
  final String frames;
  final String? sub;
  final String last;
  final Color color;
  final bool paused;

  /// The run failed before this target took all its frames: its word in red.
  final bool failed;
  final double? fraction;

  /// A last line under [last] ("Parks" on the queue's last square).
  final String? foot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final small = kSimpleText.copyWith(
      fontSize: 11.5,
      color: AraColors.textSecondary,
    );
    return Semantics(
      button: true,
      label: context.l10n.planSquareLabel(label ?? name),
      child: simpleFrost(
        Material(
        color: AraColors.overlayScrim,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: color),
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          // Grows with the text past 1.3x, as the rails do.
          child: SizedBox(
            width: kSimpleRailWidth * simpleRailScale(context),
            height: kSimplePlanSquareHeight * simpleRailScale(context),
            child: Stack(
              children: [
                // A long name or time shrinks to fit, clear of the border; so
                // does the whole column when its lines outgrow the square's
                // height (five lines past 1.1x text), all by the same amount.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: kSimpleRailWidth * simpleRailScale(context) - 12,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 2,
                          children: [
                            for (final (text, style) in [
                              (
                                name,
                                kSimpleText.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              (frames, kSimpleText),
                              if (sub != null) (sub!, small),
                              (
                                last,
                                paused
                                    ? small.copyWith(color: color)
                                    : failed
                                    ? small.copyWith(color: AraColors.errorText)
                                    : small,
                              ),
                              // One short word: the square has 60 px for it.
                              if (foot != null) (foot!, small),
                            ])
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(text, style: style, maxLines: 1),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (fraction != null)
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: FractionallySizedBox(
                      widthFactor: fraction,
                      child: Container(height: 3, color: color),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// The form for a target typed as RA and Dec, while Plan's sheet shows one:
/// until it is used or closed, no button takes the target picked before it.
class SimpleCoordinatesForm extends Notifier<TargetCoordinates?> {
  @override
  TargetCoordinates? build() => null;

  void open(TargetCoordinates form) => state = form;

  /// [form] went; after this frame, since its sheet may be going with it.
  void closed(TargetCoordinates form) => scheduleMicrotask(() {
    if (ref.mounted && identical(state, form)) state = null;
  });
}

final simpleCoordinatesFormProvider =
    NotifierProvider<SimpleCoordinatesForm, TargetCoordinates?>(
      SimpleCoordinatesForm.new,
    );

/// The rail's shutter in Plan. Plan ready: a play triangle in a ring; a tap
/// starts it. Imaging: pause bars, with a blue ring filling as the frame
/// exposes; a tap pauses now (the frame in hand stops and is taken again on
/// Resume, #2172); after "Pause after this frame" a tap still pauses now.
/// Paused: a play triangle
/// in an amber ring; a tap resumes. Like every shutter, a 2 s hold is
/// Emergency Stop ([EmergencyStopHold], #1911); stopping the plan alone is
/// Stop plan… in the panel. Keyboards: Tab reaches it, Enter / Space taps it,
/// ⌘. / Ctrl+. pressed twice stops the run.
/// Before Simple's plan starts, with polar alignment not done tonight: the
/// question Standard asks on Run, as a pill (Simple has no popups). It
/// suggests, never blocks: Start anyway starts, Polar align first opens Polar
/// align, Cancel does nothing. Not asked on a permanent pier, nor when
/// tonight's alignment is done: the same test as the plan's own line. True
/// to start.
Future<bool> simpleAskPolarAlign(WidgetRef ref) {
  if (ref.read(nightPolarAlignStateProvider) == SetupStepState.done ||
      (ref.read(simplePermanentPierProvider).value ?? false)) {
    return Future.value(true);
  }
  final messages = ref.read(simpleMessagesProvider.notifier);
  final open = ref.read(simpleOpenModeProvider.notifier);
  final l = l10nFor(ref.read(appLocaleProvider));
  // Pressed again: one question, not two.
  for (final m in ref.read(simpleMessagesProvider)) {
    if (m.kind == SimpleMessageKind.question && m.title == l.planNotPolarAligned) {
      messages.dismiss(m.id);
    }
  }
  final answer = Completer<bool>();
  late final int id;
  void answered(bool start) {
    messages.dismiss(id);
    if (!answer.isCompleted) answer.complete(start);
  }

  id = messages.show(
    SimpleMessageKind.question,
    l.planNotPolarAligned,
    detail: l.planNotPolarAlignedDetail,
    origin: SimpleStatusOrigin.plan,
    urgent: true,
    actions: [
      SimpleMessageAction(l.planCancel, () => answered(false)),
      SimpleMessageAction(l.planPolarAlignFirst, () {
        answered(false);
        open.open(SimpleModeScreen.polarAlign);
      }),
      SimpleMessageAction(l.planStartAnyway, () => answered(true)),
    ],
  );
  open.showQuestion();
  return answer.future;
}

class SimpleRunShutter extends ConsumerStatefulWidget {
  const SimpleRunShutter({super.key});

  @override
  ConsumerState<SimpleRunShutter> createState() => _SimpleRunShutterState();
}

class _SimpleRunShutterState extends ConsumerState<SimpleRunShutter> {
  Timer? _riseTimer;

  @override
  void dispose() {
    _riseTimer?.cancel();
    super.dispose();
  }

  bool _pickable() {
    final sel = ref.read(planetariumSelectionProvider);
    return sel != null &&
        !sel.belowHorizon &&
        ref.read(simpleCoordinatesFormProvider) == null;
  }

  /// Starts once the polar alignment question, if any, says to.
  Future<void> _asked(Future<bool> Function() start) async {
    if (await simpleAskPolarAlign(ref)) await start();
  }

  VoidCallback? _tap(SimpleRunPhase p) {
    final run = ref.read(simpleRunProvider.notifier);
    return switch (p) {
      SimpleRunPhase.none when _pickable() => () => _asked(run.createAndStart),
      SimpleRunPhase.ready
          when !ref.read(simpleRunProvider).waiting(DateTime.now()) =>
        () => _asked(run.start),
      SimpleRunPhase.imaging => run.pause,
      // #2172 — a change of mind: step "after this frame" up to now.
      SimpleRunPhase.pausing
          when ref.read(simpleRunProvider).pausingAfterFrame =>
        run.pause,
      SimpleRunPhase.paused => run.resume,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(simpleRunProvider);
    final phase = simpleRunPhase(
      run,
      ref.watch(sequenceRunStateProvider).value,
    );
    final camera = ref.watch(cameraStatusProvider).value;
    final exposing = camera?.runtimeState == 'exposing';
    // #1747: a pause asked during the meridian wait lands after the flip.
    final flipWait = ref.watch(
      sequenceRunStateProvider.select((s) => s.value?.meridianWaitLeft != null),
    );
    ref.watch(planetariumSelectionProvider);
    ref.watch(simpleCoordinatesFormProvider);
    // A picked target with no plan yet starts like a ready plan; a plan
    // queued below the horizon waits for the rise.
    final waiting =
        phase == SimpleRunPhase.ready && run.waiting(DateTime.now());
    if (waiting) {
      _riseTimer ??= Timer(
        run.targets.first.rise!.difference(DateTime.now()),
        () {
          _riseTimer = null;
          if (mounted) setState(() {});
        },
      );
    }
    final idle = (phase == SimpleRunPhase.none && !_pickable()) || waiting;
    // Greyed out once a pause-now is on its way; a pause after the frame
    // can still be stepped up to now (#2172).
    final pausingNow = phase == SimpleRunPhase.pausing && !run.pausingAfterFrame;
    final tap = run.busy ? null : _tap(phase);
    final ring = switch (phase) {
      _ when idle => AraColors.textDisabled,
      // White like every mode's ring; the paused colour while paused.
      SimpleRunPhase.ready || SimpleRunPhase.none => AraColors.textPrimary,
      SimpleRunPhase.paused => simplePausedColour(ref),
      // Greyed out once the pause is asked, until the run reports Paused.
      SimpleRunPhase.pausing when pausingNow => AraColors.textDisabled,
      _ => AraColors.textPrimary.withValues(alpha: 0.25),
    };
    final pauseBars =
        phase == SimpleRunPhase.imaging || phase == SimpleRunPhase.pausing;
    return Semantics(
      button: true,
      enabled: tap != null,
      label: switch (phase) {
        _ when waiting => context.l10n.planRisesAtCap(
          _hhmm(run.targets.first.rise!.toLocal()),
        ),
        _ when idle => context.l10n.planPickTargetFirst,
        SimpleRunPhase.ready ||
        SimpleRunPhase.none => context.l10n.planStartImaging,
        SimpleRunPhase.imaging when flipWait => context.l10n.planPauseAfterFlip,
        // #2172 — the shutter pauses now; "Pause after this frame" is the
        // button under the plan.
        SimpleRunPhase.imaging => context.l10n.planPauseNow,
        SimpleRunPhase.pausing when !pausingNow => context.l10n.planPauseNow,
        SimpleRunPhase.pausing => context.l10n.planPausingLabel,
        SimpleRunPhase.paused => context.l10n.planResume,
        _ => context.l10n.planStartImaging,
      },
      onTap: tap,
      child: EmergencyStopHold(
        // Greyed out: a tap says why (user, 2026-11-04).
        onTap: () =>
            tap == null && (idle || waiting || pausingNow)
            ? simpleSayWhy(
                context,
                pausingNow
                    ? context.l10n.planPausing
                    : waiting
                    ? context.l10n.planRisesAtCap(
                        _hhmm(run.targets.first.rise!.toLocal()),
                      )
                    : context.l10n.planPickTargetFirst,
              )
            : tap?.call(),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Container(
              key: const Key('simple-shutter'),
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: ring, width: 3),
              ),
              alignment: Alignment.center,
              child: Icon(
                pauseBars ? Icons.pause : Icons.play_arrow,
                size: 40,
                color: idle || pausingNow
                    ? AraColors.textDisabled
                    : AraColors.textPrimary,
              ),
            ),
            // The frame exposing.
            if (pauseBars && exposing)
              SizedBox(
                width: 60,
                height: 60,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: (camera?.exposureProgressPct ?? 0) / 100),
                  duration: const Duration(milliseconds: 900),
                  builder: (_, v, _) => AdaptiveProgressIndicator(
                    value: v,
                    strokeWidth: 3,
                    valueColor: const AlwaysStoppedAnimation(
                      AraColors.selectionBg,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

TextStyle get _dim => kSimpleText.copyWith(color: AraColors.textSecondary);


TextStyle get _head =>
    kSimpleText.copyWith(fontSize: 16, fontWeight: FontWeight.w600);

/// Plan's sheet, centred over the image: the target (a search, or Pick in
/// Sky), a row per filter (sub length and frames), then Create plan (Save
/// plan once one exists); once the run ends, Night done. The shutter starts
/// the plan.
/// The sheet's list column (QUEUE, tonight's best) on a wide window.
const double _kListsWidth = 240;

/// The window width from which the lists sit beside the plan.
const double _kTwoColumnWidth = 960;

class SimpleRunSheet extends ConsumerStatefulWidget {
  const SimpleRunSheet({
    super.key,
    required this.onShowSky,
    required this.onPickInSky,
    required this.onCreated,
    this.onSeeAll,
    this.onEdit,
    this.editing,
  });

  /// Sideways on a phone the queue opens over the sheet: a target of it tapped.
  final ValueChanged<int>? onEdit;

  /// Tonight's Best row: opens the whole list (#1900); no button when null.
  final VoidCallback? onSeeAll;

  /// The name of the queued target being edited (its rows are in the plan
  /// rows); null when planning the next target.
  final String? editing;

  /// A search runs in the planetarium, so it shows behind the sheet.
  final VoidCallback onShowSky;

  /// Closes the sheet for the sky; Sky's card brings it back.
  final VoidCallback onPickInSky;
  final VoidCallback onCreated;

  @override
  ConsumerState<SimpleRunSheet> createState() => _SimpleRunSheetState();
}

/// What a sideways phone opens over Plan's sheet, beside the search and the
/// form for a typed position.
enum _Over { queue, options, filters }

class _SimpleRunSheetState extends ConsumerState<SimpleRunSheet> {
  _Over? _over;

  final _query = TextEditingController();

  /// "M42 added · 3 in the queue", until the next pick.
  String? _added;

  /// When the plan starts: at dark by default (before dark), now when
  /// [_startNow], or at the [_pickedStart] the wheel set.
  bool _startNow = false;
  DateTime? _pickedStart;

  /// Bumped by an arrow key, so the time wheel re-reads [_pickedStart]
  /// (it reads its initial time once); a finger's turn leaves it alone.
  int _timeKeyed = 0;
  bool _picking = false;

  /// A phone's sheet: the search and the lists are out, to pick another target
  /// than the one it shows.
  bool _finding = false;

  /// The search field keeps its focus when the window turns.
  final _searchField = GlobalKey();
  final _searchFocus = FocusNode();

  /// Built sideways: null before the first build.
  bool? _wasSide;

  // #1560 — the dawn of the night a start at [start] runs into (local), and
  // whether it starts in the dark; a minute-by-minute sun scan, so worked out
  // once per minute and site (Start now is a new instant on every rebuild).
  (DateTime, SiteSettings?, DateTime?, bool)? _night;
  (DateTime?, bool) _nightOf(DateTime start) {
    final site = ref.read(siteSettingsProvider).value;
    final minute = DateTime(
      start.year,
      start.month,
      start.day,
      start.hour,
      start.minute,
    );
    if (_night case (final m, final s, final dawn, final dark)
        when m == minute && identical(s, site)) {
      return (dawn, dark);
    }
    final span = restOfNightSpan(site, minute);
    final dawn = span?.to.toLocal();
    // Dark already: the span then starts at [minute] itself, a whole minute.
    final dark = span?.from.isAtSameMomentAs(minute) ?? false;
    _night = (minute, site, dawn, dark);
    return (dawn, dark);
  }

  /// When the plan stops at dawn, or null when it won't: a queue stops at
  /// dawn when it starts in the dark (settled at the start).
  DateTime? _stopsAtDawn(DateTime start) {
    final (dawn, dark) = _nightOf(start);
    return dark ? dawn : null;
  }

  @override
  void initState() {
    super.initState();
    // The rows start from the profile's filters and default exposure.
    final container = ProviderScope.containerOf(context, listen: false);
    _form = container.read(simpleCoordinatesFormProvider.notifier);
    hydratePlanningSettings(container);
    // Add target over a run: with nothing picked, the search is what it wants.
    _finding =
        widget.editing == null &&
        container.read(planetariumSelectionProvider) == null &&
        (container.read(sequenceRunStateProvider).value?.state?.isActive ??
            false);
    if (container.read(simpleTypedCoordinatesProvider) case final typed?) {
      _coordinates = TargetCoordinates(text: typed);
    }
    // The plan's gain starts from the camera's (an edit, from its target's);
    // after this frame, since a provider can't change while the tree builds.
    final editing = widget.editing;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _coordinates != null) _form.open(_coordinates!);
      container.read(simpleTypedCoordinatesProvider.notifier).set(null);
      container.read(simpleRunUnframeProvider.notifier).set(false);
      container
          .read(simpleRunGainProvider.notifier)
          .seed(
            container.read(simpleRunProvider).targetNamed(editing)?.gain ??
                container.read(exposureControllerProvider).gain,
          );
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _dropForm();
    super.dispose();
  }

  late final SimpleCoordinatesForm _form;

  /// The form for a target typed as RA and Dec, in place of the lists and the
  /// search while it is open.
  TargetCoordinates? _coordinates;

  /// The camera is being turned by hand: the readout, in place of the plan.
  bool _rotating = false;

  /// Plan my night is open, in place of the plan.
  bool _nightPlan = false;

  void _typeCoordinates([String? text]) => setState(() {
    _coordinates?.dispose();
    final form = _coordinates = TargetCoordinates(text: text);
    _form.open(form);
    _suggesting = false;
  });

  void _closeCoordinates() => setState(_dropForm);

  /// Closes what stands in the plan's place; null with nothing there.
  VoidCallback? get _closeForm => _rotating
      ? () => setState(() => _rotating = false)
      : _nightPlan
      ? () => setState(() => _nightPlan = false)
      : _coordinates != null && widget.editing == null
      ? _closeCoordinates
      : null;

  void _dropForm() {
    if (_coordinates case final form?) {
      _form.closed(form);
      form.dispose();
      _coordinates = null;
    }
  }

  /// The typed position is the target at once, as a picked row is, and the
  /// sky behind the sheet goes there.
  void _useCoordinates() {
    final at = _coordinates?.j2000;
    if (at == null) return;
    final t = _coordinates!.targetAt(at);
    FocusManager.instance.primaryFocus?.unfocus();
    ref
        .read(planetariumSelectionProvider.notifier)
        .set(
          simplePickDso(
            ref,
            PlanningDso(
              id: t.name,
              name: t.name,
              type: '',
              magnitude: null,
              raDeg: t.raDegWrapped,
              decDeg: t.decDeg,
            ),
            typed: true,
          ),
        );
    widget.onShowSky();
    ref.read(planetariumCommandProvider.notifier).send({
      'type': 'goto',
      'ra': t.raDeg,
      'dec': t.decDeg,
      'name': t.name,
      'place': true,
    });
    unawaited(ref.read(customTargetsProvider.notifier).remember(t));
    _closeCoordinates();
  }

  void _search() {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    if (looksLikeCoordinates(q)) {
      _query.clear();
      _typeCoordinates(q);
      return;
    }
    widget.onShowSky();
    ref.read(planetariumSearchProvider.notifier).search(q);
    setState(() => _suggesting = false);
  }

  /// Whether the typed text shows its suggestions (closed by a pick or a
  /// search, opened again by typing).
  bool _suggesting = false;

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(simpleRunProvider);
    final info = ref.watch(sequenceRunStateProvider).value;
    // Gone for good once a run has the camera: it must not come back later.
    if (_rotating && (widget.editing != null || (info?.state?.isActive ?? false))) {
      _rotating = false;
    }
    if (PhoneLook.of(context)) {
      Widget whole(Widget child) => PhoneSheetBody(
        children: [
          PhoneGroup(
            rows: [
              PhoneCell(padding: const EdgeInsets.all(14), child: child),
            ],
          ),
        ],
      );
      return simpleRunPhase(run, info) == SimpleRunPhase.done
          ? PhoneLook.sidewaysOf(context)
                ? _NightDone(run: run, info: info!)
                : whole(_NightDone(run: run, info: info!))
          : SheetStep(
              onClose: _closeForm,
              child: _rotating
                  ? whole(
                      RotationAssistPanel(
                        onClose: () => setState(() => _rotating = false),
                      ),
                    )
                  : _plan(run),
            );
    }
    return SimplePanel(
      padding: const EdgeInsets.all(18),
      // A short window scrolls the sheet rather than cutting it.
      child: SingleChildScrollView(
        child: simpleRunPhase(run, info) == SimpleRunPhase.done
            ? SizedBox(
                width: 400,
                child: _NightDone(
                  run: run,
                  info: info!,
                ),
              )
            : _rotating
            ? SizedBox(
                width: 400,
                child: RotationAssistPanel(
                  onClose: () => setState(() => _rotating = false),
                ),
              )
            : _plan(run),
      ),
    );
  }

  List<Widget> _coordinatesForm(TargetCoordinates form) => [
    Text(context.l10n.coordTitle, style: _head),
    TargetCoordinatesFields(
      form: form,
      autofocus: form.ra.text.isEmpty,
      onSubmitted: _useCoordinates,
      choice: (id, labels, selected, pick) => SimpleSegments<int>(
        keyPrefix: id,
        expand: false,
        options: [for (final (i, label) in labels.indexed) (i, label, '$i')],
        selected: selected,
        onPick: pick,
      ),
    ),
    Row(
      spacing: AraSpace.s8,
      children: [
        Expanded(
          child: OutlinedButton(
            key: const Key('simple-run-coordinates-cancel'),
            style: PhoneLook.sidewaysOf(context)
                ? SideFoot.quiet.copyWith(
                    side: const WidgetStatePropertyAll(BorderSide.none),
                  )
                : null,
            onPressed: _closeCoordinates,
            child: Text(context.l10n.planCancel),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: form,
            builder: (context, _) => FilledButton(
              key: const Key('simple-run-coordinates-use'),
              style: PhoneLook.sidewaysOf(context) ? SideFoot.main : null,
              onPressed: form.typed == null ? null : _useCoordinates,
              child: Text(context.l10n.coordUse),
            ),
          ),
        ),
      ],
    ),
  ];

  Widget _plan(SimpleRun run) {
    // An edit whose target went (deleted, or the queue ended) plans anew.
    final editing = run.targetNamed(widget.editing);
    ref.listen(planetariumSelectionProvider, (_, next) {
      if (next != null && (_added != null || _finding)) {
        setState(() {
          _added = null;
          _finding = false;
        });
      }
    });
    // Typed in the strip's search while the sheet is up.
    ref.listen(simpleTypedCoordinatesProvider, (_, typed) {
      if (typed == null) return;
      _typeCoordinates(typed);
      ref.read(simpleTypedCoordinatesProvider.notifier).set(null);
    });
    final typing = editing == null ? _coordinates : null;
    final sel = ref.watch(planetariumSelectionProvider);
    final steps = ref.watch(simpleRunPlanProvider);
    final plan = ref.read(simpleRunPlanProvider.notifier);
    ref.watch(filterSetProvider);
    final filters =
        ref.read(filterSetProvider.notifier).saved?.filters ?? const [];
    final seconds = steps.fold(
      0.0,
      (t, s) => t + s.exposureSeconds * s.frameCount,
    );
    final k =
        ref.watch(skyModelCalibrationProvider).value?.appliedK ?? const {};
    final suggested = [
      for (final s in steps)
        sel == null
            ? s.exposureSeconds
            : suggestedSubSeconds(
                ref,
                // The unnamed row (no filter choice) is the set's one filter.
                filterName: s.filterName.isEmpty
                    ? filters.firstOrNull?.name ?? ''
                    : s.filterName,
                raDeg: sel.raJ2000Hours * 15,
                decDeg: sel.decJ2000Deg,
                // Not loaded: the row's own sub (ADR 0015).
                defaultExposure:
                    (ref
                                .watch(imagingDefaultsProvider)
                                .value
                                ?.defaultExposure
                                .inMilliseconds ??
                            s.exposureSeconds * 1000) /
                        1000,
                skyCalibrationK: k,
              ),
    ];
    final hint = simpleRunSuggestion(steps, suggested);
    Duration dur(double s) => Duration(milliseconds: (s * 1000).round());
    // The filter column fits the longest name ("L-eXtreme"); the tiles share
    // what's left.
    final nameStyle = kSimpleText.copyWith(fontWeight: FontWeight.w600);
    double widthOf(String name) {
      final painter = TextPainter(
        text: TextSpan(
          text: name,
          style: DefaultTextStyle.of(context).style.merge(nameStyle),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final w = painter.width.ceilToDouble();
      painter.dispose();
      return w;
    }

    final nameWidth = steps
        .map((s) => widthOf(s.filterName))
        .fold(32.0, math.max);
    // Below the horizon it can be queued, not started; while imaging the
    // sheet only adds (the shutter has the run).
    final imaging =
        ref.watch(sequenceRunStateProvider).value?.state?.isActive ?? false;
    final off =
        sel == null ||
        typing != null ||
        sel.belowHorizon ||
        run.busy ||
        imaging;
    // Preflight's plan step only queues; its green button moves on (or, with
    // focus and polar alignment done, starts imaging).
    final inPreflight = ref.watch(simplePreflightProvider) == SimplePreflightStep.plan;
    final preflightNext = inPreflight
        ? simplePreflightNext(ref, after: SimplePreflightStep.plan)
        : null;
    final now = ref.watch(clockProvider)();
    final dark = ref.watch(simpleDarkStartProvider);
    final canSchedule = ref.watch(simpleScheduleAllowedProvider);
    // A start time the list came back with from the rig.
    final kept = run.startAt != null && run.startAt!.isAfter(now)
        ? run.startAt
        : null;
    final startAt = _startNow || !canSchedule
        ? null
        : _pickedStart ?? kept ?? dark;
    final queueOff =
        sel == null || typing != null || sel.neverRises || run.busy;
    final best = oneRowPerTarget(
      ref.watch(tonightsBestProvider).value ?? const [],
    )
        .where((o) => o.maxAltitudeDeg > 0)
        .take(4)
        .toList();
    final recent = ref.watch(simpleRecentProvider);
    // The catalog row behind each Recent name: its nickname for the title,
    // and a pick that keeps it.
    final names = ref.watch(bundledNameIndexProvider);
    final recentRows = [for (final r in recent) names.lookup(r.name)];
    // What a Recent tile and its tap lead with: the saved name when it is one
    // of the row's designations (M 31), else the row's best one. A saved
    // common name is not a designation, even "Sh2-54 region" (#1957).
    final recentLeads = [
      for (final (i, r) in recent.indexed)
        switch (recentRows[i]) {
          final row?
              when ![row.id, ...row.aliases].any((d) => designationKey(d) == designationKey(r.name)) =>
            bestCatalogDesignation([row.id, ...row.aliases]) ?? row.id,
          _ => r.name,
        },
    ];
    final site = ref.watch(siteSettingsProvider).value;
    final span = ref.watch(simpleRestOfNightProvider);
    // Null: unknown (no site set or loaded, or no night ahead), never zero
    // hours.
    double? hoursOf(double raDeg, double decDeg) => span == null || site == null
        ? null
        : hoursAboveInSpan(span, raDeg, decDeg, site, floorDeg: kRankMinAltDeg);
    final siteSet =
        site != null && (site.latitudeDeg != 0 || site.longitudeDeg != 0);
    final selHours = sel == null
        ? null
        : hoursOf(sel.raJ2000Hours * 15, sel.decJ2000Deg);
    final recentHours = [for (final r in recent) hoursOf(r.raDeg, r.decDeg)];
    bool picked(String name) =>
        sel != null &&
        (sel.name == name ||
            sel.designations.any(
              (d) => designationKey(d) == designationKey(name),
            ));
    // A wide window puts the lists in a column beside the plan, so the sheet
    // stays short enough to clear the status pill.
    final wide =
        (best.isNotEmpty || recent.isNotEmpty) &&
        editing == null &&
        MediaQuery.sizeOf(context).width >= _kTwoColumnWidth;
    final tileWidth = wide ? _kListsWidth : (400 - AraSpace.s8) / 2;
    final phone = PhoneLook.of(context);
    final lists = <Widget>[
      // Tonight's best, ranked for the rest of tonight: one tap picks a target.
      if (best.isNotEmpty) ...[
        if (phone)
          PanelHead(context.l10n.planTonightsBest)
        else
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.planTonightsBest,
                style: AraText.caption,
              ),
            ),
            if (widget.onSeeAll != null)
              OutlinedButton(
                key: const Key('simple-run-best-see-all'),
                onPressed: widget.onSeeAll,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(44, 44),
                ),
                child: Text(context.l10n.bestSeeAll),
              ),
          ],
        ),
        _Tiles(
          children: [
            for (final o in best)
              _ListTile(
                key: Key('simple-run-suggestion-${o.id}'),
                width: tileWidth,
                title: objectTitle(o.id, o.aliases, o.name),
                line: simpleSuggestionLine(context.l10n, o),
                selected: picked(o.name) || picked(o.id),
                onTap: () => ref
                    .read(planetariumSelectionProvider.notifier)
                    .set(simpleSelectionOf(o)),
              ),
          ],
        ),
      ],
      if (phone && best.isNotEmpty && widget.onSeeAll != null)
        PhoneRow(
          key: const Key('simple-run-best-see-all'),
          label: context.l10n.bestSeeAll,
          onTap: widget.onSeeAll,
        ),
      // Plan my night: the hours shared between tonight's best (ADR 0027).
      if (!phone)
        OutlinedButton.icon(
        key: const Key('simple-night-plan-open'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
        icon: const Icon(Icons.event_note_outlined, size: 18),
        label: Text(context.l10n.planMyNight),
        onPressed: () => setState(() {
          _nightPlan = true;
          _added = null;
        }),
      ),
      // The last targets imaged or searched; one that never clears 30°
      // tonight stays, greyed.
      if (recent.isNotEmpty) ...[
        PanelHead(context.l10n.planRecent, style: AraText.caption),
        _Tiles(
          children: [
            for (final (i, r) in recent.indexed)
              _ListTile(
                key: Key('simple-run-recent-$i'),
                width: tileWidth,
                title: designationWithName(recentLeads[i], recentRows[i]?.name ?? ''),
                line: [
                  MaterialLocalizations.of(context)
                      .formatShortDate(r.when.toLocal()),
                  if (recentHours[i] case final h? when h <= 0)
                    context.l10n.planNotUpTonight
                  else if (siteSet)
                    context.l10n.planAltitudeUp(
                      altitudeDegAt(
                        r.raDeg,
                        r.decDeg,
                        latitudeDeg: site.latitudeDeg,
                        longitudeDeg: site.longitudeDeg,
                        utc: now.toUtc(),
                      ).round(),
                    ),
                ].join(' · '),
                selected: picked(r.name),
                greyed: (recentHours[i] ?? 1) <= 0,
                onTap: () {
                  final (dso, typed) = simpleRecentPick(r, recentRows[i]);
                  ref
                      .read(planetariumSelectionProvider.notifier)
                      .set(
                        simplePickDso(
                          ref,
                          dso,
                          designation: recentLeads[i],
                          typed: typed,
                        ),
                      );
                },
              ),
          ],
        ),
      ],
    ];
    // A phone held sideways: the picture and two columns, and a small sheet over
    // them for what a row opens.
    final side = PhoneLook.sidewaysOf(context);
    // Upright the search is part of the sheet, sideways a row opens it: a word
    // that is being typed stays in view as the window turns.
    if (side && _wasSide == false && editing == null && typing == null &&
        (_searchFocus.hasFocus ||
            (sel == null && _query.text.trim().isNotEmpty))) {
      _finding = true;
      _over = null;
    }
    _wasSide = side;
    final search = <Widget>[
        // Editing keeps the target: to change it, delete it and add another.
        if (editing == null && typing == null) ...[
          KeyedSubtree(
            key: _searchField,
            child: TextField(
            key: const Key('simple-run-search'),
            controller: _query,
            focusNode: _searchFocus,
            style: kSimpleText,
            textAlignVertical: side ? TextAlignVertical.center : null,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() => _suggesting = true),
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: context.l10n.planSearchObjects,
              isDense: side ? true : null,
              contentPadding: side ? EdgeInsets.zero : null,
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Sideways it is on the row that opens the search.
                  if (!side)
                  IconButton(
                    key: const Key('simple-run-coordinates'),
                    tooltip: context.l10n.coordOpen,
                    icon: const Icon(Icons.add_location_alt_outlined, size: 20),
                    onPressed: _typeCoordinates,
                  ),
                  IconButton(
                    tooltip: context.l10n.planSearch,
                    icon: const Icon(Icons.arrow_forward, size: 20),
                    onPressed: _search,
                  ),
                ],
              ),
            ),
            ),
          ),
          // Matching objects as you type; a tap sets the one picked as the target.
          if (_suggesting)
            for (final (i, hit) in searchSuggestions(
              ref.watch(bundledCatalogProvider).value ?? const [],
              _query.text,
              limit: 5,
            ).indexed)
              SimpleSuggestion(
                key: Key('simple-run-suggestion-$i'),
                hit: hit,
                onTap: () {
                  _query.text = hit.label;
                  // The sheet stays up, so the keyboard must not stay over it.
                  FocusManager.instance.primaryFocus?.unfocus();
                  // The target at once, and the Plan sheet stays up.
                  ref
                      .read(planetariumSelectionProvider.notifier)
                      .set(
                        simplePickDso(
                          ref,
                          hit.dso,
                          designation: suggestionDesignation(hit),
                        ),
                      );
                  setState(() => _suggesting = false);
                },
              ),
          if (sel == null && !side)
            Row(
              children: [
                Expanded(
                  child: Text(context.l10n.planSearchOrPick, style: _dim),
                ),
                TextButton(
                  key: const Key('simple-run-pick-in-sky'),
                  onPressed: widget.onPickInSky,
                  child: Text(context.l10n.planPickInSky),
                ),
              ],
            ),
        ],
    ];
    final framing = <Widget>[
        if (editing != null)
          _EditedFraming(editing)
        else if (sel != null && typing == null)
          _Framing(
            sel: sel,
            // Turned by hand before the run: never under one, and not where
            // a rotator turns the camera itself.
            onRotate: imaging ? null : () => setState(() => _rotating = true),
            onOpen: widget.onPickInSky,
          ),
    ];
    final filterLines = <Widget>[
        // No rows while the imaging defaults are not loaded (ADR 0015: no
        // client default sub): say so, with Retry.
        if (steps.isEmpty)
          SectionNotLoadedRows(imagingDefaultsProvider, padding: EdgeInsets.zero)
        // The filters as chips: a tap adds a row, another takes it out (the
        // last one stays: a run needs something to take).
        else if (steps.first.filterName.isNotEmpty)
          Wrap(
            spacing: AraSpace.s8,
            runSpacing: AraSpace.s8,
            children: [
              for (final f in filters)
                FilterChip(
                  key: Key('simple-run-filter-${f.name}'),
                  // Picked: the segments' solid blue with white words, not a
                  // dim tint under dark ones (user, 2026-11-04).
                  label: Text(
                    f.name,
                    style: kSimpleText.copyWith(
                      color: steps.any((s) => s.filterName == f.name)
                          ? AraColors.selectionFg
                          : AraColors.textPrimary,
                    ),
                  ),
                  selected: steps.any((s) => s.filterName == f.name),
                  showCheckmark: false,
                  selectedColor: AraColors.selectionBg,
                  onSelected: (on) => on
                      ? plan.add(f.name)
                      : plan.remove(
                          steps.indexWhere((s) => s.filterName == f.name),
                        ),
                ),
            ],
          ),
    ];
    Widget exposure(int i) => SimplePresetTile<Duration>(
                  key: Key('simple-run-exposure-$i'),
                  label: context.l10n.planExposure,
                  value: dur(steps[i].exposureSeconds),
                  // The suggestion is listed, and marked, even off the presets.
                  options: {
                    ...exposurePresets(minSec: 1, maxSec: 0),
                    dur(suggested[i]),
                  }.toList()..sort(),
                  format: (d) => d == dur(suggested[i])
                      ? context.l10n.planExposureSuggested(formatExposure(d))
                      : formatExposure(d),
                  onSelected: (d) =>
                      plan.setExposure(i, d.inMilliseconds / 1000),
                );
    Widget frames(int i) => SimpleCountField(
                  id: 'simple-run-frames-$i',
                  label: context.l10n.planFrames,
                  value: steps[i].frameCount,
                  onChanged: (n) => plan.setFrames(i, n),
                );
    final gain =
        // The plan's gain: starts from the camera's; changing it here leaves
        // the camera's alone, and a queued target keeps the one it was made
        // with.
        SimpleGainSlider(
          id: 'simple-run-gain',
          value:
              ref.watch(simpleRunGainProvider) ??
              ref.watch(exposureControllerProvider).gain,
          onSet: ref.read(simpleRunGainProvider.notifier).set,
        );
    final totals = <Widget>[
        if (hint != null)
          Row(
            children: [
              Expanded(
                child: Text(context.l10n.planSuggested(hint), style: _dim),
              ),
              TextButton(
                key: const Key('simple-run-use-suggested'),
                onPressed: () {
                  for (var i = 0; i < steps.length; i++) {
                    plan.setExposure(i, suggested[i]);
                  }
                },
                child: Text(context.l10n.planUseAll),
              ),
            ],
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.planFrameCount(simplePlanTotal(steps)),
                style: kSimpleText,
              ),
            ),
            Text(simpleRunDuration(seconds), style: _dim),
          ],
        ),
        // Warns only; the typed count stays. Not while editing: the sky pick
        // may be another object than the queued target.
        if (editing == null &&
            selHours != null &&
            simpleFramesThatFit(steps, selHours) < simplePlanTotal(steps))
          Text(
            context.l10n.planFramesFit(simpleFramesThatFit(steps, selHours)),
            key: const Key('simple-run-frames-fit'),
            style: kSimpleText.copyWith(color: AraColors.accentBusy),
          ),
    ];
    final notAligned = <Widget>[
        // The full UI asks before Run; here it only warns (a permanent pier
        // or a daytime test runs fine unaligned).
        if (editing == null &&
            ref.watch(nightPolarAlignStateProvider) != SetupStepState.done &&
            !(ref.watch(simplePermanentPierProvider).value ?? false))
          Text(
            context.l10n.planNotPolarAligned,
            style: kSimpleText.copyWith(color: AraColors.accentBusy),
          ),
    ];
    final news = <Widget>[
        if (_added != null)
          Text(
            _added!,
            style: kSimpleText.copyWith(color: AraColors.accentConnected),
          ),
        if (run.error != null || run.noStorage) _RunError(run),
    ];
    final wheel = !_picking || !canSchedule
        ? null
        : SizedBox(
              key: const Key('simple-run-time-picker'),
              height: 132,
              child: SimpleWheelKeys(
                debugLabel: 'simple-run-time-wheel',
                // Down is 5 minutes later, as the wheel's next row.
                onStep: (int d) => setState(() {
                  _pickedStart = simpleNextAt(
                    (_pickedStart ?? now).add(Duration(minutes: 5 * d)),
                    now,
                  );
                  _timeKeyed++;
                }),
                child: CupertinoDatePicker(
                  key: ValueKey(_timeKeyed),
                  mode: CupertinoDatePickerMode.time,
                  use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
                  minuteInterval: 5,
                  initialDateTime: _pickedStart,
                  onDateTimeChanged: (t) =>
                      setState(() => _pickedStart = simpleNextAt(t, now)),
                ),
              ),
            );
    final starts = <Widget>[
        if (inPreflight && editing == null)
          Text(context.l10n.preflightImagingStartsAfter, style: _dim)
        else if (editing == null && !imaging) ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                startAt == null
                    ? context.l10n.planStartsNow
                    : startAt == dark
                    ? context.l10n.planStartsAtDark(_hhmm(startAt))
                    : context.l10n.planStartsAt(_hhmm(startAt)),
                key: const Key('simple-run-starts'),
                style: _dim,
              ),
              if (startAt != null)
                TextButton(
                  key: const Key('simple-run-start-now'),
                  onPressed: () => setState(() {
                    _startNow = true;
                    _pickedStart = null;
                    _picking = false;
                  }),
                  child: Text(context.l10n.planStartNowInstead),
                )
              else if (dark != null)
                TextButton(
                  key: const Key('simple-run-wait-dark'),
                  onPressed: () => setState(() => _startNow = false),
                  child: Text(context.l10n.planWaitForDark(_hhmm(dark))),
                ),
              if (canSchedule && (startAt == null || startAt == dark))
                TextButton(
                  key: const Key('simple-run-pick-time'),
                  onPressed: () => setState(() {
                    _picking = true;
                    _startNow = false;
                    _pickedStart = simpleNextAt(startAt ?? dark ?? now, now);
                  }),
                  child: Text(context.l10n.planPickATime),
                ),
            ],
          ),
          if (_stopsAtDawn(startAt ?? now) case final dawn?)
            Text(context.l10n.planStopsAtDawn(_hhmm(dawn)), style: _dim),
          ?wheel,
        ],
    ];
    Widget save(ButtonStyle? style) => FilledButton(
      key: const Key('simple-run-save'),
      style: style,
      onPressed: run.busy
          ? null
          : () async {
              final ok = await ref
                  .read(simpleRunProvider.notifier)
                  .edit(
                    ref
                        .read(simpleRunProvider)
                        .targets
                        .indexWhere((t) => t.name == editing!.name),
                    steps,
                    gain: ref.read(simpleRunGainProvider),
                    unframe: ref.read(simpleRunUnframeProvider),
                  );
              if (ok) widget.onCreated();
            },
      child: Text(
        run.busy ? context.l10n.planSaving : context.l10n.planSave,
      ),
    );
    Widget queue(ButtonStyle? style) => FilledButton(
      key: const Key('simple-run-queue'),
      style: style,
      onPressed: queueOff
          ? null
          : () async {
              final name = sel.name;
              final l10n = context.l10n;
              final ok = await ref
                  .read(simpleRunProvider.notifier)
                  .create();
              if (!ok || !mounted) return;
              // The sheet stays up for the next pick.
              final n = ref.read(simpleRunProvider).targets.length;
              ref
                  .read(planetariumSelectionProvider.notifier)
                  .set(null);
              setState(
                () => _added = l10n.planTargetAdded(name, n),
              );
            },
      child: Text(
        context.l10n.planAddToQueue,
        textAlign: side ? TextAlign.center : null,
      ),
    );
    Widget start(ButtonStyle? style) => FilledButton(
      key: const Key('simple-run-start'),
      style: style,
      onPressed: inPreflight
          ? (run.sequenceId == null || run.busy
                ? null
                : ref.read(simplePreflightProvider.notifier).next)
          : off
          ? null
          : () async {
              // Not while imaging: Start now only reorders.
              if (!imaging && !await simpleAskPolarAlign(ref)) {
                return;
              }
              if (!mounted) return;
              final ok = await ref
                  .read(simpleRunProvider.notifier)
                  .createAndStart(
                    startAt: imaging ? null : startAt,
                  );
              if (ok) widget.onCreated();
            },
      child: Text(
        inPreflight
            ? switch (preflightNext) {
                SimplePreflightStep.focus => context.l10n.preflightNextFocus,
                SimplePreflightStep.polarAlign =>
                  context.l10n.preflightNextPolarAlign,
                SimplePreflightStep.guide => context.l10n.preflightNextGuide,
                _ => context.l10n.preflightStartImaging,
              }
            : run.busy
            ? context.l10n.planStarting
            : startAt != null && !imaging
            ? context.l10n.planStartAt(_hhmm(startAt))
            : run.sequenceId != null
            ? context.l10n.planStartNow
            : context.l10n.planCreateAndStart,
      ),
    );
    final foot = editing != null
        ? Row(
            spacing: AraSpace.s8,
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: widget.onCreated,
                  child: Text(context.l10n.planCancel),
                ),
              ),
              Expanded(child: save(null)),
            ],
          )
        : Row(
            spacing: AraSpace.s8,
            children: [
              Expanded(
                // Solid, so it reads beside the green Create and start (user,
                // 2026-11-04): button-primary is the fill colour.
                child: queue(
                  FilledButton.styleFrom(
                    backgroundColor: AraColors.buttonPrimary,
                    foregroundColor: AraColors.selectionFg,
                  ),
                ),
              ),
              Expanded(child: start(kSimpleGoStyle)),
            ],
          );
    if (side && !_nightPlan) {
      final l10n = context.l10n;
      void open(_Over? over) => setState(() {
        _over = over;
        _finding = false;
        _suggesting = false;
      });
      final finding = editing == null && typing == null && _finding;
      // Every filter's row at once, as long as they are alike; else a row that
      // opens them one by one.
      final lengths = {for (final s in steps) s.exposureSeconds};
      final counts = {for (final s in steps) s.frameCount};
      final named = steps.firstOrNull?.filterName.isNotEmpty ?? false;
      Widget unlike(String label, Iterable<String> values) => PhoneRow(
        label: label,
        value: values.join(' · '),
        onTap: () => open(_Over.filters),
      );
      final settings = PhoneGroup(
        rows: [
          if (steps.isEmpty)
            PhoneCell(child: filterLines.first)
          else ...[
            if (lengths.length == 1)
              SideChoice<double>(
                id: 'simple-run-exposure-0',
                label: l10n.planSeconds,
                options: [
                  for (final s in sideSeconds(lengths.single))
                    (s, sideSecondsText(s), sideSecondsText(s)),
                ],
                selected: lengths.single,
                onPick: (s) {
                  for (var i = 0; i < steps.length; i++) {
                    plan.setExposure(i, s);
                  }
                },
              )
            else
              unlike(l10n.planSeconds, [
                for (final s in steps) sideSecondsText(s.exposureSeconds),
              ]),
            if (counts.length == 1)
              Padding(
                padding: const EdgeInsets.only(left: 14),
                child: SimpleCountField(
                  id: 'simple-run-frames-0',
                  label: steps.length > 1
                      ? l10n.planFramesEach
                      : l10n.planFrames,
                  value: counts.single,
                  onChanged: (n) {
                    for (var i = 0; i < steps.length; i++) {
                      plan.setFrames(i, n);
                    }
                  },
                ),
              )
            else
              unlike(l10n.planFrames, [
                for (final s in steps) '${s.frameCount}',
              ]),
            // Under the frames it is about: the picture is too narrow for it.
            if (editing == null &&
                selHours != null &&
                simpleFramesThatFit(steps, selHours) < simplePlanTotal(steps))
              PhoneCell(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Text(
                  l10n.planFramesFit(simpleFramesThatFit(steps, selHours)),
                  key: const Key('simple-run-frames-fit'),
                  style: kSimpleUnit.copyWith(color: AraColors.accentBusy),
                ),
              ),
          ],
          SideGain(
            id: 'simple-run-gain',
            value:
                ref.watch(simpleRunGainProvider) ??
                ref.watch(exposureControllerProvider).gain,
            onSet: ref.read(simpleRunGainProvider.notifier).set,
          ),
          if (steps.isNotEmpty)
            PhoneRow(
              key: const Key('simple-run-filters'),
              label: !named
                  ? l10n.planOtherLengths
                  : steps.length == 1
                  ? l10n.deviceFilter
                  : l10n.planFilters,
              value: named ? sideFilters(steps) : null,
              onTap: () => open(_Over.filters),
            ),
        ],
      );
      final queued = run.targets.length;
      final guides = guiderConfigured(
        ref.watch(guiderStatusProvider).value,
        ref.watch(phd2SettingsProvider).value,
      );
      final ways = PhoneGroup(
        rows: [
          SideRow(
            key: const Key('simple-run-queue-open'),
            icon: Icons.notes,
            label: l10n.planQueue,
            value: queued == 0
                ? l10n.planQueueEmpty
                : l10n.planQueueTargets(queued),
            short: queued == 0 ? null : '$queued',
            onTap: () => open(_Over.queue),
          ),
          SideRow(
            key: const Key('simple-night-plan-open'),
            icon: Icons.event_note_outlined,
            label: l10n.planMyNight,
            onTap: () => setState(() {
              _nightPlan = true;
              _over = null;
              _added = null;
            }),
          ),
          Row(
            children: [
              Expanded(
                child: SideRow(
                  key: const Key('simple-run-find'),
                  icon: Icons.search,
                  label: l10n.planFindTarget,
                  chevron: false,
                  onTap: () => setState(() {
                    _finding = true;
                    _over = null;
                  }),
                ),
              ),
              SizedBox.square(
                dimension: 44,
                child: IconButton(
                  key: const Key('simple-run-coordinates'),
                  tooltip: l10n.coordOpen,
                  style: IconButton.styleFrom(
                    backgroundColor: AraColors.bgInput,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.all(
                        Radius.circular(AraRadius.pill),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.location_on_outlined, size: 20),
                  onPressed: _typeCoordinates,
                ),
              ),
            ],
          ),
          SideRow(
            key: const Key('simple-run-options'),
            icon: Icons.tune,
            label: guides || named ? l10n.planGuidingFlats : l10n.planOptions,
            onTap: () => open(_Over.options),
          ),
        ],
      );
      final shown = editing == null ? sel : _selectionOf(editing);
      Widget picture(bool narrow) => ClipRRect(
        borderRadius: BorderRadius.circular(AraRadius.pill),
        child: SideTargetPicture(
          key: Key(
            shown == null ? 'simple-run-no-target' : 'simple-run-target-card',
          ),
          id: 'simple-run-target',
          sel: shown,
          words: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (shown == null) ...[
                if (!narrow) Text(l10n.planSearchOrPick, style: kSimpleText),
                TextButton(
                  key: const Key('simple-run-pick-in-sky'),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                    foregroundColor: AraColors.linkText,
                  ),
                  onPressed: widget.onPickInSky,
                  child: WholeWords(child: Text(l10n.planPickInSky)),
                ),
              ] else
                Flexible(
                  child: WholeWords(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SideName(shown.name, size: narrow ? 15 : 18),
                        if (editing == null)
                          Text(
                            [
                              sel!.belowHorizon || sel.neverRises
                                  ? simpleTargetStatus(sel, l10n)
                                  : l10n.planAltitudeUp(
                                      (sel.altDeg ?? 0).round(),
                                    ),
                              if (selHours != null && !narrow)
                                selHours <= 0
                                    ? l10n.planNotAbove30
                                    : l10n.bestHoursLeft(
                                        selHours.toStringAsFixed(1),
                                      ),
                            ].join(' · '),
                            style: kSimpleUnit.copyWith(
                              color: AraColors.textPrimary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      final length = simpleRunShort(seconds);
      final note = editing != null
          ? Text(
              l10n.planEditTarget(editing.name),
              style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
            )
          : _added != null
          ? Text(
              _added!,
              style: kPhoneText.copyWith(color: AraColors.accentConnected),
            )
          : InkWell(
              key: const Key('simple-run-starts-open'),
              borderRadius: BorderRadius.circular(AraRadius.container),
              onTap: () => open(_Over.options),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${inPreflight || imaging
                        ? length
                        : startAt == null
                        ? l10n.planFootNow(length)
                        : startAt == dark
                        ? l10n.planFootDark(length)
                        : l10n.planFootAt(length, _hhmm(startAt))} ›',
                    key: const Key('simple-run-starts'),
                    style: kPhoneText.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AraColors.linkText,
                    ),
                  ),
                ),
              ),
            );
      final done = FilledButton(
        key: const Key('side-over-done'),
        style: SideFoot.main,
        onPressed: () => open(null),
        child: Text(l10n.planDone),
      );
      final sheet = typing != null
          ? SideOver(
              title: l10n.coordTitle,
              width: 540,
              onClose: _closeCoordinates,
              foot: _coordinatesForm(typing).last,
              children: [
                PhoneCell(
                  // Lower fields: over a keyboard the name and the position are
                  // in view together.
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      inputDecorationTheme: Theme.of(context)
                          .inputDecorationTheme
                          .copyWith(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 3,
                            ),
                            constraints: const BoxConstraints(minHeight: 44),
                          ),
                    ),
                    child: _coordinatesForm(typing)[1],
                  ),
                ),
              ],
            )
          : finding
          ? SideOver(
              field: search.first,
              action: TextButton(
                key: const Key('simple-run-pick-in-sky'),
                onPressed: widget.onPickInSky,
                child: Text(l10n.planPickInSky),
              ),
              width: 660,
              columns: best.isNotEmpty && recent.isNotEmpty ? 2 : 1,
              onClose: () => open(null),
              children: [
                if (_suggesting && search.length > 1)
                  PhoneGroup(rows: search.skip(1).toList())
                else
                  ...lists,
              ],
            )
          : switch (_over) {
              _Over.queue when editing == null => _SideQueue(
                onEdit: (i) {
                  setState(() => _over = null);
                  widget.onEdit?.call(i);
                },
                onAdd: () => setState(() {
                  _over = null;
                  _finding = true;
                }),
                onClose: () => open(null),
              ),
              _Over.filters when steps.isNotEmpty => SideOver(
                title: named ? l10n.planFilters : l10n.planExposure,
                about: '${l10n.planFrameCount(simplePlanTotal(steps))} · $length',
                width: 560,
                columns: 2,
                onClose: () => open(null),
                foot: done,
                lead: named ? filterLines.first : null,
                children: [
                  for (var i = 0; i < steps.length; i++) ...[
                    if (named)
                      PanelHead(steps[i].filterName)
                    else
                      const Divider(),
                    exposure(i),
                    frames(i),
                  ],
                  if (hint != null) ...[
                    const Divider(),
                    PhoneCell(child: totals.first),
                  ],
                ],
              ),
              _Over.options when editing == null => SideOver(
                title: l10n.planOptions,
                width: 560,
                columns: 2,
                onClose: () => open(null),
                foot: done,
                children: [
                  PhoneGroup(
                    rows: [
                      if (inPreflight)
                        PhoneNote(l10n.preflightImagingStartsAfter)
                      else if (!imaging) ...[
                        SideChoice<int>(
                          id: 'simple-run-start',
                          label: l10n.planStartWhen,
                          options: [
                            (0, l10n.planStartNowShort, 'now'),
                            if (dark != null && canSchedule)
                              (1, l10n.planStartDarkShort, 'dark'),
                            if (canSchedule)
                              (
                                2,
                                startAt == null || startAt == dark
                                    ? l10n.planStartTimeShort
                                    : _hhmm(startAt),
                                'time',
                              ),
                          ],
                          selected: startAt == null
                              ? 0
                              : startAt == dark
                              ? 1
                              : 2,
                          onPick: (when) => setState(() {
                            _startNow = when == 0;
                            _picking = when == 2;
                            _pickedStart = when == 2
                                ? simpleNextAt(startAt ?? dark ?? now, now)
                                : null;
                          }),
                        ),
                        ?wheel,
                        if (_stopsAtDawn(startAt ?? now) case final dawn?)
                          PhoneRow(label: l10n.planStopsAtDawn(_hhmm(dawn))),
                      ],
                      const _TargetGuiding(),
                    ],
                  ),
                  PhoneGroup(
                    rows: [
                      const _TargetFlats(),
                      ...framing,
                      if (ref.watch(
                        simpleLiveStackProvider.select(simpleLiveStackRowShown),
                      ))
                        const PhoneCell(child: SimpleLiveStackRow()),
                    ],
                  ),
                ],
              ),
              _ => null,
            };
      final edited = editing?.positionAngleDeg != null;
      return SideLayout(
        share: 0.26,
        top: [
          if (run.error != null || run.noStorage)
            PhoneGroup(rows: [PhoneCell(child: _RunError(run))]),
        ],
        picture: picture,
        columns: [
          // Large text: the foot has room for the buttons alone.
          if (SideFoot.large(context)) note,
          if (editing == null)
            ways
          else if (edited)
            PhoneGroup(rows: framing),
          settings,
        ],
        flex: editing == null || edited ? const [10, 13] : const [1],
        over: sheet,
        onCloseOver: typing != null ? _closeCoordinates : () => open(null),
        foot: SideFoot(
          note: note,
          buttons: editing != null
              ? [
                  FilledButton(
                    style: SideFoot.quiet,
                    onPressed: widget.onCreated,
                    child: Text(l10n.planCancel),
                  ),
                  save(SideFoot.main),
                ]
              : [
                  if (inPreflight)
                    FilledButton(
                      key: const Key('preflight-skip'),
                      style: SideFoot.quiet,
                      onPressed: ref
                          .read(simplePreflightProvider.notifier)
                          .next,
                      child: Text(l10n.simplePreflightSkip),
                    ),
                  // The blue one is the next step: until something is in
                  // the queue, Preflight can only go on by adding to it.
                  queue(
                    inPreflight && run.sequenceId == null
                        ? SideFoot.main
                        : SideFoot.quiet,
                  ),
                  start(SideFoot.main),
                ],
        ),
      );
    }
    if (PhoneLook.of(context) && !_nightPlan) {
      final finding =
          editing == null && typing == null && (_finding || sel == null);
      return PhoneSheetBody(
        foot: foot,
        children: phoneGroups([
          for (final line in [...notAligned, ...news])
            PhoneGroup(
              rows: [
                PhoneCell(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: line,
                ),
              ],
            ),
          if (editing != null) PanelHead(context.l10n.planEditTarget(editing.name)),
          if (typing != null) ..._coordinatesForm(typing),
          if (editing == null && typing == null)
            PhoneGroup(
              rows: [
                PhoneRow(
                  key: const Key('simple-night-plan-open'),
                  leading: const Icon(
                    Icons.event_note_outlined,
                    size: 22,
                    color: AraColors.linkText,
                  ),
                  label: context.l10n.planMyNight,
                  onTap: () => setState(() {
                    _nightPlan = true;
                    _added = null;
                  }),
                ),
                if (finding)
                  ...search.map((line) => PhoneCell(child: line))
                else
                  PhoneRow(
                    key: const Key('simple-run-find'),
                    leading: const Icon(
                      Icons.search,
                      size: 22,
                      color: AraColors.linkText,
                    ),
                    label: context.l10n.planFindTarget,
                    onTap: () => setState(() => _finding = true),
                  ),
              ],
            ),
          if (finding) ...lists,
          if (sel != null && editing == null && typing == null)
            PhoneCell(
              padding: const EdgeInsets.fromLTRB(14, 8, 2, 8),
              child: _TargetCard(
                sel: sel,
                hours: selHours,
                onPickInSky: widget.onPickInSky,
              ),
            )
          else
            const Divider(),
          ...framing,
          ...filterLines,
          for (var i = 0; i < steps.length; i++) ...[
            if (steps[i].filterName.isNotEmpty) PanelHead(steps[i].filterName),
            exposure(i),
            frames(i),
          ],
          if (steps.firstOrNull?.filterName.isNotEmpty ?? false) const Divider(),
          gain,
          for (final line in totals) PhoneCell(child: line),
          if (editing == null) ...const [
            PhoneLoose(child: _TargetFlats()),
            PhoneLoose(child: _TargetGuiding()),
          ],
          const Divider(),
          for (final line in starts)
            PhoneCell(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: line,
            ),
        ]),
      );
    }
    final main = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        // No title: the chip (or Preflight's step strip) already says Plan
        // (user, 2026-11-04); editing names the target.
        if (editing != null)
          Text(
            context.l10n.planEditTarget(editing.name),
            style: _head,
          ),
        // The picked target, whatever list it came from.
        if (sel != null && editing == null && typing == null)
          _TargetCard(
            sel: sel,
            hours: selHours,
            onPickInSky: widget.onPickInSky,
          ),
        if (typing != null) ..._coordinatesForm(typing),
        if (!wide && editing == null && typing == null) ...lists,
        ...search,
        ...framing,
        const Divider(height: 1),
        ...filterLines,
        for (var i = 0; i < steps.length; i++)
          Row(
            // A tile's list folds out below it: its neighbours stay at the top.
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s8,
            children: [
              SizedBox(
                width: nameWidth,
                child: Text(
                  steps[i].filterName.isEmpty ? '—' : steps[i].filterName,
                  style: nameStyle,
                  maxLines: 1,
                ),
              ),
              Expanded(child: exposure(i)),
              Expanded(child: frames(i)),
            ],
          ),
        gain,
        ...totals,
        ...notAligned,
        ...news,
        if (editing == null) ...const [_TargetFlats(), _TargetGuiding()],
        ...starts,
        foot,
      ],
    );
    // Plan my night in place of the plan while it is open.
    final body = _nightPlan
        ? SimpleNightPlanForm(
            onClose: () => setState(() => _nightPlan = false),
            onAdded: (names, firstStartUtc) => setState(() {
              _nightPlan = false;
              _added = context.l10n.planTargetAdded(
                names.join(', '),
                ref.read(simpleRunProvider).targets.length,
              );
              // The queue starts when the first slot does.
              _startNow = false;
              _picking = false;
              _pickedStart = simpleNextAt(firstStartUtc.toLocal(), DateTime.now());
            }),
          )
        : main;
    if (PhoneLook.of(context)) return body;
    if (!wide) return SizedBox(width: 400, child: body);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AraSpace.s16,
      children: [
        SizedBox(
          width: _kListsWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s8,
            children: lists,
          ),
        ),
        SizedBox(width: 400, child: body),
      ],
    );
  }
}

/// A framed target's row: its camera angle, whether the frame sits off the
/// target, and the way back to centered at any angle (#1899).
class _FramingRow extends StatelessWidget {
  const _FramingRow({
    required this.angleDeg,
    required this.offCenter,
    required this.onClear,
    this.onRotate,
    this.onOpen,
  });

  /// Opens the Sky Map on the frame; null where it can't.
  final VoidCallback? onOpen;

  final double angleDeg;
  final bool offCenter;

  /// Null for a target whose own place is not known.
  final VoidCallback? onClear;

  /// Turning the camera to the angle by hand; null for no button.
  final VoidCallback? onRotate;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final angle = angleDeg.toStringAsFixed(0);
    if (PhoneLook.sidewaysOf(context)) {
      return PhoneLines(
        key: const Key('simple-run-framing'),
        line: true,
        children: [
          PhoneRow(
            label: offCenter
                ? l10n.planFramingOffCenter(angle)
                : l10n.planFraming(angle),
            onTap: onOpen,
          ),
          if (onRotate != null)
            PhoneRow(
              key: const Key('simple-run-rotate'),
              label: l10n.planRotateCamera,
              onTap: onRotate,
            ),
          if (onClear != null)
            PhoneRow(
              key: const Key('simple-run-framing-clear'),
              label: l10n.planFramingClear,
              chevron: false,
              onTap: onClear,
            ),
        ],
      );
    }
    return Wrap(
      key: const Key('simple-run-framing'),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AraSpace.s8,
      children: [
        Text(
          offCenter ? l10n.planFramingOffCenter(angle) : l10n.planFraming(angle),
          style: kSimpleText,
        ),
        if (onRotate != null)
          TextButton(
            key: const Key('simple-run-rotate'),
            onPressed: onRotate,
            child: Text(l10n.planRotateCamera),
          ),
        if (onClear != null)
          TextButton(
            key: const Key('simple-run-framing-clear'),
            onPressed: onClear,
            child: Text(l10n.planFramingClear),
          ),
      ],
    );
  }
}

/// Whether a frame at ([raDeg], [decDeg]) sits off a target: more than an
/// arcminute from it. The map follows its box to a few arcseconds.
bool _offCenter(double raDeg, double decDeg, double ra, double dec) =>
    math.max(
      ((raDeg - ra + 540) % 360 - 180).abs() * math.cos(dec * math.pi / 180),
      (decDeg - dec).abs(),
    ) >
    1 / 60;

/// The framing the sky map holds for [sel], as Add to queue will send it;
/// nothing for a target not framed.
class _Framing extends ConsumerWidget {
  const _Framing({required this.sel, required this.onRotate, this.onOpen});

  /// The Sky Map, where a target is framed: a row of its own sideways on a
  /// phone, framed or not.
  final VoidCallback? onOpen;

  final PlanetariumSelection sel;
  final VoidCallback? onRotate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(planFramingProvider);
    if (!simpleFramingFits(f, sel)) {
      return PhoneLook.sidewaysOf(context) && onOpen != null
          ? PhoneRow(
              key: const Key('simple-run-frame'),
              label: context.l10n.planFramingRow,
              value: context.l10n.planFramingCentered,
              onTap: onOpen,
            )
          : const SizedBox.shrink();
    }
    final rotator = ref.watch(rotatorProvider).value?.isConnected ?? false;
    return _FramingRow(
      angleDeg: f.rotationDeg,
      offCenter: _offCenter(
        f.raDeg!,
        f.decDeg!,
        sel.raJ2000Hours * 15,
        sel.decJ2000Deg,
      ),
      onRotate: rotator ? null : onRotate,
      onOpen: onOpen,
      onClear: () {
        ref.read(planFramingProvider.notifier).set(PlanFraming.none);
        ref.read(planetariumCommandProvider.notifier).send({'type': 'frameOff'});
      },
    );
  }
}

/// The framing of [target], in the queue, until Clear framing is pressed (Save
/// then drops it); nothing for a target not framed.
class _EditedFraming extends ConsumerWidget {
  const _EditedFraming(this.target);

  final SimpleTarget target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final angle = target.positionAngleDeg;
    if (angle == null || ref.watch(simpleRunUnframeProvider)) {
      return const SizedBox.shrink();
    }
    return _FramingRow(
      angleDeg: angle,
      offCenter: _offCenter(
        target.framingRaDeg ?? target.raDeg,
        target.framingDecDeg ?? target.decDeg,
        target.raDeg,
        target.decDeg,
      ),
      onClear: target.placeKnown
          ? () => ref.read(simpleRunUnframeProvider.notifier).set(true)
          : null,
    );
  }
}

/// The tiles of one of Plan's lists, two across; on an upright phone the lines
/// of its group.
class _Tiles extends StatelessWidget {
  const _Tiles({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => PhoneLook.of(context)
      ? PhoneLines(line: true, children: children)
      : Wrap(
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: children,
        );
}

/// A target in one of Plan's lists: its name and a line under it; blue when
/// picked, its title dimmed when [greyed] (it doesn't rise above 30° tonight).
class _ListTile extends StatelessWidget {
  const _ListTile({
    super.key,
    required this.width,
    required this.title,
    required this.line,
    required this.selected,
    this.greyed = false,
    required this.onTap,
  });

  final double width;
  final String title;
  final String line;
  final bool selected;
  final bool greyed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AraColors.selectionFg : null;
    if (PhoneLook.of(context)) {
      return Semantics(
        selected: selected,
        child: InkWell(
          onTap: onTap,
          child: PhoneRow(
            label: title,
            sub: line,
            dim: greyed,
            trailing: selected
                ? const Padding(
                    padding: EdgeInsets.only(right: AraSpace.s8),
                    child: Icon(
                      Icons.check,
                      size: 20,
                      color: AraColors.linkText,
                    ),
                  )
                : null,
          ),
        ),
      );
    }
    return Semantics(
      selected: selected,
      child: LayoutBuilder(
        builder: (context, box) => SizedBox(
        // Where two don't fit (a phone upright) each takes the row.
        width: box.maxWidth < 400 ? box.maxWidth : width,
        child: Material(
          color: selected ? AraColors.selectionBg : AraColors.tileFill,
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          child: InkWell(
            borderRadius: BorderRadius.circular(AraRadius.simplePanel),
            onTap: onTap,
            // 52 px at 1x, growing with the user's text size.
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: kSimpleText.copyWith(
                        fontWeight: FontWeight.w600,
                        // White on the blue reads at 4.6:1; greyed is
                        // textSecondary (4.7:1 on a tile).
                        color: fg ?? (greyed ? AraColors.textSecondary : null),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      line,
                      style: _dim.copyWith(
                        fontSize: AraFontSize.simpleCaption,
                        color: fg,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// A target's picture, [size] square: its Album Art, else the survey's cutout,
/// else a drawn placeholder. Decorative: the name beside it says it all.
class SimpleTargetPicture extends ConsumerWidget {
  const SimpleTargetPicture({
    super.key,
    required this.sel,
    this.size = 40,
    required this.id,
  });

  final PlanetariumSelection sel;
  final double size;

  /// Names the keys: '[id]-art', '[id]-survey'.
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manifest = ref.watch(albumManifestProvider).value;
    final catalog = ref.watch(bundledCatalogProvider).value;
    // Null until the manifest and catalog load, or for an object without Art.
    final art = manifest == null || catalog == null
        ? null
        : skyPickArt(sel.designations, sel.name, catalog, manifest);
    if (art != null) {
      return simpleArtCredit(
              context,
              art,
              Key('$id-art-credit'),
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                  child: ColoredBox(
                    color: AraColors.albumArtBackdrop,
                    child: Image.asset(
                      art.asset!,
                      key: Key('$id-art'),
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                      cacheWidth: (size * 3).round(), // 3x (iPad)
                      errorBuilder: (_, _, _) =>
                          SizedBox(width: size, height: size),
                    ),
                  ),
                ),
              ),
            );
    }
                final survey = surveyPicture(ref, sel);
                return survey != null
                    ? SurveyThumb(
                        key: Key('$id-survey'),
                        bytes: survey,
                        size: size,
                        radius: AraRadius.simplePanel,
                      )
                    : ExcludeSemantics(
                        child: Container(
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              AraRadius.simplePanel,
                            ),
                            gradient: const RadialGradient(
                              colors: [
                                AraColors.targetArtGlow,
                                AraColors.targetArtNight,
                              ],
                            ),
                          ),
                          child: Icon(Icons.auto_awesome, size: size / 2),
                        ),
                      );
  }
}

/// The picked target at the top of Plan: art, name, altitude now and the
/// hours it stays above 30° before dawn ([hours] null: unknown, left out).
class _TargetCard extends StatelessWidget {
  const _TargetCard({
    required this.sel,
    required this.hours,
    required this.onPickInSky,
  });

  final PlanetariumSelection sel;
  final double? hours;

  final VoidCallback onPickInSky;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    // Altitude now (or when it rises), then the hours left tonight.
    final hours = this.hours;
    final status = [
      sel.belowHorizon || sel.neverRises
          ? simpleTargetStatus(sel, l)
          : l.planAltitudeUp((sel.altDeg ?? 0).round()),
      if (hours != null)
        hours <= 0
            ? l.planNotAbove30
            : l.planHoursLeft(hours.toStringAsFixed(1)),
    ].join(' · ');
    final phone = PhoneLook.of(context);
    return Container(
      key: const Key('simple-run-target-card'),
      padding: EdgeInsets.only(left: phone ? 0 : AraSpace.s8),
      decoration: BoxDecoration(
        // 25 %: textPrimary reads at 7.9:1 and linkText at 4.7:1 on it over
        // a bright frame (at 32 % linkText fell to 4.4:1). On a phone it is
        // the first line of the plan's own card.
        color: phone ? null : AraColors.selectionTint,
        borderRadius: BorderRadius.circular(AraRadius.simplePanel),
      ),
      child: Row(
        spacing: AraSpace.s8,
        children: [
          SimpleTargetPicture(sel: sel, id: 'simple-run-target'),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Wraps, never cut short: whole up to 2x text.
                Text(
                  designationWithName(
                    // The first catalog designation: the one it was picked
                    // by, not a SIMBAD "NAME ..." identifier.
                    sel.designations.where(isCatalogDesignation).firstOrNull ??
                        '',
                    sel.name,
                  ),
                  style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
                ),
                // textPrimary: textSecondary reads only 4:1 on the tint.
                Text(status, style: kSimpleText),
              ],
            ),
          ),
          TextButton(
            key: const Key('simple-run-pick-in-sky'),
            onPressed: onPickInSky,
            // linkText pinned on the card, not left to the TextButton theme:
            // 4.7:1 on the tint.
            style: TextButton.styleFrom(foregroundColor: AraColors.linkText),
            child: Text(l.planPickInSky),
          ),
        ],
      ),
    );
  }
}

/// The sheet's QUEUE: each target with its tag, frames done of its total and
/// time left, and × for one that hasn't started.
class _QueueList extends ConsumerWidget {
  const _QueueList({required this.run, required this.onEdit, this.moving});
  final SimpleRun run;

  /// Sideways on a phone, over the plan: rows with a picture, and only while
  /// true the handle that moves a target and the × that removes it. Null: the
  /// list as it is everywhere else.
  final bool? moving;

  /// A target that hasn't started, tapped: edit its rows.
  final ValueChanged<int> onEdit;

  /// A row over the plan of a sideways phone: the picture, what it takes, and
  /// when it comes.
  Widget _sideRow(
    BuildContext context,
    int i,
    SimpleTarget t, {
    required int got,
    required double left,
    required String when,
    required VoidCallback? onEdit,
    required VoidCallback? onRemove,
  }) {
    final l10n = context.l10n;
    final total = simplePlanTotal(t.steps);
    final filters = sideFilters(t.steps);
    final takes = [
      run.started
          ? l10n.planCountOf(got, total)
          : t.steps.length == 1
          ? l10n.nightPlanFrames(
              total,
              '${sideSecondsText(t.steps.single.exposureSeconds)} s',
            )
          : l10n.planFrameCount(total),
      if (filters.isNotEmpty) filters,
      if (t.positionAngleDeg case final angle?) '${angle.round()}°',
      if (!t.guide) l10n.planNotGuided,
    ].join(' · ');
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          if (moving! && onEdit != null)
            ReorderableDragStartListener(
              index: i,
              child: Semantics(
                label: l10n.planMoveTarget(t.name),
                child: const SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    Icons.drag_indicator,
                    size: 20,
                    color: AraColors.textSecondary,
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 7),
          Expanded(
            child: InkWell(
              key: Key('simple-run-edit-$i'),
              onTap: onEdit,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  spacing: AraSpace.s12,
                  children: [
                    SimpleTargetPicture(
                      sel: _selectionOf(t),
                      size: 46,
                      id: 'simple-run-queue-$i',
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.name,
                            style: kPhoneText.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(takes, style: kSimpleUnit),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (moving!)
            SizedBox(
              width: 44,
              height: 44,
              child: onRemove == null
                  ? null
                  : IconButton(
                      key: Key('simple-run-remove-$i'),
                      tooltip: l10n.planRemoveFromQueue(t.name),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: onRemove,
                    ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(left: AraSpace.s8, right: 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    simpleRunShort(left),
                    style: kPhoneText.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(when, style: kSimpleUnit),
                ],
              ),
            ),
        ],
      ),
    );
    // The hairline of a [PhoneGroup].
    return i == 0
        ? row
        : DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AraColors.border)),
            ),
            child: row,
          );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(sequenceRunStateProvider).value;
    final ours = run.started && info?.sequenceId == run.sequenceId;
    final captured = ours ? info?.framesCaptured ?? 0 : 0;
    final (rows: progress, current: cur) = simpleProgress(
      run.targets,
      captured,
      block: info?.currentBlockName,
      done: ours ? ref.watch(simplePlanFramesProvider).value : null,
    );
    final notifier = ref.read(simpleRunProvider.notifier);
    // A target that hasn't started can be edited, removed and moved.
    bool open(int i) => !run.started || i > cur;
    bool finished(int i) => run.started && i < cur;
    // The Calibration block has no rows to edit and stays last.
    bool editable(int i) => open(i) && !run.targets[i].calibration;

    Future<void> remove(int i) async {
      final t = run.targets[i];
      final l10n = context.l10n;
      // Read before the await: this row may be gone when it returns.
      final container = ProviderScope.containerOf(context, listen: false);
      await notifier.remove(i);
      if (container.read(simpleRunProvider).sequenceId == null) return;
      container
          .read(simpleMessagesProvider.notifier)
          .show(
            SimpleMessageKind.result,
            l10n.planTargetRemoved(t.name),
            actions: [
              SimpleMessageAction(l10n.planUndo, () => notifier.restore(t, i)),
            ],
          );
    }

    Widget row(int i) {
      final t = run.targets[i];
      final got = progress[i].fold(0, (a, b) => a + b);
      final left = [
        for (var r = 0; r < t.steps.length; r++)
          (t.steps[r].frameCount - progress[i][r]) * t.steps[r].exposureSeconds,
      ].fold(0.0, (a, b) => a + b);
      final content = moving != null
          ? _sideRow(
              context,
              i,
              t,
              got: got,
              left: left,
              when: finished(i)
                  ? context.l10n.planDone
                  : i == cur
                  ? (run.started
                        ? context.l10n.planQueueNow
                        : context.l10n.planQueueFirst)
                  : context.l10n.planQueueThen,
              onEdit: editable(i) ? () => onEdit(i) : null,
              onRemove: open(i) && !run.busy ? () => remove(i) : null,
            )
          : Row(
        spacing: AraSpace.s8,
        children: [
          // A visible handle: dragging it moves the target in the queue.
          SizedBox(
            width: 28,
            height: 44,
            child: editable(i)
                ? ReorderableDragStartListener(
                    index: i,
                    child: Semantics(
                      label: context.l10n.planMoveTarget(t.name),
                      child: const Icon(
                        Icons.drag_indicator,
                        key: null,
                        size: 20,
                        color: AraColors.textSecondary,
                      ),
                    ),
                  )
                : null,
          ),
          // Two lines, to fit the narrow list column; a target that hasn't
          // started opens its rows for editing.
          Expanded(
            child: InkWell(
              key: Key('simple-run-edit-$i'),
              borderRadius: BorderRadius.circular(AraRadius.container),
              onTap: editable(i) ? () => onEdit(i) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.tag ?? t.name,
                    style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '$got / ${simplePlanTotal(t.steps)} · ${simpleRunDuration(left)}'
                    '${t.positionAngleDeg == null ? '' : ' · ${t.positionAngleDeg!.round()}°'}'
                    '${t.guide ? '' : ' · ${context.l10n.planNotGuided}'}',
                    style: _dim.copyWith(fontSize: AraFontSize.simpleCaption),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 44,
            height: 44,
            child: open(i)
                ? IconButton(
                    key: Key('simple-run-remove-$i'),
                    tooltip: context.l10n.planRemoveFromQueue(t.name),
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: run.busy ? null : () => remove(i),
                  )
                : null,
          ),
        ],
      );
      // A swipe left removes it too (the × stays for those who don't swipe).
      final swipe = !open(i) || run.busy
          ? content
          : Dismissible(
              key: ValueKey('simple-run-swipe-${t.name}'),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: AraSpace.s16),
                decoration: BoxDecoration(
                  color: AraColors.emergencyStop,
                  borderRadius: BorderRadius.circular(AraRadius.container),
                ),
                child: Text(
                  context.l10n.planRemove,
                  style: const TextStyle(
                    color: AraColors.onFill,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              // The row goes when the rig confirms, not before.
              confirmDismiss: (_) async {
                await remove(i);
                return false;
              },
              child: content,
            );
      // On iOS and iPadOS a long press lists what the row's tap and × do. The menu wraps the
      // Dismissible: inside it the row would get loose width and the preview would stretch.
      return Material(
        key: ValueKey('simple-run-row-${t.name}'),
        type: MaterialType.transparency,
        child: PlatformContextMenu(
          items: !open(i) || run.busy
              ? const []
              : [
                  // The Calibration block has no rows to edit: only the tap's own targets.
                  if (editable(i))
                    ContextMenuItem(
                      context.l10n.planEditTarget(t.name),
                      Icons.edit_outlined,
                      () => onEdit(i),
                    ),
                  ContextMenuItem(
                    context.l10n.planRemoveFromQueue(t.name),
                    Icons.close,
                    () => remove(i),
                    destructive: true,
                  ),
                ],
          child: swipe,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sideways the little sheet's own title says it.
        if (moving == null)
        Text(
          context.l10n.planQueueHeader(
            run.targets.length,
            simpleRunDuration(
              run.steps.fold(
                0.0,
                (t, s) => t + s.exposureSeconds * s.frameCount,
              ),
            ),
          ),
          style: AraText.caption,
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) {
            if (!open(from) || !open(to)) return; // started ones stay put
            notifier.reorder(from, to);
          },
          children: [
            for (var i = 0; i < run.targets.length; i++)
              KeyedSubtree(
                key: ValueKey('simple-run-item-${run.targets[i].name}'),
                child: KeyedSubtree(
                  key: Key('simple-run-drag-$i'),
                  child: row(i),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A queued target as a selection, for its picture.
PlanetariumSelection _selectionOf(SimpleTarget t) => PlanetariumSelection(
  name: t.name,
  kind: '',
  raHours: t.raDeg / 15,
  decDeg: t.decDeg,
  raJ2000Hours: t.raDeg / 15,
  decJ2000Deg: t.decDeg,
  maxAltDeg: 90,
  designations: [?t.tag],
);

/// Why the last call failed; a missing storage disk offers the full UI's
/// Storage page, where the drive is set up.
class _RunError extends ConsumerWidget {
  const _RunError(this.run);
  final SimpleRun run;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // A pre-flight refusal; a rig failure went out as a pill, and only the
      // storage hint stays here.
      if (run.error case final error?)
        Text(
          error,
          style: kSimpleText.copyWith(color: AraColors.errorText),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
        ),
      if (run.noStorage)
        TextButton(
          onPressed: () {
            // The shell opens Settings over Simple Mode.
            openSettingsPanel(ref, 'session.storage');
          },
          child: Text(context.l10n.planOpenStorage),
        ),
    ],
  );
}

class _NightDone extends ConsumerWidget {
  const _NightDone({
    required this.run,
    required this.info,
  });

  final SimpleRun run;
  final SequenceRunStateInfo info;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One target: the library's count when it answers (its newest session),
    // else the plan-order estimate, which a queue always uses.
    final multi = run.targets.length > 1;
    final filed = multi ? null : runFramesPerFilter(ref, info);
    final est = simpleProgress(
      run.targets,
      info.framesCaptured,
      block: info.currentBlockName,
      done: ref.watch(simplePlanFramesProvider).value,
    ).rows;
    int done(int t, int r) {
      final s = run.targets[t].steps[r];
      if (filed == null) return est[t][r];
      return s.filterName.isEmpty
          ? filed.values.fold(0, (a, b) => a + b)
          : filed[s.filterName] ?? 0;
    }

    final start = info.startedUtc?.toLocal(),
        end = info.completedUtc?.toLocal();
    final stoppedAt = info.state == SequenceRunState.completed
        ? null
        : info.currentInstructionDescription;
    // #1560 — a queue with a dawn stop completed short of its frames, within a
    // sub of that night's dawn: the dawn stop ended it. The daemon starts no
    // frame that would end after dawn, so such a run ends up to a sub early (2
    // min more for the client's sun model and the park). A run waiting for
    // dark started in daylight, so its night begins at dark.
    final site = ref.watch(siteSettingsProvider).value;
    final dawn = start == null || run.dawnStop == null
        ? null
        : restOfNightSpan(site, start)?.to;
    final longestSub = run.steps.fold(
      0.0,
      (s, p) => math.max(s, p.exposureSeconds),
    );
    final short =
        info.framesCaptured < run.steps.fold(0, (n, s) => n + s.frameCount);
    final atDawn =
        info.state == SequenceRunState.completed &&
        short &&
        dawn != null &&
        end != null &&
        !end.isBefore(
          dawn.subtract(
            Duration(seconds: longestSub.round()) + const Duration(minutes: 2),
          ),
        );
    final said = <Widget>[
      Text(context.l10n.planNightDone, style: _head),
      Text(
        [
          if (!multi) run.targetName ?? info.currentTargetName ?? '',
          if (start != null && end != null) ...[
            '${_hhmm(start)} – ${_hhmm(end)}',
            simpleRunDuration(end.difference(start).inSeconds.toDouble()),
          ],
          if (atDawn) context.l10n.planStoppedAtDawn,
          if (info.state == SequenceRunState.stopped)
            context.l10n.planStopped,
          if (info.state == SequenceRunState.failed) context.l10n.planFailed,
        ].where((s) => s.isNotEmpty).join(' · '),
        style: _dim,
      ),
      if (stoppedAt != null && stoppedAt.isNotEmpty)
        Text(
          context.l10n.planStoppedAt(stoppedAt),
          style: kSimpleText.copyWith(color: AraColors.errorText),
        ),
      // A step failed (a go-to refused, say): the night is not a clean
      // finish, and the daemon's reason says what to do.
      if (simpleRunHadErrors(info.reasonCode)) ...[
        Text(
          context.l10n.planSomeStepsFailed,
          style: kSimpleText.copyWith(color: AraColors.errorText),
        ),
        if (info.reasonText case final why? when why.isNotEmpty)
          Text(why, style: _dim),
      ],
    ];
    final frames = <Widget>[
      for (var t = 0; t < run.targets.length; t++) ...[
        if (multi)
          Text(
            run.targets[t].name,
            style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
          ),
        for (var r = 0; r < run.targets[t].steps.length; r++)
          Row(
            children: [
              Expanded(
                child: Text(
                  run.targets[t].steps[r].filterName.isEmpty
                      ? context.l10n.planFrames
                      : run.targets[t].steps[r].filterName,
                  style: _dim,
                ),
              ),
              Text(
                '${done(t, r)} × ${formatExposure(Duration(milliseconds: (run.targets[t].steps[r].exposureSeconds * 1000).round()))}',
                style: kSimpleText,
              ),
            ],
          ),
      ],
    ];
    final calibration = <Widget>[
      if (info.startedUtc case final from?)
        if (info.completedUtc case final to?)
          SimpleNightCalibration(startUtc: from, endUtc: to),
    ];
    Widget again([ButtonStyle? style]) => FilledButton(
      key: const Key('simple-run-new-plan'),
      style: style,
      onPressed: ref.read(simpleRunProvider.notifier).newPlan,
      child: Text(context.l10n.planNewPlan),
    );
    if (PhoneLook.sidewaysOf(context)) {
      Widget card(List<Widget> lines) => PhoneGroup(
        rows: [
          PhoneCell(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: PhoneLines(gap: AraSpace.s8, children: lines),
          ),
        ],
      );
      final first = run.targets.firstOrNull;
      return SideLayout(
        share: 0.26,
        picture: first == null
            ? null
            : (narrow) => ClipRRect(
                borderRadius: BorderRadius.circular(AraRadius.pill),
                child: SideTargetPicture(
                  id: 'simple-run-done',
                  sel: _selectionOf(first),
                  words: SideName(first.name, size: narrow ? 15 : 18),
                ),
              ),
        columns: [
          card(said),
          PhoneLines(
            gap: AraSpace.s8,
            children: [card(frames), if (calibration.isNotEmpty) card(calibration)],
          ),
        ],
        foot: SideFoot(buttons: [again(SideFoot.main)]),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        ...said,
        ...frames,
        ...calibration,
        SizedBox(width: double.infinity, child: again()),
      ],
    );
  }
}

/// The target's flats (#1757, round 2): none, right after its last frame (at
/// its rotator angle), or with the queue's end-of-night flats. Shot from a
/// panel, or a screen the run asks for first.
class _TargetFlats extends ConsumerWidget {
  const _TargetFlats();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final filters = [
      for (final s in ref.watch(simpleRunPlanProvider))
        if (s.filterName.isNotEmpty) s.filterName,
    ];
    if (filters.isEmpty) return const SizedBox.shrink();
    final choice = SimpleSegments<SimpleTargetFlats>(
      keyPrefix: 'simple-run-flats',
      group: l10n.planFlats,
      options: [
        (SimpleTargetFlats.none, l10n.planFlatsNone, 'none'),
        (SimpleTargetFlats.afterTarget, l10n.planFlatsAfterTarget, 'after'),
        (SimpleTargetFlats.endOfNight, l10n.planFlatsEndOfNight, 'end'),
      ],
      selected: ref.watch(simpleRunFlatsProvider),
      onPick: ref.read(simpleRunFlatsProvider.notifier).set,
    );
    final hint = ref.watch(simpleRunFlatsProvider) == SimpleTargetFlats.none
        ? null
        : l10n.planFlatsHint;
    // Sideways a row of the options, its choices in a word each.
    if (PhoneLook.sidewaysOf(context)) {
      return PhoneLines(
        key: const Key('simple-run-flats'),
        children: [
          SideChoice<SimpleTargetFlats>(
            id: 'simple-run-flats',
            label: l10n.planFlats,
            options: [
              (SimpleTargetFlats.none, l10n.deviceOff, 'none'),
              (SimpleTargetFlats.afterTarget, l10n.planFlatsTargetShort, 'after'),
              (SimpleTargetFlats.endOfNight, l10n.planFlatsEndShort, 'end'),
            ],
            selected: ref.watch(simpleRunFlatsProvider),
            onPick: ref.read(simpleRunFlatsProvider.notifier).set,
          ),
          if (hint != null) PhoneNote(hint),
        ],
      );
    }
    if (PhoneLook.of(context)) {
      return PhoneGroup(
        key: const Key('simple-run-flats'),
        head: '${l10n.planFlats} · ${l10n.planFlatsFor(filters.join(', '))}',
        rows: [
          PhoneCell.choice(child: choice),
          if (hint != null) PhoneNote(hint),
        ],
      );
    }
    return Column(
      key: const Key('simple-run-flats'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Row(
          children: [
            Text(l10n.planFlats, style: kSimpleText),
            const SizedBox(width: AraSpace.s8),
            Expanded(
              child: Text(
                l10n.planFlatsFor(filters.join(', ')),
                style: _dim,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        choice,
        if (hint != null) Text(hint, style: _dim),
      ],
    );
  }
}

/// Whether the target is imaged with guiding; only on a rig with a guider.
class _TargetGuiding extends ConsumerWidget {
  const _TargetGuiding();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!guiderConfigured(
      ref.watch(guiderStatusProvider).value,
      ref.watch(phd2SettingsProvider).value,
    )) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final on = ref.watch(simpleRunGuideProvider);
    if (PhoneLook.of(context)) {
      final rows = [
        PhoneRow(
          label: l10n.planGuiding,
          trailing: PhoneSwitch(
            id: 'simple-run-guiding',
            on: on,
            words: (l10n.deviceOn, l10n.deviceOff),
            group: l10n.planGuiding,
            onChanged: ref.read(simpleRunGuideProvider.notifier).set,
          ),
        ),
        if (!on) PhoneNote(l10n.planGuidingOffHint),
      ];
      // Sideways a row of the options, in their group.
      return PhoneLook.sidewaysOf(context)
          ? PhoneLines(key: const Key('simple-run-guiding'), children: rows)
          : PhoneGroup(key: const Key('simple-run-guiding'), rows: rows);
    }
    return Column(
      key: const Key('simple-run-guiding'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Text(l10n.planGuiding, style: kSimpleText),
        SimpleSegments<bool>(
          keyPrefix: 'simple-run-guiding',
          group: l10n.planGuiding,
          options: [(true, l10n.deviceOn, 'on'), (false, l10n.deviceOff, 'off')],
          selected: on,
          onPick: ref.read(simpleRunGuideProvider.notifier).set,
        ),
        if (!on) Text(l10n.planGuidingOffHint, style: _dim),
      ],
    );
  }
}

/// Plan's queue panel beside the rail (a plan square tapped, or the chip
/// while imaging): while imaging the target in hand, its frames, when the
/// queue ends and a bar per filter; then the queue, where a tap edits a target
/// that hasn't started and × deletes it; then Add target. The shutter pauses
/// and, held, stops.
class SimpleRunPanel extends ConsumerWidget {
  const SimpleRunPanel({
    super.key,
    required this.onAdd,
    required this.onEdit,
    this.onMonitor,
  });

  /// Sideways on a phone: opens the Monitor page; null for no button.
  final VoidCallback? onMonitor;

  /// Add target: the plan sheet, to queue another.
  final VoidCallback onAdd;

  /// A queued target tapped: the plan sheet on its rows.
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(simpleRunProvider);
    final info = ref.watch(sequenceRunStateProvider).value;
    final ours = info?.sequenceId == run.sequenceId && run.targets.isNotEmpty;
    final allCaptured = info?.framesCaptured ?? 0;
    final progress = ours
        ? simpleProgress(
            run.targets,
            allCaptured,
            block: info?.currentBlockName,
            done: ref.watch(simplePlanFramesProvider).value,
          )
        : null;
    final target = progress == null ? null : run.targets[progress.current];
    final steps = target?.steps ?? const <FilterPlanStep>[];
    final done = progress?.rows[progress.current] ?? const <int>[];
    final captured = ours ? done.fold(0, (a, b) => a + b) : allCaptured;
    final remaining = info?.estimatedRemainingSeconds;
    final paused = simpleRunPaused(info?.state);
    final mountStopped = ref.watch(simpleMountStoppedProvider);
    final limitReason = ref.watch(simpleMountLimitProvider);
    final imaging = info?.state?.isActive ?? false;
    final liveStackShown = ref.watch(
      simpleLiveStackProvider.select(simpleLiveStackRowShown),
    );
    if (imaging && PhoneLook.sidewaysOf(context)) {
      return _SideRun(onAdd: onAdd, onEdit: onEdit, onMonitor: onMonitor);
    }
    return PanelFrame(
      padding: const EdgeInsets.all(AraSpace.s16),
      width: 248,
          lines: [
            if (imaging) ...[
              Text(
                context.l10n.planImagingTarget(
                  target?.tag ?? target?.name ?? info?.currentTargetName ?? '',
                ),
                style: AraText.caption,
              ),
              Text(
                steps.isEmpty
                    ? context.l10n.planFrameCount(captured)
                    : '$captured / ${simplePlanTotal(steps)}',
                style: const TextStyle(
                  fontSize: AraFontSize.simpleReadingLarge,
                  fontWeight: FontWeight.w300,
                  color: AraColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (paused && mountStopped)
                Text(
                  context.l10n.planMountStopped,
                  style: kSimpleText.copyWith(color: AraColors.accentBusy),
                ),
              // #2044 — the meridian stop (flip off) paused it.
              if (paused && limitReason != null)
                Text(
                  limitReason,
                  key: const Key('simple-run-limit-reason'),
                  style: kSimpleText.copyWith(color: AraColors.errorText),
                ),
              if (remaining != null)
                Text(
                  context.l10n.planEndsLeft(
                    _hhmm(
                      DateTime.now().add(Duration(seconds: remaining.round())),
                    ),
                    simpleRunDuration(remaining),
                  ),
                  style: _dim,
                ),
              // One filter's progress is the headline already.
              if (steps.length > 1)
                Table(
                  columnWidths: const {
                    // As wide as the longest filter name.
                    0: IntrinsicColumnWidth(),
                    1: FlexColumnWidth(),
                    2: FixedColumnWidth(64),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    for (var i = 0; i < steps.length; i++)
                      TableRow(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(
                              right: AraSpace.s8,
                              top: 2,
                              bottom: 2,
                            ),
                            child: Text(
                              steps[i].filterName.isEmpty
                                  ? '—'
                                  : steps[i].filterName,
                              style: kSimpleText.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                            ),
                          ),
                          LinearProgressIndicator(
                            value: done[i] / steps[i].frameCount,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(3),
                            color: done[i] == steps[i].frameCount
                                ? AraColors.accentConnected
                                : AraColors.selectionBg,
                            backgroundColor: AraColors.border.withValues(
                              alpha: 0.8,
                            ),
                          ),
                          Text(
                            '${done[i]} / ${steps[i].frameCount}',
                            style: _dim,
                            textAlign: TextAlign.right,
                          ),
                        ],
                      ),
                  ],
                ),
            ],
            // Under the progress, above the queue; also before Start, to set it.
            // Left out while hidden: an empty child would double the 8 px gap.
            if (PhoneLook.of(context)) const Divider(),
            if (liveStackShown) const SimpleLiveStackRow(),
            // One target imaging is the headline; before that it's the way to edit it.
            if (PhoneLook.of(context)) const Divider(),
            if (run.targets.length > 1 || (run.targets.isNotEmpty && !imaging))
              _QueueList(run: run, onEdit: onEdit),
            if (run.error != null || run.noStorage) _RunError(run),
            if (imaging && paused) ...[
              Text(
                context.l10n.planHintResume,
                style: _dim.copyWith(fontSize: AraFontSize.simpleCaption),
              ),
              TextButton(
                onPressed: () => ref
                    .read(simpleRunProvider.notifier)
                    .resume(recenter: false),
                child: Text(context.l10n.planResumeWithoutRecenter),
              ),
              TextButton(
                onPressed: () =>
                    ref.read(simpleRunProvider.notifier).resume(refocus: true),
                child: Text(context.l10n.planRecenterAndRefocus),
              ),
            ] else if (imaging) ...[
              Text(
                context.l10n.planHintPause,
                style: _dim.copyWith(fontSize: AraFontSize.simpleCaption),
              ),
              // #2172 — the shutter stops the frame in hand; this keeps it.
              // Not while a pause is on its way, nor with no frame in hand
              // (the meridian wait).
              if (!run.pausing && info?.meridianWaitLeft == null)
                TextButton(
                  key: const Key('simple-run-pause-after-frame'),
                  onPressed: run.busy
                      ? null
                      : () => ref
                            .read(simpleRunProvider.notifier)
                            .pauseAfterFrame(),
                  child: Text(context.l10n.planPauseAfterFrame),
                ),
            ],
            if (paused && mountStopped) const _VerifyPosition(),
            // Only while a target (or the flats) is in hand: not in the plan's
            // own start and end steps.
            if (imaging && info?.currentBlockName != null)
              SimpleAskInPlace(
                // Another target: a question left open was about the last one.
                key: ValueKey(info!.currentBlockName),
                id: 'simple-run-skip',
                label: context.l10n.planSkipTarget,
                question: context.l10n.planSkipTargetAsk(
                  info.currentBlockName!,
                ),
                confirm: context.l10n.planSkipTargetConfirm,
                onConfirm: ref.read(simpleRunProvider.notifier).skipTarget,
              ),
            // The plan alone, not Emergency Stop: asks in place (#1911).
            if (imaging)
              SimpleAskInPlace(
                id: 'simple-run-stop',
                label: context.l10n.planStopPlan,
                question: context.l10n.planStopPlanAsk(allCaptured),
                confirm: context.l10n.planStopPlanConfirm,
                stops: true,
                onConfirm: ref.read(simpleRunProvider.notifier).stop,
              ),
            // Solid like the sheet's Add to queue (user, 2026-11-04).
            PanelFoot(child: FilledButton(
              key: const Key('simple-run-add'),
              style: FilledButton.styleFrom(
                backgroundColor: AraColors.buttonPrimary,
                foregroundColor: AraColors.selectionFg,
              ),
              onPressed: onAdd,
              child: Text(context.l10n.planAddTarget),
            )),
          ],
    );
  }
}

/// The queue over Plan on a phone held sideways. A tap on a row edits it; Edit
/// shows the handles that move the targets and the crosses that remove them.
class _SideQueue extends ConsumerStatefulWidget {
  const _SideQueue({
    required this.onEdit,
    required this.onAdd,
    required this.onClose,
  });

  final ValueChanged<int> onEdit;
  final VoidCallback onAdd;
  final VoidCallback onClose;

  @override
  ConsumerState<_SideQueue> createState() => _SideQueueState();
}

class _SideQueueState extends ConsumerState<_SideQueue> {
  bool _moving = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final run = ref.watch(simpleRunProvider);
    final n = run.targets.length;
    return SideOver(
      title: l10n.planQueue,
      about: n == 0 ? null : l10n.planQueueTargets(n),
      width: 340,
      onClose: widget.onClose,
      foot: SideFoot(
        wide: true,
        buttons: [
          if (n > 0)
            FilledButton(
              key: const Key('simple-run-queue-edit'),
              style: SideFoot.quiet,
              onPressed: () => setState(() => _moving = !_moving),
              child: Text(_moving ? l10n.planDone : l10n.planQueueEdit),
            ),
          FilledButton(
            key: const Key('simple-run-queue-add'),
            style: SideFoot.main,
            onPressed: widget.onAdd,
            child: Text(l10n.planAddTarget),
          ),
        ],
      ),
      children: [
        PhoneGroup(
          rows: [
            if (n == 0)
              PhoneNote(l10n.planQueueNothing)
            else
              _QueueList(
                run: run,
                onEdit: widget.onEdit,
                moving: _moving,
              ),
          ],
        ),
      ],
    );
  }
}

/// Plan while it images, on a phone held sideways: the target in hand with its
/// frames and the time to go on the left, what can be done about it on the
/// right. The queue opens from the row of the next target.
class _SideRun extends ConsumerStatefulWidget {
  const _SideRun({
    required this.onAdd,
    required this.onEdit,
    required this.onMonitor,
  });

  final VoidCallback onAdd;
  final ValueChanged<int> onEdit;
  final VoidCallback? onMonitor;

  @override
  ConsumerState<_SideRun> createState() => _SideRunState();
}

class _SideRunState extends ConsumerState<_SideRun> {
  bool _queue = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final run = ref.watch(simpleRunProvider);
    final info = ref.watch(sequenceRunStateProvider).value;
    final notifier = ref.read(simpleRunProvider.notifier);
    final paused = simpleRunPaused(info?.state);
    final mountStopped = ref.watch(simpleMountStoppedProvider);
    final limitReason = ref.watch(simpleMountLimitProvider);
    final at = simpleRunAt(ref);
    final steps = at.target?.steps ?? const <FilterPlanStep>[];
    final total = simplePlanTotal(steps);
    final step = steps.isEmpty ? null : steps[_current(steps, at.rows)];
    final remaining = info?.estimatedRemainingSeconds;
    final now = DateTime.now();
    final target = at.target;
    final name = target?.name ?? info?.currentTargetName ?? '';
    // What the target in hand still takes, of what the whole queue does.
    double takes(SimpleTarget t, [List<int>? done]) => [
      for (final (i, s) in t.steps.indexed)
        (s.frameCount - (done?[i] ?? 0)) * s.exposureSeconds,
    ].fold(0.0, (a, b) => a + b);
    final later = target == null
        ? const <SimpleTarget>[]
        : run.targets.sublist(at.index + 1);
    final next = later.firstOrNull;
    final here = target == null ? 0.0 : takes(target, at.rows);
    final all = here + later.fold(0.0, (t, l) => t + takes(l));
    final nextAt = next == null || remaining == null || all <= 0
        ? null
        : now.add(Duration(seconds: (remaining * here / all).round()));

    Widget picture(bool _) => Material(
      color: AraColors.bgPanel,
      borderRadius: BorderRadius.circular(AraRadius.pill),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SideTargetPicture(
              id: 'simple-run-now',
              sel: target == null ? null : _selectionOf(target),
              words: WholeWords(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SideName(name, size: 18),
                    Text(
                      [
                        total == 0
                            ? l10n.planFrameCount(at.done)
                            : l10n.planFramesDone(at.done, total),
                        if (step != null && step.filterName.isNotEmpty)
                          step.filterName,
                        if (step != null)
                          '${sideSecondsText(step.exposureSeconds)} s',
                      ].join(' · '),
                      key: const Key('simple-run-progress'),
                      style: kSimpleText,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (remaining != null || total > 0) ...[
            const Divider(height: 1, color: AraColors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, AraSpace.s8, 12, 10),
              child: Column(
                spacing: AraSpace.s8,
                children: [
                  if (remaining != null)
                    Row(
                      spacing: AraSpace.s8,
                      children: [
                        Expanded(
                          child: Text(
                            l10n.planToGo(simpleRunShort(remaining)),
                            style: kSimpleText.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          l10n.planEndsAt(
                            _hhmm(
                              now.add(Duration(seconds: remaining.round())),
                            ),
                          ),
                          style: _dim,
                        ),
                      ],
                    ),
                  if (total > 0)
                    LinearProgressIndicator(
                      value: at.done / total,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                      color: paused
                          ? simplePausedColour(ref)
                          : AraColors.linkText,
                      backgroundColor: AraColors.border,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    final pausing = run.pausing && run.pausingAfterFrame;
    final actions = PhoneGroup(
      rows: [
        if (paused && mountStopped)
          PhoneNote(l10n.planMountStopped, color: AraColors.accentBusy),
        // #2044 — the meridian stop (flip off) paused it.
        if (paused && limitReason != null)
          PhoneCell(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Text(
              limitReason,
              key: const Key('simple-run-limit-reason'),
              style: kSimpleText.copyWith(color: AraColors.errorText),
            ),
          ),
        if (paused) ...[
          PhoneNote(l10n.planHintResume),
          PhoneRow(
            label: l10n.planResumeWithoutRecenter,
            chevron: false,
            onTap: () => notifier.resume(recenter: false),
          ),
          PhoneRow(
            label: l10n.planRecenterAndRefocus,
            chevron: false,
            onTap: () => notifier.resume(refocus: true),
          ),
          if (mountStopped)
            const PhoneCell(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: _VerifyPosition(),
            ),
        ]
        // #2172 — the shutter stops the frame in hand; this keeps it. Not with
        // no frame in hand (the meridian wait), nor while the shutter's own
        // pause is on its way. Once asked it shows as on until the run holds.
        else if (pausing || (!run.pausing && info?.meridianWaitLeft == null))
          PhoneRow(
            label: l10n.planPauseAfterFrame,
            trailing: PhoneSwitch(
              key: const Key('simple-run-pause-after-frame'),
              id: 'simple-run-pause-after-frame',
              on: pausing,
              words: (l10n.deviceOn, l10n.deviceOff),
              group: l10n.planPauseAfterFrame,
              onChanged: pausing || run.busy
                  ? null
                  : (_) => notifier.pauseAfterFrame(),
            ),
          ),
        // Only while a target (or the flats) is in hand: not in the plan's
        // own start and end steps.
        if (info?.currentBlockName case final block?)
          SimpleAskInPlace(
            // Another target: a question left open was about the last one.
            key: ValueKey(block),
            id: 'simple-run-skip',
            label: l10n.planSkipTarget,
            question: l10n.planSkipTargetAsk(block),
            confirm: l10n.planSkipTargetConfirm,
            row: true,
            onConfirm: notifier.skipTarget,
          ),
        // The plan alone, not Emergency Stop: asks in place (#1911).
        SimpleAskInPlace(
          key: const ValueKey('stop-plan'),
          id: 'simple-run-stop',
          label: l10n.planStopPlan,
          question: l10n.planStopPlanAsk(info?.framesCaptured ?? 0),
          confirm: l10n.planStopPlanConfirm,
          stops: true,
          row: true,
          onConfirm: notifier.stop,
        ),
        if (run.targets.isNotEmpty)
          PhoneRow(
            key: const Key('simple-run-queue-open'),
            label: next == null ? l10n.planQueue : l10n.planNextTarget(next.name),
            value: next == null
                ? l10n.planQueueTargets(run.targets.length)
                : nextAt == null
                ? null
                : _hhmm(nextAt),
            onTap: () => setState(() => _queue = true),
          ),
      ],
    );
    return SideLayout(
      share: 0.52,
      top: [
        if (run.error != null || run.noStorage)
          PhoneGroup(rows: [PhoneCell(child: _RunError(run))]),
      ],
      picture: picture,
      columns: [
        PhoneLines(
          gap: AraSpace.s8,
          children: [
            actions,
            // One filter's frames are under its picture already.
            if (steps.length > 1)
              PhoneGroup(
                rows: [
                  for (final (i, s) in steps.indexed)
                    PhoneCell(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: _FilterFrames(
                        name: s.filterName.isEmpty ? '—' : s.filterName,
                        done: at.rows[i],
                        of: s.frameCount,
                      ),
                    ),
                ],
              ),
            if (ref.watch(
              simpleLiveStackProvider.select(simpleLiveStackRowShown),
            ))
              const PhoneGroup(rows: [PhoneCell(child: SimpleLiveStackRow())]),
          ],
        ),
      ],
      over: _queue
          ? _SideQueue(
              onEdit: widget.onEdit,
              onAdd: widget.onAdd,
              onClose: () => setState(() => _queue = false),
            )
          : null,
      onCloseOver: () => setState(() => _queue = false),
      foot: SideFoot(
        wide: true,
        buttons: [
          if (widget.onMonitor != null)
            FilledButton(
              key: const Key('simple-run-monitor'),
              style: SideFoot.quiet,
              onPressed: widget.onMonitor,
              child: Text(l10n.planOpenMonitor),
            ),
          FilledButton(
            key: const Key('simple-run-add'),
            style: SideFoot.main,
            onPressed: widget.onAdd,
            child: Text(l10n.planAddTarget),
          ),
        ],
      ),
    );
  }
}

/// The target the running plan is on: its place in the queue, its frames done
/// per row and in all. A run this app has no plan of: its frames alone.
({SimpleTarget? target, int index, List<int> rows, int done}) simpleRunAt(
  WidgetRef ref,
) {
  final run = ref.watch(simpleRunProvider);
  final info = ref.watch(sequenceRunStateProvider).value;
  final captured = info?.framesCaptured ?? 0;
  if (info?.sequenceId != run.sequenceId || run.targets.isEmpty) {
    return (target: null, index: 0, rows: const [], done: captured);
  }
  final (:rows, :current) = simpleProgress(
    run.targets,
    captured,
    block: info?.currentBlockName,
    done: ref.watch(simplePlanFramesProvider).value,
  );
  return (
    target: run.targets[current],
    index: current,
    rows: rows[current],
    done: rows[current].fold(0, (a, b) => a + b),
  );
}

/// Plan's state beside its name, on a phone held sideways: "Running · guiding
/// 0.62″" while it images, that the night's polar alignment is not done before.
class SimplePlanAbout extends ConsumerWidget {
  const SimplePlanAbout({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final run = ref.watch(simpleRunProvider);
    final info = ref.watch(sequenceRunStateProvider).value;
    final state = switch (simpleRunPhase(run, info)) {
      // #1747: no frame in hand while the rig waits out the meridian.
      SimpleRunPhase.imaging when info?.meridianWaitLeft != null =>
        l10n.planWaitingForFlip,
      SimpleRunPhase.imaging => l10n.monitorRunning,
      SimpleRunPhase.pausing when run.pausingAfterFrame =>
        l10n.planPausingAfterFrame,
      SimpleRunPhase.pausing => l10n.planPausing,
      SimpleRunPhase.paused => l10n.planPaused,
      SimpleRunPhase.done => '',
      _ => null,
    };
    if (state != null) {
      final guider = ref.watch(guiderStatusProvider).value;
      final rms = guider?.isCorrecting ?? false ? guider!.rmsTotalArcsec : null;
      return Text(
        rms == null || state.isEmpty
            ? state
            : l10n.planRunningGuiding(state, '${rms.toStringAsFixed(2)}″'),
      );
    }
    // The full UI asks before Run; here it only warns (a permanent pier or a
    // daytime test runs fine unaligned).
    return ref.watch(nightPolarAlignStateProvider) == SetupStepState.done ||
            (ref.watch(simplePermanentPierProvider).value ?? false)
        ? const SizedBox.shrink()
        : Text(
            l10n.planNotPolarAligned,
            style: const TextStyle(color: AraColors.accentBusy),
          );
  }
}

/// A button that asks in the panel itself before it acts, no popup: Stop plan…
/// (the plan's own stop; the mount keeps tracking), Skip this target and a
/// device's Remove.
/// Emergency Stop is the shutters' and the rail-foot Stop's 2 s hold, and
/// shows no such question (ADR 0013 rule 2).
class SimpleAskInPlace extends StatefulWidget {
  const SimpleAskInPlace({
    super.key,
    required this.id,
    required this.label,
    required this.question,
    required this.confirm,
    required this.onConfirm,
    this.keep,
    this.stops = false,
    this.row = false,
  });

  /// A line of a sideways phone's group instead of a button; the two answers
  /// share a line under the question.
  final bool row;

  /// The button's key; the two answers add `-confirm` and `-keep`.
  final String id;
  final String label;
  final String question;
  final String confirm;
  final VoidCallback onConfirm;

  /// The answer that does nothing; null: Keep imaging.
  final String? keep;

  /// Ends the whole plan: in red.
  final bool stops;

  @override
  State<SimpleAskInPlace> createState() => _SimpleAskInPlaceState();
}

class _SimpleAskInPlaceState extends State<SimpleAskInPlace> {
  bool _asking = false;

  Widget _row(BuildContext context) {
    if (!_asking) {
      return Semantics(
        button: true,
        child: InkWell(
          key: Key(widget.id),
          onTap: () => setState(() => _asking = true),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                heightFactor: 1,
                child: Text(
                  widget.label,
                  // Red comes with the question.
                  style: kPhoneText,
                ),
              ),
            ),
          ),
        ),
      );
    }
    // The answers under it are in view as soon as it asks.
    return SideRevealed(
      child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, AraSpace.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s8,
        children: [
          Text(widget.question, style: kSimpleText),
          Row(
            spacing: AraSpace.s8,
            children: [
              Expanded(
                child: FilledButton(
                  key: Key('${widget.id}-keep'),
                  style: SideFoot.quiet,
                  onPressed: () => setState(() => _asking = false),
                  child: WholeWords(
                    child: Text(widget.keep ?? context.l10n.planKeepImaging),
                  ),
                ),
              ),
              Expanded(
                child: FilledButton(
                  key: Key('${widget.id}-confirm'),
                  style: widget.stops
                      ? SideFoot.main.copyWith(
                          backgroundColor: const WidgetStatePropertyAll(
                            AraColors.emergencyStop,
                          ),
                          foregroundColor: const WidgetStatePropertyAll(
                            AraColors.onEmergencyStop,
                          ),
                        )
                      : SideFoot.main,
                  onPressed: () {
                    setState(() => _asking = false);
                    widget.onConfirm();
                  },
                  child: WholeWords(child: Text(widget.confirm)),
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.row) return _row(context);
    if (!_asking) {
      return OutlinedButton(
        key: Key(widget.id),
        style: widget.stops
            ? OutlinedButton.styleFrom(
                foregroundColor: AraColors.errorText,
                side: const BorderSide(color: AraColors.emergencyStop),
              )
            : null,
        onPressed: () => setState(() => _asking = true),
        child: Text(widget.label),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Text(widget.question, style: kSimpleText),
        FilledButton(
          key: Key('${widget.id}-confirm'),
          style: widget.stops
              ? FilledButton.styleFrom(
                  backgroundColor: AraColors.emergencyStop,
                  foregroundColor: AraColors.onEmergencyStop,
                )
              : null,
          onPressed: () {
            setState(() => _asking = false);
            widget.onConfirm();
          },
          child: Text(widget.confirm),
        ),
        TextButton(
          key: Key('${widget.id}-keep'),
          onPressed: () => setState(() => _asking = false),
          child: Text(widget.keep ?? context.l10n.planKeepImaging),
        ),
      ],
    );
  }
}

/// After a mount stop: one 2 s picture, solved, beside the mount's own figures,
/// so the person sees where the mount points before it moves again. Nothing
/// moves (the full UI's Mount stopped dialog asks the same route).
class _VerifyPosition extends ConsumerStatefulWidget {
  const _VerifyPosition();

  @override
  ConsumerState<_VerifyPosition> createState() => _VerifyPositionState();
}

class _VerifyPositionState extends ConsumerState<_VerifyPosition> {
  bool _busy = false;
  List<String> _lines = const [];
  String? _error;

  Future<void> _verify() async {
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    List<String> lines = const [];
    String? error;
    try {
      final api = ref.read(plateSolveApiProvider);
      if (api == null) {
        error = l10n.stopMountNoServer;
      } else {
        lines = (await api.verifyPosition()).lines;
      }
    } catch (e) {
      error = friendlyError(l10n, e, action: l10n.actionTakeVerification);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lines = lines;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        OutlinedButton(
          key: const Key('simple-run-verify'),
          onPressed: _busy ? null : _verify,
          child: Text(_busy ? l10n.planVerifyingPosition : l10n.planVerifyPosition),
        ),
        for (final line in _lines) Text(line, style: _dim),
        if (_error != null)
          Text(_error!, style: kSimpleText.copyWith(color: AraColors.errorText)),
      ],
    );
  }
}

/// A catalog suggestion as a row, 44 pt tall: `name (designation)` (the
/// nickname that matched, when one did) and the magnitude. Plan's search and
/// Simple Mode's search list them.
class SimpleSuggestion extends StatelessWidget {
  const SimpleSuggestion({super.key, required this.hit, required this.onTap});

  final DsoSuggestion hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final o = hit.dso;
    final detail = [
      if (o.magnitude != null)
        context.l10n.planMagnitude(o.magnitude!.toStringAsFixed(1)),
    ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(AraRadius.container),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AraSpace.s12),
          child: Row(
            spacing: AraSpace.s12,
            children: [
              const Icon(
                Icons.search,
                size: 18,
                color: AraColors.textSecondary,
              ),
              // Both wrap, never cut short: whole up to 2x text.
              Flexible(
                flex: 3,
                child: Text(
                  suggestionTitle(hit),
                  style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (detail.isNotEmpty)
                Expanded(
                  child: Text(
                    detail,
                    style: kSimpleText.copyWith(color: AraColors.textSecondary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A filter of the running plan on a sideways phone: its name, a bar and its
/// frames on one line; the bar goes under them where they need the width.
class _FilterFrames extends StatelessWidget {
  const _FilterFrames({
    required this.name,
    required this.done,
    required this.of,
  });

  final String name;
  final int done;
  final int of;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final beside =
          box.maxWidth >= MediaQuery.textScalerOf(context).scale(230);
      final bar = LinearProgressIndicator(
        value: done / of,
        minHeight: 6,
        borderRadius: BorderRadius.circular(3),
        color: done == of ? AraColors.accentConnected : AraColors.selectionBg,
        backgroundColor: AraColors.border,
      );
      final label = Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
      );
      final line = Row(
        spacing: AraSpace.s12,
        children: [
          if (beside) ...[
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.4),
              child: label,
            ),
            Expanded(child: bar),
          ] else
            Expanded(child: label),
          Text('$done / $of', style: _dim),
        ],
      );
      return beside
          ? line
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AraSpace.s4,
              children: [line, bar],
            );
    },
  );
}
