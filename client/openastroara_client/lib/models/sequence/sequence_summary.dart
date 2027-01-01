/// Client model for the §38 sequencer list endpoint (`GET /api/v1/sequences`).
/// Snake_case wire; defensive parse — missing/wrong-typed fields degrade rather
/// than throw, matching the other client models. The full sequence body (the
/// §38.1 JSON DOM) is fetched separately and parsed by the tree layer.
library;

import 'package:collection/collection.dart' show DeepCollectionEquality;
import 'package:flutter/foundation.dart' show listEquals;

import 'imaging_run_body.dart' show kCalibrationBlockName, kEndFlatsBlockName;

String? _str(dynamic v) => v is String ? v : null;
int _int(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);
int? _intOrNull(dynamic v) => v is int ? v : (v is num ? v.toInt() : null);
DateTime? _dt(dynamic v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// §28.12 sequence lifecycle state machine — mirrors the daemon's
/// `SequenceRunState` enum, serialized as a lowercase string on the wire.
enum SequenceRunState {
  idle,
  starting,
  running,
  paused,

  /// §58.12 — the engine paused itself after an urgent failure (a §58.9
  /// meridian-flip abort with the mount in safe rest) and needs the user to
  /// resume, abort, or stop. Same controls as [paused]; louder presentation.
  pausedAwaitingUser,
  aborting,
  stopped,
  completed,
  failed;

  /// Parse the wire string (the daemon lower-cases the whole enum name, so a
  /// multi-word state arrives with no separators: `pausedawaitinguser`);
  /// returns null for null/unknown so an unrecognised state degrades to "no
  /// badge" rather than throwing.
  static SequenceRunState? fromWire(dynamic v) {
    if (v is! String) return null;
    for (final s in SequenceRunState.values) {
      if (s.name.toLowerCase() == v) return s;
    }
    return null;
  }

  /// True while a run is in progress — i.e. NOT idle and NOT in a terminal
  /// state. The toolbar uses this to gate Start (enabled only when inactive) vs
  /// Pause/Abort (only when active). Exhaustive switch so a newly-added state
  /// can't silently fall through to one side (e.g. `aborting` must count as
  /// active, or Start would wrongly appear enabled mid-abort).
  bool get isActive => switch (this) {
        SequenceRunState.idle ||
        SequenceRunState.completed ||
        SequenceRunState.stopped ||
        SequenceRunState.failed =>
          false,
        SequenceRunState.starting ||
        SequenceRunState.running ||
        SequenceRunState.paused ||
        SequenceRunState.pausedAwaitingUser ||
        SequenceRunState.aborting =>
          true,
      };

  /// True in either paused flavor — the states the Run button relabels to
  /// Resume for, and from which `/resume` releases the engine.
  bool get isAnyPaused =>
      this == SequenceRunState.paused ||
      this == SequenceRunState.pausedAwaitingUser;
}

/// One page of the sequence list — the daemon's `CursorPage<SequenceListItemDto>`.
/// Carries [hasMore] / [nextCursor] so a caller can tell "all loaded" from
/// "first page of many" and page further; dropping them would silently truncate
/// a long list.
class SequencePage {
  final List<SequenceListItem> items;
  final bool hasMore;
  final String? nextCursor;

  const SequencePage({
    required this.items,
    this.hasMore = false,
    this.nextCursor,
  });

  @override
  bool operator ==(Object other) =>
      other is SequencePage &&
      other.hasMore == hasMore &&
      other.nextCursor == nextCursor &&
      listEquals(other.items, items);

  @override
  int get hashCode => Object.hash(hasMore, nextCursor, Object.hashAll(items));
}

/// Result of `POST /api/v1/sequences/validate` (§38.5): whether the body passes
/// the daemon's schema validator, and the first problem [reason] when not.
class SequenceValidationResult {
  final bool valid;
  final String? reason;

  const SequenceValidationResult({required this.valid, this.reason});

  factory SequenceValidationResult.fromJson(Map<String, dynamic> json) =>
      SequenceValidationResult(
        valid: json['valid'] == true,
        reason: _str(json['reason']),
      );

  @override
  bool operator ==(Object other) =>
      other is SequenceValidationResult &&
      other.valid == valid &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(valid, reason);
}

/// Recursion cap for [_deepUnmodifiable] — a corrupt/adversarial body that nests
/// past this throws rather than overflowing the stack. Generous (real NINA
/// sequences nest <~20 JSON levels) but well under the stack limit. Mirrors the
/// parser's own depth guard ([ninaParseMaxDepth]).
const int _maxBodyDepth = 512;

/// Recursively wrap a JSON value's maps and lists unmodifiable, so a
/// [SequenceDetail.body] can't be mutated at ANY depth — making it a true
/// immutable value rather than a shallow (top-level-only) tripwire.
Object? _deepUnmodifiable(Object? value, [int depth = 0]) {
  if (depth > _maxBodyDepth) {
    throw const FormatException('sequence body nests too deeply');
  }
  if (value is Map) {
    // Keep nested maps typed Map<String, dynamic> (JSON keys are always strings)
    // so save-b's editor can `as Map<String, dynamic>` without a runtime cast
    // failure on the frozen nested maps.
    return Map<String, dynamic>.unmodifiable(<String, dynamic>{
      for (final e in value.entries) '${e.key}': _deepUnmodifiable(e.value, depth + 1),
    });
  }
  if (value is List) {
    return List<dynamic>.unmodifiable(value.map((v) => _deepUnmodifiable(v, depth + 1)));
  }
  return value;
}

Map<String, dynamic> _deepUnmodifiableBody(Map<String, dynamic> body) =>
    Map<String, dynamic>.unmodifiable(<String, dynamic>{
      for (final e in body.entries) e.key: _deepUnmodifiable(e.value, 1),
    });

/// Full detail of one saved sequence (`GET /api/v1/sequences/{id}`) — daemon's
/// `SequenceDto`. [body] is the raw §38.1 / NINA JSON DOM the daemon stores
/// VERBATIM; it is the source of truth the client keeps so Save (`PATCH`) and
/// Export round-trip faithfully (no lossy reconstruction from the display tree).
/// The display tree is derived from [body] via `parseNinaSequenceBody`.
class SequenceDetail {
  final String id;
  final String name;
  final String? description;
  final Map<String, dynamic> body;
  final String? templateOrigin;

  /// The stored record's `modified_utc`, verbatim (#2168): a live setting edit
  /// sends it back so the daemon can tell when its positions came from an
  /// older copy. Kept as the daemon's string, so no precision is lost.
  final String? modifiedUtc;

  // [body] is wrapped DEEPLY unmodifiable so it can't be mutated at any depth —
  // it's a true immutable value (edits produce a NEW body via copyWith). Not
  // const because the wrap isn't a const expression.
  SequenceDetail({
    required this.id,
    this.name = '',
    this.description,
    Map<String, dynamic> body = const <String, dynamic>{},
    this.templateOrigin,
    this.modifiedUtc,
  }) : body = _deepUnmodifiableBody(body);

  // Internal fast path. PRECONDITION: [body] MUST already be deeply-unmodifiable
  // (only ever called from copyWith with a body reused from another instance) —
  // it skips the deep-wrap, so passing a mutable map would break the class's
  // immutability invariant.
  SequenceDetail._raw({
    required this.id,
    required this.name,
    required this.description,
    required this.body,
    required this.templateOrigin,
    required this.modifiedUtc,
  });

  factory SequenceDetail.fromJson(Map<String, dynamic> json) => SequenceDetail(
        id: _str(json['id']) ?? '',
        name: _str(json['name']) ?? '',
        description: _str(json['description']),
        body: json['body'] is Map<String, dynamic>
            ? json['body'] as Map<String, dynamic>
            : const <String, dynamic>{},
        templateOrigin: _str(json['template_origin']),
        modifiedUtc: _str(json['modified_utc']),
      );

  // NOTE: like the PATCH payload, a null arg means "keep current" — there's no
  // way to CLEAR description back to null here. Fine for the create/rename flows;
  // if save-b's editor needs to blank a description, add a clear sentinel.
  SequenceDetail copyWith({String? name, String? description, Map<String, dynamic>? body}) =>
      body == null
          // Body unchanged → reuse the already-unmodifiable map (no re-wrap),
          // the common path for a metadata-only edit like rename.
          ? SequenceDetail._raw(
              id: id,
              name: name ?? this.name,
              description: description ?? this.description,
              body: this.body,
              templateOrigin: templateOrigin,
              modifiedUtc: modifiedUtc,
            )
          : SequenceDetail(
              id: id,
              name: name ?? this.name,
              description: description ?? this.description,
              body: body,
              templateOrigin: templateOrigin,
              modifiedUtc: modifiedUtc,
            );

  // DeepCollectionEquality (not mapEquals): the NINA body is deeply nested JSON,
  // and mapEquals compares nested-Map values by identity — so two fresh parses
  // of the same body would never be ==, breaking save-b's "did the body change?"
  // check. Deep equality is also order-independent, matching the deep hash below.
  static const _bodyEq = DeepCollectionEquality();

  @override
  bool operator ==(Object other) =>
      other is SequenceDetail &&
      other.id == id &&
      other.name == name &&
      other.description == description &&
      other.templateOrigin == templateOrigin &&
      // Cheap scalar fields short-circuit before the deep body compare.
      _bodyEq.equals(other.body, body);

  // Memoize the deep body hash on first access (O(1) on repeat). Sound now that
  // [body] is DEEPLY unmodifiable — nothing can mutate it at any depth, so the
  // cached value can never go stale. (The cache is per-instance, so two `==`
  // instances compute identical hashes — they just do so lazily; that's fine
  // for HashMap/HashSet, which hash on demand.)
  int? _bodyHashCache;

  @override
  int get hashCode => Object.hash(id, name, description, templateOrigin,
      _bodyHashCache ??= _bodyEq.hash(body));
}

/// A starting-point sequence template (`GET /api/v1/sequences/templates`) —
/// daemon's `SequenceTemplateDto` (§38.6/§38.7). The full template body (the
/// NINA DOM) isn't carried here; "New" instantiates by [name] server-side, which
/// returns the created sequence. Snake_case wire; defensive parse.
class SequenceTemplate {
  final String name;
  final String category;
  final String? description;
  final bool isBuiltIn;

  const SequenceTemplate({
    required this.name,
    this.category = '',
    this.description,
    this.isBuiltIn = false,
  });

  factory SequenceTemplate.fromJson(Map<String, dynamic> json) =>
      SequenceTemplate(
        name: _str(json['name']) ?? '',
        category: _str(json['category']) ?? '',
        description: _str(json['description']),
        isBuiltIn: json['is_built_in'] == true,
      );

  @override
  bool operator ==(Object other) =>
      other is SequenceTemplate &&
      other.name == name &&
      other.category == category &&
      other.description == description &&
      other.isBuiltIn == isBuiltIn;

  @override
  int get hashCode => Object.hash(name, category, description, isBuiltIn);
}

/// #1597 — the run's next meridian flip, as the run's own trigger sees it.
class MeridianFlipInfo {
  final DateTime? expectedUtc;

  /// `due_at`, `waiting_for_exposure`, `flipping`, `auto_flip_off` or
  /// `none_tonight`.
  final String state;
  final String? target;

  const MeridianFlipInfo({this.expectedUtc, required this.state, this.target});

  static MeridianFlipInfo? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final state = _str(json['state']);
    if (state == null) return null;
    return MeridianFlipInfo(
      expectedUtc: _dt(json['expected_utc']),
      state: state,
      target: _str(json['target']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MeridianFlipInfo &&
      other.expectedUtc == expectedUtc &&
      other.state == state &&
      other.target == target;

  @override
  int get hashCode => Object.hash(expectedUtc, state, target);
}

/// #2344 — the run waits for the camera to be turned by hand (the daemon's
/// `SequenceCameraTurnDto`).
class CameraTurnInfo {
  const CameraTurnInfo({
    this.targetName,
    required this.positionAngleDeg,
    required this.cameraAngleDeg,
    required this.turnDeg,
    this.toleranceDeg = 1,
    this.rotatorNotConnected = false,
  });

  final String? targetName;

  /// The angle in the plan and the one the camera has, in degrees east of
  /// north.
  final double positionAngleDeg;
  final double cameraAngleDeg;

  /// The shortest way from the camera's angle to the plan's: + toward the
  /// larger angle, as the Rotate camera readout has it.
  final double turnDeg;
  final double toleranceDeg;

  /// The rig has a rotator, which is not connected.
  final bool rotatorNotConnected;

  /// Null where the daemon sent none, or one without its angles.
  static CameraTurnInfo? tryParse(Object? json) {
    if (json is! Map) return null;
    double? deg(String key) => (json[key] as num?)?.toDouble();
    final wanted = deg('position_angle_deg');
    final camera = deg('camera_angle_deg');
    final turn = deg('turn_deg');
    if (wanted == null || camera == null || turn == null) return null;
    final name = _str(json['target_name'])?.trim();
    return CameraTurnInfo(
      targetName: name == '' ? null : name,
      positionAngleDeg: wanted,
      cameraAngleDeg: camera,
      turnDeg: turn,
      toleranceDeg: deg('tolerance_deg') ?? 1,
      rotatorNotConnected: json['rotator_not_connected'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CameraTurnInfo &&
      other.targetName == targetName &&
      other.positionAngleDeg == positionAngleDeg &&
      other.cameraAngleDeg == cameraAngleDeg &&
      other.turnDeg == turnDeg &&
      other.toleranceDeg == toleranceDeg &&
      other.rotatorNotConnected == rotatorNotConnected;

  @override
  int get hashCode => Object.hash(
    targetName,
    positionAngleDeg,
    cameraAngleDeg,
    turnDeg,
    toleranceDeg,
    rotatorNotConnected,
  );
}

/// Live run state of an active sequence — daemon's `SequenceRunStateDto`
/// (`GET /api/v1/sequences/{id}/state`). null from the API means no active run.
class SequenceRunStateInfo {
  final String sequenceId;
  final String runId;
  /// Nullable on purpose: an unrecognized/absent wire state stays `null` rather
  /// than silently degrading to `idle` (which would wrongly enable Start on a
  /// running sequence). Mirrors [SequenceListItem.currentRunState].
  final SequenceRunState? state;
  final int? currentInstructionIndex;
  final String? currentTargetName;
  final DateTime? startedUtc;
  final DateTime? completedUtc;
  final int instructionsCompleted;
  final int instructionsTotal;
  final String? currentInstructionDescription;
  /// #1068 — the sequencer's own duration model (`RunEtaEstimator` server-side),
  /// published in run state + every `sequence.progress` frame. Null until the
  /// run tree has loaded; the client never re-derives these from the body.
  final double? estimatedTotalSeconds;
  final double? estimatedRemainingSeconds;

  /// Frames this run has filed so far (the daemon's run-session count).
  final int framesCaptured;

  /// How far the running instruction has got, 0–1, when it reports a fraction
  /// (cooling, a wait, autofocus); null otherwise or from an older daemon.
  final double? currentInstructionProgress;

  /// #1596 — why the run ended without imaging or is waiting on the meridian
  /// (code to branch on, text to show); null otherwise or from an older daemon.
  final String? reasonCode;
  final String? reasonText;

  /// #1747 — whole seconds left on the meridian wait; null otherwise or from
  /// an older daemon.
  final int? meridianWaitSecondsLeft;

  /// #1747 — the run is waiting out the meridian: the code and the seconds
  /// together (a code alone is an older daemon, shown as its text).
  int? get meridianWaitLeft =>
      reasonCode == 'meridian' ? meridianWaitSecondsLeft : null;

  /// #1597 — the next flip; null when no run is active.
  final MeridianFlipInfo? meridianFlip;

  /// #1589 — a flip on a profile with no confirmed flip was announced and the
  /// mount has not moved yet; false from an older daemon.
  final bool meridianFlipUnconfirmed;

  /// #1557 — the run ends once the exposure in progress is filed.
  final bool stopAfterFrame;

  /// #1875 — the plan entry that runs now (a target, or the Flats or
  /// Calibration block); null between two, in the run's own start and end
  /// steps, or from an older daemon.
  final String? currentBlockName;

  /// The flats, bias and darks are in hand: no target.
  bool get inCalibrationBlock =>
      currentBlockName == kEndFlatsBlockName ||
      currentBlockName == kCalibrationBlockName;

  /// #1875 — the frames done over all the plan's rows: when it or
  /// [currentBlockName] changes, the plan is worth reading again.
  final int planFramesDone;

  /// #1185 — flats that Ara started by itself after a night: a plan that a
  /// person starts ends them, so they do not stand in its way. False from an
  /// older daemon.
  final bool givesWay;

  /// #2344 — the camera must be turned by hand before this target goes on;
  /// null otherwise or from an older daemon.
  final CameraTurnInfo? cameraTurn;

  /// #1589 — paused with nothing under way: only Resume moves it on. A flip
  /// that has begun runs through a pause, so such a run is not waiting yet.
  bool get waitsForResume =>
      (state?.isAnyPaused ?? false) &&
      meridianWaitLeft == null &&
      !meridianFlipUnconfirmed &&
      !(state == SequenceRunState.paused && meridianFlip?.state == 'flipping');

  const SequenceRunStateInfo({
    this.sequenceId = '',
    this.runId = '',
    this.state,
    this.currentInstructionIndex,
    this.currentTargetName,
    this.startedUtc,
    this.completedUtc,
    this.instructionsCompleted = 0,
    this.instructionsTotal = 0,
    this.currentInstructionDescription,
    this.estimatedTotalSeconds,
    this.estimatedRemainingSeconds,
    this.framesCaptured = 0,
    this.currentInstructionProgress,
    this.reasonCode,
    this.reasonText,
    this.meridianWaitSecondsLeft,
    this.meridianFlip,
    this.meridianFlipUnconfirmed = false,
    this.stopAfterFrame = false,
    this.currentBlockName,
    this.planFramesDone = 0,
    this.givesWay = false,
    this.cameraTurn,
  });

  factory SequenceRunStateInfo.fromJson(Map<String, dynamic> json) {
    return SequenceRunStateInfo(
      sequenceId: _str(json['sequence_id']) ?? '',
      runId: _str(json['run_id']) ?? '',
      state: SequenceRunState.fromWire(json['state']),
      currentInstructionIndex: _intOrNull(json['current_instruction_index']),
      currentTargetName: _str(json['current_target_name']),
      startedUtc: _dt(json['started_utc']),
      completedUtc: _dt(json['completed_utc']),
      instructionsCompleted: _int(json['instructions_completed']),
      instructionsTotal: _int(json['instructions_total']),
      currentInstructionDescription: _str(json['current_instruction_description']),
      estimatedTotalSeconds: _doubleOrNull(json['estimated_total_seconds']),
      estimatedRemainingSeconds:
          _doubleOrNull(json['estimated_remaining_seconds']),
      framesCaptured: _int(json['frames_captured']),
      currentInstructionProgress:
          _doubleOrNull(json['current_instruction_progress']),
      reasonCode: _str(json['reason_code']),
      reasonText: _str(json['reason_text']),
      meridianWaitSecondsLeft: _intOrNull(json['meridian_wait_seconds_left']),
      meridianFlip: MeridianFlipInfo.tryParse(json['meridian_flip']),
      meridianFlipUnconfirmed: json['meridian_flip_unconfirmed'] == true,
      stopAfterFrame: json['stop_after_frame'] == true,
      currentBlockName: _str(json['current_block_name']),
      planFramesDone: _int(json['plan_frames_done']),
      givesWay: json['gives_way'] == true,
      cameraTurn: CameraTurnInfo.tryParse(json['camera_turn']),
    );
  }

  static double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;

  /// Fold a live `sequence.*` WS frame onto this snapshot. The WS payload carries
  /// the fast-changing fields (state, instruction index, frame counts, run id,
  /// and since the 2026-10-18 rig night the current instruction's description
  /// and target name); the slower fields the REST `getRunState` provides —
  /// start/complete times — and anything a frame omits are preserved so a live
  /// update doesn't blank them. An unparseable/absent `state` keeps the current
  /// one rather than degrading a running sequence to "no state". The times of an
  /// earlier run are not those of a new one (#2502): null until they are read.
  SequenceRunStateInfo applyWsProgress(Map<String, dynamic> payload) {
    final run = _str(payload['run_id']) ?? runId;
    final sameRun = runId.isEmpty || run == runId;
    return SequenceRunStateInfo(
      sequenceId: _str(payload['sequence_id']) ?? sequenceId,
      runId: run,
      state: SequenceRunState.fromWire(payload['state']) ?? state,
      // `?? <current>` (not `_int`'s 0-fallback) so a present-but-unparseable
      // count preserves the last-known value instead of flashing 0/0.
      currentInstructionIndex:
          _intOrNull(payload['current_instruction_index']) ??
              currentInstructionIndex,
      currentTargetName: _str(payload['current_target_name']) ?? currentTargetName,
      startedUtc: sameRun ? startedUtc : null,
      completedUtc: sameRun ? completedUtc : null,
      // An older daemon omits it; a rebuild without it read 0 frames mid-run.
      framesCaptured: _intOrNull(payload['frames_captured']) ?? framesCaptured,
      instructionsCompleted:
          _intOrNull(payload['instructions_completed']) ?? instructionsCompleted,
      instructionsTotal: _intOrNull(payload['instructions_total']) ?? instructionsTotal,
      // Older daemons send no description: keep the REST-read one.
      currentInstructionDescription: _str(payload['current_instruction_description']) ??
          currentInstructionDescription,
      // Present on every progress frame; keep the last-known value if a frame
      // ever omits them.
      estimatedTotalSeconds:
          _doubleOrNull(payload['estimated_total_seconds']) ?? estimatedTotalSeconds,
      estimatedRemainingSeconds:
          _doubleOrNull(payload['estimated_remaining_seconds']) ??
              estimatedRemainingSeconds,
      // A null clears it (the next step reports none yet); an older daemon
      // omits the key, which keeps the last known.
      currentInstructionProgress:
          payload.containsKey('current_instruction_progress')
              ? _doubleOrNull(payload['current_instruction_progress'])
              : currentInstructionProgress,
      // Cleared by a null the way the progress is (the wait is over); an older
      // daemon omits the keys and keeps the last known.
      reasonCode: payload.containsKey('reason_code')
          ? _str(payload['reason_code'])
          : reasonCode,
      reasonText: payload.containsKey('reason_text')
          ? _str(payload['reason_text'])
          : reasonText,
      meridianWaitSecondsLeft: payload.containsKey('meridian_wait_seconds_left')
          ? _intOrNull(payload['meridian_wait_seconds_left'])
          : meridianWaitSecondsLeft,
      // A null clears it (the run ended); an older daemon omits the key.
      meridianFlip: payload.containsKey('meridian_flip')
          ? MeridianFlipInfo.tryParse(payload['meridian_flip'])
          : meridianFlip,
      meridianFlipUnconfirmed: payload.containsKey('meridian_flip_unconfirmed')
          ? payload['meridian_flip_unconfirmed'] == true
          : meridianFlipUnconfirmed,
      stopAfterFrame: payload.containsKey('stop_after_frame')
          ? payload['stop_after_frame'] == true
          : stopAfterFrame,
      // Null between two entries; an older daemon omits the key.
      currentBlockName: payload.containsKey('current_block_name')
          ? _str(payload['current_block_name'])
          : currentBlockName,
      planFramesDone: _intOrNull(payload['plan_frames_done']) ?? planFramesDone,
      givesWay: givesWay,
      // A null clears it (the camera is right, or the run ended).
      cameraTurn: payload.containsKey('camera_turn')
          ? CameraTurnInfo.tryParse(payload['camera_turn'])
          : cameraTurn,
    );
  }

  // Value equality so a poll that returns identical state doesn't churn rebuilds
  // (the run controls/status line watch this) — matches the other models here.
  @override
  bool operator ==(Object other) =>
      other is SequenceRunStateInfo &&
      other.sequenceId == sequenceId &&
      other.runId == runId &&
      other.state == state &&
      other.currentInstructionIndex == currentInstructionIndex &&
      other.currentTargetName == currentTargetName &&
      other.startedUtc == startedUtc &&
      other.completedUtc == completedUtc &&
      other.instructionsCompleted == instructionsCompleted &&
      other.instructionsTotal == instructionsTotal &&
      other.currentInstructionDescription == currentInstructionDescription &&
      other.estimatedTotalSeconds == estimatedTotalSeconds &&
      other.estimatedRemainingSeconds == estimatedRemainingSeconds &&
      other.framesCaptured == framesCaptured &&
      other.currentInstructionProgress == currentInstructionProgress &&
      other.reasonCode == reasonCode &&
      other.reasonText == reasonText &&
      other.meridianWaitSecondsLeft == meridianWaitSecondsLeft &&
      other.currentBlockName == currentBlockName &&
      other.planFramesDone == planFramesDone &&
      other.givesWay == givesWay &&
      other.cameraTurn == cameraTurn &&
      other.meridianFlip == meridianFlip &&
      other.meridianFlipUnconfirmed == meridianFlipUnconfirmed &&
      other.stopAfterFrame == stopAfterFrame;

  @override
  int get hashCode => Object.hashAll([
      sequenceId,
      runId,
      state,
      currentInstructionIndex,
      currentTargetName,
      startedUtc,
      completedUtc,
      instructionsCompleted,
      instructionsTotal,
      currentInstructionDescription,
      estimatedTotalSeconds,
      estimatedRemainingSeconds,
      framesCaptured,
      currentInstructionProgress,
      reasonCode,
      reasonText,
      meridianWaitSecondsLeft,
      currentBlockName,
      planFramesDone,
      givesWay,
      cameraTurn,
      meridianFlip,
      meridianFlipUnconfirmed,
      stopAfterFrame,
    ]);
}

/// One row in the sequence list — daemon's `SequenceListItemDto`.
class SequenceListItem {
  final String id;
  final String name;
  final String? description;
  final DateTime? createdUtc;
  final DateTime? modifiedUtc;
  final SequenceRunState? currentRunState;
  final int instructionCount;
  final int targetCount;
  final String? templateOrigin;

  const SequenceListItem({
    required this.id,
    this.name = '',
    this.description,
    this.createdUtc,
    this.modifiedUtc,
    this.currentRunState,
    this.instructionCount = 0,
    this.targetCount = 0,
    this.templateOrigin,
  });

  factory SequenceListItem.fromJson(Map<String, dynamic> json) {
    return SequenceListItem(
      id: _str(json['id']) ?? '',
      name: _str(json['name']) ?? '',
      description: _str(json['description']),
      createdUtc: _dt(json['created_utc']),
      modifiedUtc: _dt(json['modified_utc']),
      currentRunState: SequenceRunState.fromWire(json['current_run_state']),
      instructionCount: _int(json['instruction_count']),
      targetCount: _int(json['target_count']),
      templateOrigin: _str(json['template_origin']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SequenceListItem &&
      other.id == id &&
      other.name == name &&
      other.description == description &&
      other.createdUtc == createdUtc &&
      other.modifiedUtc == modifiedUtc &&
      other.currentRunState == currentRunState &&
      other.instructionCount == instructionCount &&
      other.targetCount == targetCount &&
      other.templateOrigin == templateOrigin;

  @override
  int get hashCode => Object.hash(id, name, description, createdUtc, modifiedUtc,
      currentRunState, instructionCount, targetCount, templateOrigin);
}
