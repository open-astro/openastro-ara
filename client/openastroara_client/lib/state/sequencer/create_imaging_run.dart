import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/draft_sequence.dart';
import '../../models/sequence/imaging_run_body.dart';
import '../../models/sequence/rig_capabilities.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../services/profile_api.dart';
import '../../services/sequence_api.dart';
import '../../util/mosaic_project_math.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/sequencer/target_plan_dialog.dart';
import '../app_shell_state.dart';
import '../library/mosaics_state.dart';
import '../planning/suggested_sub.dart';
import '../saved_server_state.dart';
import '../settings/autofocus_settings_state.dart';
import '../settings/unguided_settings_state.dart';
import '../settings/filter_set_state.dart';
import '../settings/imaging_defaults_state.dart';
import '../settings/loaded_section.dart';
import '../settings/phd2_settings_state.dart';
import '../settings/settings_nav.dart';
import 'draft_sequences_state.dart';
import 'rig_capabilities_state.dart';
import 'sequence_editor_state.dart';
import 'sequence_list_state.dart';

/// What [createImagingRun] did with the target: [appended] tells the caller's
/// SnackBar whether the target joined the already-open sequence or got a
/// brand-new run of its own.
class ImagingRunResult {
  final String sequenceId;
  final bool appended;

  /// True when no server was connected and the run was saved as a LOCAL draft
  /// (§2 offline planning) instead of being created on the daemon.
  final bool draft;

  /// True when the user cancelled out of the plan chooser — nothing was
  /// created and no feedback should be shown.
  final bool cancelled;
  const ImagingRunResult(this.sequenceId,
      {required this.appended, this.draft = false, this.cancelled = false});

  static const ImagingRunResult userCancelled =
      ImagingRunResult('', appended: false, cancelled: true);
}

/// The open sequence runs and can't take the target: its run is ending, the
/// blocks that close the night have started. Nothing was made or opened: a
/// second run would use the same telescope and camera, and opening it would
/// take the Pause and Stop of the one that runs off the screen.
class RunEndingException implements Exception {
  const RunEndingException();
}

/// §36 — the ONE feedback surface for [createImagingRun]'s outcome. The three
/// planning call sites (target action bar, Tonight's Sky row, framing overlay)
/// each used to rebuild these SnackBars and had already drifted: only the
/// framing overlay said anything on the no-server case, and only some styled
/// errors. Callers gate on their own `mounted` before invoking.
void showImagingRunFeedback(
  ScaffoldMessengerState messenger, {
  required String targetName,
  ImagingRunResult? result,
  // What createImagingRun threw.
  Object? error,
}) {
  if (result?.cancelled ?? false) return;
  if (error is RunEndingException) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(messenger.context.l10n.planRunEnding),
        duration: const Duration(seconds: 8), // two sentences
        backgroundColor: AraColors.accentError,
      ),
    );
  } else if (error != null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          "Couldn't create the run. Check the connection and try again.",
        ),
        backgroundColor: AraColors.accentError,
      ),
    );
  } else if (result == null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Connect to a server before creating a run.'),
        backgroundColor: AraColors.accentError,
      ),
    );
  } else if (result.draft) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.appended
            ? 'Added "$targetName" to the offline draft.'
            : 'Saved "$targetName" as an offline draft — push it to '
                'the server from Load sequence once connected.'),
      ),
    );
  } else {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.appended
              ? 'Added "$targetName" to the open sequence.'
              : 'Created an imaging run for "$targetName".',
        ),
      ),
    );
  }
}

/// §36 Planning → one-tap "set up a real run": put the target into a complete
/// imaging sequence built from the user's configured Imaging Defaults +
/// Autofocus settings, then select it and jump to the Run tab.
///
/// With a sequence already selected, the target is APPENDED to it as another
/// target block ([buildTargetBlock] / [appendTargetToRunBody]), live while it
/// runs — adding M 31 then M 42 builds ONE multi-target night plan instead of
/// a second run that shoves the first off screen. Only when nothing is open
/// (or the open one can't take an append — vanished, non-container root) does
/// it create a fresh sequence ([buildImagingRunBody]) on the daemon.
///
/// Returns the result, or null when no server is connected. Throws on
/// create/append failure, and [RunEndingException] when the open sequence runs
/// and can't take the target — callers own their error surface (SnackBar).
///
/// All post-await provider work goes through the [ProviderContainer], not the
/// caller's [WidgetRef]: the calling widget (a Tonight's Sky row, the action
/// bar) can be disposed while a round-trip is in flight, and a disposed
/// WidgetRef throws — which would turn a create/append that SUCCEEDED on the
/// daemon into a reported failure (and, on the append path, into a duplicate
/// fresh run via the fallback).
Future<ImagingRunResult?> createImagingRun(
  WidgetRef? ref, {
  // In place of [ref], for a caller whose widget may be gone by then (Simple
  // Mode's Undo, pressed on a pill after its panel closed).
  ProviderContainer? container,
  required double raDeg,
  required double decDeg,
  required String targetName,
  double? remainingDarkHours,
  // §36/§38 — a framing position angle to carry into the run: the target's
  // slew becomes a Center and Rotate at this angle. Null = plain slew.
  double? positionAngleDeg,
  // False: that angle is the dial's 0° and nobody turned it (Simple Mode, which
  // sends the framing centre with it).
  bool angleChosen = true,
  // Framing-overlay mosaic: the per-panel J2000 centres (row-major). With
  // more than one entry the run gets ONE target block per panel, named
  // "<target> 1/N".."<target> N/N", all sharing [positionAngleDeg]. Empty or
  // single-entry = the ordinary single-target run at [raDeg]/[decDeg].
  List<({double raDeg, double decDeg})> mosaicPanels = const [],
  // §47 / #1146 — the framing grid behind [mosaicPanels] (columns, rows,
  // overlap). With a daemon, a mosaic run also registers a mosaic PROJECT so
  // per-panel progress survives restarts and shows in the Library.
  ({int cols, int rows, double overlapPercent})? mosaicGrid,
  // Planning-redesign S8: false = stay on the CALLING tab after a create
  // (the Tonight's Sky panel shows its own confirmation card with a
  // "View in Run" action instead of yanking the user away mid-planning).
  bool jumpToRun = true,
  // Simple Mode's Run: a per-filter plan already made (skips the plan
  // chooser), the sub length and frame count of a run without one, and a run
  // of its own even with a sequence open.
  List<FilterPlanStep>? filterPlan,
  double? exposureSeconds,
  int? frameCount,
  bool appendToOpen = true,
  // Simple Mode: the queue the target joins, whatever is open. When that can't
  // take it nothing else is made or opened, whatever the reason: also not when
  // the rig does not say whether the queue runs (its error is thrown).
  String? onlyTo,
  // [open] false: a new plan is not opened (the run of another one is, #1185).
  bool open = true,
  // Simple Mode: every target centres, whatever Settings → Plate Solving says.
  bool alwaysCenter = false,
  // Simple Mode: the plan's own gain (seeded from the camera's); null = the
  // profile's default.
  int? gain,
  // #1560 — Simple Mode: every target block ends at this dawn (a
  // [timeProviders] label) and a fresh run can park at the end. Off = the body
  // the Full UI has always built.
  String? stopAtDawn,
  bool parkAtEnd = false,
  bool pauseForFilterSwap = true,
  // #1716 — Simple Mode: see [buildImagingRunBody].
  bool recalibrateGuider = false,
  // #1757 — Simple Mode: flats right after the target (see [buildTargetBlock]).
  bool flatsAfterTarget = false,
  bool flatsAtNightEnd = false,
  // False: this target is imaged without guiding, whatever the plan chose.
  bool guiding = true,
  // Kept with a NEW sequence on the rig: how Simple Mode finds its queue again.
  String? description,
}) async {
  // Pin the autoDispose API for the whole create. With no widget watching
  // it (the coordinate-entry dialog, a Tonight's Sky row whose panel just
  // closed), Riverpod disposed the provider — closing its Dio — during the
  // settings/rig awaits below, and the create then died with "Can't
  // establish connection after the adapter was closed" and was saved as an
  // OFFLINE DRAFT while the status bar said connected (seen on the rig,
  // 2026-10-04). The listen keeps one live client until the create returns.
  final c = container ?? ProviderScope.containerOf(ref!.context, listen: false);
  final keepApi = c.listen(sequenceApiProvider, (_, _) {});
  try {
    return await _createImagingRunPinned(
      ref,
      c,
      raDeg: raDeg,
      decDeg: decDeg,
      targetName: targetName,
      remainingDarkHours: remainingDarkHours,
      positionAngleDeg: positionAngleDeg,
      angleChosen: angleChosen,
      mosaicPanels: mosaicPanels,
      mosaicGrid: mosaicGrid,
      jumpToRun: jumpToRun,
      filterPlan: filterPlan,
      exposureOverride: exposureSeconds,
      frameCountOverride: frameCount,
      appendToOpen: appendToOpen,
      onlyTo: onlyTo,
      open: open,
      alwaysCenter: alwaysCenter,
      gainOverride: gain,
      stopAtDawn: stopAtDawn,
      parkAtEnd: parkAtEnd,
      pauseForFilterSwap: pauseForFilterSwap,
      recalibrateGuider: recalibrateGuider,
      flatsAfterTarget: flatsAfterTarget,
      flatsAtNightEnd: flatsAtNightEnd,
      guiding: guiding,
      description: description,
    );
  } finally {
    keepApi.close();
  }
}

Future<ImagingRunResult?> _createImagingRunPinned(
  WidgetRef? ref,
  ProviderContainer container, {
  required double raDeg,
  required double decDeg,
  required String targetName,
  double? remainingDarkHours,
  double? positionAngleDeg,
  bool angleChosen = true,
  List<({double raDeg, double decDeg})> mosaicPanels = const [],
  ({int cols, int rows, double overlapPercent})? mosaicGrid,
  bool jumpToRun = true,
  List<FilterPlanStep>? filterPlan,
  double? exposureOverride,
  int? frameCountOverride,
  bool appendToOpen = true,
  String? onlyTo,
  bool open = true,
  // Simple Mode: every target centres, whatever Settings → Plate Solving says.
  bool alwaysCenter = false,
  int? gainOverride,
  String? stopAtDawn,
  bool parkAtEnd = false,
  bool pauseForFilterSwap = true,
  required bool recalibrateGuider,
  bool flatsAfterTarget = false,
  bool flatsAtNightEnd = false,
  // False: this target is imaged without guiding, whatever the plan chose.
  bool guiding = true,
  String? description,
}) async {
  final api = container.read(sequenceApiProvider);
  if (api == null && onlyTo != null) return null;

  // Resolve the target list once: a mosaic becomes N named panels, anything
  // else a single panel at the given coordinates — every path below (offline
  // draft, append, fresh create) then just iterates.
  final panels = mosaicPanels.length > 1
      ? [
          for (var i = 0; i < mosaicPanels.length; i++)
            (
              raDeg: mosaicPanels[i].raDeg,
              decDeg: mosaicPanels[i].decDeg,
              name: '$targetName ${i + 1}/${mosaicPanels.length}',
            ),
        ]
      : [(raDeg: raDeg, decDeg: decDeg, name: targetName)];

  // §2 offline planning — no server: build the same run body from whatever the
  // settings notifiers currently hold (no daemon to hydrate from) and save it
  // as a LOCAL draft; it pushes to the daemon from the Load dialog later.
  // With a draft already open the target is APPENDED to it (below), the same
  // choreography as the connected append-to-open-sequence path.
  if (api == null) {
    // No daemon to ask what the rig has — settings are the best we know (the
    // cache holds no guider settings: no guider then).
    final rig = rigCapabilitiesFromSettings(
      container.read(phd2SettingsProvider.notifier).saved,
    )
        .copyWith(pauseForFilterSwap: pauseForFilterSwap);
    // The offline cache's copy (ADR 0015): a section it lacks stops the
    // create before the plan chooser, as connected, never a client default.
    final (defaults, af, unguided) = _loadedRunSettings(container, rig);
    final choice = filterPlan != null
        ? TargetPlanChoice(filterPlan: filterPlan, guide: rig.guider && guiding)
        : await _choosePlan(
      ref,
      container,
      targetName: targetName,
      raDeg: raDeg,
      decDeg: decDeg,
      remainingDarkHours: remainingDarkHours,
      rig: rig,
      guiding: guiding,
    );
    if (choice == null) return ImagingRunResult.userCancelled;
    final exposureSeconds =
        exposureOverride ??
        _loopSub(container, choice, defaults, raDeg: raDeg, decDeg: decDeg);
    _logSubLengths(container, targetName, choice, exposureSeconds,
        raDeg: raDeg, decDeg: decDeg);
    final frameCount = frameCountOverride ??
        defaultFrameCount(exposureSeconds,
            remainingDarkHours: remainingDarkHours);
    final afEvery = af.everyNHours > 0 && exposureSeconds > 0
        ? math.max(1, ((af.everyNHours * 3600.0) / exposureSeconds).ceil())
        : null;
    final stopGuidingFirst = _stopsGuidingFirst(choice, rig);
    var body = buildImagingRunBody(
      raDeg: panels.first.raDeg,
      decDeg: panels.first.decDeg,
      targetName: panels.first.name,
      exposureSeconds: exposureSeconds,
      gain: gainOverride ?? defaults.defaultGain,
      offset: defaults.defaultOffset,
      binning: defaults.defaultBin,
      frameCount: frameCount,
      coolToC: defaults.coolerTargetC,
      alwaysCenter: alwaysCenter,
      stopAtDawn: stopAtDawn,
      warmAtEnd: defaults.warmupAtSessionEnd,
      parkAtEnd: parkAtEnd,
      autofocusEveryNExposures: afEvery,
      autofocusAfterHfrIncreasePct: af.triggerHfrDriftPct,
      autofocusAfterTempChangeC: af.triggerTempDeltaC,
      positionAngleDeg: positionAngleDeg,
      angleChosen: angleChosen,
      filterPlan: choice.filterPlan,
      startGuiding: choice.guide,
      recalibrateGuider: recalibrateGuider,
      rig: rig,
      unguidedOptions: unguided,
      ditherEveryNExposures: _ditherCadence(container, choice),
      manualFilterSwap: choice.manualFilterSwap,
      flatsAfter: flatsAfterTarget,
      flatsAtNightEnd: flatsAtNightEnd,
      stopGuidingFirst: stopGuidingFirst,
    );
    // Mosaic: one further target block per remaining panel, grafted before
    // the session-end steps (same shape a manual multi-target append builds).
    for (final p in panels.skip(1)) {
      body = appendTargetToRunBody(
        body,
        buildTargetBlock(
          raDeg: p.raDeg,
          coolToC: defaults.coolerTargetC,
          alwaysCenter: alwaysCenter,
          stopAtDawn: stopAtDawn,
          decDeg: p.decDeg,
          targetName: p.name,
          exposureSeconds: exposureSeconds,
          gain: gainOverride ?? defaults.defaultGain,
          offset: defaults.defaultOffset,
          binning: defaults.defaultBin,
          frameCount: frameCount,
          autofocusEveryNExposures: afEvery,
          autofocusAfterHfrIncreasePct: af.triggerHfrDriftPct,
          autofocusAfterTempChangeC: af.triggerTempDeltaC,
          positionAngleDeg: positionAngleDeg,
          angleChosen: angleChosen,
          filterPlan: choice.filterPlan,
          startGuiding: choice.guide,
          recalibrateGuider: recalibrateGuider,
          rig: rig,
          unguidedOptions: unguided,
          ditherEveryNExposures: _ditherCadence(container, choice),
          manualFilterSwap: choice.manualFilterSwap,
          flatsAfter: flatsAfterTarget,
          flatsAtNightEnd: flatsAtNightEnd,
          stopGuidingFirst: stopGuidingFirst,
        ),
      );
    }
    // Append to the OPEN draft when there is one, mirroring the online
    // append: Add all from the session planner (or M 31 then M 42 by hand)
    // builds ONE multi-target night plan. Before this, offline each target
    // became its own draft and the Run tab only showed the last — "I added
    // all 4 and they don't show up in the Run".
    final selectedId = container.read(selectedSequenceIdProvider);
    if (appendToOpen && selectedId != null && isDraftSequenceId(selectedId)) {
      final appended = await _appendToDraft(container, selectedId, [
        for (final p in panels)
          buildTargetBlock(
            raDeg: p.raDeg,
            coolToC: defaults.coolerTargetC,
            alwaysCenter: alwaysCenter,
            stopAtDawn: stopAtDawn,
            decDeg: p.decDeg,
            targetName: p.name,
            exposureSeconds: exposureSeconds,
            gain: gainOverride ?? defaults.defaultGain,
            offset: defaults.defaultOffset,
            binning: defaults.defaultBin,
            frameCount: frameCount,
            autofocusEveryNExposures: afEvery,
            autofocusAfterHfrIncreasePct: af.triggerHfrDriftPct,
            autofocusAfterTempChangeC: af.triggerTempDeltaC,
            positionAngleDeg: positionAngleDeg,
            angleChosen: angleChosen,
            filterPlan: choice.filterPlan,
            startGuiding: choice.guide,
            recalibrateGuider: recalibrateGuider,
            rig: rig,
            unguidedOptions: unguided,
            ditherEveryNExposures: _ditherCadence(container, choice),
            manualFilterSwap: choice.manualFilterSwap,
            flatsAfter: flatsAfterTarget,
            flatsAtNightEnd: flatsAtNightEnd,
            stopGuidingFirst: stopGuidingFirst,
          ),
      ]);
      if (appended) {
        if (jumpToRun) {
          container.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
        }
        return ImagingRunResult(selectedId, appended: true, draft: true);
      }
      // Draft vanished / not a container → fall through to a fresh draft.
    }
    final draftId = await container
        .read(draftSequencesProvider.notifier)
        .create(targetName, body);
    container.read(selectedSequenceIdProvider.notifier).select(draftId);
    if (jumpToRun) {
      container.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
    }
    return ImagingRunResult(draftId, appended: false, draft: true);
  }

  // The run is "built from the user's configured Imaging Defaults" — which
  // live on the daemon. Pull them fresh here; a failed load keeps whatever
  // the notifiers already hold.
  await hydratePlanningSettings(container);
  // Connected: a run goes to the rig, so it is built from the profile's own
  // copy (the rig's, or its offline cache), never from client defaults. One
  // not loaded: the create stops before the plan chooser, with nothing sent
  // (ADR 0015).
  // The rig cooks the run: guiding only with a guider, filter switches only
  // with a wheel, autofocus only with a focuser (see RigCapabilities).
  final rig = (await readRigCapabilities(container))
      .copyWith(pauseForFilterSwap: pauseForFilterSwap);
  final (defaults, af, unguided) = _loadedRunSettings(container, rig);

  // §Run smart targets — offer the SHO / LRGB / single-filter plan chooser
  // when the filter set gives a real choice. Null = the user cancelled.
  final choice = filterPlan != null
        ? TargetPlanChoice(filterPlan: filterPlan, guide: rig.guider && guiding)
        : await _choosePlan(
    ref,
    container,
    targetName: targetName,
    raDeg: raDeg,
    decDeg: decDeg,
    remainingDarkHours: remainingDarkHours,
    rig: rig,
    guiding: guiding,
  );
  if (choice == null) return ImagingRunResult.userCancelled;
  final stopGuidingFirst = _stopsGuidingFirst(choice, rig);
  final ditherEvery = _ditherCadence(container, choice);

  final exposureSeconds =
      exposureOverride ??
      _loopSub(container, choice, defaults, raDeg: raDeg, decDeg: decDeg);
  _logSubLengths(container, targetName, choice, exposureSeconds,
      raDeg: raDeg, decDeg: decDeg);
  final frameCount = frameCountOverride ?? defaultFrameCount(
    exposureSeconds,
    remainingDarkHours: remainingDarkHours,
  );
  // The AF settings express cadence in hours; the daemon's trigger counts
  // exposures. Convert at the planned sub length (≥ 1 so a long sub can't
  // produce a zero cadence, which the daemon would reject).
  final afEveryExposures = af.everyNHours > 0 && exposureSeconds > 0
      ? math.max(1, ((af.everyNHours * 3600.0) / exposureSeconds).ceil())
      : null;

  final selectedId = onlyTo ?? container.read(selectedSequenceIdProvider);
  // A selected local draft can't take a daemon-side append — fall through to
  // creating a fresh sequence on the daemon instead.
  if (appendToOpen && selectedId != null && !isDraftSequenceId(selectedId)) {
    final blocks = [
      for (final p in panels)
        buildTargetBlock(
          raDeg: p.raDeg,
          coolToC: defaults.coolerTargetC,
          alwaysCenter: alwaysCenter,
          stopAtDawn: stopAtDawn,
          decDeg: p.decDeg,
          targetName: p.name,
          exposureSeconds: exposureSeconds,
          gain: gainOverride ?? defaults.defaultGain,
          offset: defaults.defaultOffset,
          binning: defaults.defaultBin,
          frameCount: frameCount,
          autofocusEveryNExposures: afEveryExposures,
          autofocusAfterHfrIncreasePct: af.triggerHfrDriftPct,
          autofocusAfterTempChangeC: af.triggerTempDeltaC,
          positionAngleDeg: positionAngleDeg,
          angleChosen: angleChosen,
          filterPlan: choice.filterPlan,
          startGuiding: choice.guide,
          recalibrateGuider: recalibrateGuider,
          rig: rig,
          unguidedOptions: unguided,
          ditherEveryNExposures: ditherEvery,
          manualFilterSwap: choice.manualFilterSwap,
          flatsAfter: flatsAfterTarget,
          flatsAtNightEnd: flatsAtNightEnd,
          stopGuidingFirst: stopGuidingFirst,
        ),
    ];
    // Null: the rig did not say.
    bool? running;
    try {
      var state = await _runState(api, selectedId);
      // A run that is starting takes no target until it has its plan.
      for (var i = 0; i < 10 && state == SequenceRunState.starting; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        state = await _runState(api, selectedId);
      }
      running = state?.isActive ?? false;
    } catch (e) {
      // The open plan ran when the rig last answered: a new run, or a draft,
      // would open in its place and take its Pause and Stop off the screen.
      final known = container.read(sequenceRunStateProvider).value;
      final ran = known?.sequenceId == selectedId &&
          (known?.state?.isActive ?? false);
      if (onlyTo != null || ran) rethrow;
      debugPrint('[planning] run-state probe failed, creating a new run: $e');
    }
    // §38.9 — a RUNNING selected sequence now takes the append LIVE: the
    // daemon grafts the target into the executing plan (and the stored body)
    // in one operation, so the new object images tonight instead of forking a
    // second sequence. Only a run that ended between the probe and the call
    // falls through to the ordinary paths below; any other failure throws —
    // the daemon may have applied the edit, and creating a fresh run then
    // would duplicate the target.
    final liveResult = running == true
        ? await _tryLiveAppend(container, api, selectedId, blocks)
        : null;
    if (liveResult != null) {
      await _registerMosaicProject(container, targetName, panels, mosaicGrid, positionAngleDeg, frameCount, choice.filterPlan);
      if (jumpToRun) {
        container.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
      }
      return liveResult;
    }
    // Only PRE-PATCH problems (vanished, non-container root, transport
    // failure while reading) fall back to creating a fresh run. A failed
    // updateSequence rethrows instead: the daemon may have applied the
    // append before the response was lost, and creating then would duplicate
    // the target across two sequences.
    final newBody = running == null
        ? null
        : await _prepareAppend(
            container,
            api,
            selectedId,
            blocks,
            orThrow: onlyTo != null,
          );
    if (newBody != null) {
      final detail = await api.updateSequence(selectedId, body: newBody);
      _syncAfterBodyChange(container, selectedId, detail);
      await _registerMosaicProject(container, targetName, panels, mosaicGrid, positionAngleDeg, frameCount, choice.filterPlan);
      if (jumpToRun) {
        container.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
      }
      return ImagingRunResult(selectedId, appended: true);
    }
  }
  if (onlyTo != null) throw StateError('sequence $onlyTo takes no targets');

  var body = buildImagingRunBody(
    raDeg: panels.first.raDeg,
    decDeg: panels.first.decDeg,
    targetName: panels.first.name,
    exposureSeconds: exposureSeconds,
    gain: gainOverride ?? defaults.defaultGain,
    offset: defaults.defaultOffset,
    binning: defaults.defaultBin,
    frameCount: frameCount,
    coolToC: defaults.coolerTargetC,
    alwaysCenter: alwaysCenter,
    stopAtDawn: stopAtDawn,
    warmAtEnd: defaults.warmupAtSessionEnd,
    parkAtEnd: parkAtEnd,
    autofocusEveryNExposures: afEveryExposures,
    autofocusAfterHfrIncreasePct: af.triggerHfrDriftPct,
    autofocusAfterTempChangeC: af.triggerTempDeltaC,
    positionAngleDeg: positionAngleDeg,
    angleChosen: angleChosen,
    filterPlan: choice.filterPlan,
    startGuiding: choice.guide,
    recalibrateGuider: recalibrateGuider,
    rig: rig,
    unguidedOptions: unguided,
    ditherEveryNExposures: ditherEvery,
    manualFilterSwap: choice.manualFilterSwap,
    flatsAfter: flatsAfterTarget,
    flatsAtNightEnd: flatsAtNightEnd,
    stopGuidingFirst: stopGuidingFirst,
  );
  // Mosaic: a target block per remaining panel, before the session-end steps.
  for (final p in panels.skip(1)) {
    body = appendTargetToRunBody(
      body,
      buildTargetBlock(
        raDeg: p.raDeg,
        coolToC: defaults.coolerTargetC,
        alwaysCenter: alwaysCenter,
        stopAtDawn: stopAtDawn,
        decDeg: p.decDeg,
        targetName: p.name,
        exposureSeconds: exposureSeconds,
        gain: gainOverride ?? defaults.defaultGain,
        offset: defaults.defaultOffset,
        binning: defaults.defaultBin,
        frameCount: frameCount,
        autofocusEveryNExposures: afEveryExposures,
        autofocusAfterHfrIncreasePct: af.triggerHfrDriftPct,
        autofocusAfterTempChangeC: af.triggerTempDeltaC,
        positionAngleDeg: positionAngleDeg,
        angleChosen: angleChosen,
        filterPlan: choice.filterPlan,
        startGuiding: choice.guide,
        recalibrateGuider: recalibrateGuider,
        rig: rig,
        unguidedOptions: unguided,
        ditherEveryNExposures: ditherEvery,
        manualFilterSwap: choice.manualFilterSwap,
        flatsAfter: flatsAfterTarget,
        flatsAtNightEnd: flatsAtNightEnd,
        stopGuidingFirst: stopGuidingFirst,
      ),
    );
  }

  // One key per LOGICAL create: if the request dies in transit the daemon may
  // still have applied it — the degraded draft below carries this same key so
  // its eventual push dedupes on the daemon instead of duplicating the run.
  final createKey = 'run-${DateTime.now().microsecondsSinceEpoch}-'
      '${identityHashCode(body).toRadixString(16)}';
  final String id;
  try {
    id = await api.create(
      targetName,
      body,
      description: description,
      idempotencyKey: createKey,
    );
  } on DioException catch (e) {
    // §2 offline planning — a chosen server whose daemon is down/unreachable
    // still yields a non-null api, so "offline" surfaces here as a transport
    // failure. Degrade the create to a local draft rather than losing the
    // plan. Only transport-level failures qualify: a daemon that RESPONDED
    // with an error (4xx/5xx) rejected the body, and hiding that behind a
    // draft would just defer the same rejection to push time.
    if (e.response != null) rethrow;
    final draftId = await container
        .read(draftSequencesProvider.notifier)
        .create(targetName, body, pushKey: createKey);
    if (open) container.read(selectedSequenceIdProvider.notifier).select(draftId);
    if (jumpToRun) {
      container.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
    }
    return ImagingRunResult(draftId, appended: false, draft: true);
  }

  await _registerMosaicProject(container, targetName, panels, mosaicGrid, positionAngleDeg, frameCount, choice.filterPlan);

  // Same post-create choreography as the NINA import flow: refresh the list,
  // select the new sequence (the Run tab listens and loads it), then bring the
  // Run tab forward so "Create Run" lands the user ON the run it created.
  container.invalidate(sequenceListProvider);
  if (open) container.read(selectedSequenceIdProvider.notifier).select(id);
  if (jumpToRun) {
    container.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
  }
  return ImagingRunResult(id, appended: false);
}


/// Best-effort hydration of the planning-relevant settings sections from the
/// active server's profile (imaging defaults + autofocus + the filter set and
/// OpenAstro Guider settings the plan chooser reads), and what a suggested sub
/// is worked out from ([suggestedSubInputsProvider]). No server → no-op; a transport
/// failure keeps the notifiers' current state.
Future<void> hydratePlanningSettings(ProviderContainer container) async {
  final server = container.read(activeServerProvider);
  if (server == null) return;
  final api = ProfileApi(server);
  try {
    await Future.wait([
      container.read(imagingDefaultsProvider.notifier).hydrateFromServer(api),
      container.read(autofocusSettingsProvider.notifier).hydrateFromServer(api),
      container.read(unguidedSettingsProvider.notifier).hydrateFromServer(api),
      container.read(filterSetProvider.notifier).hydrateFromServer(api),
      container.read(phd2SettingsProvider.notifier).hydrateFromServer(api),
      loadSuggestedSubInputs(container),
    ]);
  } catch (e) {
    debugPrint('[planning] settings hydration failed (using local values): $e');
  }
}

/// The sub of a run with one loop and no plan (#1532): the suggested one when
/// nobody was asked, and the default exposure when the user picked Basic.
double _loopSub(
  ProviderContainer container,
  TargetPlanChoice choice,
  ImagingDefaults defaults, {
  required double raDeg,
  required double decDeg,
}) => choice.silent
    ? container
          .read(suggestedSubInputsProvider)
          .of(raDeg: raDeg, decDeg: decDeg)
          .seconds
    : defaults.defaultExposure.inMilliseconds / Duration.millisecondsPerSecond;

/// The length each filter of a new target is imaged at, beside what was
/// recommended, for which sky and why, for the client's log.
void _logSubLengths(
  ProviderContainer container,
  String targetName,
  TargetPlanChoice choice,
  double exposureSeconds, {
  required double raDeg,
  required double decDeg,
}) {
  final inputs = container.read(suggestedSubInputsProvider);
  final loops =
      choice.filterPlan?.map((s) => (s.filterName, s.exposureSeconds)) ??
      [('', exposureSeconds)];
  for (final (filter, used) in loops) {
    final sub = inputs.of(filterName: filter, raDeg: raDeg, decDeg: decDeg);
    final why = switch (sub.result) {
      null => 'the default, for want of the ${sub.missing?.gap.name}',
      final r =>
        'recommended ${r.recommendedSec.toStringAsFixed(1)} s, useful from '
            '${r.floorSec.toStringAsFixed(1)} to '
            '${r.ceilingSec.toStringAsFixed(0)} s, bound by ${r.limitingBound}, '
            '${inputs.sky?.label}, '
            'sky ${r.skyFluxEPerSecPerPx.toStringAsFixed(3)} e-/s/px'
            '${sub.limit == null ? '' : ', limit ${sub.limit!.name}'}'
            '${r.assumedDefaults == null ? '' : ', assumed ${r.assumedDefaults!.join(', ')}'}',
    };
    debugPrint(
      '[planning] $targetName${filter.isEmpty ? '' : ' $filter'}: sub $used s, '
      'suggested ${sub.seconds} s ($why)',
    );
  }
}

/// The plan chooser, or a silent basic choice when the filter set offers no
/// real alternative (empty / OSC-only) or the calling widget's context is
/// gone. Null = the user explicitly cancelled — create nothing.
Future<TargetPlanChoice?> _choosePlan(
  WidgetRef? ref,
  ProviderContainer container, {
  required String targetName,
  required double raDeg,
  required double decDeg,
  double? remainingDarkHours,
  required RigCapabilities rig,
  required bool guiding,
}) async {
  // The silent (no chooser) choice still guides when the rig has a guider —
  // an OSC rig with a guider skipped guiding for exactly this reason.
  if (!planOptionsAvailable(
    container.read(filterSetProvider.notifier).saved?.filters ?? const [],
  )) {
    return TargetPlanChoice(guide: rig.guider && guiding, silent: true);
  }
  // No widget (a container caller), or it is gone: the silent choice.
  final context = ref?.context;
  if (context == null || !context.mounted) {
    return TargetPlanChoice(guide: rig.guider && guiding, silent: true);
  }
  return showTargetPlanDialog(
    context,
    targetName: targetName,
    raDeg: raDeg,
    decDeg: decDeg,
    remainingDarkHours: remainingDarkHours,
    guiderAvailable: rig.guider,
  );
}

/// Whether a target opens with Stop Guiding: one imaged without guiding on a
/// rig that has a guider. Not asked of the guider as it is now: a list made by
/// day, before the guider is connected, runs at night with guiding left on by
/// the target before. The step does nothing when there is nothing to stop.
bool _stopsGuidingFirst(TargetPlanChoice choice, RigCapabilities rig) =>
    !choice.guide && rig.guider;

/// The dither cadence for the run's imaging loops: the OpenAstro Guider settings' every-N
/// frames when the user chose to guide and dithering is on; null = no dither
/// trigger (also whenever guiding was declined — dithering without a guider
/// nudges nothing). Guiding needs the guider settings, which
/// [_loadedRunSettings] checked before the plan chooser: the cadence is never
/// a client default.
int? _ditherCadence(ProviderContainer container, TargetPlanChoice choice) {
  if (!choice.guide) return null;
  final phd2 = container.read(phd2SettingsProvider.notifier).savedOrThrow;
  return phd2.ditherEnabled ? math.max(1, phd2.ditherEveryNFrames) : null;
}

/// The run of sequence [id]. Asked once more when the first answer is lost: one
/// lost reply must not decide what becomes of a target.
Future<SequenceRunStateInfo?> runOnRig(SequenceClient api, String id) async {
  try {
    return await api.getRunState(id);
  } catch (_) {
    return api.getRunState(id);
  }
}

Future<SequenceRunState?> _runState(SequenceClient api, String id) async =>
    (await runOnRig(api, id))?.state;

/// §38.9 — the live-append phase, for a sequence whose run is ACTIVE: send
/// [targetBlocks] through the daemon's live-add (they join the executing plan
/// at the same slot [appendTargetToRunBody] would pick, before what closes the
/// night: [targetAppendIndex]). Returns the appended result, or null when the
/// run ended before the call: the ordinary append handles it. A run that goes
/// on and refuses throws [RunEndingException]; one that is still starting, the
/// daemon's own words. Other daemon errors and transport failures rethrow — the
/// edit may have been applied.
Future<ImagingRunResult?> _tryLiveAppend(
  ProviderContainer container,
  SequenceClient api,
  String id,
  List<Map<String, dynamic>> targetBlocks,
) async {
  // The insert index must be computed against the daemon's OWN saved body —
  // only the integer travels to the server, which applies it to the
  // executing plan. The editor's working copy (what _openSequenceBaseBody
  // prefers for whole-body PATCHes) can hold unsaved edits that diverge from
  // the running plan, which would land the index in the wrong slot without
  // tripping the daemon's range checks (review #872).
  // Multi-block (mosaic): each add recomputes the index against the body the
  // previous add returned, so panels land in order before the end steps.
  var serverBody = (await api.getSequenceDetail(id)).body;
  SequenceDetail? detail;
  var added = 0;
  try {
    for (final block in targetBlocks) {
      detail = await api.addRunItem(
        id,
        parentPath: const [],
        index: targetAppendIndex(serverBody),
        item: inheritDawnStop(serverBody, block),
      );
      serverBody = detail.body;
      added++;
    }
  } on DioException catch (e) {
    // Partial multi-block failure (review r2): once ANY block has landed in
    // the live run, neither rethrow nor the 409/422 fall-through is safe —
    // both routes end in a compose/create that would DUPLICATE the landed
    // blocks. Sync what actually joined and report the append; the missing
    // panels are visible in the Run tree and can be re-added from Planning.
    if (added > 0) {
      debugPrint(
          '[planning] live append landed $added/${targetBlocks.length} '
          'blocks before failing: $e');
      _syncAfterBodyChange(container, id, detail!);
      return ImagingRunResult(id, appended: true);
    }
    // Nothing landed — the original single-block contract applies. 409: the
    // run ended or winds down. 422: the slot is locked (the steps or blocks
    // that close the night already started, so nothing can join this run).
    final code = e.response?.statusCode;
    if (code != 409 && code != 422) rethrow;
    final state = await _runState(api, id);
    if (state == SequenceRunState.starting) rethrow;
    if (state?.isActive ?? false) throw const RunEndingException();
    return null;
  }
  _syncAfterBodyChange(container, id, detail!);
  return ImagingRunResult(id, appended: true);
}

/// The append's PRE-PATCH phase, for a sequence that does not run (a file edit
/// would silently not join a live run): resolve the base body and graft
/// [targetBlocks] onto it. Null = "fall back to creating a fresh run" — its
/// root isn't a container, or a read failed (a create is about to retry the
/// same transport anyway). With [orThrow] no create follows, so a failed read
/// throws. Deliberately does NOT cover the PATCH itself — see the call site.
Future<Map<String, dynamic>?> _prepareAppend(
  ProviderContainer container,
  SequenceClient api,
  String id,
  List<Map<String, dynamic>> targetBlocks, {
  required bool orThrow,
}) async {
  try {
    var body = await _openSequenceBaseBody(container, api, id);
    for (final block in targetBlocks) {
      body = appendTargetToRunBody(body, block);
    }
    return body;
  } on ArgumentError {
    return null; // non-container root (e.g. an exotic import) — create fresh
  } catch (e) {
    if (orThrow) rethrow;
    debugPrint('[planning] append-to-sequence failed, creating a new run: $e');
    return null;
  }
}

/// The base body a mutation of sequence [id] starts from: the editor's working
/// copy when the editor holds this sequence — "Add to Sequence"/"Remove"
/// target what the user SEES, so unsaved edits are deliberately persisted
/// along with the change rather than clobbered by the daemon's older copy —
/// else the daemon's saved detail.
Future<Map<String, dynamic>> _openSequenceBaseBody(
  ProviderContainer container,
  SequenceClient api,
  String id,
) async {
  final editor = container.read(sequenceEditorProvider);
  if (editor != null && editor.id == id) return editor.body;
  return (await api.getSequenceDetail(id)).body;
}

/// Graft [blocks] onto the local draft [id] (before its session-end steps)
/// and save it; the open editor reloads so the new targets show at once.
/// Same base rule as [_openSequenceBaseBody]: when the editor holds this
/// draft, the append starts from its WORKING copy so unsaved edits are
/// persisted along with the new target, not clobbered by the stored body
/// (which `load()` would then also wipe from undo). False when the draft no
/// longer exists or its root can't take an append.
Future<bool> _appendToDraft(
  ProviderContainer container,
  String id,
  List<Map<String, dynamic>> blocks,
) async {
  // Unambiguous null handling (the analyzer flagged the one-liner both ways):
  // the loaded value when the notifier has settled, else await it.
  final loaded = container.read(draftSequencesProvider).asData?.value;
  final List<DraftSequence> drafts =
      loaded ?? await container.read(draftSequencesProvider.future);
  DraftSequence? draft;
  for (final d in drafts) {
    if (d.id == id) {
      draft = d;
      break;
    }
  }
  if (draft == null) return false;
  final editor = container.read(sequenceEditorProvider);
  Map<String, dynamic> body =
      (editor != null && editor.id == id) ? editor.body : draft.body;
  try {
    for (final b in blocks) {
      body = appendTargetToRunBody(body, b);
    }
  } on ArgumentError {
    return false;
  }
  await container.read(draftSequencesProvider.notifier).saveBody(id, body);
  if (container.read(sequenceEditorProvider)?.id == id) {
    container
        .read(sequenceEditorProvider.notifier)
        .load(SequenceDetail(id: id, name: draft.name, body: body));
  }
  return true;
}

/// After a persisted body mutation: re-sync the editor (not-dirty, at the
/// saved body) when it holds this sequence so the Run tab shows the change
/// without a re-select, and refresh the list (ModifiedUtc ordering changed).
void _syncAfterBodyChange(
  ProviderContainer container,
  String id,
  SequenceDetail detail,
) {
  if (container.read(sequenceEditorProvider)?.id == id) {
    container.read(sequenceEditorProvider.notifier).load(detail);
  }
  container.invalidate(sequenceListProvider);
}

/// §47 / #1146 — a mosaic run (more than one panel) also registers a mosaic
/// PROJECT on the daemon: the plan plus the per-panel centres, with the run's
/// frame count as "a panel is done". The daemon derives per-panel progress
/// from the light frames filed under each `<name> i/N` block, so the Library
/// can say "panels 1–3 done, 4–6 owed" after a restart. Best-effort: the run
/// is already created; a failed registration is logged, never surfaced.
Future<void> _registerMosaicProject(
  ProviderContainer container,
  String targetName,
  List<({double raDeg, double decDeg, String name})> panels,
  ({int cols, int rows, double overlapPercent})? grid,
  double? positionAngleDeg,
  int frameCount,
  List<FilterPlanStep>? filterPlan,
) async {
  if (panels.length < 2) return;
  final api = container.read(mosaicApiProvider);
  if (api == null) return;
  final cols = grid?.cols ?? panels.length;
  final rows = grid?.rows ?? 1;
  // On the circle: a mosaic straddling 0h must not average to 12h (§47.3).
  final centreRa = circularMeanRaDeg(panels.map((p) => p.raDeg));
  final centreDec = panels.map((p) => p.decDeg).reduce((a, b) => a + b) / panels.length;
  try {
    await api.create(
      // buildTargetBlock trims the block name; the project must match it exactly.
      name: targetName.trim(),
      centerRaDeg: centreRa,
      centerDecDeg: centreDec,
      cols: cols * rows == panels.length ? cols : panels.length,
      rows: cols * rows == panels.length ? rows : 1,
      overlapPercent: grid?.overlapPercent ?? 0,
      positionAngleDeg: positionAngleDeg ?? 0,
      panels: [for (final p in panels) (raDeg: p.raDeg, decDeg: p.decDeg)],
      // A filter plan gives each panel one loop PER STEP, so the panel owes
      // the sum of the steps, not the single-filter frame count.
      framesPerPanel: mosaicFramesPerPanel(frameCount, filterPlan),
    );
    // The Library's Mosaics section, when it is on screen, picks the project up.
    unawaited(container.read(mosaicProjectsProvider.notifier).refresh());
  } catch (e) {
    debugPrint('[planning] mosaic project registration failed (run is unaffected): $e');
  }
}

/// The sections a run on [rig] is built from, or [SectionNotLoadedException]
/// when one holds no copy (the rig's or the offline cache's): a run never
/// takes a client default (ADR 0015 rule 3), nor an edit nobody saved. Checked before the plan chooser,
/// so a refused create has asked nothing and sent nothing. A rig with a
/// guider needs the guider settings (the dither cadence when the user
/// guides); one without needs the unguided knobs (the guard, probe and
/// re-centre). A guided body never reads the unguided options, so they are
/// the body builder's own then.
(ImagingDefaults, AutofocusSettings, UnguidedOptions) _loadedRunSettings(
  ProviderContainer container,
  RigCapabilities rig,
) {
  final defaults = container.read(imagingDefaultsProvider.notifier).savedOrThrow;
  final af = container.read(autofocusSettingsProvider.notifier).savedOrThrow;
  if (rig.guider) {
    container.read(phd2SettingsProvider.notifier).savedOrThrow;
    return (defaults, af, const UnguidedOptions());
  }
  return (defaults, af, unguidedOptionsOf(container));
}

/// Simple Mode's edit replaces a block on the rig by removing it first: it
/// asks this before the removal, so a run that would be refused for a
/// section not loaded ([SectionNotLoadedException]) leaves the block alone.
Future<void> requireRunSections(ProviderContainer container) async {
  await hydratePlanningSettings(container);
  _loadedRunSettings(container, await readRigCapabilities(container));
}

/// #1264 — the Imaging → Unguided knobs as the run builder takes them;
/// [SectionNotLoadedException] when the section holds no copy.
UnguidedOptions unguidedOptionsOf(ProviderContainer container) {
  final u = container.read(unguidedSettingsProvider.notifier).savedOrThrow;
  return UnguidedOptions(
    guardEnabled: u.guardEnabled,
    eccentricityTolerance: u.eccentricityTolerance,
    goodEccentricity: u.goodEccentricity,
    stepDownAfter: u.stepDownAfter,
    stepUpAfter: u.stepUpAfter,
    probeRungsSeconds: u.effectiveProbeRungsSeconds,
    recentreDriftArcmin: u.recentreDriftArcmin,
    recentreSolveEveryN: u.recentreSolveEveryN,
  );
}
