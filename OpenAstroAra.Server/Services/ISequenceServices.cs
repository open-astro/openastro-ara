#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services;

// ────────────────────────────────────────────────────────────────────────────
// Phase 7 service interfaces per PORT_PLAYBOOK.md §8.1.
//
// Same pattern as the Phase 6 equipment services: interfaces land here,
// implementations land per area as the underlying NINA sequencer engine is
// migrated off WPF threading. Endpoints return 501 NotImplemented until the
// implementations are registered.
// ────────────────────────────────────────────────────────────────────────────

/// <summary>
/// Replaces NINA's <c>ISequenceMediator</c>. CRUD + lifecycle ownership for
/// stored sequences; runtime control delegates to <see cref="ISequencerService"/>.
/// </summary>
public interface ISequenceService {
    Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct);
    Task<SequenceDto?> GetAsync(Guid id, CancellationToken ct);
    Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>§38 — mutating a sequence with an ACTIVE run is refused at the daemon
    /// (the endpoint maps <c>RunActive</c> to 409): a second client or bare curl must
    /// not rewrite the file out from under a live executor. The client's probe-first
    /// guards remain UX sugar on top of this invariant.</summary>
    Task<SequenceUpdateResult> UpdateAsync(Guid id, SequenceUpdateRequestDto request, CancellationToken ct);

    /// <summary>§38 — same active-run refusal as <see cref="UpdateAsync"/>.</summary>
    Task<SequenceDeleteResult> DeleteAsync(Guid id, CancellationToken ct);

    /// <summary>§70.5 share-export. Returns null for an unknown id (the endpoint maps
    /// that to 404); otherwise a share carrying the sequence body inline in
    /// <c>Manifest</c>, mirroring the profile-share contract.</summary>
    Task<SequenceShareDto?> ShareExportAsync(Guid id, CancellationToken ct);

    /// <summary>§38.9 — persist the live run's CURRENT body (re-serialized from the
    /// executor's in-memory tree after an accepted live edit). Deliberately bypasses
    /// the active-run refusal of <see cref="UpdateAsync"/>: only
    /// <see cref="ISequencerService"/>'s live-edit path calls this, AFTER mutating
    /// the tree — persisting the re-serialized tree (rather than patching JSON)
    /// keeps file and executor identical by construction, including Newtonsoft's
    /// <c>$id</c>/<c>$ref</c> numbering. Returns the updated dto, or null when the
    /// sequence file is missing/unreadable (the caller rolls the tree op back).</summary>
    Task<SequenceDto?> ReplaceRunBodyAsync(Guid id, System.Text.Json.JsonElement body, CancellationToken ct);
}

/// <summary>§38.9 — outcome of a live mid-run edit, mapped by the endpoint:
/// <c>Applied</c> → 200; <c>NoActiveRun</c> → 409 (edit the sequence normally);
/// <c>RunNotMutable</c> → 409 (run winding down / terminal); <c>ItemAlreadyStarted</c>
/// → 409; <c>InvalidPath</c>/<c>InvalidItem</c> → 422; <c>PersistFailed</c> → 500;
/// <c>PlanChanged</c> → 409 (the client's copy is older than the stored plan).</summary>
public enum SequenceLiveEditOutcome {
    Applied,
    NoActiveRun,
    RunNotMutable,
    ItemAlreadyStarted,
    InvalidPath,
    InvalidItem,
    PersistFailed,
    PlanChanged,
}

/// <summary>§38.9 — live-edit result. <c>Sequence</c> is the updated stored dto on
/// <c>Applied</c>; <c>Reason</c> carries the specific refusal detail otherwise.</summary>
public sealed record SequenceLiveEditResult(
    SequenceLiveEditOutcome Outcome,
    string? Reason = null,
    SequenceDto? Sequence = null);

/// <summary>§38 — outcome of a sequence delete. Split three ways (not a bool) so the
/// endpoint can tell "gone" (404) from "refused: a live run owns this file" (409) —
/// mirrors <see cref="PackageDeleteResult"/>.</summary>
public enum SequenceDeleteResult {
    Deleted,
    NotFound,
    RunActive,
}

/// <summary>§38 — outcome of a sequence update. <c>RunActive</c> = refused (409);
/// otherwise <c>Sequence</c> is the updated dto, or null for an unknown id (404).</summary>
public sealed record SequenceUpdateResult(SequenceDto? Sequence, bool RunActive) {
    public static readonly SequenceUpdateResult NotFound = new(null, false);
    public static readonly SequenceUpdateResult Refused = new(null, true);
}

/// <summary>2026-12-03 review — <see cref="ISequencerService.RunsNeedingTrackingAsync"/>'s answer.</summary>
public sealed record TrackingRuns(IReadOnlyList<Guid> Holdable, IReadOnlyList<Guid> UserPaused, int Unfinished) {
    public static readonly TrackingRuns None = new([], [], 0);
}

/// <summary>#2368 — see <see cref="ISequencerService.WaitsForTheSky"/>.</summary>
public enum SkyHold {
    /// <summary>The sky does not hold it.</summary>
    None,
    /// <summary>The safety engine takes it on by itself when it is safe again.</summary>
    GoesOnByItself,
    /// <summary>Only a person's Resume takes it on.</summary>
    WaitsForThePerson,
}

/// <summary>
/// Runtime control. Wraps the legacy <c>ISequencer</c> with a thread-safe
/// async API; emits §60.9 WS events for every state transition.
/// </summary>
public interface ISequencerService {
    Task<SequenceRunStateDto?> GetRunStateAsync(Guid id, CancellationToken ct);
    /// <summary>When the user last pressed Resume on a run; null when they have not. Equipment faults before it no
    /// longer count towards "this device keeps failing".</summary>
    DateTimeOffset? LastUserResumeUtc => null;

    /// <summary>#2344 — how many times a run was started or taken on again, by a person or by Ara, and how many times a
    /// re-center for a run ended. Each time a go-to may have turned tracking on, or may do so next: a watch that stopped the mount has to
    /// look again.</summary>
    long RunsSetGoing => 0;

    /// <summary>#2344 — a re-center for a run that waits has ended, whatever came of it (<see cref="RunsSetGoing"/>).</summary>
    void NoteRecenterEnded() { }
    /// <summary>#1875 — the queued plan: from the running tree while a run exists, else from the stored body; null for an unknown sequence.</summary>
    Task<SequencePlanDto?> GetPlanAsync(Guid id, CancellationToken ct);
    Task<OperationAcceptedDto> StartAsync(Guid id, SequenceStartRequestDto request, string? idempotencyKey, CancellationToken ct);
    /// <summary>Whether the stored plan moves the mount (an enabled go-to, Center and Rotate, park, Find Home, or a
    /// meridian flip or drift re-centre trigger); false for an unknown plan or one that does not load.</summary>
    Task<bool> PlanMovesMountAsync(Guid id, CancellationToken ct) => Task.FromResult(false);
    /// <summary>§38 / #2172 — the user's Pause: the exposure in progress stops at once, is not saved or
    /// counted, and is taken again on Resume.</summary>
    Task<OperationAcceptedDto> PauseAsync(Guid id, string? idempotencyKey, CancellationToken ct) =>
        PauseAsync(id, afterFrame: false, idempotencyKey, ct);
    /// <summary>#2172 — with <paramref name="afterFrame"/> the exposure in progress finishes and is filed,
    /// then the run pauses ("Pause after this frame"); without it, as <c>PauseAsync(id, key, ct)</c>.</summary>
    Task<OperationAcceptedDto> PauseAsync(Guid id, bool afterFrame, string? idempotencyKey, CancellationToken ct);
    /// <summary>§38.10 — resume a paused run. <paramref name="request"/> carries the
    /// resume options (re-center / refocus); null = defaults (re-center when still
    /// on the same target, no refocus). The re-center/refocus run BEFORE the pause
    /// gate releases (the engine stays suspended, so the rig is idle), bounded and
    /// best-effort — the release is never starved by a solve/AF fault.</summary>
    Task<OperationAcceptedDto> ResumeAsync(Guid id, SequenceResumeRequestDto? request, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> SkipAsync(Guid id, string? idempotencyKey, CancellationToken ct);

    /// <summary>Ends the target the run is on (every frame of it), or its Flats or Calibration block, so the
    /// plan goes on with the next entry; a paused run stays paused before it. <see cref="SkipAsync"/> ends
    /// only the step in hand, so a loop takes its next frame of the same target. Null when no target is in
    /// hand: no active run, or it is in its own start or end steps.</summary>
    Task<OperationAcceptedDto?> SkipTargetAsync(Guid id, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> AbortAsync(Guid id, string? idempotencyKey, CancellationToken ct);
    Task<OperationAcceptedDto> StopAsync(Guid id, string? idempotencyKey, CancellationToken ct);

    /// <summary>#1557 — finish and file the exposure in progress, then end the run as Stopped. Server state,
    /// so it holds through a client disconnect. With no exposure in progress the run stops now.</summary>
    Task<OperationAcceptedDto> StopAfterFrameAsync(Guid id, string? idempotencyKey, CancellationToken ct) =>
        StopAsync(id, idempotencyKey, ct);

    /// <summary>
    /// §29 — abort every still-running sequence (the disk-space monitor's "abort on critical" policy uses this
    /// so a full disk halts capture rather than failing frame-by-frame). Returns the count of runs asked to abort.
    /// </summary>
    Task<int> AbortActiveRunsAsync(CancellationToken ct);

    /// <summary>
    /// §35 — arm the instruction-boundary pause gate on every active run (the safety-reaction engine's
    /// <c>pause_and_park</c> action). Unlike <see cref="PauseAsync"/> this is a daemon-automated action, so it
    /// deliberately does NOT count as §58.12 user activity. Returns the ids of the runs a pause was requested
    /// on, so the caller can resume exactly those runs when conditions clear.
    /// </summary>
    Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(CancellationToken ct);

    /// <summary>
    /// §42.2 — like <see cref="PauseActiveRunsAsync(CancellationToken)"/>, with custody rules for a pause
    /// that another daemon reaction may need to take over. <paramref name="adoptable"/> marks the runs THIS
    /// call pauses as adoptable: a later daemon pause (the safety engine going unsafe, say) reports them
    /// among its own ids and so resumes them when conditions clear, instead of leaving them parked behind
    /// a pause whose own release can never come (the star-lost watch waits for guide steps that a parked,
    /// stopped guider will never send). Every call also adopts runs already paused with that flag. A
    /// user's pause, also one whose frame still runs, and a PausedAwaitingUser debt are never adopted.
    /// </summary>
    Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(bool adoptable, CancellationToken ct);

    /// <summary>
    /// #2169 — like <see cref="PauseActiveRunsAsync(bool, CancellationToken)"/>, and
    /// <paramref name="interruptFrames"/> also stops the LIGHT frame in progress: it is not saved or
    /// counted and is taken again on Resume. The guider asks for it when guiding was on at a link loss,
    /// without making the pause adoptable. An adoptable pause always stops the frame.
    /// </summary>
    Task<IReadOnlyList<Guid>> PauseActiveRunsAsync(bool adoptable, bool interruptFrames, CancellationToken ct);

    /// <summary>The sequences whose run is in progress (starting, running, paused, or parked awaiting the
    /// user; not terminal and not already aborting): a read-only look for callers that would disturb a
    /// run, such as a manual slew. A parked run counts on purpose: moving the mount under it changes what
    /// Resume continues into. Empty when nothing runs.</summary>
    Task<IReadOnlyList<Guid>> ActiveRunIdsAsync(CancellationToken ct);

    /// <summary>Every sequence whose run is not terminal: <see cref="ActiveRunIdsAsync"/> plus a run that is
    /// aborting. For a caller that must wait until the run is over (restart when idle).</summary>
    Task<IReadOnlyList<Guid>> UnfinishedRunIdsAsync(CancellationToken ct);

    /// <summary>Whether any run is not terminal (<see cref="UnfinishedRunIdsAsync"/> is not empty), read without
    /// waiting: the Session's reading in <see cref="RigOccupancy"/>.</summary>
    bool HasUnfinishedRun { get; }

    /// <summary>#1185 — whether a Start of plan <paramref name="id"/> would begin no run now: it runs already (the Start is
    /// answered and starts nothing), or the run of another plan is not over (the Start is refused). Flats that Ara started by
    /// itself do not count: they give way.</summary>
    bool StartBeginsNothing(Guid id);

    /// <summary>#1589 — a start of guiding from the guider panel has ended. A paused run stays paused: the user is told so
    /// when the start worked, and a run held by a failure gets its full unattended-shutdown wait again: a calibration takes
    /// minutes.</summary>
    Task PanelGuidingStartEndedAsync(bool guiding, CancellationToken ct) => Task.CompletedTask;

    /// <summary>
    /// §35 — resume the given runs (the safety engine's auto-resume when conditions turn safe again). Same
    /// CAS + gate-release semantics as <see cref="ResumeAsync"/> but daemon-automated (no §58.12 user-activity
    /// signal), and it never resurrects a <c>PausedAwaitingUser</c> run — that state means a human is owed and
    /// only an explicit user command clears it. Returns the count of runs whose gate was released.
    /// <para>#2368 — this one is for every reaction but the safety engine. It leaves a run paused when the sky reads unsafe or
    /// turned unsafe during the pause (<see cref="WaitsForTheSky"/>): the mount may be in the weather's park.</para>
    /// </summary>
    Task<int> ResumeRunsAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct);

    /// <summary>#2368 — the same. <paramref name="bySafety"/>: the safety engine lets its own runs go on. It has judged the sky
    /// and unparked the mount, so the sky does not hold them.</summary>
    Task<int> ResumeRunsAsync(IReadOnlyCollection<Guid> ids, bool bySafety, CancellationToken ct);

    /// <summary>#2368 — whether run <paramref name="id"/>, which Ara paused, stays paused because the sky was unsafe during the
    /// pause, and who takes it on then.</summary>
    SkyHold WaitsForTheSky(Guid id) => SkyHold.None;

    /// <summary>
    /// #1901 — the bad weather paused the given runs on a rig with a dome, or on one where nothing watches the weather any
    /// more. From now on, until somebody releases it, such a run goes on only when the dome is not in the way
    /// (<see cref="SafetyReactionService.DomeInTheWay"/>): a person's Resume is refused with <c>dome-not-open</c>, and a
    /// daemon's resume leaves it paused. Only a run the daemon paused is marked. Returns every run that waits like that now,
    /// earlier ones too, but none that only a person takes on.
    /// </summary>
    Task<IReadOnlyList<Guid>> MarkPausedBehindDomeAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct) =>
        Task.FromResult<IReadOnlyList<Guid>>([]);

    /// <summary>
    /// #2067 — a person pressed Stop Mount: every active run is paused as <see cref="PauseActiveRunsAsync(CancellationToken)"/>
    /// pauses it, and from then on only a person's Resume takes it on. A run that Ara had paused itself (weather, a lost guide star)
    /// becomes theirs too: Ara's own resume would move the mount they stopped. A countdown to the unattended shutdown ends: somebody
    /// is there. Quick, and sends nothing to the rig.
    /// </summary>
    Task HoldRunsAfterMountStopAsync(CancellationToken ct);

    /// <summary>#2067 — whether run <paramref name="id"/> waits for a person's Resume because a person stopped the mount
    /// (<see cref="HoldRunsAfterMountStopAsync"/>).</summary>
    bool WaitsAfterMountStop(Guid id) => false;

    /// <summary>#2409 — whether run <paramref name="runId"/> of <paramref name="id"/> waits for the person because of a failure:
    /// not for a pause of theirs, a plan's own prompt, or a run that their Stop Mount holds. Only such a wait has an
    /// unattended-shutdown countdown.</summary>
    bool WaitsBecauseOfFailure(Guid id, Guid runId) => false;

    /// <summary>
    /// §42.2 — which of <paramref name="ids"/> are still under daemon pause custody (a safety or
    /// star-lost pause the user has neither resumed, re-paused nor stopped): Paused, or still Running
    /// with the daemon's pause pending at the next instruction boundary. The star-lost recovery asks
    /// before it probes, stops guiding and slews: an empty answer means the user acted and the
    /// episode is theirs now.
    /// </summary>
    Task<IReadOnlyList<Guid>> DaemonPausedRunsAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct);

    /// <summary>#2406 — the caller paused <paramref name="ids"/> and will not resume them: only a person's Resume ends the pause
    /// (a full disk, a device that did not come back). An adoptable pause is the star-lost watch's, which may still end it, so it
    /// stays Ara's; <paramref name="alsoAdoptable"/>: the caller made it. The good
    /// weather does not end it then, and the caller still can (guiding that ran away and works again).</summary>
    void LeaveToThePerson(IReadOnlyCollection<Guid> ids, bool alsoAdoptable) { }

    /// <summary>#2459 — whether run <paramref name="id"/> is paused by the person, or since <see cref="LeaveToThePerson"/>: the good
    /// weather does not take it on.</summary>
    bool OnlyAPersonEndsThePause(Guid id) => false;

    /// <summary>#2355 — a run waits for a person because nobody can say on which side the mount is, with its target past the
    /// meridian.</summary>
    bool AsksAboutTheMountsSide => false;

    /// <summary>The runs that the weather reaction has paused and has not let go of. A device that is lost meanwhile joins that
    /// pause (<see cref="FaultReactionService"/>).</summary>
    IReadOnlyList<Guid> RunsPausedForTheWeather() => [];

    /// <summary>A device was lost during the pause of <paramref name="ids"/>, and Ara does not look for it any more. From now on
    /// the weather reaction leaves these runs paused too: only a person's Resume takes them on.</summary>
    void LeaveToThePersonWithoutADevice(IReadOnlyCollection<Guid> ids) { }

    /// <summary>Whether run <paramref name="id"/> waits for the person's Resume since
    /// <see cref="LeaveToThePersonWithoutADevice"/>.</summary>
    bool WaitsWithoutADevice(Guid id) => false;

    /// <summary>
    /// #2406 — calls <paramref name="stopTracking"/> when every active run stands still until a person presses Resume: a
    /// person's Pause, a <c>WaitForUser</c> step, a question, a failure that asks for them. Null = there is no such run, or one
    /// still goes on, and nothing was stopped; else whether the mount took the stop. The person's next Resume then turns the
    /// tracking on before anything else, and a meridian flip that is due comes before the next frame.
    /// </summary>
    Task<bool?> StopTrackingWhileAPersonIsAwaitedAsync(Func<bool> stopTracking, CancellationToken ct) => Task.FromResult<bool?>(null);

    /// <summary>
    /// 2026-12-03 — hold the given runs for the user with a reason (the mount stopped tracking): each run
    /// still Running, or Paused by the daemon, lands in <c>PausedAwaitingUser</c> with
    /// <paramref name="reasonCode"/> / <paramref name="reasonText"/> on its state and its
    /// <c>sequence.paused</c> frame, and only the user's Resume releases it (the §58.12 clock starts). A
    /// pause the user owns is left alone. Returns how many runs were held.
    /// </summary>
    Task<int> HoldRunsForUserAsync(IReadOnlyCollection<Guid> ids, string reasonCode, string reasonText, CancellationToken ct) =>
        Task.FromResult(0);

    /// <summary>
    /// 2026-12-03 review — the unfinished runs that need the mount to track: a LIGHT frame is still ahead (in
    /// flight, not yet taken, or inside a loop that is still running). A darks, bias or flats plan does not.
    /// <see cref="TrackingRuns.Holdable"/>: Running, or Paused by the daemon (any reaction);
    /// <see cref="TrackingRuns.UserPaused"/>: paused by the user, or already waiting for the user.
    /// <see cref="TrackingRuns.Unfinished"/> counts every unfinished run, whether it needs tracking or not.
    /// </summary>
    Task<TrackingRuns> RunsNeedingTrackingAsync(CancellationToken ct) => Task.FromResult(TrackingRuns.None);

    /// <summary>
    /// 2026-12-03 review — <see cref="PauseActiveRunsAsync(bool, bool, CancellationToken)"/> (not adoptable)
    /// for <paramref name="ids"/> only: a run that is Running gets the daemon's pause; one already paused is
    /// left with its owner. Returns the ids this call paused.
    /// </summary>
    Task<IReadOnlyList<Guid>> PauseRunsAsync(IReadOnlyCollection<Guid> ids, bool interruptFrames, CancellationToken ct) =>
        Task.FromResult<IReadOnlyList<Guid>>([]);

    /// <summary>
    /// §42.2 — skip the target of every active run (the guider-fault flow's <c>skip_target</c> action), or
    /// the step in hand of a run that is on none. A Flats or Calibration block goes on: it needs no guiding. As <see cref="SkipTargetAsync"/> per run, but
    /// daemon-automated (no §58.12 user-activity signal). Returns how many runs it skipped something of: a run with no
    /// step in hand (between two steps, before the first) is not counted.
    /// </summary>
    Task<int> SkipActiveRunsAsync(CancellationToken ct);

    /// <summary>
    /// §35 — the run's live target coordinates (a deep-sky container, or a Simple Mode block with
    /// a slew or AboveHorizonCondition), or null when the run/plan carries none
    /// (a plan with no coordinate-bearing target container, or an unknown run). A deep-sky
    /// container is found first and, with none running, the first one wins whatever its status.
    /// Only for Simple Mode blocks is the RUNNING block preferred, else the first block not yet
    /// run. Best-effort read of the live plan tree; the safety engine's
    /// auto-resume re-centering consumes this.
    /// </summary>
    Task<OpenAstroAra.Astrometry.Coordinates?> GetActiveTargetCoordinatesAsync(Guid id, CancellationToken ct);

    /// <summary>§38.9 — insert a new pending item into the LIVE run's tree (and the
    /// stored body) while the run executes. Only positions strictly after the
    /// parent's last started item are accepted; the engine picks the item up at
    /// the next instruction boundary.</summary>
    /// <para>All three live-edit ops accept an optional Idempotency-Key: a retry
    /// after a lost response replays the original outcome instead of applying
    /// the mutation twice against a live run that's hard to undo.</para>
    Task<SequenceLiveEditResult> AddRunItemAsync(Guid id, SequenceRunItemAddRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>§38.9 — remove a not-yet-started item from the live run + stored
    /// body. The currently-running item is refused (skip it first).</summary>
    Task<SequenceLiveEditResult> RemoveRunItemAsync(Guid id, SequenceRunItemRemoveRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>§38.9 — reorder a not-yet-started item within its parent, to a
    /// position strictly after the parent's last started item.</summary>
    Task<SequenceLiveEditResult> MoveRunItemAsync(Guid id, SequenceRunItemMoveRequestDto request, string? idempotencyKey, CancellationToken ct);

    /// <summary>#2168 — change settings (exposure time, a loop's count, …) on the live run and
    /// the stored body. Steps that start later use the new values; the frame in hand keeps its
    /// own, and run counters (frames taken, loops done) are never written. All-or-nothing.</summary>
    Task<SequenceLiveEditResult> SetRunFieldsAsync(Guid id, SequenceRunFieldsRequestDto request, string? idempotencyKey, CancellationToken ct);
}

/// <summary>Templates per §38.6 / §38.7 — built-ins + user-saved.</summary>
public interface ISequenceTemplateService {
    Task<IReadOnlyList<SequenceTemplateDto>> ListAsync(CancellationToken ct);
    Task<SequenceDto> InstantiateAsync(string templateName, TemplateInstantiateRequestDto request, CancellationToken ct);
}


/// <summary>Auto-flats interactive prompt per §48. Captures user decision mid-sequence.</summary>
public interface IAutoFlatsService {
    Task<OperationAcceptedDto> ProvideDecisionAsync(Guid sequenceId, AutoFlatsDecisionRequestDto request, string? idempotencyKey, CancellationToken ct);
}

/// <summary>
/// Calibration session inventory + matching flats generation (§39). Reads from
/// the §40 frame repository to figure out what filters/exposures were used per
/// session, then generates a corresponding flat-capture sequence on request.
/// </summary>
public interface ICalibrationService {
    Task<CursorPage<CalibrationSessionDto>> ListSessionsAsync(int limit, string? cursor, CancellationToken ct);
    Task<CalibrationSessionDto?> GetSessionAsync(Guid id, CancellationToken ct);
    Task<GeneratedFlatSequenceDto> GenerateMatchingFlatsAsync(Guid sessionId, MatchingFlatsRequestDto request, string? idempotencyKey, CancellationToken ct);
}

/// <summary>Dark library builder + state (§39 / §63).</summary>
public interface IDarkLibraryService {
    Task<OperationAcceptedDto> StartBuildAsync(DarkLibraryBuildRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<DarkLibraryStateDto> GetStatusAsync(CancellationToken ct);
    /// <summary>#1757 — the library of one camera: its own groups plus the legacy (camera-less) ones. Null
    /// <paramref name="camera"/> means the connected main camera; with none connected, every group.</summary>
    Task<DarkLibraryStateDto> GetStatusAsync(string? camera, CancellationToken ct);
    Task<IReadOnlyList<DarkLibraryEntryDto>> ListEntriesAsync(CancellationToken ct);
}

/// <summary>Mosaic plan + per-panel progress (§47).</summary>
public interface IMosaicService {
    Task<CursorPage<MosaicDto>> ListAsync(int limit, string? cursor, CancellationToken ct);
    Task<MosaicDto?> GetAsync(Guid id, CancellationToken ct);
    Task<MosaicDto> CreateAsync(MosaicCreateRequestDto request, string? idempotencyKey, CancellationToken ct);
    Task<bool> DeleteAsync(Guid id, CancellationToken ct);
    Task<IReadOnlyList<MosaicPanelDto>> GetPanelsAsync(Guid mosaicId, CancellationToken ct);
    Task<MosaicProgressDto?> GetProgressAsync(Guid mosaicId, CancellationToken ct);
}