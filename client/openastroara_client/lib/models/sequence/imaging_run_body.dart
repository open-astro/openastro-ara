import 'dart:math' as math;

import '../../util/input_coordinates.dart';
import 'condition_catalog.dart';
import 'instruction_catalog.dart';
import 'rig_capabilities.dart';
import 'nina_dom.dart';
import 'slew_target_body.dart';
import 'trigger_catalog.dart';

/// #1264 — Imaging → Unguided as the run builder consumes it: what goes on the
/// Tracking Probe, the Unguided Exposure Guard and Center After Drift nodes of a
/// rig without a guider. Defaults ARE the shipped behaviour (the daemon's
/// `UnguidedSettingsDto` defaults), so a caller without settings builds the
/// same body as before.
class UnguidedOptions {
  final bool guardEnabled;
  final double eccentricityTolerance;
  final double goodEccentricity;
  final int stepDownAfter;
  final int stepUpAfter;
  final List<double> probeRungsSeconds;
  final double recentreDriftArcmin;
  final int recentreSolveEveryN;

  const UnguidedOptions({
    this.guardEnabled = true,
    this.eccentricityTolerance = 0.5,
    this.goodEccentricity = 0.3,
    this.stepDownAfter = 2,
    this.stepUpAfter = 10,
    this.probeRungsSeconds = const [10, 30, 60, 120],
    this.recentreDriftArcmin = 10,
    this.recentreSolveEveryN = 1,
  });
}

/// §36 Planning → "Create Run": build a COMPLETE, runnable imaging session for
/// a target, not just a slew. The tree (all `$type`s are registered prototypes
/// in the daemon's `HeadlessSequencerFactory`, so every step executes for real
/// against connected equipment — simulators included):
///
/// ```
/// SequentialContainer  (named after the target)
/// ├─ Cool Camera        (when a cooler target is configured; starts the cooler, doesn't wait)
/// ├─ Unpark Scope
/// ├─ Set Tracking       (sidereal)
/// ├─ Target SequentialContainer  (named after the target — see [buildTargetBlock])
/// │   ├─ Slew to RA/Dec     (J2000 coordinates; blind when autofocus runs
/// │   │                      first, i.e. without guiding)
/// │   ├─ Switch Filter      (when a filter is chosen — matched by name)
/// │   ├─ Cool Camera        (when a cooler target is configured; waits for the sensor)
/// │   ├─ Start Guiding      (when guiding; then Run Autofocus, when enabled)
/// │   ├─ Run Autofocus      (without guiding, when enabled: here, before the
/// │   │                      centring go-to)
/// │   ├─ Slew to RA/Dec     (without guiding, after autofocus: the centring
/// │   │                      go-to)
/// │   ├─ Tracking Probe     (no guider on the rig; before the first loop)
/// │   └─ "Imaging" SequentialContainer
/// │        Conditions: Loop (× frame count), the dawn stop when set
/// │        Triggers:  Autofocus After Exposures (when a cadence is set), …,
/// │                   Meridian Flip (last; the target's only one)
/// │        └─ Take Exposure (Imaging Defaults: time / gain / offset / binning, LIGHT)
/// ├─ Park Scope         (when [parkAtEnd]: Simple Mode's Sessions)
/// └─ Warm Camera        (when "warm up at session end" is on)
/// ```
///
/// The per-target steps live in their own container (not flat at the root) so
/// a session can hold SEVERAL targets: "Add to Sequence" with a sequence
/// already open appends another target block via [appendTargetToRunBody]
/// instead of creating a parallel run. Session-wide steps (cool / unpark /
/// tracking / warm) stay at the root and are emitted once.
///
/// With a [FilterPlanStep] plan (the §Run "smart target" flow), the target
/// block becomes filter-aware, then runs one `<Filter> Imaging` loop per plan
/// step (each preceded by its Switch Filter), every loop carrying the dither /
/// autofocus triggers. A plan of two or more filters holds its loops, and the
/// filter changes between them, in one "Imaging" group:
///
/// ```
/// │   ├─ … go-to, first Switch Filter, cool, guiding, autofocus, probe
/// │   ├─ "Imaging" SequentialContainer   (the group)
/// │   │    Conditions: Loop (× 1), the dawn stop when set
/// │   │    Triggers:  Meridian Flip (the target's only one)
/// │   │    ├─ "Ha Imaging" SequentialContainer   (Loop × count; autofocus /
/// │   │    │                                      dither / guard / re-centre)
/// │   │    ├─ Switch Filter   (or Wait for User on a hand-swap rig)
/// │   │    └─ "OIII Imaging" SequentialContainer …
/// │   └─ … flats after the target, when asked
/// ```
///
/// One Meridian Flip trigger per target, on the one container that holds all
/// of its light frames (the single loop, or the group), as a NINA user puts one
/// on the target: it remembers its own flip, so the next filter does not flip
/// the same target again. Guiding plans run: go-to (centring) → switch to the
/// FIRST plan filter → cool → Start Guiding → autofocus (through that filter).
/// Plans without guiding and with autofocus run: blind slew → switch to the
/// first filter → cool → autofocus → go-to; with autofocus off, go-to first.
/// The probe follows only when the rig has no guider. §63 made
/// the guider mediator real (GuiderService drives OpenAstro Guider), so guiding
/// steps execute for real now.
///
/// A dialed framing position angle ([positionAngleDeg]) upgrades the slew to
/// a `CenterAndRotate` carrying it (§36/§38 — a rotator turns the camera, and
/// without one the run asks for it, #2344).
/// With no PA the step stays a plain slew; the daemon centres it (solve,
/// sync, re-slew) when Settings → Plate Solving → "Center target after slew"
/// is on (#1446), and slews blind when it is off.
///
/// The body is editable afterwards in the Run tab like any hand-built
/// sequence — this is a starting point that actually images, not a template
/// lock-in.
Map<String, dynamic> buildImagingRunBody({
  required double raDeg,
  required double decDeg,
  String? targetName,
  required double exposureSeconds,
  int gain = -1,
  int offset = -1,
  int binning = 1,
  required int frameCount,
  String? filterName,
  double? coolToC,
  bool warmAtEnd = false,
  bool autofocusAtStart = true,
  int? autofocusEveryNExposures,
  // The profile's "refocus when the stars get N% bigger"; null or 0 = off.
  double? autofocusAfterHfrIncreasePct,
  // The profile's "refocus when it drifts N °C"; null or 0 = off. The backup:
  // it also works when the frames give no star size to judge.
  double? autofocusAfterTempChangeC,
  double? positionAngleDeg,
  // False: [positionAngleDeg] is the dial's 0° and nobody turned it.
  bool angleChosen = true,
  List<FilterPlanStep>? filterPlan,
  bool startGuiding = false,
  // #1716 — Simple Mode: the Guider calibrates at the night's first start and
  // after each meridian flip. Off = the profile's own calibration settings.
  bool recalibrateGuider = false,
  int? ditherEveryNExposures,
  bool manualFilterSwap = false,
  // What the rig has — every device-bound step below is gated on it (see
  // [RigCapabilities]). Callers without a rig to read keep the old
  // "assume everything" shape.
  RigCapabilities rig = RigCapabilities.everything,
  // #1264 — Imaging → Unguided: the guard / probe / re-centre knobs.
  UnguidedOptions unguidedOptions = const UnguidedOptions(),
  // #1264 — the mount's SPEC-SHEET prior for the probe (AlpacaBridge #815),
  // never the stored ceiling: the daemon already starts from last night's
  // measurement on its own, and a body prior would override a Recalibrate.
  // Null = no sheet. Ignored on a guided rig.
  double? trackingPriorSeconds,
  bool alwaysCenter = false,
  // #1560 — a [timeProviders] dawn label ('Civil Dawn' …): the target and its
  // light frames end at that dawn. Null = no dawn stop.
  String? stopAtDawn,
  // #1560 — park the mount once the last target is done (before the warm-up).
  bool parkAtEnd = false,
  // #1757 — see [buildTargetBlock].
  bool flatsAfter = false,
  bool flatsAtNightEnd = false,
  // Declined guiding on a guider that is connected: see [buildTargetBlock].
  bool stopGuidingFirst = false,
}) {
  // #1577 — nothing regulates a set-point on this camera: no Cool Camera step.
  if (!rig.coolerRegulates) coolToC = null;
  final target = buildTargetBlock(
    raDeg: raDeg,
    decDeg: decDeg,
    targetName: targetName,
    exposureSeconds: exposureSeconds,
    gain: gain,
    offset: offset,
    binning: binning,
    frameCount: frameCount,
    filterName: filterName,
    autofocusAtStart: autofocusAtStart,
    autofocusEveryNExposures: autofocusEveryNExposures,
    autofocusAfterHfrIncreasePct: autofocusAfterHfrIncreasePct,
    autofocusAfterTempChangeC: autofocusAfterTempChangeC,
    positionAngleDeg: positionAngleDeg,
    angleChosen: angleChosen,
    filterPlan: filterPlan,
    startGuiding: startGuiding,
    recalibrateGuider: recalibrateGuider,
    ditherEveryNExposures: ditherEveryNExposures,
    manualFilterSwap: manualFilterSwap,
    rig: rig,
    unguidedOptions: unguidedOptions,
    trackingPriorSeconds: trackingPriorSeconds,
    flatsAfter: flatsAfter,
    flatsAtNightEnd: flatsAtNightEnd,
    stopGuidingFirst: stopGuidingFirst,
    coolToC: coolToC,
    alwaysCenter: alwaysCenter,
    stopAtDawn: stopAtDawn,
  );

  // ── The session around it, in run order ──────────────────────────────────
  final children = <Map<String, dynamic>>[
    if (coolToC != null)
      _item(coolCameraType)
        ..['Temperature'] = coolToC
        // 0 = regulate as fast as the driver allows; a fixed multi-minute ramp
        // would stall a run against hardware that's already at temperature.
        ..['Duration'] = 0.0
        // The plan moves on while it cools; each target waits for it.
        ..['WaitForTemperature'] = false,
    _item(unparkScopeType),
    _item(setTrackingType), // catalog default: sidereal
    target,
    if (parkAtEnd) _item(parkScopeType),
    if (warmAtEnd) _item(warmCameraType)..['Duration'] = 0.0,
  ];

  var root = _item(sequentialContainerType);
  final name = targetName?.trim();
  if (name != null && name.isNotEmpty) {
    root['Name'] = name;
  }
  root = withChildren(root, children);
  root['schemaVersion'] = sequenceSchemaVersion;
  return root;
}

/// The name of the container that holds the filter loops of a target with two
/// or more filters, and carries its one Meridian Flip trigger.
const kImagingGroupName = 'Imaging';

/// One step of a filter-aware target plan: image [filterName] for
/// [frameCount] subs of [exposureSeconds] each. Built by the Run tab's plan
/// chooser (SHO / LRGB / single filter) from the user's planning filter set.
class FilterPlanStep {
  final String filterName;
  final double exposureSeconds;
  final int frameCount;

  const FilterPlanStep({
    required this.filterName,
    required this.exposureSeconds,
    required this.frameCount,
  });
}

/// One target's worth of session — a SequentialContainer named after the
/// target holding, guiding: go-to (centring) → optional filter switch →
/// optional waiting Cool Camera → Start Guiding → optional autofocus → the
/// Take-Exposure loop(s); without guiding: with autofocus, blind slew →
/// optional filter switch → optional Cool Camera → autofocus → go-to; without
/// autofocus, go-to → optional filter switch → optional Cool Camera; then,
/// with no guider on the rig, the Tracking Probe, then the loop(s). With a
/// [filterPlan],
/// one `<Filter> Imaging` loop per step (each with its own Switch Filter,
/// exposure and count), two or more of them inside one group named
/// [kImagingGroupName]; without one, the single default loop as before. The
/// block has one Meridian Flip trigger, on that group or on its single loop.
/// This is the unit [buildImagingRunBody] wraps once and
/// [appendTargetToRunBody] grafts onto an existing run for each further
/// "Add to Sequence".
Map<String, dynamic> buildTargetBlock({
  required double raDeg,
  required double decDeg,
  String? targetName,
  required double exposureSeconds,
  int gain = -1,
  int offset = -1,
  int binning = 1,
  required int frameCount,
  String? filterName,
  bool autofocusAtStart = true,
  int? autofocusEveryNExposures,
  // The profile's "refocus when the stars get N% bigger"; null or 0 = off.
  double? autofocusAfterHfrIncreasePct,
  // The profile's "refocus when it drifts N °C"; null or 0 = off. The backup:
  // it also works when the frames give no star size to judge.
  double? autofocusAfterTempChangeC,
  double? positionAngleDeg,
  // False: [positionAngleDeg] is the dial's 0° and nobody turned it.
  bool angleChosen = true,
  List<FilterPlanStep>? filterPlan,
  bool startGuiding = false,
  // #1716 — Simple Mode: the Guider calibrates at the night's first start and
  // after each meridian flip. Off = the profile's own calibration settings.
  bool recalibrateGuider = false,
  int? ditherEveryNExposures,
  bool manualFilterSwap = false,
  RigCapabilities rig = RigCapabilities.everything,
  UnguidedOptions unguidedOptions = const UnguidedOptions(),
  double? trackingPriorSeconds,
  // The session's cooler target: the block waits for it just before its first
  // light (the session started the cool without waiting).
  double? coolToC,
  // Simple Mode: centre on the target whatever Settings → Plate Solving says.
  bool alwaysCenter = false,
  // #1560 — see [buildImagingRunBody].
  String? stopAtDawn,
  // #1757 — flats for the plan's filters right after its last frame, at its
  // rotator angle.
  bool flatsAfter = false,
  // This target's flats are in the queue's Flats block: the note that says so,
  // the one place the rig keeps that choice ([kFlatsAtNightEndNote]).
  bool flatsAtNightEnd = false,
  // Declined guiding on a guider that is connected: end what the target before
  // this one left on.
  bool stopGuidingFirst = false,
}) {
  // #1577 — nothing regulates a set-point on this camera: no Cool Camera step.
  if (!rig.coolerRegulates) coolToC = null;
  // Cook the block from the rig: a device the rig lacks gets no step and no
  // trigger, whatever the caller asked for. Without a focuser there is
  // nothing to autofocus; without a guider nothing to guide or dither with;
  // without a filter wheel a filter change is a hand swap (Wait for User)
  // when the user chose a multi-filter plan, and nothing at all for a single
  // filter (it is already in the train).
  final hasFocuser = rig.focuser;
  final guide = startGuiding && rig.guider;
  // #1264 — no guider: the mount's tracking is the exposure ceiling. A
  // Tracking Probe measures it at the target before the first imaging loop
  // and an Unguided Exposure Guard adapts each loop during the run. Both are
  // cooked from the rig like everything else; with a guider they never appear.
  final unguided = !rig.guider;
  final dither = guide ? ditherEveryNExposures : null;
  final afAtStart = autofocusAtStart && hasFocuser;
  final afEvery = hasFocuser ? autofocusEveryNExposures : null;
  final afHfr = hasFocuser && (autofocusAfterHfrIncreasePct ?? 0) > 0
      ? autofocusAfterHfrIncreasePct
      : null;
  final afTemp = hasFocuser && (autofocusAfterTempChangeC ?? 0) > 0
      ? autofocusAfterTempChangeC
      : null;
  final handSwap = manualFilterSwap || !rig.filterWheel;
  // #1560 — on the block, a target not started by dawn is skipped (no slew,
  // filter or focus); on the container that holds its light frames (the single
  // loop, or the Imaging group of a multi-filter plan), no frame starts that
  // would end after dawn. A loop inside the group needs none of its own: the
  // daemon asks a parent's conditions before every nested frame, with that
  // frame's length. Its TimeCondition also interrupts whatever is still
  // running at dawn (its 1 s watchdog).
  Map<String, dynamic>? dawn() =>
      stopAtDawn == null ? null : dawnCondition(stopAtDawn);
  if (exposureSeconds <= 0) {
    throw ArgumentError.value(
      exposureSeconds,
      'exposureSeconds',
      'must be > 0 (server rejects it)',
    );
  }
  if (frameCount < 1) {
    throw ArgumentError.value(frameCount, 'frameCount', 'must be >= 1');
  }
  final plan = (filterPlan != null && filterPlan.isNotEmpty)
      ? filterPlan
      : null;
  if (plan != null) {
    for (final step in plan) {
      if (step.exposureSeconds <= 0 ||
          step.frameCount < 1 ||
          step.filterName.trim().isEmpty) {
        throw ArgumentError.value(
          '${step.filterName} ${step.exposureSeconds}s ×${step.frameCount}',
          'filterPlan',
          'each step needs a filter name, exposure > 0 and count >= 1',
        );
      }
    }
  }

  // With a filter wheel, a real SwitchFilter; without one (screw-in filters
  // on an OSC or manual rig), a Wait for User that parks the run in the
  // awaiting-user state until the human has swapped the glass and pressed
  // Resume (S58.12-b), or nothing when pauseForFilterSwap is off.
  Map<String, dynamic>? switchTo(String filter) => handSwap
      ? (rig.pauseForFilterSwap
            ? (_item(waitForUserType)
                ..['Text'] =
                    'Switch to the ${filter.trim()} filter, then press Resume.')
            : null)
      : (_item(switchFilterType)..['Filter'] = buildFilterInfo(filter.trim()));

  // The target's ONE Meridian Flip trigger. It goes on the one container that
  // holds all of the target's light frames (the single loop, or the Imaging
  // group of a multi-filter plan), never on the block: the daemon asks a
  // container's triggers before each of its direct children, so a trigger on
  // the block fires before the first slew, from wherever the mount happened to
  // be, and around the guiding start, autofocus and flats. One trigger for all
  // filters remembers its own flip (NINA), so the next filter does not flip the
  // same target again. The profile's Auto flip decides whether it fires.
  Map<String, dynamic> flipTrigger() {
    final flipDef = triggerForType(meridianFlipTriggerType);
    if (flipDef == null) {
      throw StateError('MeridianFlipTrigger missing from the trigger catalog');
    }
    final flip = flipDef.build();
    if (guide && recalibrateGuider) flip['RecalibrateGuider'] = true;
    return flip;
  }

  // One `<name> Imaging` loop: TakeExposure × count, plus the autofocus /
  // dither cadence triggers. The AF cadence is expressed in EXPOSURES, so a
  // plan step with a different sub length re-derives it from the same time
  // cadence the caller computed for the default exposure.
  //
  // [inGroup]: one of several filter loops inside the Imaging group, which
  // carries the target's flip trigger and dawn stop for all of them.
  Map<String, dynamic> imagingLoop({
    required String name,
    required double expSeconds,
    required int count,
    bool inGroup = false,
  }) {
    final exposure = _item(takeExposureType)
      ..['ExposureTime'] = expSeconds
      ..['Gain'] = gain
      ..['Offset'] = offset;
    if (binning != 1) {
      final bin = Map<String, dynamic>.from(exposure['Binning'] as Map);
      bin['X'] = binning;
      bin['Y'] = binning;
      exposure['Binning'] = bin;
    }

    final loopDef = conditionForType(loopConditionType);
    if (loopDef == null) {
      throw StateError('LoopCondition missing from the condition catalog');
    }
    final loop = loopDef.build()..['Iterations'] = count;

    var imaging = _item(sequentialContainerType);
    imaging['Name'] = name;
    imaging = withChildren(imaging, [exposure]);
    imaging = withConditions(imaging, [loop, if (!inGroup) ?dawn()]);

    final triggers = <Map<String, dynamic>>[];
    if (afEvery != null) {
      final afTriggerDef = triggerForType(autofocusAfterExposuresType);
      if (afTriggerDef == null) {
        throw StateError(
          'AutofocusAfterExposures missing from the trigger catalog',
        );
      }
      // Keep the TIME cadence constant across differing sub lengths: the
      // caller derived its exposure count at [exposureSeconds].
      final scaled = expSeconds == exposureSeconds
          ? afEvery
          : math.max(
              1,
              (afEvery * exposureSeconds / expSeconds)
                  .round(),
            );
      triggers.add(afTriggerDef.build()..['AfterExposures'] = scaled);
    }
    // Star size first: it shows soft focus whatever caused it (2026-12-21: the
    // stars grew from 1.5 to 2.4 px in an hour and the temperature said nothing).
    if (afHfr != null) {
      final def = triggerForType(autofocusAfterHfrIncreaseType);
      if (def == null) {
        throw StateError(
          'AutofocusAfterHFRIncreaseTrigger missing from the trigger catalog',
        );
      }
      triggers.add(def.build()..['Amount'] = afHfr);
    }
    if (afTemp != null) {
      final def = triggerForType(autofocusAfterTempChangeType);
      if (def == null) {
        throw StateError(
          'AutofocusAfterTemperatureChange missing from the trigger catalog',
        );
      }
      triggers.add(def.build()..['Amount'] = afTemp);
    }
    if (dither != null) {
      final ditherDef = triggerForType(ditherAfterExposuresType);
      if (ditherDef == null) {
        throw StateError(
          'DitherAfterExposures missing from the trigger catalog',
        );
      }
      triggers.add(ditherDef.build()..['AfterExposures'] = dither);
    }
    if (unguided) {
      final guardDef = triggerForType(unguidedExposureGuardType);
      if (guardDef == null) {
        throw StateError(
          'UnguidedExposureGuard missing from the trigger catalog',
        );
      }
      // The planned sub is the longest the guard may step back up to; the
      // thresholds and streak lengths come from Imaging → Unguided. The guard
      // can be switched off there (the probe and re-centre stay).
      if (unguidedOptions.guardEnabled) {
        triggers.add(
          guardDef.build()
            ..['MaxExposure'] = expSeconds
            ..['EccentricityTolerance'] = unguidedOptions.eccentricityTolerance
            ..['GoodEccentricity'] = unguidedOptions.goodEccentricity
            ..['StepDownAfter'] = unguidedOptions.stepDownAfter
            ..['StepUpAfter'] = unguidedOptions.stepUpAfter
            ..['Rungs'] = unguidedOptions.probeRungsSeconds,
        );
      }
      // #1195 — and the periodic re-centre: unguided, nothing else pulls the
      // field back when polar-alignment drift walks it off the framing.
      final driftDef = triggerForType(centerAfterDriftType);
      if (driftDef == null) {
        throw StateError(
          'CenterAfterDriftTrigger missing from the trigger catalog',
        );
      }
      triggers.add(
        driftDef.build()
          ..['Coordinates'] = inputCoordinatesFromDeg(raDeg, decDeg)
          ..['DistanceArcMinutes'] = unguidedOptions.recentreDriftArcmin
          ..['AfterExposures'] = unguidedOptions.recentreSolveEveryN,
      );
    }
    // Last, after the loop's own triggers. A grouped loop has none: the group
    // carries the target's one flip trigger.
    if (!inGroup) triggers.add(flipTrigger());
    imaging = withTriggers(imaging, triggers);
    return imaging;
  }

  // Two or more filters: their loops and the filter changes between them, in
  // one container that runs once and carries the target's flip trigger and
  // dawn stop. Loop × 1 beside the dawn: a lone dawn condition would repeat
  // every filter until dawn (a container loops while its conditions hold).
  Map<String, dynamic> imagingGroup(List<FilterPlanStep> steps) {
    final loopDef = conditionForType(loopConditionType);
    if (loopDef == null) {
      throw StateError('LoopCondition missing from the condition catalog');
    }
    var group = _item(sequentialContainerType)..['Name'] = kImagingGroupName;
    group = withChildren(group, [
      for (var i = 0; i < steps.length; i++) ...[
        if (i > 0) ?switchTo(steps[i].filterName),
        imagingLoop(
          name: '${steps[i].filterName.trim()} Imaging',
          expSeconds: steps[i].exposureSeconds,
          count: steps[i].frameCount,
          inGroup: true,
        ),
      ],
    ]);
    group = withConditions(group, [
      loopDef.build()..['Iterations'] = 1,
      ?dawn(),
    ]);
    return withTriggers(group, [flipTrigger()]);
  }

  // #1264 — the probe's ladder is capped at the longest planned sub of this
  // block (a multi-filter plan may differ per filter; the probe measures once
  // for the whole block and every loop is shortened to the same ceiling).
  Map<String, dynamic> trackingProbe() {
    final longest = plan == null
        ? exposureSeconds
        : plan.map((s) => s.exposureSeconds).reduce(math.max);
    final probe = _item(trackingProbeType)
      ..['MaxExposure'] = longest
      ..['Rungs'] = unguidedOptions.probeRungsSeconds
      ..['EccentricityTolerance'] = unguidedOptions.eccentricityTolerance;
    if (trackingPriorSeconds != null && trackingPriorSeconds > 0) {
      probe['PriorSeconds'] = trackingPriorSeconds;
    }
    return probe;
  }

  // §36/§38 — a dialed framing position angle upgrades the plain slew to a
  // Center and Rotate carrying it (slew + plate-solve centre + rotate). With
  // no PA the plain slew stays; the daemon centres it when "Center target
  // after slew" is on (#1446).
  //
  // The daemon retries a failed go-to, then pauses the run for the user. A
  // target below the horizon, or an older daemon, skips the rest of this
  // target (SkipInstructionSetOnError) instead of the default
  // ContinueOnError: filter, focus, guiding and every frame after it would
  // run on the wrong patch of sky.
  //
  // Without guiding and with autofocus, the block slews blind, focuses near
  // the target, and only then centres: a solve on an out-of-focus field fails
  // (user, 2026-11-02).
  //
  // #1875 — one autofocus per plan, on a cooled sensor: slew, cool, start
  // guiding, autofocus, first light. When guiding, the autofocus follows
  // Start Guiding, so the go-to centres before it (a centre after the focus
  // would pull the field off the guide star); without guiding it waits for
  // the cool and keeps the blind slew and the late centre.
  final focusFirst = afAtStart && !guide;
  final goToTarget = (positionAngleDeg != null
      ? (_item(centerAndRotateType)
          ..['Coordinates'] = inputCoordinatesFromDeg(raDeg, decDeg)
          ..['PositionAngle'] = ((positionAngleDeg % 360) + 360) % 360
          // A rotator still turns to it; a person is not asked to (#2344).
          ..addAll({if (!angleChosen) 'AngleChosen': false}))
      : (_item(slewScopeToRaDecType)
          ..['Coordinates'] = inputCoordinatesFromDeg(raDeg, decDeg)
          // Absent follows Settings → Plate Solving; Simple Mode always centres.
          ..addAll({if (alwaysCenter) 'Center': true})))
    ..['ErrorBehavior'] = skipInstructionSetOnError;
  final blindSlew = _item(slewScopeToRaDecType)
    ..['Coordinates'] = inputCoordinatesFromDeg(raDeg, decDeg)
    ..['Center'] = false
    ..['ErrorBehavior'] = skipInstructionSetOnError;

  // #1892 - a focus that still fails (not wired, no pause gate) must not let
  // the plan image out of focus: skip the target's instruction set, as a
  // failed slew does.
  // The daemon retries and parks the run for the user before it ever fails.
  Map<String, dynamic> focusItem() =>
      _item(runAutofocusType)..['ErrorBehavior'] = skipInstructionSetOnError;

  final children = <Map<String, dynamic>>[
    // A framing angle on a rig WITHOUT a rotator is set by hand, before the run
    // with the Plan screen's "Rotate camera" panel, or when the run asks: Center
    // and Rotate centres, compares the camera's angle with the plan's and pauses
    // while it is off by more than the rotation tolerance (#2344).
    // Imaged without guiding: a go-to starts guiding again when it found it on
    // (the target before this one), so it is stopped before the go-to.
    if (stopGuidingFirst && !guide) _item(stopGuidingType),
    focusFirst ? blindSlew : goToTarget,
    // Autofocus runs through the plan's FIRST filter (or the single chosen
    // one) — focusing through a random previously-loaded filter would hand
    // the whole session a soft start.
    if (plan != null)
      ?switchTo(plan.first.filterName)
    else if (filterName != null &&
        filterName.trim().isNotEmpty &&
        rig.filterWheel)
      ?switchTo(filterName),
    // Waits for the sensor: the session switched the cooler on without waiting,
    // so the go-to ran while it cooled; focus and guiding need it cold.
    if (coolToC != null)
      _item(coolCameraType)
        ..['Temperature'] = coolToC
        ..['Duration'] = 0.0,
    if (focusFirst) ...[focusItem(), goToTarget],
    if (guide)
      recalibrateGuider
          ? (_item(startGuidingType)..['CalibrateEachNight'] = true)
          : _item(startGuidingType),
    if (afAtStart && guide) focusItem(),
    // After focus (the probe judges FWHM growth against its first rung, so it
    // must see focused stars) and before the first imaging loop.
    if (unguided) trackingProbe(),
    if (plan != null && plan.length > 1)
      imagingGroup(plan)
    else if (plan != null)
      imagingLoop(
        name: '${plan.first.filterName.trim()} Imaging',
        expSeconds: plan.first.exposureSeconds,
        count: plan.first.frameCount,
      )
    else
      imagingLoop(
        name: 'Imaging',
        expSeconds: exposureSeconds,
        count: frameCount,
      ),
    if (flatsAfter && plan != null)
      ...flatSets([for (final p in plan) p.filterName], rig, gain: gain, offset: offset),
    if (flatsAtNightEnd) _item(annotationType)..['Text'] = kFlatsAtNightEndNote,
  ];

  var block = _item(sequentialContainerType);
  final name = targetName?.trim();
  block['Name'] = (name != null && name.isNotEmpty) ? name : 'Target';
  block = withChildren(block, children);
  // §38.10a — the block self-terminates when the target sets below the
  // profile's (custom) horizon: the daemon evaluates this at every instruction
  // boundary, so a paused-then-resumed (or simply long-running) target that
  // sank too low ends its block instead of imaging the murk. The target's own
  // coordinates ride in the condition — these generated blocks are plain
  // SequentialContainers, not DSO containers, so there is no parent to
  // inherit them from.
  final horizonDef = conditionForType(aboveHorizonConditionType);
  final loopDef = conditionForType(loopConditionType);
  if (horizonDef == null || loopDef == null) {
    throw StateError('condition catalog is missing a required condition');
  }
  final horizon = horizonDef.build();
  (horizon['Data'] as Map<String, dynamic>)['Coordinates'] =
      inputCoordinatesFromDeg(raDeg, decDeg);
  // A container WITH conditions loops its whole child list while they hold
  // (SequentialStrategy semantics — a lone horizon condition would re-slew,
  // re-focus, and re-image the block all night until the target sets). The
  // conditions are ANDed, so pairing a one-iteration LoopCondition makes the
  // block run ONCE but still end early mid-pass when the target sets
  // (review #876 — proven by SequentialStrategyConditionSemanticsTest).
  final onePass = loopDef.build()..['Iterations'] = 1;
  return withConditions(block, [onePass, horizon, ?dawn()]);
}

/// A copy of [root] with [targetBlock] appended as another target, at
/// [targetAppendIndex]: before what closes the night (the warm-up and the park,
/// the Flats and Calibration blocks, the "End" area of an imported NINA plan),
/// else at the end. The Flats and Calibration blocks themselves go after every
/// target and block, at [liveAppendIndex]. Throws [ArgumentError] when [root]
/// isn't a container: the caller should fall back to creating a fresh run
/// instead.
Map<String, dynamic> appendTargetToRunBody(
  Map<String, dynamic> root,
  Map<String, dynamic> targetBlock,
) {
  if (!isContainer(root)) {
    throw ArgumentError.value(
      root[r'$type'],
      'root',
      'the sequence root is not a container',
    );
  }
  final children = childrenOf(root);
  final insertAt = _isFlatsOrCalibration(targetBlock)
      ? liveAppendIndex(root)
      : targetAppendIndex(root);
  return withChildren(
    root,
    [...children]..insert(insertAt, inheritDawnStop(root, targetBlock)),
  );
}

/// #1560 — [targetBlock] stopping at the dawn [root]'s targets already stop
/// at (a Simple Mode queue), on the block and on the container that holds its
/// light frames (its loop, its Imaging group, or each loop of an older run), so
/// a target added from the Full UI doesn't image past dawn. Unchanged when
/// [root] has no dawn stop or the block already has one.
Map<String, dynamic> inheritDawnStop(
  Map<String, dynamic> root,
  Map<String, dynamic> targetBlock,
) {
  final dawn = dawnStopOf(root);
  if (dawn == null || dawnOf(targetBlock) != null) return targetBlock;
  return _blockDawn(targetBlock, dawn);
}

/// #1560 — [root] with every target block (and its loop or Imaging group) stopping at
/// [dawn], or at no dawn when null. The daemon reads a dawn condition against
/// the dusk rollover, so a block that starts between dawn and sunset sees this
/// morning's dawn as passed and is skipped: Simple Mode settles the dawn stop
/// when the queue starts, from the start time.
Map<String, dynamic> withDawnStop(Map<String, dynamic> root, String? dawn) =>
    withChildren(root, [
      for (final c in childrenOf(root))
        // Darks and bias need no dark sky: the Calibration block runs after it.
        isContainer(c) && !_isFlatsOrCalibration(c) ? _blockDawn(c, dawn) : c,
    ]);

/// Whether [block] is a target made for a rig with no guider: it measures how
/// far the mount tracks alone, and nothing in it starts guiding.
bool madeWithoutGuider(Map<String, dynamic> block) {
  final types = [for (final c in childrenOf(block)) c[r'$type']];
  return types.contains(trackingProbeType) && !types.contains(startGuidingType);
}

/// [root] with each target of [names] that was [madeWithoutGuider] guided: the
/// probe gives its place, after focus and before the first frame, to Start
/// Guiding, and dither (every [ditherEveryNExposures] frames, null: none) takes
/// that of the loops' unguided triggers. The rest of the block stays as it is.
/// The same [root] when there is none. Pure — unit-tested.
Map<String, dynamic> withGuiding(
  Map<String, dynamic> root,
  Set<String> names, {
  int? ditherEveryNExposures,
}) {
  bool due(Map<String, dynamic> c) =>
      isContainer(c) && names.contains(c['Name']) && madeWithoutGuider(c);
  if (!isContainer(root) || !childrenOf(root).any(due)) return root;
  Map<String, dynamic> guided(Map<String, dynamic> node) {
    if (node[r'$type'] == trackingProbeType) {
      return _item(startGuidingType)..['CalibrateEachNight'] = true;
    }
    if (!isContainer(node)) return node;
    final triggers = <Map<String, dynamic>>[];
    var dither = ditherEveryNExposures;
    for (final t in triggersOf(node)) {
      final type = t[r'$type'];
      if (type == unguidedExposureGuardType || type == centerAfterDriftType) {
        if (dither != null) {
          triggers.add(
            triggerForType(ditherAfterExposuresType)!.build()
              ..['AfterExposures'] = dither,
          );
          dither = null;
        }
      } else {
        triggers.add(
          type == meridianFlipTriggerType ? {...t, 'RecalibrateGuider': true} : t,
        );
      }
    }
    return withTriggers(
      withChildren(node, [for (final c in childrenOf(node)) guided(c)]),
      triggers,
    );
  }

  return withChildren(root, [
    for (final c in childrenOf(root)) due(c) ? guided(c) : c,
  ]);
}

/// A queue of its own for a calibration [block] started with nothing queued.
Map<String, dynamic> calibrationQueueBody(Map<String, dynamic> block) =>
    withChildren(
      _item(sequentialContainerType)..['Name'] = kCalibrationBlockName,
      [block],
    )..['schemaVersion'] = sequenceSchemaVersion;

/// Flats per set Simple Mode shoots.
const kSimpleFlatFrames = 25;

/// The note a target block carries when its flats wait for the end of the
/// night. The daemon's plan route reads the same text (`SequencePlanFlats`).
const kFlatsAtNightEndNote = 'Flats: end of night';

/// The name of the Queue's end-of-night flats block (#1757, ADR 0010 rule 4).
const kEndFlatsBlockName = 'Flats';

/// One auto-exposure flat set per filter in [filters] (the generator's
/// FlatPanelFlats: it solves the exposure with or without a panel). With no
/// panel the run first asks for a screen or light box over the scope.
List<Map<String, dynamic>> flatSets(
  List<String> filters,
  RigCapabilities rig, {
  int gain = -1,
  int offset = -1,
  int frames = kSimpleFlatFrames,
}) => [
  if (!rig.flatPanel)
    _item(waitForUserType)
      ..['Text'] =
          'Put the screen or light box over the scope for the flats, then press Resume.',
  for (final f in {for (final f in filters) f.trim()}.where((f) => f.isNotEmpty)) ...[
    if (rig.filterWheel) _item(switchFilterType)..['Filter'] = buildFilterInfo(f),
    _item(flatPanelFlatsType)
      ..['FrameCount'] = frames
      ..['Gain'] = gain
      ..['Offset'] = offset,
  ],
];

/// The Queue's end-of-night flats: [flatSets] for [filters] under one
/// container named [kEndFlatsBlockName], with no slew or dawn stop.
Map<String, dynamic> endFlatsBlock(
  List<String> filters,
  RigCapabilities rig, {
  int gain = -1,
  int offset = -1,
}) => withChildren(
  _item(sequentialContainerType)..['Name'] = kEndFlatsBlockName,
  flatSets(filters, rig, gain: gain, offset: offset),
);

/// The name of the Queue's one Calibration block (#1757, ADR 0010 rule 4):
/// the rig finds a block by its name.
const kCalibrationBlockName = 'Calibration';

/// The Calibration block from a generated darks-and-bias run's [root]: its
/// steps under one container named [kCalibrationBlockName], with no slew,
/// centring, autofocus or guiding. With [closeCover] the panel's cover
/// closes first, so the run needs no one (the generator then asks for no lens
/// cap).
Map<String, dynamic> calibrationBlockFrom(
  Map<String, dynamic> root, {
  bool closeCover = false,
}) {
  var block = _item(sequentialContainerType)..['Name'] = kCalibrationBlockName;
  block = withChildren(block, [
    if (closeCover) _item(closeFlatPanelCoverType),
    ...childrenOf(root),
  ]);
  return block;
}

/// [frames] bias frames at [gain] / [offset] (-1: the camera's): the shortest
/// exposure with the shutter closed, as the rig's own generator writes them.
Map<String, dynamic> biasSet({
  required int gain,
  int? offset,
  required int frames,
}) {
  final exposure = _item(takeExposureType)
    ..['ExposureTime'] = 0.001
    ..['ImageType'] = 'BIAS'
    ..['Gain'] = gain
    ..['Offset'] = offset ?? -1;
  var set = _item(sequentialContainerType)..['Name'] = 'Bias ($frames×)';
  set = withChildren(set, [exposure]);
  return withConditions(set, [
    conditionForType(loopConditionType)!.build()..['Iterations'] = frames,
  ]);
}

/// A Wait for User asking [text]: the lens cap goes on before darks.
Map<String, dynamic> withLensCap(String text) =>
    _item(waitForUserType)..['Text'] = text;

/// The frames a Calibration block takes and their time: each loop's
/// iterations times its exposures, and each flat set's frames. Pure —
/// unit-tested.
({int frames, double seconds}) calibrationBlockTime(Map<String, dynamic> block) {
  var frames = 0;
  var seconds = 0.0;
  void walk(Map<String, dynamic> node, int times) {
    for (final c in conditionsOf(node)) {
      if (c[r'$type'] == loopConditionType) {
        times *= (c['Iterations'] as num?)?.toInt() ?? 1;
      }
    }
    for (final child in childrenOf(node)) {
      if (child[r'$type'] == takeExposureType) {
        frames += times;
        seconds += times * ((child['ExposureTime'] as num?)?.toDouble() ?? 0);
      } else if (child[r'$type'] == flatPanelFlatsType ||
          child[r'$type'] == skyFlatsType) {
        // An auto-exposure flat set: a few seconds a frame, its solve included.
        // shortcut: one guess for every panel and filter; read the rig's flat
        // training if the time shown is visibly off.
        final n = times * ((child['FrameCount'] as num?)?.toInt() ?? 0);
        frames += n;
        seconds += n * 3;
      } else if (isContainer(child)) {
        walk(child, times);
      }
    }
  }

  walk(block, 1);
  return (frames: frames, seconds: seconds);
}

/// [block] and its looping child containers (a single imaging loop, the
/// Imaging group of a multi-filter plan, or the filter loops of an older run)
/// without their dawn conditions, then with [dawn]'s when given. A child
/// container with no Loop condition loses its old dawn stop (an older app
/// stamped every child container) and gets no new one: a dawn stop alone would
/// repeat its steps until dawn (a container loops while its conditions hold).
/// Deeper containers (the filter loops inside the Imaging group) get no dawn
/// stop, since the group's stops them; one the user added there is switched
/// to [dawn] with the rest, or taken off (on a container with no Loop
/// condition, or when [dawn] is null).
Map<String, dynamic> _blockDawn(Map<String, dynamic> block, String? dawn) {
  Map<String, dynamic> stops(Map<String, dynamic> n, String? at) =>
      withConditions(n, [
        for (final c in conditionsOf(n))
          if (dawnLabel(c) == null) c,
        if (at != null) dawnCondition(at),
      ]);
  Map<String, dynamic> inner(Map<String, dynamic> n) {
    final kids = childrenOf(n);
    if (!kids.any(isContainer)) return n;
    return withChildren(n, [
      for (final c in kids)
        if (!isContainer(c))
          c
        else if (dawnOf(c) == null)
          inner(c)
        else
          stops(inner(c), _hasLoop(c) ? dawn : null),
    ]);
  }

  return stops(
    withChildren(block, [
      for (final c in childrenOf(block))
        isContainer(c) ? stops(inner(c), _hasLoop(c) ? dawn : null) : c,
    ]),
    dawn,
  );
}

bool _hasLoop(Map<String, dynamic> node) =>
    conditionsOf(node).any((c) => c[r'$type'] == loopConditionType);

/// The dawn label ('Civil Dawn' …) the first of [root]'s target blocks that
/// has one stops at, or null.
String? dawnStopOf(Map<String, dynamic> root) {
  if (!isContainer(root)) return null;
  for (final c in childrenOf(root)) {
    if (!isContainer(c)) continue;
    if (dawnOf(c) case final dawn?) return dawn;
  }
  return null;
}

/// The dawn label of [node]'s own dawn `TimeCondition`, or null.
String? dawnOf(Map<String, dynamic> node) {
  for (final c in conditionsOf(node)) {
    if (dawnLabel(c) case final label?) return label;
  }
  return null;
}

/// The dawn label ('Civil Dawn' …) when [condition] is a dawn `TimeCondition`.
String? dawnLabel(Map<String, dynamic> condition) {
  if (!isType(condition, timeConditionType)) return null;
  final label = timeProviderLabel(condition['SelectedProvider']);
  return label.endsWith(' Dawn') ? label : null;
}

/// The condition that ends a container at the dawn named [label].
Map<String, dynamic> dawnCondition(String label) {
  final def = conditionForType(timeConditionType);
  if (def == null) {
    throw StateError('TimeCondition missing from the condition catalog');
  }
  return def.build()..['SelectedProvider'] = timeProviderValue(label);
}

/// The root-child index after [root]'s last block and before any trailing
/// session-end steps (warm/park): where the Flats and Calibration blocks and
/// the park at the end go. A new target goes to [targetAppendIndex].
int liveAppendIndex(Map<String, dynamic> root) {
  if (!isContainer(root)) return 0;
  final children = childrenOf(root);
  var insertAt = children.length;
  while (insertAt > 0 && _isSessionEndStep(children[insertAt - 1])) {
    insertAt--;
  }
  return insertAt;
}

/// The root-child index a new target block should land at: the end, but before
/// the trailing steps and blocks that close the night. Shared by
/// [appendTargetToRunBody] and the §38.9 live-append (which sends the daemon
/// this index).
int targetAppendIndex(Map<String, dynamic> root) {
  if (!isContainer(root)) return 0;
  final children = childrenOf(root);
  var insertAt = children.length;
  while (insertAt > 0 &&
      (_isSessionEndStep(children[insertAt - 1]) ||
          _closesTheNight(children[insertAt - 1]))) {
    insertAt--;
  }
  return insertAt;
}

/// A leaf step that belongs at the very end of a session — appending a target
/// after it would image with a warm sensor / a parked mount.
bool _isSessionEndStep(Map<String, dynamic> node) =>
    isType(node, warmCameraType) || isType(node, parkScopeType);

bool _isFlatsOrCalibration(Map<String, dynamic> block) =>
    block['Name'] == kEndFlatsBlockName ||
    block['Name'] == kCalibrationBlockName;

/// Whether [block] closes the night: the Queue's Flats or Calibration block, or
/// one that warms the camera or parks the mount and images no target. That is
/// NINA's "End" area, known by what it holds: an import keeps no trace of its
/// class, and its name is the user's.
bool _closesTheNight(Map<String, dynamic> block) {
  if (!isContainer(block)) return false;
  if (_isFlatsOrCalibration(block)) return true;
  final steps = stepsIn(block).toList();
  return steps.any(_isSessionEndStep) && !steps.any(isTargetStep);
}

/// A step only a target has: a light frame, or a go-to on the sky. A slew by
/// altitude and azimuth is not one: it turns the scope to a flat panel.
bool isTargetStep(Map<String, dynamic> step) =>
    isLightFrame(step) || isGoTo(step);

/// Whether [step] sends the mount to a target on the sky.
bool isGoTo(Map<String, dynamic> step) =>
    isType(step, slewScopeToRaDecType) || isType(step, centerAndRotateType);

/// Every node under [node], at any depth.
Iterable<Map<String, dynamic>> stepsIn(Map<String, dynamic> node) sync* {
  for (final c in childrenOf(node)) {
    yield c;
    yield* stepsIn(c);
  }
}

/// Whether [step] takes a light frame. The rig takes an exposure with no image
/// type as one.
bool isLightFrame(Map<String, dynamic> step) =>
    isType(step, takeExposureType) &&
    const {'', 'LIGHT'}.contains('${step['ImageType'] ?? ''}'.trim().toUpperCase());

/// Index of the target block named [targetName] among [root]'s children — the
/// per-target container [buildTargetBlock] emits and [appendTargetToRunBody]
/// grafts — or -1 when absent (or [root] isn't a container). Matched on the
/// container's Name, trimmed and case-insensitive, so a catalog-cased name
/// ("NGC 7092") still finds the block it created.
int indexOfTargetBlock(Map<String, dynamic> root, String targetName) {
  if (!isContainer(root)) return -1;
  final wanted = targetName.trim().toLowerCase();
  if (wanted.isEmpty) return -1;
  final children = childrenOf(root);
  for (var i = 0; i < children.length; i++) {
    final child = children[i];
    if (!isContainer(child)) continue;
    final name = child['Name'];
    if (name is String && name.trim().toLowerCase() == wanted) return i;
  }
  return -1;
}

/// A copy of [root] without the target block named [targetName] — the undo of
/// [appendTargetToRunBody] for one target, leaving the other targets and the
/// session-wide steps (cool / unpark / tracking / warm) untouched. Null when
/// no such block exists (nothing to remove).
Map<String, dynamic>? removeTargetFromRunBody(
  Map<String, dynamic> root,
  String targetName,
) {
  final index = indexOfTargetBlock(root, targetName);
  if (index < 0) return null;
  return withChildren(root, childrenOf(root)..removeAt(index));
}

/// How far ahead a wait has to be to be written into a plan. The daemon's Wait
/// waits for the NEXT time its clock reads that hour (#1608), so a minute that
/// passes before the run gets there would hold it for a whole day.
const _waitMargin = Duration(minutes: 2);

/// A Wait on the plain clock before anything else of the plan: the steps ahead
/// of the first block that a scheduled start writes and takes out again. A wait
/// for a sky event (dusk) is the plan's own and stays.
bool _isStartWait(Map<String, dynamic> step) =>
    isType(step, waitForTimeType) && step['SelectedProvider'] == null;

/// Where [root]'s lead-in ends: its first block, or the end.
int _leadIn(List<Map<String, dynamic>> children) {
  final block = children.indexWhere(isContainer);
  return block < 0 ? children.length : block;
}

/// When [root] waits to start, from [now] on: the last clock wait of its
/// lead-in, or null when it has none or its time has passed. The daemon's
/// clock is read at [daemonUtcOffsetMinutes], as [scheduleRunBody] writes it.
/// The body holds an hour and no date, so a wait further ahead than [within]
/// counts as passed. With the moment a run began as [now] the rig itself waits
/// for the next such hour: a whole day then.
DateTime? scheduledStartOf(
  Map<String, dynamic> root, {
  required DateTime now,
  int? daemonUtcOffsetMinutes,
  Duration within = const Duration(hours: 12),
}) {
  final children = childrenOf(root);
  final wait = children
      .take(_leadIn(children))
      .where(_isStartWait)
      .lastOrNull;
  if (wait == null) return null;
  int part(String key) => (wait[key] as num?)?.toInt() ?? 0;
  final shift = Duration(minutes: daemonUtcOffsetMinutes ?? 0);
  final clock = daemonUtcOffsetMinutes == null ? now : now.toUtc().add(shift);
  final minute = part('Minutes'), hour = part('Hours');
  var at = clock.isUtc
      ? DateTime.utc(clock.year, clock.month, clock.day, hour, minute)
      : DateTime(clock.year, clock.month, clock.day, hour, minute);
  if (!at.isAfter(clock)) {
    at = clock.isUtc
        ? DateTime.utc(at.year, at.month, at.day + 1, hour, minute)
        : DateTime(at.year, at.month, at.day + 1, hour, minute);
  }
  if (at.difference(clock) > within) return null;
  return daemonUtcOffsetMinutes == null ? at : at.subtract(shift).toLocal();
}

/// A scheduled start: the run waits until [startAt], cooling 15 minutes
/// before so the camera is cold on time. Replaces the waits of an earlier
/// schedule; a null [startAt] just removes them. A time already here at [now]
/// gets no wait: the daemon would hold the run until tomorrow. The daemon's
/// Wait (until time) compares hours and minutes with its own local clock, so
/// they are written at [daemonUtcOffsetMinutes] (from GET /server/time-sync).
// shortcut: a daemon too old to report its offset (null) gets the client's
// wall clock, right only when both share a time zone.
Map<String, dynamic> scheduleRunBody(
  Map<String, dynamic> root,
  DateTime? startAt, {
  required DateTime now,
  int? daemonUtcOffsetMinutes,
}) {
  final all = childrenOf(root);
  final leadIn = _leadIn(all);
  if (startAt == null && !all.take(leadIn).any(_isStartWait)) return root;
  final children = [
    for (final (i, c) in all.indexed)
      if (i >= leadIn || !_isStartWait(c)) c,
  ];
  if (startAt != null) {
    Map<String, dynamic>? waitUntil(DateTime instant) {
      final t = daemonUtcOffsetMinutes == null
          ? instant
          : instant.toUtc().add(Duration(minutes: daemonUtcOffsetMinutes));
      // The wait ends on the full minute.
      final ends = instant.subtract(
        Duration(
          seconds: instant.second,
          milliseconds: instant.millisecond,
          microseconds: instant.microsecond,
        ),
      );
      if (ends.difference(now) < _waitMargin) return null;
      return _item(waitForTimeType)
        ..['Hours'] = t.hour
        ..['Minutes'] = t.minute
        ..['Seconds'] = 0;
    }

    final start = waitUntil(startAt);
    // Cooling ahead is for a plan that opens with it. Any other step first
    // (an unpark) would move the mount before its time.
    final coolsFirst =
        children.isNotEmpty && isType(children.first, coolCameraType);
    final cool = coolsFirst
        ? waitUntil(startAt.subtract(const Duration(minutes: 15)))
        : null;
    if (start != null) children.insert(coolsFirst ? 1 : 0, start);
    if (cool != null) children.insert(0, cool);
  }
  return withChildren(root, children);
}

Map<String, dynamic> _item(String type) {
  final def = instructionForType(type);
  if (def == null) {
    // Catalog entries are compile-time constants; a miss means the catalog
    // changed under us — fail loudly rather than emit a body with a hole.
    throw StateError('$type missing from the instruction catalog');
  }
  return def.build();
}

/// How many subs fit the plan: fill [remainingDarkHours] of tonight's window
/// at [exposureSeconds] per sub, clamped to a sane editable range — at least
/// [minFrames] (a run that quits after two subs isn't a session), at most
/// [maxFrames] (the loop count is a starting point the user can raise, not a
/// week of clicking "-"). With no window on the wire, [fallbackFrames].
int defaultFrameCount(
  double exposureSeconds, {
  double? remainingDarkHours,
  int minFrames = 12,
  int maxFrames = 300,
  int fallbackFrames = 60,
}) {
  if (exposureSeconds <= 0) return fallbackFrames;
  if (remainingDarkHours == null || remainingDarkHours <= 0) {
    return fallbackFrames;
  }
  final fits = (remainingDarkHours * 3600.0) ~/ exposureSeconds;
  return math.max(minFrames, math.min(maxFrames, fits));
}

// The `$type` constants this builder assembles all live in the catalogs
// (instruction_catalog / condition_catalog / trigger_catalog) — imported
// above, no local mirrors.
