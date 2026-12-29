#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts;

// ────────────────────────────────────────────────────────────────────────────
// PORT_PLAYBOOK.md §10.7 + §38 (sequence schema)
//
// Phase 7 sequence DTOs. Schema mirrors the NINA sequence-file structure
// (§38.1) but with these adjustments:
//   - All identifiers are GUIDs (§38.2), not auto-increment ints.
//   - Created/Modified timestamps are RFC 3339 strings, UTC only (§60.6).
//   - Sequence runtime state is a discriminated state machine, not free-form.
//   - NINA legacy JSON shapes accepted only via the import endpoint (§38.4),
//     never as the canonical wire format.
// ────────────────────────────────────────────────────────────────────────────

/// <summary>Sequence lifecycle state machine per §28.12.</summary>
public enum SequenceRunState {
    Idle,
    Starting,
    Running,
    Paused,
    Aborting,
    Stopped,
    Completed,
    Failed,

    /// <summary>
    /// §58.12 — the engine paused itself after an urgent failure (e.g. a §58.9
    /// meridian-flip abort with the mount in safe rest) and will not continue
    /// until the user resumes, aborts, or stops the run. Same transitions as
    /// <see cref="Paused"/>; the distinct value lets clients and the unattended-
    /// shutdown countdown tell "operator chose to pause" from "the rig needs a
    /// human". Deliberately LAST: the §28 checkpoint file stores this enum as a
    /// number (bare serializer context), so appending keeps a pre-upgrade
    /// checkpoint's states readable across a daemon update. Wire name
    /// <c>pausedawaitinguser</c> (the shared lower-case enum policy).
    /// </summary>
    PausedAwaitingUser
}

/// <summary>List item for /api/v1/sequences (paginated per §60.2).</summary>
public sealed record SequenceListItemDto(
    Guid Id,
    string Name,
    string? Description,
    DateTimeOffset CreatedUtc,
    DateTimeOffset ModifiedUtc,
    SequenceRunState? CurrentRunState,
    int InstructionCount,
    int TargetCount,
    string? TemplateOrigin);

/// <summary>Full sequence detail. The <c>Body</c> is a JSON DOM matching §38.1.</summary>
public sealed record SequenceDto(
    Guid Id,
    string Name,
    string? Description,
    DateTimeOffset CreatedUtc,
    DateTimeOffset ModifiedUtc,
    System.Text.Json.JsonElement Body,
    string? TemplateOrigin);

/// <summary>POST /api/v1/sequences body.</summary>
public sealed record SequenceCreateRequestDto(
    string Name,
    string? Description,
    System.Text.Json.JsonElement Body,
    string? TemplateOrigin);

/// <summary>
/// PATCH /api/v1/sequences/{id} body. All fields nullable — only supplied
/// fields are updated. Route uses PATCH (not PUT) because the partial-update
/// semantics don't match REST PUT's "full replacement" contract. A PUT here
/// would require sending the full <see cref="SequenceDto.Body"/> (potentially
/// MB-sized JSON DOM) just to rename a sequence.
/// </summary>
public sealed record SequenceUpdateRequestDto(
    string? Name,
    string? Description,
    System.Text.Json.JsonElement? Body);

/// <summary>POST /api/v1/sequences/{id}/start body.</summary>
public sealed record SequenceStartRequestDto(
    bool DryRun,
    int? StartFromInstructionIndex,
    bool ContinueOnRecoverableErrors);

/// <summary>Runtime state for an active sequence run (live via WS sequence.progress).</summary>
public sealed record SequenceRunStateDto(
    Guid SequenceId,
    Guid RunId,
    SequenceRunState State,
    int? CurrentInstructionIndex,
    string? CurrentTargetName,
    DateTimeOffset StartedUtc,
    DateTimeOffset? CompletedUtc,
    int InstructionsCompleted,
    int InstructionsTotal,
    string? CurrentInstructionDescription,
    // #1068 — the sequencer's own duration model (see RunEtaEstimator), so the client no longer
    // re-derives an ETA from the stored body. Null until the run tree has loaded.
    double? EstimatedTotalSeconds = null,
    double? EstimatedRemainingSeconds = null,
    // Frames this run has filed so far (its §40 run session's count); 0 until the first lands.
    int FramesCaptured = 0,
    // How far the running instruction has got, 0–1, when it reports a fraction (cooling, a wait,
    // autofocus); null otherwise. Cleared when the next instruction starts.
    double? CurrentInstructionProgress = null,
    // #1596 — why the run ended without imaging ("target_skipped") or is waiting on the meridian
    // ("meridian"), or a flip the flight check refused ("meridian_refused", #1747), or it is held because
    // the mount stopped tracking ("tracking_lost", 2026-12-03: the client's safety alarm rings on it; it wins
    // over "meridian" and "meridian_refused" until the user's Resume) or because the camera's cooler stopped
    // ("cooler_stopped", 2026-12-21: it wins over the same two until the user's Resume); a Completed or Failed run
    // with a step, trigger or condition that failed ("instruction_failed": "A step failed in <target>: <error>",
    // plus "N steps failed in all." when more than one did; it wins over "target_skipped"), and a Failed run
    // the engine ended or whose plan did not load ("run_failed": "The run stopped on an error: ..." or "The
    // plan could not be loaded ..."), and a Failed run that gave up before its first step because the run before it did
    // not let go of the rig in time ("rig_not_free", #1185: the plan did not begin, so a client keeps it ready to start). Code is for clients to branch on, text is shown as-is. Both null
    // otherwise (a Stopped run never carries one).
    string? ReasonCode = null,
    string? ReasonText = null,
    // #1747 — whole seconds left on the meridian wait; set only with ReasonCode "meridian", null otherwise.
    int? MeridianWaitSecondsLeft = null,
    // #1589 — a flip is coming on a profile with no confirmed flip: true from its alert until the mount moves, through
    // the notice and the wait for the meridian, so a client that connects late can still warn. False otherwise.
    bool MeridianFlipUnconfirmed = false,
    // #1597 — the next meridian flip as the run's trigger sees it; null when no run is active.
    MeridianFlipStatusDto? MeridianFlip = null,
    // #1557 — the run ends as Stopped once the exposure in progress is filed.
    bool StopAfterFrame = false,
    // #1875 — the plan's own count: the sum of every served plan row's done count (GET /sequences/{id}/plan),
    // not the session's frames. A client re-reads the plan when it or CurrentBlockName changes.
    int PlanFramesDone = 0,
    // #1875 — the name of the plan entry whose block is in hand, also while the run is paused between two of its
    // steps; null when none is (the run's own start and end steps). Unlike CurrentTargetName it names a target-less block (Flats).
    string? CurrentBlockName = null,
    // #1185 — flats that Ara started by itself after a night: they do not stand in the way of a plan that a person
    // starts, which ends them first. False for every run that a person started.
    bool GivesWay = false,
    // #2344 — the run waits for a person to turn the camera to the target's angle (no rotator is connected): set only
    // while State is paused_awaiting_user, null otherwise.
    SequenceCameraTurnDto? CameraTurn = null);

/// <summary>#1875 — GET /api/v1/sequences/{id}/plan: the queued plan read off the rig. A read-only view of the
/// sequence (ADR 0018), never a format: the entries in queue order, from the running tree while a run exists,
/// else from the stored body. <c>RunId</c> is null until the sequence has run.</summary>
public sealed record SequencePlanDto(Guid SequenceId, Guid? RunId, IReadOnlyList<SequencePlanTargetDto> Targets);

/// <summary>One plan entry: a target block, or the Flats / Calibration block (<c>Calibration</c> true, no position).
/// <c>RaDeg</c>/<c>DecDeg</c> are J2000 degrees; <c>Gain</c> is null for the profile default; <c>Flats</c> is a
/// <see cref="SequencePlanFlats"/> token; <c>DawnProvider</c> is the NINA <c>$type</c> of the block's time stop.</summary>
public sealed record SequencePlanTargetDto(
    string Name,
    bool Calibration,
    double? RaDeg,
    double? DecDeg,
    int? Gain,
    string Flats,
    string? DawnProvider,
    IReadOnlyList<SequencePlanRowDto> Rows);

/// <summary>One loop of an entry (or one flat set): its filter, sub length, own count and own completed count.</summary>
public sealed record SequencePlanRowDto(string? FilterName, double? ExposureSeconds, int FramesTotal, int FramesDone);

/// <summary>The wire tokens of <see cref="SequencePlanTargetDto.Flats"/>.</summary>
public static class SequencePlanFlats {
    public const string None = "none";
    public const string AfterTarget = "after_target";
    public const string EndOfNight = "end_of_night";
    /// <summary>The text of the Annotation a target block set to End of night holds (the rig holds that choice nowhere else).</summary>
    public const string EndOfNightMarker = "Flats: end of night";
}

/// <summary>#2344 — what the run asks about the camera's angle. <c>TurnDeg</c> is the plan's angle minus the camera's, in
/// (-90, +90]: a frame turned by 180° is the same framing. It is what the by-hand rotation readout calls <c>delta_deg</c>, and
/// is more than <c>ToleranceDeg</c>, the profile's rotation tolerance. <c>RotatorNotConnected</c>: the rig has a rotator that
/// is not connected, so the person can connect it instead. Resume centers and looks again; Resume with
/// <c>keep_camera_angle</c> images this target at the angle the camera has.</summary>
public sealed record SequenceCameraTurnDto(
    string? TargetName,
    double PositionAngleDeg,
    double CameraAngleDeg,
    double TurnDeg,
    double ToleranceDeg,
    bool RotatorNotConnected);

/// <summary>#1597 — the run's next flip. State: due_at, waiting_for_exposure, flipping, auto_flip_off or none_tonight.</summary>
public sealed record MeridianFlipStatusDto(DateTimeOffset? ExpectedUtc, string State, string? Target);

/// <summary>Per-instruction progress payload (WS sequence.instruction_started / _complete / _failed).</summary>
public sealed record InstructionProgressDto(
    Guid SequenceId,
    Guid RunId,
    int InstructionIndex,
    string InstructionType,
    string? Description,
    string Status,
    DateTimeOffset Timestamp,
    string? FailureReason);

/// <summary>List item for /api/v1/sequences/templates per §38.6.</summary>
public sealed record SequenceTemplateDto(
    string Name,
    string Category,
    string? Description,
    bool IsBuiltIn,
    System.Text.Json.JsonElement Body);

/// <summary>POST /api/v1/sequences/templates/{name}/instantiate body.</summary>
public sealed record TemplateInstantiateRequestDto(
    string NewSequenceName,
    System.Text.Json.JsonElement? Parameters);

/// <summary>POST /api/v1/sequences/validate body (§38.5). Dry-run a raw body
/// through the schema validator without persisting anything.</summary>
public sealed record SequenceValidateRequestDto(
    System.Text.Json.JsonElement Body);

/// <summary>Result of POST /api/v1/sequences/validate. <c>Reason</c> is the
/// first schema problem when <c>Valid</c> is false, else null.</summary>
public sealed record SequenceValidationResultDto(
    bool Valid,
    string? Reason);



/// <summary>Result of POST /api/v1/sequences/{id}/share-export (§70.5). The share
/// JSON rides inline in <see cref="Manifest"/> — the client writes it straight to
/// the chosen `.araseq.json` file — mirroring the profile-share contract
/// (<c>ProfileShareDto</c>).</summary>
public sealed record SequenceShareDto(
    Guid SequenceId,
    string SequenceName,
    string ShareFormat,
    System.Text.Json.JsonElement Manifest,
    long PayloadBytes,
    // Null in v0.0.1: Manifest carries the share inline, so there is no payload
    // route to GET (mirrors ProfileShareDto.DownloadUrl).
    Uri? DownloadUrl);

/// <summary>POST /api/v1/sequences/{id}/resume optional body — §38.10 resume
/// options. <c>Recenter</c>: plate-solve + re-center the paused target before
/// imaging continues (null = true when the run is still on the same target it
/// paused on). <c>Refocus</c>: also run an autofocus sweep after the re-center
/// (null = false). Both are best-effort — a missing solver/equipment skips
/// gracefully and the resume proceeds with an honest notification. <c>KeepCameraAngle</c> (#2344): true answers the
/// run's <c>camera_turn</c> with "use the angle the camera has now"; the run does not ask again for this target. Only
/// for a run that asks, else 409 <c>camera-turn-not-asked</c>.</summary>
public sealed record SequenceResumeRequestDto(bool? Recenter, bool? Refocus, bool? KeepCameraAngle = null);

/// <summary>POST /api/v1/sequences/{id}/pause optional body (#2172). <c>AfterFrame</c>: true = let the
/// exposure in progress finish and be filed, then pause; null or false = pause now (the exposure in
/// progress stops, is not saved or counted, and is taken again on Resume).</summary>
public sealed record SequencePauseRequestDto(bool? AfterFrame);

/// <summary>POST /api/v1/sequences/{id}/run/items body — §38.9 live mid-run edit:
/// insert <c>Item</c> (a NINA-$type node, same schema as body nodes) into the
/// container addressed by <c>ParentPath</c> (child-index path over the body's
/// <c>Items</c> arrays, rooted at the body's top container). Null <c>Index</c>
/// appends. The position must be strictly after the parent's last started item.</summary>
public sealed record SequenceRunItemAddRequestDto(
    IReadOnlyList<int> ParentPath,
    int? Index,
    System.Text.Json.JsonElement Item);

/// <summary>DELETE /api/v1/sequences/{id}/run/items body — §38.9: remove the
/// not-yet-started node at <c>Path</c> from the live run and the stored body.</summary>
public sealed record SequenceRunItemRemoveRequestDto(IReadOnlyList<int> Path);

/// <summary>POST /api/v1/sequences/{id}/run/items/move body — §38.9: reorder the
/// not-yet-started node at <c>Path</c> to <c>NewIndex</c> within the same parent.
/// The destination must also be strictly after the parent's last started item.</summary>
public sealed record SequenceRunItemMoveRequestDto(
    IReadOnlyList<int> Path,
    int NewIndex);

/// <summary>POST /api/v1/sequences/{id}/run/fields body — #2168: change settings on the LIVE
/// run (and the stored body) while it runs or is paused, NINA-style: every step that starts
/// after the change uses the new value; the frame in hand and finished counts are kept.
/// Applied all-or-nothing. <c>BaseModifiedUtc</c>: the stored sequence's <c>modified_utc</c> the
/// client's paths were worked out against. When set and the plan has changed since (an item
/// added, removed or moved by someone else), nothing is applied and the answer is 409
/// <c>sequence-plan-changed</c>: positions in an old copy could point at a different item.</summary>
public sealed record SequenceRunFieldsRequestDto(
    IReadOnlyList<SequenceRunFieldChangeDto> Changes,
    DateTimeOffset? BaseModifiedUtc = null);

/// <summary>One field change. <c>Path</c> addresses a node like the other live edits (empty =
/// the body's top container). <c>Target</c>: <c>item</c> (the node itself), <c>condition</c> or
/// <c>trigger</c> (then <c>Index</c> picks it from the node's list). <c>Key</c> is the field's
/// name in the stored body; <c>Value</c> its new JSON value.</summary>
public sealed record SequenceRunFieldChangeDto(
    IReadOnlyList<int> Path,
    string Target,
    int? Index,
    string Key,
    System.Text.Json.JsonElement Value);

/// <summary>POST /api/v1/sequences/{id}/autoflats body — §48.1: the user's answer to
/// the "capture calibration tonight?" prompt. Choice: <c>panel_at_end</c> |
/// <c>sky_at_twilight</c> | <c>later</c>. Remember=true persists the choice as the
/// profile's calibration_capture_default ("later" persists as "never" per §48.2).
/// Replaces the Phase-7 sketch shape (run id / overrides) inside the no-consumer
/// window — the decide endpoint lands with this DTO.</summary>
public sealed record AutoFlatsDecisionRequestDto(string Choice, bool Remember);