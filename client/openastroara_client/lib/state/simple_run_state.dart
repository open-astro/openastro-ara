import 'dart:async';
import 'dart:math' as math;
import 'package:collection/collection.dart' show DeepCollectionEquality;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/sequence/imaging_run_body.dart';
import '../models/sequence/nina_dom.dart' show childrenOf, withChildren;
import '../models/sequence/queued_targets.dart';
import '../models/sequence/run_start_body.dart';
import '../models/sequence/sequence_summary.dart';
import '../models/server.dart';
import '../services/mount_pose_reason.dart' show MountHomeAsk;
import '../services/refusal.dart' show Refusal;
import '../services/sequence_api.dart' show SequenceClient;
import 'equipment/filter_wheel_state.dart';
import 'guider/guider_state.dart' show guiderStatusProvider;
import 'planning/suggested_sub.dart';
import 'saved_server_state.dart';
import 'sequencer/create_imaging_run.dart';
import 'sequencer/rig_capabilities_state.dart';
import 'sequencer/sequence_editor_state.dart' show resumeWithEdits, sequenceEditorProvider;
import 'sequencer/sequence_list_state.dart';
import 'settings/filter_set_state.dart';
import 'simple_messages_state.dart';
import 'stop_state.dart';
import 'simple_run_end.dart';
import 'simple_start_hour.dart';
import 'time_sync_state.dart';
import 'settings/imaging_defaults_state.dart';
import 'settings/phd2_settings_state.dart' show phd2SettingsProvider;
import 'settings/safety_policies_state.dart';
import 'settings/site_settings_state.dart';
import '../services/dso_catalog_service.dart'
    show
        CatalogNameIndex,
        PlanningDso,
        bestCatalogDesignation,
        catalogTag,
        designationKey,
        findCatalogObject;
import '../services/custom_targets_service.dart' show CustomTarget;
import 'simple_recent_state.dart' show bundledNameIndexProvider;
import 'sky_atlas/custom_targets_state.dart';
import 'sky_atlas/dso_catalog_state.dart';
import 'sky_atlas/plan_framing_state.dart';
import 'sky_atlas/planetarium_selection_state.dart';
import 'sky_atlas/tonight_sky_state.dart';
import '../services/tonight_sky_api.dart' show TonightFilterAdvice;
import '../util/mosaic_geometry.dart' show MosaicGridX;
import '../util/session_planner.dart' show SessionOverheads, SessionPlanTarget;
import '../l10n/l10n.dart';
import 'alarm/local_emergency_stop_state.dart';
import 'app_locale_state.dart';
import '../util/dedupe_catalog.dart' show separationArcmin;
import '../util/friendly_error.dart';
import '../util/planned_start.dart';
import '../util/sky_tonight.dart'
    show
        darkStart,
        dawnStopFor,
        nextRiseUtc,
        restOfNightSpan;
import '../widgets/sequencer/target_plan_dialog.dart'
    show planFrameCount, planOptionsAvailable;
import 'ws/ws_providers.dart';
import '../models/ws_event_types.dart';
import '../widgets/stop_mount_overlay.dart' show slewStopPausesPlan;

export 'simple_run_end.dart';
export 'simple_start_hour.dart';

/// The filters of a first plan: LRGB when the set has any of it, else the
/// narrowband filters, else every filter; one unnamed row when there is no
/// choice to make (OSC) or the rig cannot change filters ([canChangeFilters]
/// false: every row would shoot through the same glass).
List<String> _planFilters(
  List<PlanningFilter> filters, {
  required bool canChangeFilters,
}) {
  if (!canChangeFilters || !planOptionsAvailable(filters)) return const [''];
  final picked = switch (_ofKinds(filters, const [
    FilterKind.l,
    FilterKind.r,
    FilterKind.g,
    FilterKind.b,
  ])) {
    [] => _ofKinds(filters, _narrowband),
    final broad => broad,
  };
  return picked.isNotEmpty ? picked : [for (final f in filters) f.name];
}

const _narrowband = [FilterKind.ha, FilterKind.oiii, FilterKind.sii];

/// The set's first filter of each of [kinds], by name.
List<String> _ofKinds(List<PlanningFilter> filters, List<FilterKind> kinds) => [
  for (final k in kinds) ?filters.where((f) => f.kind == k).firstOrNull?.name,
];

/// The first plan for a filter set ([_planFilters]), each filter at its own
/// sub ([subFor], #1532). The rows split [remainingDarkHours] (60 frames
/// without a window) evenly. Pure — unit-tested.
List<FilterPlanStep> simpleRunDefaultPlan(
  List<PlanningFilter> filters,
  double Function(String filterName) subFor, {
  double? remainingDarkHours,
  bool canChangeFilters = true,
}) {
  final names = _planFilters(filters, canChangeFilters: canChangeFilters);
  return [
    for (final name in names)
      FilterPlanStep(
        filterName: name,
        exposureSeconds: subFor(name),
        frameCount: planFrameCount(
          subFor(name),
          remainingDarkHours: remainingDarkHours,
          filterCount: names.length,
        ),
      ),
  ];
}

/// The rows a slot of the session planner ([planImagingSession]) becomes in
/// Simple's plan (Plan my night): each filter at its own sub ([subFor]), with
/// an equal share of the slot's time and at least one frame. A narrowband
/// target takes Hα, OIII and SII, a dual-band one the duo or tri-band filter,
/// when the set has them; anything else takes the first plan's filters
/// ([simpleRunDefaultPlan]). Pure — unit-tested.
List<FilterPlanStep> simpleNightPlanSteps(
  SessionPlanTarget slot,
  SessionOverheads overheads,
  List<PlanningFilter> filters,
  SuggestedSub Function(String filterName) subFor, {
  bool canChangeFilters = true,
}) {
  final advised = !canChangeFilters || !planOptionsAvailable(filters)
      ? const <String>[]
      : switch (slot.object.filterAdvice) {
          TonightFilterAdvice.narrowband => _ofKinds(filters, _narrowband),
          TonightFilterAdvice.duoband => _ofKinds(filters, const [
            FilterKind.duo,
            FilterKind.tri,
          ]),
          _ => const <String>[],
        };
  final names = advised.isNotEmpty
      ? advised
      : _planFilters(filters, canChangeFilters: canChangeFilters);
  final hours = slot.hours / slot.mosaic.panelCount;
  int frames(SuggestedSub sub) => sub.recommended
      ? math.max(1, overheads.subsIn(hours, sub.seconds) ~/ names.length)
      // The default exposure can be a few seconds: a plan row's usual bounds.
      : planFrameCount(
          sub.seconds,
          remainingDarkHours: hours,
          filterCount: names.length,
        );
  return [
    for (final name in names)
      FilterPlanStep(
        filterName: name,
        exposureSeconds: subFor(name).seconds,
        frameCount: frames(subFor(name)),
      ),
  ];
}

int simplePlanTotal(List<FilterPlanStep> steps) =>
    steps.fold(0, (n, s) => n + s.frameCount);

/// How many of the plan's frames fit in [hoursLeft] (above 30°, before
/// dawn): each row gets an equal share of the hours, as `planFrameCount`
/// splits them, and fits `share / sub length` frames, never more than typed.
/// Pure — unit-tested.
int simpleFramesThatFit(List<FilterPlanStep> steps, double hoursLeft) {
  if (steps.isEmpty) return 0;
  final share = hoursLeft * 3600 / steps.length;
  return steps.fold(
    0,
    (n, s) =>
        n +
        (s.exposureSeconds <= 0
            ? s.frameCount
            : math.min(s.frameCount, share ~/ s.exposureSeconds)),
  );
}

/// The plan square's name for a target: a standalone region's own tag (its
/// name ends "(Simeis 147)"), else its best designation
/// ([bestCatalogDesignation]); null when it has none (the square shows the
/// name). Pure — unit-tested.
String? simpleTargetTag(String name, List<String> designations) {
  final own = RegExp(r'\(([^()]+)\)\s*$').firstMatch(name)?[1];
  if (own != null) {
    final first = own.split(' / ').first.trim();
    return catalogTag(first)?.$2 ?? first;
  }
  final best = bestCatalogDesignation(designations);
  return best == null ? null : catalogTag(best)!.$2;
}

/// A name as a framing and a selection share it: without a leading `NAME `
/// or `*`, trimmed.
String _cleanName(String d) {
  var n = d.trim();
  if (n.startsWith('NAME ')) n = n.substring(5);
  if (n.startsWith('*')) n = n.substring(1);
  return n.trim();
}

/// Whether [f] frames [sel]: on, with a centre, named by the Target's name or
/// one of its designations (#1899), and made for the same place: a typed Target
/// may carry the name of an object somewhere else. Pure — unit-tested.
bool simpleFramingFits(PlanFraming f, PlanetariumSelection sel) =>
    f.hasTarget &&
    (_cleanName(f.name) == _cleanName(sel.name) ||
        sel.designations.any((d) => _cleanName(f.name) == _cleanName(d))) &&
    switch ((f.targetRaDeg, f.targetDecDeg)) {
      // The catalogs place a large object a few arcminutes apart.
      (final ra?, final dec?) =>
        separationArcmin(ra, dec, sel.raJ2000Hours * 15, sel.decJ2000Deg) <= 30,
      _ => _frameReaches(
        f.raDeg!,
        f.decDeg!,
        sel.raJ2000Hours * 15,
        sel.decJ2000Deg,
      ),
    };

/// Whether a frame centred at ([raDeg], [decDeg]) can have been made for a
/// target at ([ra], [dec]), when nothing says what it was made for.
bool _frameReaches(double raDeg, double decDeg, double ra, double dec) =>
    separationArcmin(raDeg, decDeg, ra, dec) <= 5 * 60;

/// Tonight's dark hours left for the picked target, from the ranking; null
/// when the ranking doesn't have it.
// shortcut: matched by name, so a search pick named unlike the ranking ("M 31")
// gets the 60-frame fallback; match by position if that bites.
final simpleDarkHoursProvider = Provider<double?>((ref) {
  final name = ref.watch(planetariumSelectionProvider.select((s) => s?.name));
  final hours = (ref.watch(tonightSkyProvider).value ?? const [])
      .where((o) => o.name == name)
      .firstOrNull
      ?.remainingHours;
  return hours != null && hours > 0 ? hours : null;
});

/// The sub a row of the plan starts at, by filter, on the picked target
/// (#1532).
final simpleSuggestedSubProvider =
    Provider<SuggestedSub Function(String filterName)>((ref) {
      final inputs = ref.watch(suggestedSubInputsProvider);
      final at = ref.watch(
        planetariumSelectionProvider.select(
          (s) => s == null ? null : (s.raJ2000Hours * 15, s.decJ2000Deg),
        ),
      );
      return (filterName) =>
          inputs.of(filterName: filterName, raDeg: at?.$1, decDeg: at?.$2);
    });

/// The plan the sheet edits: one row per filter, at the suggested sub and with
/// an equal share of the target's dark window. A new target, a setting or the
/// time refits the rows; a length the user set stays until they change it, a
/// count until they pick another target.
class SimpleRunPlanNotifier extends Notifier<List<FilterPlanStep>> {
  /// A queued target's rows ([load]): nothing but the user changes them.
  bool _loaded = false;

  /// The filters whose length, or count, the user set.
  final _setSubs = <String>{}, _setFrames = <String>{};

  @override
  List<FilterPlanStep> build() {
    _loaded = false;
    _setSubs.clear();
    _setFrames.clear();
    ref.listen(
      planetariumSelectionProvider.select(
        (s) => (s?.name, s?.raJ2000Hours, s?.decJ2000Deg),
      ),
      (_, _) {
        _setFrames.clear();
        _refit();
      },
    );
    ref.listen(simpleDarkHoursProvider, (_, _) => _refit());
    ref.listen(simpleSuggestedSubProvider, (_, _) => _refit());
    // A re-read of the settings assigns new objects (they have no ==), so
    // only a real change of filters starts the rows afresh, and never under a
    // queued target's own rows.
    _seededFrom = _seed;
    void reread() {
      final now = _seed;
      if (now == _seededFrom) return;
      _seededFrom = now;
      _reseed();
    }

    ref.listen(filterSetProvider, (_, _) => reread());
    ref.listen(imagingDefaultsProvider, (_, _) => reread());
    ref.listen(filterWheelProvider.select((w) => w.value != null), (_, _) => _reseed());
    return _defaults();
  }

  // What the rows are made for: the rig's copies, not an unsaved edit.
  late (String, bool) _seededFrom;
  (String, bool) get _seed => (
    [for (final f in _filters) '${f.name}/${f.kind}'].join('|'),
    _hasDefaults,
  );
  List<PlanningFilter> get _filters =>
      ref.read(filterSetProvider.notifier).saved?.filters ?? const [];
  bool get _hasDefaults =>
      ref.read(imagingDefaultsProvider.notifier).saved != null;
  double? get _darkHours => ref.read(simpleDarkHoursProvider);
  double _suggested(String filterName) =>
      ref.read(simpleSuggestedSubProvider)(filterName).seconds;

  // No rows while the imaging defaults are not loaded (ADR 0015: no client
  // default gain or offset, nor a sub without a recommendation); the rig's
  // copy brings them.
  List<FilterPlanStep> _defaults() => !_hasDefaults
      ? const []
      : simpleRunDefaultPlan(
          _filters,
          _suggested,
          remainingDarkHours: _darkHours,
          // A wheel the daemon retains, connected or not (readRigCapabilities' rule).
          canChangeFilters: ref.read(filterWheelProvider).value != null,
        );

  void _reseed() {
    if (_loaded) return;
    final was = {for (final s in state) s.filterName: s};
    final rows = _defaults();
    final names = {for (final s in rows) s.filterName};
    _setSubs.retainAll(names);
    _setFrames.retainAll(names);
    state = [for (final s in rows) was[s.filterName] ?? s];
    _refit();
  }

  /// Every row at its suggested sub and its share of the window, but for what
  /// the user set.
  void _refit() {
    if (_loaded) return;
    final rows = [
      for (final s in state)
        _fit(
          s,
          _setSubs.contains(s.filterName)
              ? s.exposureSeconds
              : _suggested(s.filterName),
        ),
    ];
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].exposureSeconds != state[i].exposureSeconds ||
          rows[i].frameCount != state[i].frameCount) {
        state = rows;
        return;
      }
    }
  }

  FilterPlanStep _fit(FilterPlanStep s, double exposureSeconds) =>
      FilterPlanStep(
        filterName: s.filterName,
        exposureSeconds: exposureSeconds,
        frameCount: _setFrames.contains(s.filterName)
            ? s.frameCount
            : planFrameCount(
                exposureSeconds,
                remainingDarkHours: _darkHours,
                filterCount: state.length,
              ),
      );

  void _set(int i, {double? exposureSeconds, int? frameCount}) => state = [
    for (var j = 0; j < state.length; j++)
      j == i
          ? FilterPlanStep(
              filterName: state[j].filterName,
              exposureSeconds: exposureSeconds ?? state[j].exposureSeconds,
              frameCount: frameCount ?? state[j].frameCount,
            )
          : state[j],
  ];

  /// Editing a queued target: its rows, to change and save back.
  void load(List<FilterPlanStep> steps) {
    _loaded = true;
    state = [...steps];
  }

  // Without a window the count the user set stays.
  void setExposure(int i, double seconds) {
    final name = state[i].filterName;
    _setSubs.add(name);
    if (_darkHours == null) {
      _set(i, exposureSeconds: seconds);
      return;
    }
    _setFrames.remove(name);
    state = [
      for (var j = 0; j < state.length; j++)
        j == i ? _fit(state[j], seconds) : state[j],
    ];
  }

  void setFrames(int i, int count) {
    _setFrames.add(state[i].filterName);
    _set(i, frameCount: count);
  }

  /// Use all: every row at its suggestion ([seconds], null for a row without
  /// one), and following it again.
  void useSuggested(List<double?> seconds) {
    for (final (i, s) in seconds.indexed) {
      if (s == null) continue;
      if (s != state[i].exposureSeconds) setExposure(i, s);
      _setSubs.remove(state[i].filterName);
    }
  }

  // The last row stays: a run needs something to take.
  void remove(int i) {
    if (state.length <= 1) return;
    _setSubs.remove(state[i].filterName);
    _setFrames.remove(state[i].filterName);
    state = [...state]..removeAt(i);
    _refit();
  }

  /// A row more, at its own filter's suggested sub. In a queued target's rows
  /// it takes the last one's count; the others stay.
  void add(String filterName) {
    if (state.isEmpty) return;
    final sub = _suggested(filterName);
    state = [
      ...state,
      FilterPlanStep(
        filterName: filterName,
        exposureSeconds: sub,
        frameCount: state.last.frameCount,
      ),
    ];
    _refit();
  }
}

final simpleRunPlanProvider =
    NotifierProvider<SimpleRunPlanNotifier, List<FilterPlanStep>>(
      SimpleRunPlanNotifier.new,
    );

/// The gain of the plan in Plan's sheet: seeded from the camera's when the
/// sheet opens (or the edited target's), changed there without touching the
/// camera's.
class SimpleRunGainNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  /// The gain the sheet opened with: an edit compares against this, not the
  /// camera's gain now, which another client may change meanwhile (#1572).
  int? seeded;

  void set(int? g) => state = g;

  void seed(int? g) {
    seeded = g;
    state = g;
  }
}

final simpleRunGainProvider = NotifierProvider<SimpleRunGainNotifier, int?>(
  SimpleRunGainNotifier.new,
);

/// Plan's sheet editing a framed target in the queue: Save drops its framing
/// (centered on the target again, at any camera angle).
class SimpleRunUnframe extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final simpleRunUnframeProvider = NotifierProvider<SimpleRunUnframe, bool>(
  SimpleRunUnframe.new,
);

/// When a target's flats are shot (#1757, round 2): not at all, right after
/// its last frame (at its rotator angle), or with the queue's end-of-night
/// flats.
enum SimpleTargetFlats { none, afterTarget, endOfNight }

/// The Plan sheet's Flats choice for the target it queues.
final simpleRunFlatsProvider =
    NotifierProvider<SimpleRunFlatsNotifier, SimpleTargetFlats>(
      SimpleRunFlatsNotifier.new,
    );

class SimpleRunFlatsNotifier extends Notifier<SimpleTargetFlats> {
  @override
  SimpleTargetFlats build() => SimpleTargetFlats.none;
  void set(SimpleTargetFlats v) => state = v;
}

/// The Plan sheet's Guiding choice for the target it queues. On for each new
/// target: one left off must not take the guiding from the next.
final simpleRunGuideProvider = NotifierProvider<SimpleRunGuideNotifier, bool>(
  SimpleRunGuideNotifier.new,
);

class SimpleRunGuideNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(planetariumSelectionProvider.select((s) => s?.name));
    return true;
  }

  void set(bool v) => state = v;
}

/// One target in Simple Mode's queue: its name, the plan square's tag, its
/// rows (to split the progress per filter), its position (to queue it again)
/// and, queued below the horizon, when it rises.
class SimpleTarget {
  const SimpleTarget({
    required this.name,
    this.tag,
    this.steps = const [],
    this.raDeg = 0,
    this.decDeg = 0,
    this.rise,
    this.gain,
    this.calibration = false,
    this.flats = SimpleTargetFlats.none,
    this.guide = true,
    this.positionAngleDeg,
    this.angleChosen = true,
    this.framingRaDeg,
    this.framingDecDeg,
    this.placeKnown = true,
  });

  final String name;

  /// False for a framed target read off the rig, which holds the framing's
  /// centre only, until its own place is found by name: [raDeg], [decDeg] are
  /// that centre then, and there is nothing to go back to without it.
  final bool placeKnown;

  /// #1899 — the planetarium framing this Target was queued with: the dialed
  /// angle (east of north) and the framing centre (J2000 degrees). All null:
  /// a plain centred go-to on [raDeg], [decDeg]. Kept with the Target so edit
  /// and Undo rebuild its block as it was queued, whatever the page holds now.
  final double? positionAngleDeg;
  final double? framingRaDeg;
  final double? framingDecDeg;

  /// False: framed, and the angle left at the dial's 0°. That is no angle to
  /// ask for, except for a mosaic, whose panels only fit together at it.
  final bool angleChosen;

  /// The angle the camera has to stand at; null for any (#2344).
  double? get turnToDeg => angleChosen ? positionAngleDeg : null;

  /// When this target's flats are shot (#1757).
  final SimpleTargetFlats flats;

  /// False: imaged without guiding.
  final bool guide;

  /// #1757 — one of the Queue's blocks after the targets (ADR 0010 rule 4):
  /// the end-of-night flats ([kEndFlatsBlockName]) or the Calibration block
  /// (darks and bias). No sky, no edit; they stay last, flats first.
  final bool calibration;

  /// The plan's own gain (seeded from the camera's when the sheet opened);
  /// null: the profile's default. Fixed once queued: changing the camera's
  /// gain later doesn't touch a queued or running target.
  final int? gain;

  /// The catalog tag for the plan square (null: its name).
  final String? tag;
  final List<FilterPlanStep> steps;

  /// The frames its After target flats add to the session's count: one set
  /// per filter row, as the block shoots them.
  int get flatFrames => flats == SimpleTargetFlats.afterTarget
      ? steps.where((s) => s.filterName.isNotEmpty).length * kSimpleFlatFrames
      : 0;

  /// J2000.
  final double raDeg;
  final double decDeg;

  /// When it rises, if it was below the horizon when queued.
  // shortcut: the client holds the start; the daemon waiting for the rise
  // itself needs ALP-4857.
  final DateTime? rise;

  SimpleTarget withTag(String? tag) => _with(tag: tag);

  /// With its own place, which the rig's framed block does not hold.
  SimpleTarget withPlace(double raDeg, double decDeg) =>
      _with(raDeg: raDeg, decDeg: decDeg, placeKnown: true);

  SimpleTarget _with({
    String? tag,
    double? raDeg,
    double? decDeg,
    bool? placeKnown,
  }) => SimpleTarget(
    name: name,
    tag: tag ?? this.tag,
    steps: steps,
    raDeg: raDeg ?? this.raDeg,
    decDeg: decDeg ?? this.decDeg,
    placeKnown: placeKnown ?? this.placeKnown,
    rise: rise,
    gain: gain,
    calibration: calibration,
    flats: flats,
    guide: guide,
    positionAngleDeg: positionAngleDeg,
    angleChosen: angleChosen,
    framingRaDeg: framingRaDeg,
    framingDecDeg: framingDecDeg,
  );

  /// Still below the horizon at [now].
  bool waiting(DateTime now) => rise != null && now.isBefore(rise!);
}

/// #1875 — the rig's own count of the frames done per row of each target of
/// Simple Mode's running queue, by the target's name: read again when a frame
/// lands or the next target starts. Null for a queue of one, which needs none,
/// and from an older daemon.
final simplePlanFramesProvider =
    FutureProvider.autoDispose<Map<String, List<int>>?>((ref) async {
      final id = ref.watch(
        simpleRunProvider.select(
          (r) => r.targets.length > 1 ? r.sequenceId : null,
        ),
      );
      (String?, String?, String?, int) place(
        AsyncValue<SequenceRunStateInfo?> v,
      ) => (
        v.value?.sequenceId,
        v.value?.runId,
        v.value?.currentBlockName,
        v.value?.planFramesDone ?? 0,
      );
      final picked = ref.watch(sequenceRunStateProvider.select(place));
      // In the full UI the queue runs on while another sequence is open.
      final elsewhere =
          id != null &&
          picked.$1 != id &&
          ref.watch(rigRunsProvider.select((r) => r[id]?.isActive ?? false));
      final at = elsewhere
          ? ref.watch(rigRunProvider(id).select(place))
          : picked;
      if (id == null || at.$1 != id || at.$4 == 0 && at.$3 == null) return null;
      try {
        return await ref.watch(sequenceApiProvider)?.getPlanFrames(id);
      } catch (_) {
        // The count in plan order stands in, until the next frame asks again.
        return null;
      }
    });

/// Frames done per row of each target, and the target the run is on.
typedef SimpleProgress = ({List<List<int>> rows, int current});

/// How far the queue is. [captured] frames in plan order, which is right until
/// a target ends short of its frames (skipped, set, or dawn); then [done], the
/// rig's count by target, and [block], the one that runs now, say where the
/// next one starts. Pure — unit-tested.
SimpleProgress simpleProgress(
  List<SimpleTarget> targets,
  int captured, {
  String? block,
  Map<String, List<int>>? done,
}) {
  final inOrder = (
    rows: simpleTargetProgress(targets, captured),
    current: simpleCurrentTarget(targets, captured),
  );
  if (done == null || targets.length < 2) return inOrder;
  List<int>? of(SimpleTarget t) => switch (done[t.name]) {
    final d? when d.length == t.steps.length => d,
    _ => null,
  };
  var at = targets.indexWhere((t) => t.name == block);
  final running = at >= 0;
  // Between two targets, or after the last: the last one with a frame.
  if (!running) {
    at = math.max(
      0,
      targets.lastIndexWhere((t) => of(t)?.any((n) => n > 0) ?? false),
    );
  }
  var left = captured;
  final behind = <List<int>>[];
  for (final t in targets.take(at)) {
    final rows = of(t);
    if (rows == null) return inOrder;
    final got = rows.fold(0, (a, b) => a + b);
    // A target cut short took no After target flats.
    left -= got + (got < simplePlanTotal(t.steps) ? 0 : t.flatFrames);
    behind.add(rows);
  }
  final rest = targets.sublist(at);
  left = math.max(0, left);
  return (
    rows: [...behind, ...simpleTargetProgress(rest, left)],
    current: at + (running ? 0 : simpleCurrentTarget(rest, left)),
  );
}

/// Frames done per row of each target, the targets and their rows running in
/// order. Pure — unit-tested.
List<List<int>> simpleTargetProgress(List<SimpleTarget> targets, int captured) {
  var left = captured;
  final out = <List<int>>[];
  for (final t in targets) {
    final rows = <int>[];
    for (final s in t.steps) {
      final done = math.min(left, s.frameCount);
      left -= done;
      rows.add(done);
    }
    // The daemon counts every frame of the session: the target's own After
    // target flats come off the count before the next target's lights.
    left -= math.min(left, t.flatFrames);
    out.add(rows);
  }
  return out;
}

/// The target the run is on: the first not yet full (its flats included),
/// else the last. Pure — unit-tested.
int simpleCurrentTarget(List<SimpleTarget> targets, int captured) {
  var left = captured;
  for (var i = 0; i < targets.length; i++) {
    final total = simplePlanTotal(targets[i].steps) + targets[i].flatFrames;
    if (left < total) return i;
    left -= total;
  }
  return math.max(0, targets.length - 1);
}

/// A mosaic from Simple Mode's Framing card, as the sky page sends it: its
/// target, the box's centre and angle, and each panel's J2000 centre in the
/// order they are shot (row by row), with the grid behind them.
class SimpleMosaic {
  const SimpleMosaic({
    required this.name,
    required this.raDeg,
    required this.decDeg,
    required this.rotationDeg,
    required this.panels,
    this.grid,
  });

  final String name;
  final double raDeg;
  final double decDeg;
  final double rotationDeg;
  final List<({double raDeg, double decDeg})> panels;
  final ({int cols, int rows, double overlapPercent})? grid;

  /// The page's `addMosaic` event, or null when it holds no mosaic. Pure.
  static SimpleMosaic? fromEvent(Map<String, Object?> event) {
    final ra = (event['raDeg'] as num?)?.toDouble();
    final dec = (event['decDeg'] as num?)?.toDouble();
    final panels = [
      if (event['panels'] case final List<Object?> raw)
        for (final p in raw)
          if (p is Map && p['raDeg'] is num && p['decDeg'] is num)
            (
              raDeg: (p['raDeg'] as num).toDouble(),
              decDeg: (p['decDeg'] as num).toDouble(),
            ),
    ];
    if (ra == null || dec == null || panels.length < 2) return null;
    final cols = (event['cols'] as num?)?.toInt();
    final rows = (event['rows'] as num?)?.toInt();
    final name = (event['name'] as String?)?.trim() ?? '';
    return SimpleMosaic(
      name: name.isEmpty ? 'Target' : name,
      raDeg: ra,
      decDeg: dec,
      rotationDeg: (event['rotationDeg'] as num?)?.toDouble() ?? 0,
      panels: panels,
      grid: cols != null && rows != null && cols * rows == panels.length
          ? (
              cols: cols,
              rows: rows,
              overlapPercent: ((event['overlapPercent'] as num?) ?? 0)
                  .toDouble(),
            )
          : null,
    );
  }
}

/// Simple Mode's queue on the rig: one sequence holding its targets in order,
/// whether it has started, a call in flight, a pause asked for but not
/// reached yet, and why the last call failed.
class SimpleRun {
  const SimpleRun({
    this.sequenceId,
    this.targets = const [],
    this.started = false,
    this.controlsBusy = false,
    this.removing = false,
    this.pausing = false,
    this.pausingAfterFrame = false,
    this.error,
    this.noStorage = false,
    this.start = const SimpleStartHour(),
    this.dawnStop,
    this.parks = false,
  });

  final String? sequenceId;
  final List<SimpleTarget> targets;
  final bool started;

  /// A call in flight that Pause, Resume and Skip wait for too: any but a
  /// removal.
  final bool controlsBusy;

  /// A target is on its way out of the queue.
  final bool removing;

  /// A call in flight that a start and every change of the queue wait for.
  bool get busy => controlsBusy || removing;

  /// Pause asked for, not reached yet (#2172: a plain Pause stops the frame
  /// in hand at once; a flat set or a meridian flip still finishes first).
  final bool pausing;

  /// The pause asked for is "Pause after this frame": the daemon files the
  /// frame in hand first. Only meaningful with [pausing].
  final bool pausingAfterFrame;
  final String? error;

  /// The daemon refused for want of a storage disk: [error] offers Storage.
  final bool noStorage;

  final SimpleStartHour start;

  /// The hour the list has on the rig.
  DateTime? get startAt => start.onRig;

  /// #1560 — the dawn every target block stops at (a `TimeCondition`
  /// provider label), or null: guessed when the queue is made, settled from
  /// the start time when it starts ([SimpleRunNotifier.start]), kept by the
  /// targets added to it.
  final String? dawnStop;

  /// Whether the queue on the rig parks the mount at its end. The setting
  /// decides when the queue is made and again when it starts (#2456).
  final bool parks;

  /// The target of this name, one at most (record 0010), or null.
  SimpleTarget? targetNamed(String? name) =>
      targets.where((t) => t.name == name).firstOrNull;

  /// Every target's rows, in order.
  List<FilterPlanStep> get steps => [for (final t in targets) ...t.steps];

  /// Not calibration frames alone.
  bool get takesLights =>
      targets.isEmpty || targets.any((t) => !t.calibration);

  /// The first target, which the run starts on.
  String? get targetName => targets.firstOrNull?.name;

  SimpleRun copyWith({
    List<SimpleTarget>? targets,
    bool? started,
    bool? controlsBusy,
    bool? removing,
    bool? pausing,
    bool? pausingAfterFrame,
    String? error,
    bool noStorage = false,
    SimpleStartHour? start,
    // The dawn stop the queue starts with; null with [settleDawn] = none.
    String? dawnStop,
    bool settleDawn = false,
    bool? parks,
  }) => SimpleRun(
    sequenceId: sequenceId,
    targets: targets ?? this.targets,
    started: started ?? this.started,
    controlsBusy: controlsBusy ?? this.controlsBusy,
    removing: removing ?? this.removing,
    pausing: pausing ?? this.pausing,
    pausingAfterFrame: pausingAfterFrame ?? this.pausingAfterFrame,
    error: error,
    noStorage: noStorage,
    start: start ?? this.start,
    dawnStop: settleDawn ? dawnStop : this.dawnStop,
    parks: parks ?? this.parks,
  );
}

/// What Plan's shutter, tracker and sheet show.
enum SimpleRunPhase { none, ready, imaging, pausing, paused, done }

bool simpleRunPaused(SequenceRunState? s) =>
    s == SequenceRunState.paused || s == SequenceRunState.pausedAwaitingUser;

/// Pure — unit-tested. A run in progress wins (Simple Mode's or one adopted
/// from the daemon); a plan this app started ends once the daemon reports it
/// finished, stopped or failed (not merely idle, which a just-started run
/// still reads).
SimpleRunPhase simpleRunPhase(SimpleRun run, SequenceRunStateInfo? info) {
  if (info?.state?.isActive ?? false) {
    if (simpleRunPaused(info!.state)) return SimpleRunPhase.paused;
    return run.pausing ? SimpleRunPhase.pausing : SimpleRunPhase.imaging;
  }
  if (run.sequenceId == null) return SimpleRunPhase.none;
  if (!run.started) return SimpleRunPhase.ready;
  final ended = info?.sequenceId == run.sequenceId && simpleListOver(info);
  return ended ? SimpleRunPhase.done : SimpleRunPhase.ready;
}

/// The description Simple Mode's queue has on the rig: how it is found again
/// (record 0010), on this device or another. Not shown anywhere.
const kSimpleQueueDescription = 'simple-mode-queue';

/// Whether a queue last changed at [changedUtc] is still tonight's: the dawn
/// after it has not come, or, with no site to work that out, a day has not
/// passed. Pure — unit-tested.
bool simpleQueueIsTonights(
  DateTime? changedUtc,
  SiteSettings? site,
  DateTime nowUtc,
) {
  if (changedUtc == null) return true;
  final over =
      restOfNightSpan(site, changedUtc)?.to ??
      changedUtc.add(const Duration(days: 1));
  return nowUtc.isBefore(over);
}

/// [nextRiseUtc] at [site]; null also when that is unset.
DateTime? simpleNextRise(
  double raDeg,
  double decDeg,
  SiteSettings? site,
  DateTime nowUtc,
) {
  if (site == null || (site.latitudeDeg == 0 && site.longitudeDeg == 0)) {
    return null;
  }
  return nextRiseUtc(
    raDeg,
    decDeg,
    latitudeDeg: site.latitudeDeg,
    longitudeDeg: site.longitudeDeg,
    nowUtc: nowUtc,
  );
}

/// What was here when the person pressed Start: it starts nothing on another
/// rig, for another list, or after a newer Emergency Stop. A removal too takes
/// nothing out of another list, but an Emergency Stop does not end it.
typedef _Press = ({AraServer? rig, String? list, DateTime? stop});

/// The press on its way is not the one for what is here any more.
class _PressGone implements Exception {
  const _PressGone();
}

class SimpleRunNotifier extends Notifier<SimpleRun> {
  /// The rig the list below is of.
  AraServer? _rig;

  /// The reads of the rig so far, and the newest of them that is shown.
  int _reads = 0;
  int _shownRead = 0;

  /// The list as it was last read off the rig or got its short names and
  /// places, and how often it was changed in another way.
  SimpleRun? _asRead;
  int _changes = 0;

  /// Moves on with every change of the list that is not only a read of the rig.
  int _changesHere() {
    if (!identical(state, _asRead)) {
      _changes++;
      _asRead = state;
    }
    return _changes;
  }

  /// Shows [run], which holds no change made on this device: a read of the rig
  /// that is on its way still counts.
  void _showRead(SimpleRun run) {
    _changesHere();
    state = _asRead = run;
  }

  /// The read that waits for the list to be free, and its openWaiting.
  Future<void>? _laterRead;
  bool _laterOpens = false;

  /// Waits for the calls on their way.
  Future<void> _untilFree() async {
    while (ref.mounted && state.busy) {
      final free = Completer<void>();
      // Not [listenSelf]: that one ends when the rig changes.
      final held = ref.container.listen(simpleRunProvider, (_, next) {
        if (!next.busy && !free.isCompleted) free.complete();
      });
      await free.future;
      held.close();
    }
  }

  @override
  SimpleRun build() {
    // Another rig has another night, whichever look is open; Simple Mode reads
    // its list.
    final rig = ref.watch(activeServerProvider);
    final moved = rig != null && _rig != null && rig != _rig;
    _rig = rig ?? _rig;
    // The pause lands once the run has stopped (or, after the frame, filed) the frame in hand.
    ref.listen(sequenceRunStateProvider, (prev, next) {
      if (state.pausing && simpleRunPaused(next.value?.state)) {
        state = state.copyWith(pausing: false, pausingAfterFrame: false);
      }
      // The queue was started on another device: it ends as a night done here
      // too, not as a plan still to start.
      final now = next.value;
      if (!state.started &&
          !state.busy &&
          now != null &&
          now.sequenceId.isNotEmpty &&
          now.sequenceId == state.sequenceId &&
          (now.state?.isActive ?? false)) {
        state = state.copyWith(started: true, start: state.start.started());
        // Its start time and dawn stop were chosen there, or in the full UI.
        unawaited(readFromRig());
      }
      // The rig was not free in time: the list waits for another Start.
      if (state.started &&
          now?.sequenceId == state.sequenceId &&
          simpleRunNeverBegan(now)) {
        state = state.copyWith(started: false);
      }
      // 2026-12-03 — a refused go-to skipped the only target and the run read
      // "Completed" with nothing saying why. A run that ends with a failed step
      // leaves one error pill with the daemon's reason; Monitor's top line and
      // the Plan pill show it.
      final ended = next.value;
      if ((prev?.value?.state?.isActive ?? false) &&
          const {
            SequenceRunState.completed,
            SequenceRunState.failed,
          }.contains(ended?.state) &&
          (simpleRunHadErrors(ended!.reasonCode) ||
              simpleRunNeverBegan(ended))) {
        ref
            .read(simpleMessagesProvider.notifier)
            .show(
              SimpleMessageKind.error,
              simpleRunErrorWords(l10nFor(ref.read(appLocaleProvider)), ended),
              detail: ended.reasonText,
              origin: SimpleStatusOrigin.plan,
            );
      }
    });
    return moved ? const SimpleRun() : stateOrNull ?? const SimpleRun();
  }

  /// The list of the night as the rig holds it (record 0010), started or not:
  /// after a restart, on a second device, and when another device changed it.
  /// The rig's run wins, then the queue shown here, then tonight's newest. An
  /// ended one does not come back, unless it never began; nothing changes when
  /// the rig cannot be read or this device changed the queue meanwhile.
  /// [openWaiting]: with nothing open, a list that does not run is opened too.
  /// It waits for a call on its way: nobody asks again for what it would miss.
  /// One read stands for all that wait.
  Future<void> readFromRig({bool openWaiting = true}) async {
    if (state.busy) {
      _laterOpens |= openWaiting;
      return _laterRead ??= _untilFree().then((_) {
        final opens = _laterOpens;
        _laterRead = null;
        _laterOpens = false;
        return ref.mounted ? readFromRig(openWaiting: opens) : null;
      });
    }
    // Which night is over, and what its hour means, depends on the site.
    if (ref.read(siteSettingsProvider).value == null) {
      await ref.read(siteSettingsProvider.notifier).rigCopy();
    }
    if (!ref.mounted) return;
    if (state.busy) return readFromRig(openWaiting: openWaiting);
    // Held open for the reads, as [createImagingRun] does.
    final held = ref.container.listen(sequenceApiProvider, (_, _) {});
    try {
      final api = held.read();
      if (api == null) return;
      final read = ++_reads;
      final changes = _changesHere();
      final shownId = state.sequenceId;
      final now = ref.read(clockProvider)().toUtc();
      final site = ref.read(siteSettingsProvider).value;
      final items = (await api.list()).items;
      bool active(SequenceListItem i) => i.currentRunState?.isActive ?? false;
      const ended = {
        SequenceRunState.completed,
        SequenceRunState.stopped,
        SequenceRunState.failed,
      };
      Future<bool> neverBegan(SequenceListItem i) async =>
          i.currentRunState == SequenceRunState.failed &&
          simpleRunNeverBegan(await runOnRig(api, i.id));
      final queues = [
        for (final i in items)
          if (i.description == kSimpleQueueDescription &&
              (active(i) ||
                  simpleQueueIsTonights(i.modifiedUtc, site, now) &&
                      (!ended.contains(i.currentRunState) ||
                          await neverBegan(i))))
            i,
      ]..sort(
        (a, b) => (b.modifiedUtc ?? DateTime(0)).compareTo(
          a.modifiedUtc ?? DateTime(0),
        ),
      );
      final pick =
          queues.where(active).firstOrNull ??
          queues.where((i) => i.id == shownId).firstOrNull ??
          queues.firstOrNull;
      if (pick == null) {
        await _dropIfGone(api, shownId, items, read, changes);
        return;
      }
      final body = (await api.getSequenceDetail(pick.id)).body;
      final runs = active(pick);
      final info = runs ? await api.getRunState(pick.id) : null;
      final waitsFrom = runs ? info?.startedUtc : now;
      final waits = !identical(scheduleRunBody(body, null, now: now), body);
      final clock = waitsFrom == null || !waits
          ? null
          : await ref.read(timeSyncApiProvider)?.getState();
      if (!_stillCounts(read, changes)) return;
      final before = state;
      final same = pick.id == before.sequenceId;
      final known = {
        if (same)
          for (final t in before.targets) t.name: t,
      };
      final targets = [
        for (final b in queuedBlocksOf(body))
          _targetOf(b, known[b.name], body, site, now),
      ];
      if (targets.isEmpty) return;
      final shown = same ? before.start : const SimpleStartHour();
      final hour = runs && waitsFrom == null
          ? shown.onRig
          : plannedStartOf(
              body,
              site: site,
              now: now.toLocal(),
              began: runs ? waitsFrom?.toLocal() : null,
              daemonUtcOffsetMinutes: clock?.utcOffsetMinutes,
            );
      final start = shown.readBack(hour, now);
      _shownRead = read;
      _showRead(SimpleRun(
        sequenceId: pick.id,
        targets: targets,
        // A failed one among [queues] never began.
        started: runs ||
            (same &&
                before.started &&
                pick.currentRunState != SequenceRunState.failed),
        pausing: same && before.pausing,
        pausingAfterFrame: same && before.pausingAfterFrame,
        error: same ? before.error : null,
        noStorage: same && before.noStorage,
        start: runs ? start.started() : start,
        dawnStop: dawnStopOf(body),
        parks: _parks(body),
      ));
      // Opened, so the run is followed and Full shows the same plan; not over
      // a sequence the user picked, nor while the rig runs something else.
      if (ref.read(selectedSequenceIdProvider) == null &&
          (runs || openWaiting && !items.any(active))) {
        ref.read(selectedSequenceIdProvider.notifier).select(pick.id);
      }
      unawaited(_tagTargets());
      unawaited(_placeTargets());
    } catch (e) {
      debugPrint('[simple] could not read the queue from the rig: $e');
    } finally {
      held.close();
    }
  }

  /// Not when this device changed the queue while the rig answered, nor when a
  /// read that was asked later is shown already: those are newer.
  bool _stillCounts(int read, int changes) =>
      ref.mounted && read > _shownRead && changes == _changesHere();

  /// The queue shown here was deleted on another device.
  Future<void> _dropIfGone(
    SequenceClient api,
    String? id,
    List<SequenceListItem> items,
    int read,
    int changes,
  ) async {
    if (id == null || items.any((i) => i.id == id)) return;
    try {
      await api.getSequenceDetail(id);
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow;
      if (!_stillCounts(read, changes)) return;
      _shownRead = read;
      _showRead(const SimpleRun());
    }
  }

  /// A block read off the rig as a target. [known], the same target as this
  /// device has it, keeps what the rig does not hold (the name on its square).
  SimpleTarget _targetOf(
    QueuedBlock b,
    SimpleTarget? known,
    Map<String, dynamic> body,
    SiteSettings? site,
    DateTime now,
  ) {
    if (b.name == kCalibrationBlockName) {
      return _calibrationTarget(
        calibrationBlockTime(childrenOf(body)[indexOfTargetBlock(body, b.name)]),
      );
    }
    final framed = b.positionAngleDeg != null;
    final own = framed && (known?.placeKnown ?? false) ? known : null;
    return SimpleTarget(
      name: b.name,
      tag: known?.tag ?? (b.calibration ? null : simpleTargetTag(b.name, const [])),
      steps: b.steps,
      raDeg: own?.raDeg ?? b.raDeg,
      decDeg: own?.decDeg ?? b.decDeg,
      placeKnown: !framed || own != null,
      rise: b.calibration
          ? null
          : known?.rise ?? simpleNextRise(b.raDeg, b.decDeg, site, now),
      gain: b.gain,
      calibration: b.calibration,
      guide: b.calibration || b.guide,
      flats: b.flatsAtNightEnd
          ? SimpleTargetFlats.endOfNight
          : b.flatsAfter
          ? SimpleTargetFlats.afterTarget
          : SimpleTargetFlats.none,
      positionAngleDeg: b.positionAngleDeg,
      angleChosen: b.angleChosen,
      framingRaDeg: framed ? b.raDeg : null,
      framingDecDeg: framed ? b.decDeg : null,
    );
  }

  /// The squares' short names ("M42") for targets read off the rig, once the
  /// catalog is in.
  Future<void> _tagTargets() async {
    bool bare(SimpleTarget t) => t.tag == null && !t.calibration;
    if (!state.targets.any(bare)) return;
    final List<PlanningDso> catalog;
    try {
      catalog = await ref.read(dsoCatalogProvider.future);
    } catch (_) {
      return; // the squares show the whole names
    }
    if (!ref.mounted || !state.targets.any(bare)) return;
    String? tagOf(SimpleTarget t) {
      final o = findCatalogObject(catalog, t.name);
      return o == null ? null : simpleTargetTag(t.name, [o.id, ...o.aliases]);
    }

    _showRead(state.copyWith(
      targets: [
        for (final t in state.targets) bare(t) ? t.withTag(tagOf(t)) : t,
      ],
      error: state.error,
      noStorage: state.noStorage,
    ));
  }

  /// Where the framed targets read off the rig are themselves, by name: as
  /// searched or typed, else the catalog's. A place the framing cannot have
  /// been made for is another object of that name, and stays out.
  Future<void> _placeTargets() async {
    if (state.targets.every((t) => t.placeKnown)) return;
    final List<CustomTarget> saved;
    final CatalogNameIndex catalog;
    try {
      saved = await ref.read(customTargetsProvider.future);
      if (!ref.mounted) return;
      await ref.read(bundledCatalogProvider.future);
      if (!ref.mounted) return;
      catalog = ref.read(bundledNameIndexProvider);
    } catch (_) {
      return; // they keep their framing
    }
    SimpleTarget placed(SimpleTarget t) {
      if (t.placeKnown) return t;
      final key = designationKey(t.name);
      for (final (ra, dec) in [
        for (final s in saved)
          if (designationKey(s.name) == key) (s.raDeg, s.decDeg),
        if (catalog.lookup(t.name) case final row?) (row.raDeg, row.decDeg),
      ]) {
        if (_frameReaches(t.raDeg, t.decDeg, ra, dec)) {
          return t.withPlace(ra, dec);
        }
      }
      return t;
    }

    _showRead(state.copyWith(
      targets: [for (final t in state.targets) placed(t)],
      error: state.error,
      noStorage: state.noStorage,
    ));
  }

  /// The plan's rows. Nothing reads the settings behind them before Plan opens,
  /// so a target queued from Tonight's Best or the Framing card first loads
  /// them here: the defaults, the filters, and what the subs are worked out
  /// from. Still none when the rig does not answer (ADR 0015).
  Future<List<FilterPlanStep>> _loadRows() async {
    await loadPlanSettings(ref.container);
    return ref.read(simpleRunPlanProvider);
  }

  /// The run of another plan than [id] that is open here, or null.
  SequenceRunStateInfo? _otherOpenRun(String? id) {
    final info = ref.read(sequenceRunStateProvider).value;
    return (info?.state?.isActive ?? false) && info!.sequenceId != id
        ? info
        : null;
  }

  /// The refusal of a Start of [id] while the run of another plan is open here
  /// and not over, as the rig words it (#1185). The rig is asked: this app may
  /// not have heard of its end. Null for flats that Ara started by itself: they
  /// give way to the plan.
  Future<Refusal?> _planInTheWay(SequenceClient api, String? id) async {
    final open = _otherOpenRun(id)?.sequenceId;
    if (open == null) return null;
    final info = await runOnRig(api, open);
    final run = info?.state;
    if (run == null || !run.isActive || info!.givesWay) return null;
    String? name;
    try {
      name = (await api.getSequenceDetail(open)).name;
    } catch (_) {} // said without its name
    return Refusal.anotherPlan(open, name, run);
  }

  /// Opens the list [id], unless the run of another plan is open: its Pause and
  /// Stop stay on the screen (#1185). A Start that the rig takes opens the list.
  void _openList(String id) {
    if (_otherOpenRun(id) == null) {
      ref.read(selectedSequenceIdProvider.notifier).select(id);
    }
  }

  /// A list whose run is over takes no more targets: what is added now makes a
  /// new list, or the next Start would run the whole old one again. The rig is
  /// asked: the run followed here can be another plan's, and this app may not
  /// have heard of the end (#1185). False, with the reason, when it does not say.
  Future<bool> _leaveEndedList() async {
    final id = state.sequenceId;
    final api = ref.read(sequenceApiProvider);
    if (id == null || api == null) return true;
    final SequenceRunStateInfo? run;
    try {
      run = await runOnRig(api, id);
    } catch (e) {
      _fail(
        _why(e, (l) => l.planActionCreate),
        controlsBusy: state.controlsBusy,
      );
      return false;
    }
    if (simpleListOver(run) && state.sequenceId == id && !state.busy) {
      state = SimpleRun(start: state.start.forNextList());
    }
    return true;
  }

  /// Plan's sheet: the list starts at [at], or at once (null).
  void pickStart(DateTime? at) => _showRead(
    state.copyWith(
      start: state.start.picked(at, ref.read(clockProvider)()),
      error: state.error,
      noStorage: state.noStorage,
    ),
  );

  /// [SimpleStartHour.when] now; [adds]: with a target more. The dark is worked
  /// out again: the sheet's own can be a day old in an app that slept.
  SimpleStartsWhen _startsWhen({bool adds = false}) {
    final now = ref.read(clockProvider)();
    final site = ref.read(siteSettingsProvider).value;
    return state.start.when(
      site: site,
      dark: darkStart(site, now.toUtc())?.toLocal(),
      now: now,
      lights: adds || state.takesLights,
    );
  }

  /// The dawn a new list stops at when it starts at [startsAt], else at its
  /// start hour: a guess until it starts.
  String? _newListDawn([DateTime? startsAt]) => dawnStopFor(
    ref.read(siteSettingsProvider).value,
    (startsAt ?? _startsWhen(adds: true).at ?? ref.read(clockProvider)())
        .toUtc(),
  );

  /// Writes the start hour ([startsAt] from now on, when given) into the list
  /// [id], unless it runs: after a restart of the app, on a second device and
  /// in Standard Mode it is still the hour of this plan. A write that fails
  /// loses no target: the start writes the hour again.
  Future<void> _keepStart(String id, [DateTime? startsAt]) async {
    final api = ref.read(sequenceApiProvider);
    if (startsAt != null && !state.started) pickStart(startsAt);
    final hour = _startsWhen(adds: true).at;
    final pick = state.start.pick;
    // No hour and no pick: the one on the rig has passed, or dark is not known.
    if (api == null || hour == state.startAt || hour == null && pick == null) {
      return;
    }
    try {
      if (await _queueRuns(api, id)) return;
      final body = (await api.getSequenceDetail(id)).body;
      final kept = await _scheduled(body, hour);
      if (!identical(kept, body)) await _save(api, id, kept);
      state = state.copyWith(start: state.start.written(hour, pick));
    } catch (e) {
      debugPrint('[simple] could not keep the start hour on the rig: $e');
    }
  }

  /// [body] with the wait for [startAt], on the rig's own clock.
  Future<Map<String, dynamic>> _scheduled(
    Map<String, dynamic> body,
    DateTime? startAt,
  ) async {
    final clock = startAt == null
        ? null
        : await ref.read(timeSyncApiProvider)?.getState();
    return scheduleRunBody(
      body,
      startAt,
      now: ref.read(clockProvider)(),
      daemonUtcOffsetMinutes: clock?.utcOffsetMinutes,
    );
  }

  /// Add to queue: the picked target joins the end of the queue (the one
  /// sequence; live when it is imaging), or makes it. [first] puts it at the
  /// front instead (Start now). The queue keeps its start hour; with [startsAt]
  /// (Plan my night's first slot) that is the hour from now on. True once on
  /// the rig.
  Future<bool> create({bool first = false, DateTime? startsAt}) async {
    final sel = ref.read(planetariumSelectionProvider);
    final gain = ref.read(simpleRunGainProvider);
    final flats = ref.read(simpleRunFlatsProvider);
    final guide = ref.read(simpleRunGuideProvider);
    final framing = ref.read(planFramingProvider);
    if (sel == null || _saysBusy()) return false;
    final steps = await _loadRows();
    // No rows: the imaging defaults are not loaded, so there is no sub to
    // plan with (ADR 0015).
    if (steps.isEmpty) {
      state = state.copyWith(
        error: l10nFor(ref.read(appLocaleProvider)).settingsSectionNotLoaded,
      );
      return false;
    }
    if (!await _leaveEndedList() || _saysBusy()) return false;
    final framed = simpleFramingFits(framing, sel) ? framing : null;
    // One block per name (the rig finds a target's block by it): a queued
    // target isn't added again; Start now moves it to the front instead.
    final queued = state.targets.indexWhere((t) => t.name == sel.name);
    if (queued >= 0) {
      if (!first) {
        state = state.copyWith(
          error: l10nFor(ref.read(appLocaleProvider))
              .planAlreadyQueued(sel.name),
        );
        return false;
      }
      return queued == 0 || await reorder(queued, 0);
    }
    final queue = state.sequenceId;
    final dawn = queue != null ? state.dawnStop : _newListDawn(startsAt);
    state = state.copyWith(controlsBusy: true);
    try {
      if (queue != null) _openList(queue);
      // Only a new queue takes it. A setting that cannot be read: park.
      final parks = queue != null || (await _parkSetting() ?? true);
      final r = await createImagingRun(
        null,
        container: ref.container,
        raDeg: framed?.raDeg ?? sel.raJ2000Hours * 15,
        decDeg: framed?.decDeg ?? sel.decJ2000Deg,
        positionAngleDeg: framed?.rotationDeg,
        angleChosen: framed?.rotationDeg != 0,
        targetName: sel.name,
        jumpToRun: false,
        alwaysCenter: true,
        appendToOpen: queue != null,
        onlyTo: queue,
        open: _otherOpenRun(queue) == null,
        filterPlan: steps.first.filterName.isEmpty ? null : steps,
        exposureSeconds: steps.first.exposureSeconds,
        frameCount: steps.first.frameCount,
        gain: gain,
        stopAtDawn: dawn,
        recalibrateGuider: true,
        parkAtEnd: parks,
        pauseForFilterSwap: false,
        flatsAfterTarget: flats == SimpleTargetFlats.afterTarget,
        flatsAtNightEnd: flats == SimpleTargetFlats.endOfNight,
        guiding: guide,
        description: kSimpleQueueDescription,
      );
      if (r == null || r.draft) {
        _fail(l10nFor(ref.read(appLocaleProvider)).planRigUnreachable);
        return false;
      }
      await _keepStart(r.sequenceId, startsAt);
      final target = SimpleTarget(
        name: sel.name,
        tag: simpleTargetTag(sel.name, sel.designations),
        steps: steps,
        raDeg: sel.raJ2000Hours * 15,
        decDeg: sel.decJ2000Deg,
        rise: sel.belowHorizon ? sel.rise : null,
        gain: gain,
        flats: flats,
        guide: guide,
        positionAngleDeg: framed?.rotationDeg,
        angleChosen: framed?.rotationDeg != 0,
        framingRaDeg: framed?.raDeg,
        framingDecDeg: framed?.decDeg,
      );
      if (queue == null) {
        state = SimpleRun(
          sequenceId: r.sequenceId,
          targets: [target],
          start: state.start,
          dawnStop: dawn,
          parks: parks,
        );
      } else if (first && state.targets.isNotEmpty) {
        await _moveBefore(queue, target.name, state.targets.first.name);
        state = state.copyWith(
          targets: [target, ...state.targets],
          controlsBusy: false,
        );
      } else if (state.targets.indexWhere((t) => t.calibration)
          case final trailing when trailing >= 0) {
        // The blocks after the targets stay after the last target.
        await _moveBefore(queue, target.name, state.targets[trailing].name);
        state = state.copyWith(
          targets: [...state.targets]..insert(trailing, target),
          controlsBusy: false,
        );
      } else {
        state = state.copyWith(
          targets: [...state.targets, target],
          controlsBusy: false,
        );
      }
      if (flats == SimpleTargetFlats.endOfNight) await _syncEndFlats();
      return true;
    } on RunEndingException {
      state = state.copyWith(
        controlsBusy: false,
        error: l10nFor(ref.read(appLocaleProvider)).planRunEnding,
      );
      return false;
    } catch (e) {
      _fail(_why(e, (l) => l.planActionCreate));
      return false;
    }
  }

  /// The Framing card's "Add 4 panels to the plan" (ADR 0027, gap 9): the
  /// mosaic's panels join the end of the queue as one target each, named as the
  /// full UI's Create Run names them ("M 31 1/4" … "M 31 4/4") and shot in
  /// turn, each with the plan's rows (filters, times), gain, flats and guiding,
  /// centred and turned to the box's angle. The rig keeps them as a mosaic, as
  /// it keeps the full UI's. True once on the rig.
  Future<bool> addMosaic(SimpleMosaic mosaic) async {
    final gain = ref.read(simpleRunGainProvider);
    final flats = ref.read(simpleRunFlatsProvider);
    final guide = ref.read(simpleRunGuideProvider);
    final l = l10nFor(ref.read(appLocaleProvider));
    final n = mosaic.panels.length;
    if (n < 2 || _saysBusy()) return false;
    final steps = await _loadRows();
    if (steps.isEmpty) {
      state = state.copyWith(error: l.settingsSectionNotLoaded);
      return false;
    }
    if (!await _leaveEndedList() || _saysBusy()) return false;
    final names = [for (var i = 0; i < n; i++) '${mosaic.name} ${i + 1}/$n'];
    // One block per name: a mosaic already queued is not added again.
    if (state.targets.any((t) => names.contains(t.name))) {
      state = state.copyWith(error: l.planAlreadyQueued(mosaic.name));
      return false;
    }
    final queue = state.sequenceId;
    final dawn = queue != null ? state.dawnStop : _newListDawn();
    // Queued below the horizon, it waits for the rise, as a pick does.
    final sel = ref.read(planetariumSelectionProvider);
    final rise = sel != null && sel.belowHorizon && sel.name == mosaic.name
        ? sel.rise
        : null;
    state = state.copyWith(controlsBusy: true);
    try {
      if (queue != null) _openList(queue);
      // Only a new queue takes it. A setting that cannot be read: park.
      final parks = queue != null || (await _parkSetting() ?? true);
      final r = await createImagingRun(
        null,
        container: ref.container,
        raDeg: mosaic.raDeg,
        decDeg: mosaic.decDeg,
        positionAngleDeg: mosaic.rotationDeg,
        targetName: mosaic.name,
        mosaicPanels: mosaic.panels,
        mosaicGrid: mosaic.grid,
        jumpToRun: false,
        alwaysCenter: true,
        appendToOpen: queue != null,
        onlyTo: queue,
        open: _otherOpenRun(queue) == null,
        filterPlan: steps.first.filterName.isEmpty ? null : steps,
        exposureSeconds: steps.first.exposureSeconds,
        frameCount: steps.first.frameCount,
        gain: gain,
        stopAtDawn: dawn,
        recalibrateGuider: true,
        parkAtEnd: parks,
        pauseForFilterSwap: false,
        flatsAfterTarget: flats == SimpleTargetFlats.afterTarget,
        flatsAtNightEnd: flats == SimpleTargetFlats.endOfNight,
        guiding: guide,
        description: kSimpleQueueDescription,
      );
      if (r == null || r.draft) {
        _fail(l.planRigUnreachable);
        return false;
      }
      await _keepStart(r.sequenceId);
      final panels = [
        for (var i = 0; i < n; i++)
          SimpleTarget(
            name: names[i],
            tag: simpleTargetTag(mosaic.name, const []),
            steps: steps,
            raDeg: mosaic.panels[i].raDeg,
            decDeg: mosaic.panels[i].decDeg,
            rise: rise,
            gain: gain,
            flats: flats,
            guide: guide,
            positionAngleDeg: mosaic.rotationDeg,
            framingRaDeg: mosaic.panels[i].raDeg,
            framingDecDeg: mosaic.panels[i].decDeg,
          ),
      ];
      if (queue == null) {
        state = SimpleRun(
          sequenceId: r.sequenceId,
          targets: panels,
          start: state.start,
          dawnStop: dawn,
          parks: parks,
        );
      } else if (state.targets.indexWhere((t) => t.calibration)
          case final trailing when trailing >= 0) {
        // The blocks after the targets stay after the last panel.
        for (final p in panels) {
          await _moveBefore(queue, p.name, state.targets[trailing].name);
        }
        state = state.copyWith(
          targets: [...state.targets]..insertAll(trailing, panels),
          controlsBusy: false,
        );
      } else {
        state = state.copyWith(
          targets: [...state.targets, ...panels],
          controlsBusy: false,
        );
      }
      if (flats == SimpleTargetFlats.endOfNight) await _syncEndFlats();
      ref
          .read(simpleMessagesProvider.notifier)
          .show(
            SimpleMessageKind.result,
            l.skyMosaicAdded(n, mosaic.name),
            origin: SimpleStatusOrigin.plan,
          );
      return true;
    } on RunEndingException {
      state = state.copyWith(controlsBusy: false, error: l.planRunEnding);
      return false;
    } catch (e) {
      _fail(_why(e, (l) => l.planActionCreate));
      return false;
    }
  }

  /// Whether the queue [id] itself runs, asked of the rig: the run followed
  /// here can be another plan's (#1185). A change goes to the run then, else
  /// into the stored plan.
  Future<bool> _queueRuns(SequenceClient api, String id) async =>
      (await runOnRig(api, id))?.state?.isActive ?? false;

  // The named block (just appended, so last) goes before [before]'s: Start
  // now puts a target first, an edit puts it back. Live while it runs.
  Future<void> _moveBefore(String id, String name, String before) async {
    final api = ref.read(sequenceApiProvider);
    if (api == null) return;
    final body = (await api.getSequenceDetail(id)).body;
    final from = indexOfTargetBlock(body, name);
    final to = indexOfTargetBlock(body, before);
    if (from < 0 || to < 0 || from < to) return;
    if (await _queueRuns(api, id)) {
      await api.moveRunItem(id, [from], to);
      return;
    }
    final children = childrenOf(body);
    children.insert(to, children.removeAt(from));
    await _save(api, id, withChildren(body, children));
  }

  /// Edit target [i]'s rows (one not started yet): its block is replaced on
  /// the rig (removed, added again with [steps], moved back into place), live
  /// while imaging. It keeps its framing unless [unframe], and keeps it then
  /// too while its own place is not known. True once saved.
  Future<bool> edit(
    int i,
    List<FilterPlanStep> steps, {
    int? gain,
    bool unframe = false,
  }) async {
    final api = ref.read(sequenceApiProvider);
    final id = state.sequenceId;
    if (api == null ||
        id == null ||
        i >= state.targets.length ||
        steps.isEmpty ||
        _saysBusy()) {
      return false;
    }
    final t = state.targets[i];
    final plain = unframe && t.placeKnown;
    final angle = plain ? null : t.positionAngleDeg;
    final frameRa = plain ? null : t.framingRaDeg;
    final frameDec = plain ? null : t.framingDecDeg;
    final next = i + 1 < state.targets.length
        ? state.targets[i + 1].name
        : null;
    state = state.copyWith(controlsBusy: true);
    try {
      // A run refused for a section not loaded must not cost the block it
      // would replace: ask before the removal.
      await requireRunSections(ref.container);
      await _removeBlock(api, id, t.name);
      _openList(id);
      final r = await createImagingRun(
        null,
        pauseForFilterSwap: false,
        container: ref.container,
        raDeg: frameRa ?? t.raDeg,
        decDeg: frameDec ?? t.decDeg,
        positionAngleDeg: angle,
        angleChosen: t.angleChosen,
        targetName: t.name,
        jumpToRun: false,
        alwaysCenter: true,
        onlyTo: id,
        filterPlan: steps.first.filterName.isEmpty ? null : steps,
        exposureSeconds: steps.first.exposureSeconds,
        frameCount: steps.first.frameCount,
        gain: gain,
        stopAtDawn: state.dawnStop,
        recalibrateGuider: true,
        // parkAtEnd only shapes a new queue root; an append (this) never uses it.
        flatsAfterTarget: t.flats == SimpleTargetFlats.afterTarget,
        flatsAtNightEnd: t.flats == SimpleTargetFlats.endOfNight,
        guiding: t.guide,
      );
      if (r == null) {
        throw StateError("the rig didn't take the edited plan");
      }
      if (next != null) await _moveBefore(id, t.name, next);
      final edited = SimpleTarget(
        name: t.name,
        tag: t.tag,
        steps: steps,
        raDeg: t.raDeg,
        decDeg: t.decDeg,
        rise: t.rise,
        gain: gain,
        flats: t.flats,
        guide: t.guide,
        positionAngleDeg: angle,
        angleChosen: t.angleChosen,
        framingRaDeg: frameRa,
        framingDecDeg: frameDec,
        placeKnown: t.placeKnown,
      );
      state = state.copyWith(
        targets: [...state.targets]..[i] = edited,
        controlsBusy: false,
      );
      // Its filters may have changed: the end-of-night flats follow them.
      if (t.flats == SimpleTargetFlats.endOfNight) await _syncEndFlats();
      return true;
    } catch (e) {
      _fail(
        _why(e, (l) => l.planActionSaveEdit),
        undo: state.copyWith(targets: await _asOnRig(api, id)),
      );
      return false;
    }
  }

  /// The queue as the rig holds it, after an edit or reorder that stopped
  /// halfway: the targets still on it, in its order. The list as it was when
  /// the rig can't be read either.
  Future<List<SimpleTarget>> _asOnRig(SequenceClient api, String id) async {
    try {
      final body = (await api.getSequenceDetail(id)).body;
      final at = {
        for (final t in state.targets) t.name: indexOfTargetBlock(body, t.name),
      };
      return [
        for (final t in state.targets)
          if (at[t.name]! >= 0) t,
      ]..sort((a, b) => at[a.name]!.compareTo(at[b.name]!));
    } catch (_) {
      return state.targets;
    }
  }

  // The named target block out of the sequence: live while it runs.
  Future<void> _removeBlock(SequenceClient api, String id, String name) async {
    final body = (await api.getSequenceDetail(id)).body;
    if (await _queueRuns(api, id)) {
      final at = indexOfTargetBlock(body, name);
      if (at >= 0) await api.removeRunItem(id, [at]);
    } else if (removeTargetFromRunBody(body, name) case final next?) {
      await _save(api, id, next);
    }
  }

  /// Put a removed target back at [at] (Undo after a swipe): added to the
  /// rig again and moved into place. True once back. Through this notifier's
  /// container, not a widget's ref: the pill outlives the queue panel. False
  /// for the Flats and the Calibration block: they have no place in the sky,
  /// so what came back would be a target at 0h, 0°. False too, with the reason,
  /// for a target that was added again meanwhile: one block per name. Once the
  /// rig has it, it is back: it stays where the add put it when the run came to
  /// its old place meanwhile, and flats that did not follow are said. It waits
  /// for any call on its way: its message is gone, so nobody could ask again.
  /// [from]: the list it was removed from, [shown] at the removal; the one
  /// shown now without it. Nothing goes into another list.
  Future<bool> restore(
    SimpleTarget t,
    int at, {
    ({AraServer? rig, String? list, DateTime? stop})? from,
  }) {
    final press = from ?? shown;
    return _inTurn(() => _restore(press, t, at));
  }

  /// What a press of now is for, for [restore] later.
  ({AraServer? rig, String? list, DateTime? stop}) get shown => _press;

  Future<bool> _restore(_Press press, SimpleTarget t, int at) async {
    await _untilFree();
    if (!_shows(press)) return false;
    final api = ref.read(sequenceApiProvider);
    final id = press.list;
    if (id == null || t.calibration || t.steps.isEmpty) return false;
    if (state.targets.any((q) => q.name == t.name)) {
      _fail(l10nFor(ref.read(appLocaleProvider)).planAlreadyQueued(t.name));
      return false;
    }
    state = state.copyWith(controlsBusy: true);
    try {
      _openList(id);
      final r = await createImagingRun(
        null,
        pauseForFilterSwap: false,
        container: ref.container,
        raDeg: t.framingRaDeg ?? t.raDeg,
        decDeg: t.framingDecDeg ?? t.decDeg,
        positionAngleDeg: t.positionAngleDeg,
        angleChosen: t.angleChosen,
        targetName: t.name,
        jumpToRun: false,
        alwaysCenter: true,
        onlyTo: id,
        filterPlan: t.steps.first.filterName.isEmpty ? null : t.steps,
        exposureSeconds: t.steps.first.exposureSeconds,
        frameCount: t.steps.first.frameCount,
        gain: t.gain,
        stopAtDawn: state.dawnStop,
        recalibrateGuider: true,
        flatsAfterTarget: t.flats == SimpleTargetFlats.afterTarget,
        flatsAtNightEnd: t.flats == SimpleTargetFlats.endOfNight,
        guiding: t.guide,
      );
      if (r == null || api == null) {
        throw StateError("the rig didn't take it back");
      }
      // The add put it here: never after the blocks that follow the targets.
      final others = state.targets;
      final trailing = others.indexWhere((q) => q.calibration);
      final end = trailing < 0 ? others.length : trailing;
      final at2 = at.clamp(0, end);
      try {
        if (at2 < others.length) {
          await _moveBefore(id, t.name, others[at2].name);
        }
        state = state.copyWith(targets: [...others]..insert(at2, t));
      } catch (e) {
        debugPrint('[simple] a target put back stays after the others: $e');
        state = state.copyWith(targets: [...others]..insert(end, t));
        state = state.copyWith(targets: await _asOnRig(api, id));
      }
      state = state.copyWith(controlsBusy: false);
      // The last End of night target took the Flats block with it.
      if (t.flats == SimpleTargetFlats.endOfNight) {
        try {
          await _syncEndFlats();
        } catch (e) {
          _fail(
            _why(e, (l) => l.planActionEndFlats),
            undo: state.copyWith(targets: await _asOnRig(api, id)),
          );
        }
      }
      return true;
    } catch (e) {
      _fail(_why(e, (l) => l.planActionPutBack));
      return false;
    }
  }

  /// Move queued target [from] to position [to] (drag to reorder), on the
  /// rig too. Only moves earlier exist there, so the new order is built
  /// front to back, each target moved before the one in its place.
  /// True once the rig has the new order.
  Future<bool> reorder(int from, int to) async {
    final id = state.sequenceId;
    final n = state.targets.length;
    if (id == null ||
        from == to ||
        from < 0 ||
        to < 0 ||
        from >= n ||
        to >= n ||
        _saysBusy()) {
      return false;
    }
    // The blocks after the targets stay there: nothing moves among them.
    if (state.targets[from].calibration || state.targets[to].calibration) {
      return false;
    }
    final wanted = [...state.targets];
    wanted.insert(to, wanted.removeAt(from));
    state = state.copyWith(controlsBusy: true);
    try {
      final now = [for (final t in state.targets) t.name];
      for (var k = 0; k < wanted.length; k++) {
        if (now[k] == wanted[k].name) continue;
        await _moveBefore(id, wanted[k].name, now[k]);
        now.insert(k, now.removeAt(now.indexOf(wanted[k].name)));
      }
      state = state.copyWith(targets: wanted, controlsBusy: false);
      return true;
    } catch (e) {
      final api = ref.read(sequenceApiProvider);
      _fail(
        _why(e, (l) => l.planActionReorder),
        undo: api == null
            ? null
            : state.copyWith(targets: await _asOnRig(api, id)),
      );
      return false;
    }
  }

  /// #1757 — the queue's end-of-night flats follow its targets set to End
  /// of night: one block, before the Calibration block, for the filters they
  /// use; none when no target wants them. Rebuilt whole (out, then in), live
  /// while it runs.
  Future<void> _syncEndFlats() async {
    final id = state.sequenceId;
    final api = ref.read(sequenceApiProvider);
    if (id == null || api == null) return;
    final filters = {
      for (final t in state.targets)
        if (t.flats == SimpleTargetFlats.endOfNight)
          for (final s in t.steps)
            if (s.filterName.isNotEmpty) s.filterName,
    }.toList();
    var targets = [...state.targets];
    if (targets.any((t) => t.calibration && t.name == kEndFlatsBlockName)) {
      await _removeBlock(api, id, kEndFlatsBlockName);
      targets.removeWhere((t) => t.calibration && t.name == kEndFlatsBlockName);
    }
    if (filters.isNotEmpty) {
      final rig = await readRigCapabilities(ref.container);
      final block = endFlatsBlock(filters, rig);
      final body = (await api.getSequenceDetail(id)).body;
      if (await _queueRuns(api, id)) {
        await api.addRunItem(
          id,
          parentPath: const [],
          index: liveAppendIndex(body),
          item: block,
        );
      } else {
        await _save(api, id, appendTargetToRunBody(body, block));
      }
      final at = targets.indexWhere((t) => t.calibration);
      if (at >= 0) await _moveBefore(id, kEndFlatsBlockName, targets[at].name);
      targets.insert(
        at >= 0 ? at : targets.length,
        SimpleTarget(
          name: kEndFlatsBlockName,
          calibration: true,
          steps: [
            for (final f in filters)
              FilterPlanStep(
                filterName: f,
                exposureSeconds: 1,
                frameCount: kSimpleFlatFrames,
              ),
          ],
        ),
      );
    }
    state = state.copyWith(targets: targets);
  }

  /// #1757 — runs a calibration [block] through the queue, so it has a plan
  /// square like everything that takes a while (user, 2026-11-12). With no
  /// queue, or a finished one, it is a queue of its own and starts. Queued
  /// targets not started yet go first: it joins them and asks whether to
  /// start, or says that they wait while another plan is not over. A queue
  /// imaging takes it after its targets. Returns the sequence
  /// it runs in when it started a queue of its own, else null.
  Future<String?> runCalibration(Map<String, dynamic> block) async {
    final api = ref.read(sequenceApiProvider);
    if (api == null || _saysBusy()) return null;
    final press = _press;
    // What the queue's own run says: the one open here can be another plan's
    // (#1185), and the queue can have ended while that one was.
    final queue = state.sequenceId;
    final SequenceRunStateInfo? run;
    final Refusal? other;
    try {
      run = queue == null ? null : await runOnRig(api, queue);
      other = queue == null ? null : await _planInTheWay(api, queue);
    } catch (e) {
      if (_shows(press)) {
        _fail(
          _why(e, (l) => l.calibrationActionShoot),
          controlsBusy: state.controlsBusy,
        );
      }
      return null;
    }
    if (_saysBusy() || _gone(press)) return null;
    if (queue == null || simpleListOver(run)) {
      state = const SimpleRun().copyWith(controlsBusy: true);
      final empty = _again(press);
      try {
        final id = await api.create(
          kCalibrationBlockName,
          calibrationQueueBody(block),
          description: kSimpleQueueDescription,
        );
        if (!_shows(empty)) return null;
        _openList(id);
        final time = calibrationBlockTime(block);
        state = SimpleRun(
          sequenceId: id,
          targets: [_calibrationTarget(time)],
          controlsBusy: true,
        );
        // Calibration frames do not depend on the clock: no #1945 question.
        final own = _again(press);
        return await _settlePlan(null, own) && await _send(own) ? id : null;
      } catch (e) {
        if (_shows(empty)) {
          _fail(_why(e, (l) => l.calibrationActionShoot), undo: const SimpleRun());
        }
        return null;
      }
    }
    if (!await addCalibration(block)) return null;
    if (run?.state?.isActive ?? false) return null;
    final l = l10nFor(ref.read(appLocaleProvider));
    if (other != null) {
      // No question: the rig would refuse the start until that plan is over.
      ref
          .read(simpleMessagesProvider.notifier)
          .show(
            SimpleMessageKind.result,
            l.calibrationQueueWaits,
            origin: SimpleStatusOrigin.plan,
          );
    } else {
      ref
          .read(simpleMessagesProvider.notifier)
          .show(
            SimpleMessageKind.question,
            l.calibrationStartQueue,
            origin: SimpleStatusOrigin.plan,
            urgent: true,
            bothLooks: true,
            actions: [
              SimpleMessageAction(l.calibrationNotNow, () {}),
              SimpleMessageAction(
                l.calibrationStartQueueNow,
                () => _askClock(
                  (rig: press.rig, list: queue, stop: _press.stop),
                  (press) => _startQueue(press, atOnce: true),
                  wait: false,
                ),
              ),
            ],
          );
    }
    return null;
  }

  SimpleTarget _calibrationTarget(({int frames, double seconds}) time) =>
      SimpleTarget(
        name: kCalibrationBlockName,
        calibration: true,
        steps: [
          FilterPlanStep(
            filterName: '',
            exposureSeconds: time.frames == 0
                ? 1
                : math.max(0.001, time.seconds / time.frames),
            frameCount: math.max(1, time.frames),
          ),
        ],
      );

  /// #1757 — puts the Calibration [block] after the queue's targets: live
  /// while it runs. The queue holds one; a second is refused with the reason.
  /// True once on the rig.
  Future<bool> addCalibration(Map<String, dynamic> block) async {
    final api = ref.read(sequenceApiProvider);
    final id = state.sequenceId;
    final l = l10nFor(ref.read(appLocaleProvider));
    if (_saysBusy()) return false;
    if (api == null || id == null) {
      _fail(l.calibrationNoQueue);
      return false;
    }
    if (state.targets.any((t) => t.name == kCalibrationBlockName)) {
      _fail(l.calibrationAlreadyQueued);
      return false;
    }
    state = state.copyWith(controlsBusy: true);
    try {
      final body = (await api.getSequenceDetail(id)).body;
      final run = await runOnRig(api, id);
      if (simpleListOver(run)) {
        _fail(l.calibrationNoQueue); // nothing would start them there
        return false;
      }
      if (run?.state?.isActive ?? false) {
        await api.addRunItem(
          id,
          parentPath: const [],
          index: liveAppendIndex(body),
          item: block,
        );
      } else {
        await _save(api, id, appendTargetToRunBody(body, block));
      }
      state = state.copyWith(
        targets: [...state.targets, _calibrationTarget(calibrationBlockTime(block))],
        controlsBusy: false,
      );
      return true;
    } catch (e) {
      _fail(_why(e, (l) => l.calibrationActionQueue));
      return false;
    }
  }

  /// The last removal or Undo asked for. The next one waits for it: each works
  /// from the queue that the one before left on the rig.
  Future<void> _lastTurn = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() change) {
    final turn = _lastTurn.then((_) => change());
    _lastTurn = turn.then((_) {}, onError: (_) {});
    return turn;
  }

  /// Remove the target named [name] from the queue (one not started yet): live
  /// from a running sequence, else from the stored body. A second removal waits
  /// for the first. Gives the place it had, for [restore], once it is off the
  /// rig; null when it is not, or when another list shows by then.
  Future<int?> remove(String name) {
    final press = _press;
    return _inTurn(() => _remove(press, name));
  }

  Future<int?> _remove(_Press press, String name) async {
    final at = state.targets.indexWhere((t) => t.name == name);
    if (at < 0 || !_take(press, removal: true)) return null;
    final api = ref.read(sequenceApiProvider)!;
    final id = press.list!;
    final gone = state.targets[at];
    var removed = false;
    try {
      try {
        await _removeBlock(api, id, name);
      } catch (_) {
        // The rig can have taken it out with only the answer lost.
        final now = await api.getSequenceDetail(id);
        if (indexOfTargetBlock(now.body, name) >= 0) rethrow;
        _showInEditor(now);
      }
      if (!_shows(press)) return null;
      removed = true;
      // By name: the list may have been read again meanwhile.
      state = state.copyWith(
        targets: [
          for (final t in state.targets)
            if (t.name != name) t,
        ],
      );
      // The last End of night target takes the Flats block with it.
      if (gone.flats == SimpleTargetFlats.endOfNight) await _syncEndFlats();
      if (state.targets.isEmpty && !state.started) {
        // Nothing left to run: the empty sequence goes too.
        await api.deleteSequence(id);
        state = const SimpleRun();
      }
      state = state.copyWith(removing: false);
    } catch (e) {
      if (!_shows(press)) return null;
      _fail(
        _why(e, (l) => l.planActionRemove),
        undo: state.copyWith(removing: false),
        controlsBusy: state.controlsBusy,
      );
    }
    return removed ? at : null;
  }

  /// Create and start (or ▶ with a target picked and no plan yet); with a
  /// queue, Start now: the target goes first. The run starts at once but waits
  /// on the rig for the start hour (cooling 15 min before).
  Future<bool> createAndStart() async {
    final press = _press;
    if (!await create(first: state.sequenceId != null)) return false;
    // Waits for the #1945 answer: the sheet closes only on a real start.
    return _askClock(_again(press), _startQueue);
  }

  /// Starts the queue as it stands (Preflight's last Done). False while the
  /// #1945 clock question is open; Start anyway starts it.
  Future<bool> startQueue() =>
      _askClock(_press, _startQueue, wait: false);

  _Press get _press => (
    rig: ref.read(activeServerProvider),
    list: state.sequenceId,
    stop: ref.read(localEmergencyStopProvider),
  );

  /// [press] for the list shown now.
  _Press _again(_Press press) =>
      (rig: press.rig, list: state.sequenceId, stop: press.stop);

  /// The list of [press] is still the one shown. Without a rig it stays shown.
  bool _shows(_Press press) =>
      ref.mounted &&
      state.sequenceId == press.list &&
      (ref.read(activeServerProvider) ?? press.rig) == press.rig;

  /// Ends the start of [press] when its rig or list is not the one here any
  /// more, or Emergency Stop was pressed here since; with [undo] as the list.
  bool _gone(_Press press, {SimpleRun? undo}) {
    if (ref.mounted && _press == press) return false;
    if (!_shows(press)) return true; // what is shown now has its own state
    if (_press.stop != press.stop) {
      _fail(
        l10nFor(ref.read(appLocaleProvider)).planStoppedMeanwhile,
        undo: undo,
      );
    } else {
      state = (undo ?? state).copyWith(controlsBusy: false);
    }
    return true;
  }

  /// Whether a call is still on its way; a message says so then.
  bool _saysBusy() {
    if (!state.busy) return false;
    _say(l10nFor(ref.read(appLocaleProvider)).planQueueBusy);
    return true;
  }

  /// The start that the rig took while its run is not read yet: a second one of
  /// the same list would write into the plan that runs.
  _Press? _unread;

  /// Takes the list for the start of [press], or for a [removal], which leaves
  /// Pause and Skip free: one at a time.
  bool _take(_Press press, {bool removal = false}) {
    if (!_shows(press) ||
        (press.list ?? '').isEmpty ||
        ref.read(sequenceApiProvider) == null) {
      return false;
    }
    if (_saysBusy()) return false;
    if ((_unread?.rig, _unread?.list) == (press.rig, press.list)) {
      _say(l10nFor(ref.read(appLocaleProvider)).planQueueBusy);
      return false;
    }
    state = removal
        ? state.copyWith(removing: true)
        : state.copyWith(controlsBusy: true);
    return true;
  }

  /// The question open on a wrong rig clock, and its pill.
  Completer<bool>? _clockAsk;
  int? _clockAskId;

  /// #1945: a rig clock that could not be set. Asks before [go] runs; with
  /// [wait], gives the answer: Start anyway [go]'s result, Not now false.
  /// The question is about the newest Start: an open one goes.
  Future<bool> _askClock(
    _Press press,
    Future<bool> Function(_Press press) go, {
    bool wait = true,
  }) async {
    if (!_take(press)) return false;
    final clockErr = await ref.read(timeSyncClockErrorProvider.future);
    if (_gone(press)) return false;
    final messages = ref.read(simpleMessagesProvider.notifier);
    final open = _clockAsk;
    if (open != null && !open.isCompleted) {
      messages.dismiss(_clockAskId!);
      open.complete(false);
    }
    if (clockErr == null) return go(press);
    state = state.copyWith(controlsBusy: false); // free while the question is open
    final l = l10nFor(ref.read(appLocaleProvider));
    final answer = _clockAsk = Completer<bool>();
    int? qid;
    qid = _clockAskId = messages.show(
      SimpleMessageKind.question,
      clockWrongText(l, clockErr),
      origin: SimpleStatusOrigin.plan,
      urgent: true,
      bothLooks: true,
      actions: [
        SimpleMessageAction(l.calibrationNotNow, () {
          messages.dismiss(qid!);
          if (!answer.isCompleted) answer.complete(false);
        }),
        SimpleMessageAction(l.clockWrongStartAnyway, () {
          messages.dismiss(qid!);
          if (answer.isCompleted) return;
          answer.complete(_take(press) ? go(press) : false);
        }),
      ],
    );
    return wait ? answer.future : false;
  }

  /// At the start hour, or [atOnce]. A start that fails changes nothing about
  /// the hour: what it took out of the list on the rig is a pick again.
  Future<bool> _startQueue(
    _Press press, {
    bool atOnce = false,
    bool homeAsked = false,
  }) async {
    // The dawn stop needs the site too, whatever the hour.
    if (ref.read(siteSettingsProvider).value == null) {
      await ref.read(siteSettingsProvider.notifier).rigCopy();
    }
    if (_gone(press)) return false;
    final when = _startsWhen();
    if (when is SimpleDarkNotKnown && !atOnce) {
      _fail(l10nFor(ref.read(appLocaleProvider)).planDarkNotKnown);
      return false;
    }
    if (!await _settlePlan(atOnce ? null : when.at, press)) return false;
    if (when is! SimpleDarkNotKnown && _startsWhen() != when) pickStart(when.at);
    return _send(
      press,
      homeAsked: homeAsked,
      again: () => _startQueue(press, atOnce: atOnce, homeAsked: true),
    );
  }

  /// Item L — set by the Simple shell while it shows: asks "Is the mount at
  /// Home?" when a start is refused because the mount's position is
  /// unverified. Null: the refusal is said in a pill, as before.
  MountHomeAsk? askHome;

  /// The shutter's actions, and the sheet's Start with no target picked.
  /// Starting asks first on a wrong rig clock (#1945) and settles the dawn
  /// stop.
  Future<bool> start() => _askClock(_press, _startQueue);

  /// [again] settles the plan once more and sends it, after a yes to the Home
  /// question: its hour can have come, and the rig would wait until tomorrow.
  Future<bool> _send(
    _Press press, {
    bool homeAsked = false,
    Future<bool> Function()? again,
  }) => _op(
    (api, id) async {
      // A rig from before #1185 starts the list beside the plan that runs.
      if (await _planInTheWay(api, id) case final refusal?) throw refusal;
      if (_press != press) throw const _PressGone();
      return api.start(id);
    },
    (l) => l.planActionStart,
    before: state.copyWith(started: true, start: state.start.started()),
    press: press,
    homeAsked: homeAsked,
    again: again,
  );

  /// Writes what the start decides into the queue on the rig. True when it can
  /// start.
  ///
  /// The wait for [startAt]: without one, a wait of an earlier start
  /// goes out, or the rig would hold the run until that hour comes again, the
  /// next evening.
  ///
  /// #1560 — every target stops at dawn only when the queue starts in the
  /// dark: the daemon would read a dawn stop started in daylight as already
  /// past and skip every target. The queue was made with a guess.
  ///
  /// A target queued before the rig had a guider has no Start Guiding step,
  /// and Preflight starts none (user, 2026-12-22): with a guider there now it
  /// gets one, in the same write, so a start that breaks off loses nothing.
  ///
  /// #2456: the park at the end is the setting's, as it is now, and only for a
  /// queue with targets: calibration frames alone get none. A setting that
  /// cannot be read changes nothing.
  Future<bool> _settlePlan(DateTime? startAt, _Press press) async {
    final api = ref.read(sequenceApiProvider);
    final id = state.sequenceId;
    final info = ref.read(sequenceRunStateProvider).value;
    final active = (info?.state?.isActive ?? false) && info!.sequenceId == id;
    if (api == null || id == null || active) return true;
    final now = ref.read(clockProvider)();
    final pick = state.start.pick;
    final site = ref.read(siteSettingsProvider).value;
    try {
      final body = (await api.getSequenceDetail(id)).body;
      var settled = await _scheduled(body, startAt);
      // Nobody knows the dawn without a site: the plan keeps its own. Else by
      // the plan itself: a write whose answer was lost is not known here.
      final dawn = site == null
          ? dawnStopOf(body)
          : dawnStopFor(site, (startAt ?? now).toUtc());
      if (site != null && (dawn ?? dawnStopOf(body)) != null) {
        settled = withDawnStop(settled, dawn);
      }
      settled = await _withGuiding(settled);
      final park = await _parkSetting();
      if (park != null) {
        settled = withParkAtEnd(settled, park && takesLights(settled));
      }
      if (!const DeepCollectionEquality().equals(settled, body)) {
        await _save(api, id, settled);
      }
      if (!_shows(press)) return false;
      state = state.copyWith(
        start: state.start.written(startAt, pick),
        dawnStop: dawn,
        settleDawn: true,
        parks: _parks(settled),
      );
      return true;
    } catch (e) {
      if (!_shows(press)) return false;
      _fail(
        _why(
          e,
          (l) => startAt == null ? l.planActionStart : l.planActionSchedule,
        ),
      );
      return false;
    }
  }

  /// The saved setting "Park the mount at the end", loaded when it is not in
  /// yet; null when the rig does not answer.
  Future<bool?> _parkSetting() async {
    final saved = await ref.read(safetyPoliciesProvider.notifier).rigCopy();
    return saved?.parkIfNoMoreTargets;
  }

  static bool _parks(Map<String, dynamic> body) =>
      parksAtEnd(body) || parksInABlock(body);

  Future<Map<String, dynamic>> _withGuiding(Map<String, dynamic> body) async {
    final names = {
      for (final t in state.targets)
        if (t.guide && !t.calibration) t.name,
    };
    final phd2 = ref.read(phd2SettingsProvider.notifier);
    if (!childrenOf(body).any(
          (c) => names.contains(c['Name']) && madeWithoutGuider(c),
        ) ||
        !guiderConfigured(ref.read(guiderStatusProvider).value, phd2.saved)) {
      return body;
    }
    // Its settings may not be in yet: the dither is never this app's guess.
    if (phd2.saved == null) await hydratePlanningSettings(ref.container);
    final guide = phd2.savedOrThrow;
    return withGuiding(
      body,
      names,
      ditherEveryNExposures: guide.ditherEnabled
          ? math.max(1, guide.ditherEveryNFrames)
          : null,
    );
  }

  /// Saves the queue's [body] on the rig.
  Future<void> _save(
    SequenceClient api,
    String id,
    Map<String, dynamic> body,
  ) async => _showInEditor(await api.updateSequence(id, body: body));

  /// Standard's Sequence tab gets the queue as the rig has it, [saved], when it
  /// holds this queue: the next target is added to what it holds, and
  /// an old copy there would bring back what was taken out. Settings changed
  /// there and not saved yet stay; steps moved or added there and not saved do
  /// not, since they have no place in the new queue.
  void _showInEditor(SequenceDetail saved) {
    if (ref.read(sequenceEditorProvider)?.id == saved.id) {
      final editor = ref.read(sequenceEditorProvider.notifier)..adopt(saved);
      if (!identical(ref.read(sequenceEditorProvider)?.originalBody, saved.body)) {
        editor.load(saved);
      }
    }
  }

  /// The shutter's Pause: the frame in hand stops now and is taken again on
  /// Resume (#2172).
  Future<void> pause() => _op(
    (api, id) => api.pause(id),
    (l) => l.planActionPause,
    before: state.copyWith(pausing: true, pausingAfterFrame: false),
  );

  /// "Pause after this frame": the frame in hand is filed, then the run holds.
  Future<void> pauseAfterFrame() => _op(
    (api, id) => api.pauseAfterFrame(id),
    (l) => l.planActionPause,
    before: state.copyWith(pausing: true, pausingAfterFrame: true),
  );
  // The shutter's resume re-centers (pointing may have drifted while
  // paused); the progress panel offers the other two.
  Future<void> resume({bool recenter = true, bool refocus = false}) => _op(
    (api, id) => resumeWithEdits(
      ref.read(sequenceEditorProvider.notifier),
      api,
      id,
      recenter: recenter,
      refocus: refocus,
    ),
    (l) => l.planActionResume,
  );
  /// Ends the target in hand and goes on with the next entry, which slews
  /// there itself. A paused run (a mount stop) goes on too: skipping is the
  /// answer it waits for.
  Future<bool> skipTarget() {
    final paused = simpleRunPaused(
      ref.read(sequenceRunStateProvider).value?.state,
    );
    return _op((api, id) async {
      final op = await api.skipTarget(id);
      if (!paused) return op;
      return resumeWithEdits(
        ref.read(sequenceEditorProvider.notifier),
        api,
        id,
        recenter: false,
        refocus: false,
      );
    }, (l) => l.planActionSkipTarget);
  }

  /// Stop plan: sent at once, whatever else is on its way (#2500).
  Future<void> stop() async {
    await ref.read(stopProvider.notifier).run(_runId);
    if (ref.mounted) await ref.read(sequenceRunStateProvider.notifier).refresh();
  }

  /// The run in progress (perhaps adopted from the daemon), else our plan.
  String? get _runId {
    final info = ref.read(sequenceRunStateProvider).value;
    return (info?.state?.isActive ?? false) ? info!.sequenceId : state.sequenceId;
  }

  /// Night done's New plan: back to the sheet.
  void newPlan() => state = const SimpleRun();

  /// [press]: a Start is for its list, whatever runs, and has taken it. The rig
  /// answers the Start of a plan that runs as if it had just started (#1185).
  /// [again]: how a start goes once more, and whether the person has answered
  /// the Home question ([homeAsked]); without it [op] is sent a second time.
  Future<bool> _op(
    Future<String> Function(SequenceClient api, String id) op,
    String Function(AppLocalizations l) action, {
    SimpleRun? before,
    _Press? press,
    bool homeAsked = false,
    Future<bool> Function()? again,
  }) async {
    if (press != null && _gone(press)) return false;
    final api = ref.read(sequenceApiProvider);
    final id = press != null ? press.list : _runId;
    // One at a time: a second tap while the first is on its way isn't sent.
    if (api == null ||
        id == null ||
        id.isEmpty ||
        state.controlsBusy && press == null) {
      return false;
    }
    final shown = press ?? _press;
    final undo = state;
    state = (before ?? state).copyWith(controlsBusy: true);
    try {
      try {
        await op(api, id);
      } catch (e) {
        // Item L — a plan that moves an unverified mount: the shell asks "Is
        // the mount at Home?", and after a yes the start goes once more.
        final ask = homeAsked ? null : askHome;
        if (ask == null || Refusal.mountPoseOf(e) == null || !await ask(e)) {
          rethrow;
        }
        if (again != null) {
          if (_gone(press!, undo: undo)) return false;
          state = undo;
          return await again();
        }
        await op(api, id);
      }
      _unread = press ?? _unread;
      state = state.copyWith(controlsBusy: false);
      if (press != null) ref.read(selectedSequenceIdProvider.notifier).select(id);
    } catch (e) {
      if (press != null && !_shows(press)) return false;
      if (e is _PressGone) {
        _gone(press!, undo: undo);
        return false;
      }
      ref.read(selectedSequenceIdProvider.notifier).openPlanInTheWay(e);
      _fail(
        _why(e, action),
        // Not the targets: a removal can have ended meanwhile.
        undo: _shows(shown)
            ? state.copyWith(
                started: undo.started,
                start: undo.start,
                pausing: undo.pausing,
                pausingAfterFrame: undo.pausingAfterFrame,
              )
            : null,
        noStorage: Refusal.of(e)?.nowhereToSave ?? false,
      );
      await ref.read(sequenceRunStateProvider.notifier).refresh();
      return false;
    }
    try {
      await ref.read(sequenceRunStateProvider.notifier).refresh();
    } finally {
      if (_unread == press) _unread = null;
    }
    return true;
  }

  /// A failure after a rig round-trip: one pill, and the inline error stays
  /// clear. The sheet that would show it may be closed (Preflight's last
  /// Done, a Stop from the shutter); pre-flight refusals a sheet can show
  /// (already queued, run ending) set [SimpleRun.error] instead.
  /// [controlsBusy]: another call is still on its way.
  void _fail(
    String why, {
    SimpleRun? undo,
    bool noStorage = false,
    bool controlsBusy = false,
  }) {
    state = (undo ?? state).copyWith(
      controlsBusy: controlsBusy,
      noStorage: noStorage,
    );
    _say(why);
  }

  void _say(String why) {
    // The same failure again (Pause tapped on every long step) is the pill
    // already showing, not another one (#1875).
    final shown = ref
        .read(simpleMessagesProvider)
        .any(
          (m) =>
              m.kind == SimpleMessageKind.error &&
              m.title == why &&
              m.origin == SimpleStatusOrigin.plan,
        );
    if (shown) return;
    // From Plan: a tap on the pill opens it (#1490).
    ref
        .read(simpleMessagesProvider.notifier)
        .show(SimpleMessageKind.error, why, origin: SimpleStatusOrigin.plan);
  }

  // [action] is picked from the app's locale, so the whole line reads in it.
  String _why(Object e, String Function(AppLocalizations l) action) {
    final l = l10nFor(ref.read(appLocaleProvider));
    if (e is RunEndingException) return l.planRunEnding;
    return friendlyError(l, e, action: action(l));
  }
}

final simpleRunProvider = NotifierProvider<SimpleRunNotifier, SimpleRun>(
  SimpleRunNotifier.new,
);

/// A panic stop (this client's, another's, or the daemon's) paused the run:
/// true from the slew's abort until the run leaves the pause. Run state has
/// no pause reason, so the abort event is the only tell.
class SimpleMountStoppedNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(wsEventsProvider, (_, next) {
      if (slewStopPausesPlan(next.value) &&
          (ref.read(sequenceRunStateProvider).value?.state?.isActive ??
              false)) {
        state = true;
      }
    });
    ref.listen(sequenceRunStateProvider, (prev, next) {
      if (simpleRunPaused(prev?.value?.state) && !simpleRunPaused(next.value?.state)) {
        state = false;
      }
    });
    return false;
  }
}

final simpleMountStoppedProvider =
    NotifierProvider<SimpleMountStoppedNotifier, bool>(
      SimpleMountStoppedNotifier.new,
    );

/// #2044 — the rig stopped tracking at a mount limit (`telescope.limit_reached`:
/// the meridian, with the flip off, or on while the plan waits for a person):
/// an error pill, and while the plan stays paused, the same sentence as the
/// run's reason (run state has no pause reason, as for
/// [SimpleMountStoppedNotifier]).
class SimpleMountLimitNotifier extends Notifier<String?> {
  @override
  String? build() {
    ref.listen(wsEventsProvider, (_, next) {
      final e = next.value;
      if (e?.type != WsEventTypes.telescopeLimitReached) return;
      final TelescopeLimitReachedPayload p;
      try {
        p = TelescopeLimitReachedPayload.fromJson(e!.payload);
      } on TypeError {
        return;
      }
      final l = l10nFor(ref.read(appLocaleProvider));
      // #2406 — the flip is on, and the plan waited for the person already.
      final planWaits = p.planWaits ?? false;
      final text = [
        switch ((p.trackingStopped, planWaits)) {
          // #2355 — past the meridian, on a side that nobody knows.
          (true, _) when p.sideUnknown ?? false => l.limitStoppedSideUnknown,
          (false, _) when p.sideUnknown ?? false => l.limitNotStoppedSideUnknown,
          (true, true) => l.limitStoppedPlanWaits,
          (true, false) => l.limitStoppedMeridian(p.minutes),
          (false, true) => l.limitNotStoppedPlanWaits,
          (false, false) => l.limitNotStoppedMeridian(p.minutes),
        },
        if (p.runsPaused > 0) l.limitPlanPaused,
        l.limitDidntMove,
      ].join(' ');
      ref
          .read(simpleMessagesProvider.notifier)
          .show(SimpleMessageKind.error, text, origin: SimpleStatusOrigin.mount);
      state = p.runsPaused > 0 || planWaits ? text : null;
    });
    ref.listen(sequenceRunStateProvider, (prev, next) {
      if (simpleRunPaused(prev?.value?.state) && !simpleRunPaused(next.value?.state)) {
        state = null;
      }
    });
    return null;
  }
}

final simpleMountLimitProvider =
    NotifierProvider<SimpleMountLimitNotifier, String?>(
      SimpleMountLimitNotifier.new,
    );

