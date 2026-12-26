import 'dart:math' as math;

import '../services/tonight_sky_api.dart';
import 'mosaic_geometry.dart';

/// §36.8 "What-if run" — the session planner behind the Tonight's Sky panel.
///
/// The ranked list answers "what's good tonight?"; this answers the question
/// an imager actually plans around: *"I can shoot from 10pm to 1am — what
/// should I point at to come home with a finished image?"* It allocates the
/// user's window to the best target — or splits it across two — maximizing a
/// per-target value that mirrors the ranker's own scoring, and carries the
/// Glover optimal-sub figures through so each slice arrives as "N subs of S
/// seconds", ready to shoot.
///
/// Pure over an already-ranked [TonightSkyObject] list (the objects carry
/// their dark windows + hours-free scores from the local ranker), so it needs
/// no astronomy of its own and unit-tests without a clock seam.

/// One allocated slice of the user's window.
class SessionPlanTarget {
  final TonightSkyObject object;
  final DateTime startUtc;
  final DateTime endUtc;
  final double hours;

  /// The sub length a run takes (from the ranker's advice stack) and how many
  /// fit in [hours]; null when no filter set is configured.
  final double? subSeconds;
  final int? subCount;

  /// Camera rotation the user dialled for this slot: the camera's up axis in
  /// degrees east of north, the planetarium framing dial's meaning (#2150).
  /// Null = not set → the run keeps a plain slew, exactly like an untouched
  /// framing dial.
  final double? positionAngleDeg;

  /// Mosaic grid for this slot (1×1 = a single frame). The slot's hours are
  /// shared across the panels — see [subsPerPanel].
  final MosaicGrid mosaic;

  /// Where the frame (or grid) is aimed, as a tangent-plane offset from the
  /// catalogue centre in arcmin: +east, +north (the gnomonic ξ/η the
  /// overlay uses). (0, 0) = dead on the object. Dragging the preview sets
  /// it so the user can put the object low or high in the frame.
  final (double, double) aimOffsetArcmin;

  const SessionPlanTarget({
    required this.object,
    required this.startUtc,
    required this.endUtc,
    required this.hours,
    this.subSeconds,
    this.subCount,
    this.positionAngleDeg,
    this.mosaic = singleFrame,
    this.aimOffsetArcmin = (0.0, 0.0),
  });

  bool get isAimed => aimOffsetArcmin.$1 != 0 || aimOffsetArcmin.$2 != 0;

  /// The J2000 centre the run should slew to: the object plus the offset.
  ({double raDeg, double decDeg}) get aim => tanToRaDec(
        aimOffsetArcmin.$1 / 60,
        aimOffsetArcmin.$2 / 60,
        object.raDeg,
        object.decDeg,
      );

  /// Subs each panel gets when the slot is split evenly across the grid,
  /// charging one more per-target setup for every extra panel. Null when
  /// there is no sub figure; 0 when the slot can't feed the grid.
  int? subsPerPanel(SessionOverheads overheads) {
    final subS = subSeconds;
    if (subS == null || subS <= 0) return null;
    if (!mosaic.isMosaic) return subCount;
    return overheads.subsIn(hours / mosaic.panelCount, subS);
  }

  SessionPlanTarget _copy({double? positionAngleDeg, bool clearRotation = false,
          MosaicGrid? mosaic, (double, double)? aimOffsetArcmin}) =>
      SessionPlanTarget(
        object: object,
        startUtc: startUtc,
        endUtc: endUtc,
        hours: hours,
        subSeconds: subSeconds,
        subCount: subCount,
        positionAngleDeg:
            clearRotation ? null : (positionAngleDeg ?? this.positionAngleDeg),
        mosaic: mosaic ?? this.mosaic,
        aimOffsetArcmin: aimOffsetArcmin ?? this.aimOffsetArcmin,
      );

  SessionPlanTarget withRotation(double? deg) =>
      _copy(positionAngleDeg: deg, clearRotation: deg == null);
  SessionPlanTarget withMosaic(MosaicGrid g) => _copy(mosaic: g);
  SessionPlanTarget withAim((double, double) offsetArcmin) =>
      _copy(aimOffsetArcmin: offsetArcmin);
}

/// Real-night overheads charged against each slice so the sub counts describe
/// a night that actually happens, not an idealized one. Defaults are typical;
/// the dialog feeds the user's own OpenAstro Guider/autofocus settings in.
class SessionOverheads {
  /// Per-target startup: slew + PLATE SOLVE + centering + initial focus +
  /// guider settle before the first sub.
  final double setupMinutesPerTarget;

  /// Dither cadence + the guider settle each dither costs (0/disabled = none).
  final bool ditherEnabled;
  final int ditherEveryNFrames;
  final double ditherSettleSec;

  /// Periodic autofocus: a run every [autofocusEveryHours] costing
  /// [autofocusRunSec] (0 hours = never).
  final double autofocusEveryHours;
  final double autofocusRunSec;

  const SessionOverheads({
    this.setupMinutesPerTarget = 6,
    this.ditherEnabled = true,
    this.ditherEveryNFrames = 1,
    this.ditherSettleSec = 10,
    this.autofocusEveryHours = 2,
    this.autofocusRunSec = 60,
  });

  /// Subs of [subSeconds] that fit into [sliceHours] after setup, dither
  /// settles, and autofocus runs. Never negative.
  int subsIn(double sliceHours, double subSeconds) {
    if (subSeconds <= 0) return 0;
    var budget = sliceHours * 3600 - setupMinutesPerTarget * 60;
    if (autofocusEveryHours > 0) {
      budget -= (sliceHours / autofocusEveryHours).floor() * autofocusRunSec;
    }
    if (budget <= 0) return 0;
    final perSub = subSeconds +
        (ditherEnabled && ditherEveryNFrames > 0
            ? ditherSettleSec / ditherEveryNFrames
            : 0.0);
    return (budget / perSub).floor();
  }
}

class SessionPlan {
  final List<SessionPlanTarget> targets;
  final double plannedHours;

  /// Why the plan came out this way (or empty), e.g. a second target being
  /// skipped because nothing else overlaps the window usefully.
  final List<String> notes;
  const SessionPlan(
      {required this.targets, required this.plannedHours, this.notes = const []});
}

// Mirror of the ranker's hours term so an allocated slice is valued the same
// way the nightly score values a dark window (25 pts saturating at 6 h).
const double _hoursWeight = 25.0;
const double _hoursSaturationHours = 6.0;

// A slice shorter than this isn't worth a target switch (slew, refocus,
// plate solve, guider settle all eat into it).
const double _minSliceHours = 0.75;

// §Integration Budget P5 — the tier handshake. A slice that completes the
// target's full-structure tier tonight is worth this much extra (scaled by
// how much of the remaining need it covers); a target whose tier is already
// complete keeps only this fraction of its hours value, so a fresh object
// wins the slot — diminishing returns, steered.
const double _tierCompletionBonus = 12.0;
const double _tierCompleteHoursFactor = 0.3;

/// What the library already holds against the target's full-structure tier:
/// hours still needed (≤ 0 = complete), or null when there is no budget or
/// nothing banked.
double? _tierHoursToGo(TonightSkyObject o, Map<String, double> banked) {
  final needed = o.budgetFullHours;
  final have = banked[o.id];
  if (needed == null || needed <= 0 || have == null) return null;
  return needed - have;
}

/// The sub a run of [o] takes: the recommended one inside Ara's limits, so the
/// counts are those of the run and not of 8 s subs nobody will shoot.
double? _subOf(TonightSkyObject o) => o.plannedSubS ?? o.optimalSubS;

/// The shutter-open integration a slice of [hours] clock time yields for [o]
/// under [overheads] (setup, dither settles, autofocus), spread over [panels]
/// mosaic panels (each panel gets its own setup and 1/N of the time): the
/// figure the tier budget and the banked hours are in. Falls back to the clock
/// span when the object has no sub length yet. The ONE formula the value
/// function and the tier note share.
double integrationHoursOf(TonightSkyObject o, double hours, SessionOverheads overheads, {int panels = 1}) {
  final n = panels < 1 ? 1 : panels;
  final subS = _subOf(o);
  if (subS == null || subS <= 0) return hours / n;
  return overheads.subsIn(hours / n, subS) * subS / 3600.0;
}

double _valueOf(
  TonightSkyObject o,
  double hours, [
  Map<String, double> banked = const {},
  SessionOverheads overheads = const SessionOverheads(),
]) {
  final base = o.hoursFreeScore ?? ((o.score ?? 0) * 0.75);
  final toGo = _tierHoursToGo(o, banked);
  final hoursFactor = toGo != null && toGo <= 0 ? _tierCompleteHoursFactor : 1.0;
  // Completion is judged on INTEGRATION, as the budget and the banked hours
  // are: a 2 h slice with 120 s subs and the night's overheads integrates
  // about 1.7 h, so it does not finish a tier 2 h short.
  final completion = toGo != null && toGo > 0
      ? _tierCompletionBonus * (integrationHoursOf(o, hours, overheads) / toGo).clamp(0.0, 1.0)
      : 0.0;
  // CONCAVE hours value (sqrt, saturating at 6 h): integration has diminishing
  // returns, and concavity is what makes the greedy allocator split windows
  // near-EQUALLY — the linear form valued every split point the same, so
  // every target but the last collapsed to the 45-min floor (review, live
  // walkthrough round 5).
  return base +
      completion +
      hoursFactor *
          _hoursWeight *
          math.sqrt(hours.clamp(0, _hoursSaturationHours) /
              _hoursSaturationHours);
}

/// The P5 notes for a planned slice, or null: the tier it completes tonight
/// (per panel, when the slice is a mosaic), or the tier that was already
/// complete before the night began.
String? tierNoteFor(SessionPlanTarget t, Map<String, double> banked,
    [SessionOverheads overheads = const SessionOverheads()]) {
  final toGo = _tierHoursToGo(t.object, banked);
  if (toGo == null) return null;
  if (toGo <= 0) {
    return '${t.object.name}: full-structure tier already complete — '
        'diminishing returns; a new target would gain more from these hours.';
  }
  final integration = integrationHoursOf(t.object, t.hours, overheads, panels: t.mosaic.panelCount);
  if (integration >= toGo - 1e-9) {
    return '${t.object.name}: this slice completes its full-structure tier.';
  }
  return null;
}

/// True for the two P5 note shapes about [t] (so a setter can drop and redo them).
bool _isTierNoteFor(String note, SessionPlanTarget t) =>
    note == '${t.object.name}: this slice completes its full-structure tier.' ||
    note.startsWith('${t.object.name}: full-structure tier already complete');

(DateTime, DateTime)? _usable(
    TonightSkyObject o, DateTime winStart, DateTime winEnd) {
  final s = o.windowStartUtc;
  final e = o.windowEndUtc;
  if (s == null || e == null) return null;
  final start = s.isAfter(winStart) ? s : winStart;
  final end = e.isBefore(winEnd) ? e : winEnd;
  if (!end.isAfter(start)) return null;
  return (start, end);
}

double _hoursBetween(DateTime a, DateTime b) =>
    b.difference(a).inMinutes / 60.0;

SessionPlanTarget _slice(TonightSkyObject o, DateTime s, DateTime e,
    SessionOverheads overheads) {
  final hours = _hoursBetween(s, e);
  final subS = _subOf(o);
  return SessionPlanTarget(
    object: o,
    startUtc: s,
    endUtc: e,
    hours: hours,
    subSeconds: subS,
    subCount:
        subS != null && subS > 0 ? overheads.subsIn(hours, subS) : null,
  );
}

/// Plan [targetCount] (1 or 2) targets into [windowStartUtc]–[windowEndUtc].
///
/// For two targets the window is split at the boundary that maximizes the
/// summed value of both slices (evaluated on a 15-min grid over the region
/// where both are shootable), never allocating a slice under 45 min — if no
/// pair beats the best single target meaningfully, the plan degrades to one
/// target with a note saying so.
SessionPlan planImagingSession({
  required List<TonightSkyObject> ranked,
  required DateTime windowStartUtc,
  required DateTime windowEndUtc,
  int targetCount = 1,
  SessionOverheads overheads = const SessionOverheads(),
  // §Integration Budget P5 — hours already banked per object id (the
  // library's per-target totals); empty = plan on tonight alone.
  Map<String, double> bankedHours = const {},
}) {
  final winStart = windowStartUtc.toUtc();
  final winEnd = windowEndUtc.toUtc();
  if (!winEnd.isAfter(winStart)) {
    return const SessionPlan(
        targets: [], plannedHours: 0, notes: ['The window ends before it starts.']);
  }

  // Candidates that overlap the window at all, with their usable interval.
  final candidates = <(TonightSkyObject, DateTime, DateTime)>[
    for (final o in ranked)
      if (_usable(o, winStart, winEnd) case final (DateTime, DateTime) u)
        (o, u.$1, u.$2),
  ];
  if (candidates.isEmpty) {
    return const SessionPlan(targets: [], plannedHours: 0, notes: [
      'Nothing on tonight\'s list is shootable inside that window — widen it '
          'or check the list\'s dark windows.'
    ]);
  }

  // Best single target = max value over its full usable interval.
  (TonightSkyObject, DateTime, DateTime)? bestSingle;
  var bestSingleValue = double.negativeInfinity;
  for (final c in candidates) {
    final v = _valueOf(c.$1, _hoursBetween(c.$2, c.$3), bankedHours, overheads);
    if (v > bestSingleValue) {
      bestSingleValue = v;
      bestSingle = c;
    }
  }

  if (targetCount <= 1) {
    final s = _slice(bestSingle!.$1, bestSingle.$2, bestSingle.$3, overheads);
    final note = tierNoteFor(s, bankedHours, overheads);
    return SessionPlan(targets: [s], plannedHours: s.hours, notes: [?note]);
  }

  var slices = <SessionPlanTarget>[
    _slice(bestSingle!.$1, bestSingle.$2, bestSingle.$3, overheads)
  ];
  final notes = <String>[];
  final wanted = targetCount.clamp(1, 4);

  // Greedy refinement: while more targets are wanted, find the single best
  // "split one existing slice, hand part of it to an unused candidate" move
  // (both orders, 15-min grid, each piece ≥ 45 min) and apply it. Stops with a
  // note when no split improves total value — the window is honestly too short
  // for another worthwhile target.
  final usableOf = {
    for (final c in candidates) c.$1.id: (c.$2, c.$3),
  };
  while (slices.length < wanted) {
    final used = {for (final t in slices) t.object.id};
    List<SessionPlanTarget>? bestSlices;
    var bestGain = 0.0;
    for (var i = 0; i < slices.length; i++) {
      final s0 = slices[i];
      final currentValue = _valueOf(s0.object, s0.hours, bankedHours, overheads);
      final own = usableOf[s0.object.id]!;
      // The region this split may occupy: the slice itself PLUS any
      // unallocated window on either side (up to the neighbouring slices) —
      // the initial best-single slice covers only ITS usable interval, and a
      // candidate that rises/sets outside it must be able to take the gap.
      final lowerBound = i == 0 ? winStart : slices[i - 1].endUtc;
      final upperBound =
          i == slices.length - 1 ? winEnd : slices[i + 1].startUtc;
      for (final c in candidates.take(12)) {
        if (used.contains(c.$1.id)) continue;
        for (final existingFirst in [true, false]) {
          final firstUsable = existingFirst ? own : (c.$2, c.$3);
          final secondUsable = existingFirst ? (c.$2, c.$3) : own;
          final firstObj = existingFirst ? s0.object : c.$1;
          final secondObj = existingFirst ? c.$1 : s0.object;
          final lo = firstUsable.$1.isAfter(lowerBound)
              ? firstUsable.$1
              : lowerBound;
          // Every bound clamps to the OWNING object's dark window (PR #860
          // review: the unclamped candidate-first scan could schedule a
          // target after it had set — and the inflated hours made that
          // illegal split WIN the gain comparison).
          final hiFirst = upperBound.isBefore(firstUsable.$2)
              ? upperBound
              : firstUsable.$2;
          final s2end = upperBound.isBefore(secondUsable.$2)
              ? upperBound
              : secondUsable.$2;
          for (var t = lo;
              !t.isAfter(hiFirst);
              t = t.add(const Duration(minutes: 15))) {
            final h1 = _hoursBetween(lo, t);
            final s2start =
                t.isAfter(secondUsable.$1) ? t : secondUsable.$1;
            final h2 = _hoursBetween(s2start, s2end);
            if (h1 < _minSliceHours || h2 < _minSliceHours) continue;
            final gain = _valueOf(firstObj, h1, bankedHours, overheads) +
                _valueOf(secondObj, h2, bankedHours, overheads) -
                currentValue;
            if (gain > bestGain) {
              bestGain = gain;
              bestSlices = [
                ...slices.sublist(0, i),
                _slice(firstObj, lo, t, overheads),
                _slice(secondObj, s2start, s2end, overheads),
                ...slices.sublist(i + 1),
              ];
            }
          }
        }
      }
    }
    if (bestSlices == null) {
      notes.add(slices.length == 1
          ? 'No second target fits ≥45 min in this window — planned one target.'
          : 'The window supports ${slices.length} worthwhile targets — '
              'adding more would shortchange all of them.');
      break;
    }
    slices = bestSlices;
  }
  slices.sort((a, b) => a.startUtc.compareTo(b.startUtc));
  for (final t in slices) {
    if (tierNoteFor(t, bankedHours, overheads) case final note?) notes.add(note);
  }
  return SessionPlan(
    targets: slices,
    plannedHours: slices.fold(0.0, (sum, t) => sum + t.hours),
    notes: notes,
  );
}
/// Alternatives the user could swap into [slice]: every ranked object that is
/// shootable for at least [minHours] of the slice's interval and isn't already
/// in [plan]. Ranked order is preserved (best first).
List<TonightSkyObject> swapCandidates({
  required List<TonightSkyObject> ranked,
  required SessionPlan plan,
  required SessionPlanTarget slice,
  double minHours = _minSliceHours,
}) {
  final used = {for (final t in plan.targets) t.object.id};
  return [
    for (final o in ranked)
      if (!used.contains(o.id))
        if (_usable(o, slice.startUtc, slice.endUtc) case final (
              DateTime,
              DateTime
            ) u)
          if (_hoursBetween(u.$1, u.$2) >= minHours) o,
  ];
}

/// Replace the object in [plan]'s slice at [index] with [replacement],
/// keeping the slice's clock times where the replacement is shootable and
/// clamping to its dark window where it isn't (with a note saying so). Sub
/// counts are recomputed for the new object's optimal sub. Returns [plan]
/// unchanged when the replacement can't be shot inside the slice at all.
SessionPlan swapPlanTarget(
  SessionPlan plan,
  int index,
  TonightSkyObject replacement, {
  SessionOverheads overheads = const SessionOverheads(),
  // §Integration Budget P5 — so the swapped-in target gets its tier note too.
  Map<String, double> bankedHours = const {},
}) {
  if (index < 0 || index >= plan.targets.length) return plan;
  final old = plan.targets[index];
  final usable = _usable(replacement, old.startUtc, old.endUtc);
  if (usable == null) return plan;
  final fresh = _slice(replacement, usable.$1, usable.$2, overheads);
  final notes = [
    for (final n in plan.notes)
      if (!n.startsWith('${old.object.name}: ')) n,
  ];
  if (fresh.hours < old.hours - 1 / 60) {
    notes.add(
      '${replacement.name}: only up for '
      '${fresh.hours.toStringAsFixed(1)} h of that slot — trimmed to its dark window.',
    );
  }
  if (tierNoteFor(fresh, bankedHours, overheads) case final note?) notes.add(note);
  final targets = [...plan.targets]..[index] = fresh;
  return SessionPlan(
    targets: targets,
    plannedHours: targets.fold(0.0, (sum, t) => sum + t.hours),
    notes: notes,
  );
}

/// Set (or clear, with null) the camera rotation on [plan]'s slice [index].
/// Normalised to 0–359; a value of 0 is kept as "explicitly 0" only when the
/// caller passes it — clear with null to return to "not set".
SessionPlan setPlanRotation(SessionPlan plan, int index, double? deg) {
  if (index < 0 || index >= plan.targets.length) return plan;
  final norm = deg == null ? null : ((deg.round() % 360) + 360) % 360.0;
  final targets = [...plan.targets]..[index] = plan.targets[index].withRotation(norm);
  return SessionPlan(
      targets: targets, plannedHours: plan.plannedHours, notes: plan.notes);
}

/// Set the mosaic grid on [plan]'s slice [index] (cols/rows clamped 1–8,
/// overlap 0–50, the framing overlay's bounds).
SessionPlan setPlanMosaic(
  SessionPlan plan,
  int index,
  MosaicGrid g, {
  // §Integration Budget P5 — a mosaic spreads the slice over its panels, so
  // the "completes its tier" note is redone for the new per-panel integration.
  // Required: a caller that forgot the banked hours would silently drop a
  // "tier already complete" note.
  required Map<String, double> bankedHours,
  SessionOverheads overheads = const SessionOverheads(),
}) {
  if (index < 0 || index >= plan.targets.length) return plan;
  final norm = (
    cols: g.cols.clamp(1, 8),
    rows: g.rows.clamp(1, 8),
    overlapPct: g.overlapPct.clamp(0, 50),
  );
  final updated = plan.targets[index].withMosaic(norm);
  final targets = [...plan.targets]..[index] = updated;
  final notes = [
    for (final n in plan.notes)
      if (!_isTierNoteFor(n, updated)) n,
    ?tierNoteFor(updated, bankedHours, overheads),
  ];
  return SessionPlan(targets: targets, plannedHours: plan.plannedHours, notes: notes);
}

/// Aim [plan]'s slice [index] at a tangent-plane offset (arcmin, +east/+north)
/// from the catalogue centre; (0, 0) recentres on the object. Clamped to
/// ±[maxArcmin] per axis so a runaway drag can't aim at another field.
SessionPlan setPlanAim(SessionPlan plan, int index, (double, double) offsetArcmin,
    {double maxArcmin = 240}) {
  if (index < 0 || index >= plan.targets.length) return plan;
  final clamped = (
    offsetArcmin.$1.clamp(-maxArcmin, maxArcmin).toDouble(),
    offsetArcmin.$2.clamp(-maxArcmin, maxArcmin).toDouble(),
  );
  final targets = [...plan.targets]..[index] = plan.targets[index].withAim(clamped);
  return SessionPlan(
      targets: targets, plannedHours: plan.plannedHours, notes: plan.notes);
}
