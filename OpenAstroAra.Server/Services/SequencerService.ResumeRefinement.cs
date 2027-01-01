#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Camera;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.SafetyMonitor;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using System;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §38.10 — resume refinement: when a user resumes a run that paused on the
/// SAME target it is still on, pointing (and focus) may have drifted while the
/// rig sat idle — so a plate-solve + re-center (and, on request, an autofocus
/// sweep) run BEFORE the pause gate releases, while the engine is suspended
/// and the equipment free. Mirrors the §35 safety auto-resume's
/// <c>TryRecenterQuietlyAsync</c> semantics: bounded, best-effort, honest
/// notifications, and the gate release is NEVER starved by a solve/AF fault.
/// The §35 path itself (<see cref="ResumeRunsAsync"/>) is untouched.
/// </summary>
public sealed partial class SequencerService {

    private readonly Func<ICenteringService?>? _centeringResolver;
    private readonly Func<IAutofocusExecutor?>? _autofocusResolver;
    private TargetRecenter? _recenter;

    /// <summary>The shared re-center (horizon guard + bounded CenterOnTarget), built lazily over
    /// the resolver so a test's resolver swap is honoured.</summary>
    private TargetRecenter Recenter => _recenter ??= new TargetRecenter(() => _centeringResolver?.Invoke(), _profileStore, mount: MountStops);

    /// <summary>Bound on the pre-release re-center (mirrors §35's RecenterTimeout);
    /// internal-settable so tests can trip the timeout quickly.</summary>
    internal TimeSpan ResumeRecenterTimeout { get; set; } = TimeSpan.FromMinutes(5);

    /// <summary>
    /// Start the §38.10 refinement when it applies. True = a background task now
    /// owns the gate release; false = the caller releases the gate as usual
    /// (options declined it, the plan moved past the paused target, no centering
    /// service is wired, or another refinement already owns the release).
    /// </summary>
    private bool TryBeginResumeRefinement(Guid id, RunState run, SequenceResumeRequestDto? request) {
        if (WantsRefinement(id, run, request) is not { } wanted) {
            return false;
        }
        if (!run.TryClaimResumeRefinement()) {
            LogResumeRefinementSkipped(id, "another refinement already owns the gate release");
            return false;
        }

        _ = Task.Run(() => ResumeRefinementAsync(id, run, wanted.Target, wanted.Recenter, wanted.Refocus), CancellationToken.None);
        return true;
    }

    /// <summary>What <paramref name="request"/> asks for before the plan goes on, and can be done; null = nothing.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The resolver probes run on the request path between the resume CAS and the gate release; any escape would fail the HTTP request with the gate never released. A probe fault degrades to plain-resume. CA1031's log-and-recover boundary applies.")]
    private (ISequenceContainer Target, bool Recenter, bool Refocus)? WantsRefinement(Guid id, RunState run, SequenceResumeRequestDto? request) {
        var recenter = request?.Recenter ?? true;
        var refocus = request?.Refocus ?? false;
        if (!recenter && !refocus) return null;
        // #1890 — every skip below says why; a silent skip hid a broken refinement for a whole night.

        // Consume the pause snapshot regardless of outcome — it describes THIS
        // pause episode only.
        var paused = run.PausedTarget;
        run.PausedTarget = null;
        if (paused is null) {
            LogResumeRefinementSkipped(id, "no target was found at the pause");
            return null;
        }
        var current = run.Root is ISequenceContainer root ? FindActiveTarget(root) : null;
        if (!ReferenceEquals(paused, current)) {
            // The plan moved on (or the target finished) — a re-center here
            // would slew BACKWARDS to the old target.
            LogResumeRefinementSkipped(id, "the plan moved on from the paused target");
            return null;
        }
        // Resolver probes are guarded here too (review #873 r3): this runs
        // synchronously inside ResumeAsync AFTER the Paused→Running CAS but
        // BEFORE any Gate.Resume() — a throwing resolver (factory fault,
        // disposed provider during shutdown) escaping would 500 the request
        // with the gate never released. On a probe fault: no refinement, and
        // the caller releases the gate as usual.
        bool wantsCentering, wantsFocus;
        try {
            wantsCentering = recenter && _centeringResolver?.Invoke() is not null;
            wantsFocus = refocus && _autofocusResolver?.Invoke() is not null;
        } catch (Exception ex) {
            LogResumeRefinementProbeFailed(ex, id);
            return null;
        }
        if (!wantsCentering && !wantsFocus) {
            LogResumeRefinementSkipped(id, "no centering or autofocus service is wired for what was asked");
            return null;
        }
        return (paused, wantsCentering, wantsFocus);
    }

    private async Task ResumeRefinementAsync(Guid id, RunState run, ISequenceContainer target, bool recenter, bool refocus) {
        try {
            CancellationToken runToken;
            try {
                runToken = run.Cts.Token;
            } catch (ObjectDisposedException) {
                return; // run reached terminal + disposed — nothing to refine
            }
            while (true) {
                var stopsAtResume = run.MountStopsAtResume;
                await RefineOnceAsync(id, run, target, recenter, refocus, stopsAtResume, runToken).ConfigureAwait(false);
                if (runToken.IsCancellationRequested || run.MountStopsAtResume == stopsAtResume) {
                    return;
                }
                // #2067 — a stop of the mount, and then another Resume while this one still held the gate (an autofocus that is
                // cut short takes the focuser back first): it starts from the beginning, with what the newest Resume asks for.
                (recenter, refocus) = (run.LastResume?.Recenter ?? true, run.LastResume?.Refocus ?? false);
                if ((!recenter && !refocus) || run.Root is not ISequenceContainer root || !ReferenceEquals(target, FindActiveTarget(root))) {
                    return; // or the target was skipped meanwhile: the next one has its own go-to
                }
            }
        } finally {
            // The one release this task owns — imaging continues no matter how
            // the refinement went.
            EndResumeRefinement(id, run, target);
        }
    }

    /// <summary>What one Resume does before the plan goes on. It ends when the mount is stopped after
    /// <paramref name="stopsAtResume"/>, the mount's stop count at that Resume (#2067).</summary>
    // Best-effort boundary: solver/AF/driver code can throw anything; every
    // outcome must end in Gate.Resume() with an honest notification, never a
    // faulted background task. CA1031's log-and-recover boundary applies.
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Pre-release refinement boundary: centering/autofocus faults must degrade to a resume-with-warning, never fault the background task or starve the gate release. CA1031's log-and-recover boundary applies.")]
    private async Task RefineOnceAsync(Guid id, RunState run, ISequenceContainer target, bool recenter, bool refocus, long? stopsAtResume,
            CancellationToken runToken) {
        var centeringOutcome = "skipped";
        var focusOutcome = refocus ? "failed" : "skipped";
        if (!await WaitForGuiderStartAsync(id, run, runToken).ConfigureAwait(false)) {
            return;
        }
        await EmitResumeRecenteringAsync(id, run, recenter, refocus);

        // §38.10a altitude guard + bounded re-center, through the ONE shared TargetRecenter
        // (also the §35 safety auto-resume's and the §42.2 star-lost recovery's). During a long
        // pause the target may have sunk below the horizon limit; re-centering (and refocusing)
        // on it would waste minutes of rig time on a target the plan's altitude conditions are
        // about to abandon. Unknown altitude proceeds — the guard only ever SKIPS work.
        var coords = OpenAstroAra.Sequencer.Utility.ItemUtility.BlockTargetCoordinates(target);
        if (coords is not null && MoveAdmission.TargetTooLow(MoveAsker.ResumeRefinement, _profileStore, coords, _logger) is { } low) {
            LogResumeTargetTooLow(id, low.AltitudeDeg, low.LimitDeg);
            await NotifyTargetTooLowAsync(low.AltitudeDeg, low.LimitDeg, recenter, refocus).ConfigureAwait(false);
            return; // finally releases the gate; the plan's conditions decide what's next
        }

        if (recenter && coords is not null) {
            LogResumeRecenterStarted(id);
            await StopGuidingForRecenterAsync(id, run, runToken).ConfigureAwait(false);
            var result = await Recenter.RecenterAsync(coords, ResumeRecenterTimeout, runToken, stopsAtResume).ConfigureAwait(false);
            switch (result.Outcome) {
                case TargetRecenterOutcome.MountStopped:
                    HoldAfterMountStopped(id, run, stopsAtResume, result.StoppedByPerson);
                    return;
                case TargetRecenterOutcome.Cancelled:
                    return; // abort/stop — the finally still releases the gate
                case TargetRecenterOutcome.Recentered:
                    centeringOutcome = "recentered";
                    break;
                case TargetRecenterOutcome.Timeout:
                    LogResumeRecenterTimedOut(id);
                    centeringOutcome = "timeout";
                    break;
                case TargetRecenterOutcome.Unconfigured:
                    LogResumeRecenterUnconfigured(id);
                    centeringOutcome = "unconfigured";
                    break;
                case TargetRecenterOutcome.NoCenteringService:
                    centeringOutcome = "skipped";
                    break;
                default:
                    LogResumeRecenterFailed(id);
                    centeringOutcome = "failed";
                    break;
            }
        }

        await using var stop = new MountStopWatch(MountStops(), runToken, stopsAtResume);
        if (refocus && !stop.Stopped) {
            IAutofocusExecutor? autofocus = null;
            try {
                autofocus = _autofocusResolver?.Invoke();
            } catch (Exception ex) {
                LogResumeRefocusFailed(ex, id);
            }
            if (autofocus is null) {
                focusOutcome = "skipped";
            } else {
                try {
                    var converged = await autofocus.RunAutofocusAsync(
                        new Progress<ApplicationStatus>(_ => { }), stop.Token).ConfigureAwait(false);
                    focusOutcome = converged ? "focused" : "failed";
                    if (converged && !stop.Stopped && autofocus.CurrentFocus is { } place && NextPlannedAutofocus(target) is { } planned) {
                        planned.FocusedByResume = new ResumeFocus(DateTimeOffset.UtcNow, place);
                        run.FocusedStep = planned;
                    }
                } catch (OperationCanceledException) when (runToken.IsCancellationRequested) {
                    return;
                } catch (Exception ex) when (!stop.Stopped) {
                    LogResumeRefocusFailed(ex, id);
                    focusOutcome = "failed";
                } catch (Exception) {
                    // the stop ended it: below
                }
            }
        }

        if (stop.Stopped) {
            HoldAfterMountStopped(id, run, stopsAtResume, stop.ByPerson);
            return; // nothing says that the run goes on
        }
        await NotifyResumeRefinementAsync(centeringOutcome, focusOutcome, refocus).ConfigureAwait(false);
    }

    /// <summary>#2067 — the mount was stopped while Resume centered or focused: it stands where the stop left it, not on the
    /// target. Whatever the plan does next would move it or image there, so the run waits. A person's stop is their ordinary
    /// pause; when a reaction of the daemon stopped the mount and did not pause the run, nobody is there and the user is asked
    /// for. Another Resume since then answers the stop: nothing is held.</summary>
    private void HoldAfterMountStopped(Guid id, RunState run, long? stopsAtResume, bool byPerson) {
        LogResumeMountStopped(id);
        if (run.MountStopsAtResume != stopsAtResume) {
            return;
        }
        if (byPerson) {
            run.HeldByMountStop = true;
            run.RequestDaemonPause(interruptFrames: false);
        } else if (!run.PauseAskedDuringRefinement) {
            run.RequestHoldForUser();
        }
    }

    /// <summary>#1589 — the plan's own Run Autofocus when nothing that needs a new focus comes before it: on 2026-12-15 the
    /// run focused on Resume and then again two steps later, 3 minutes for nothing. Walks the target's unfinished steps
    /// in order and stops at the first one it does not know to leave the focus alone (a frame, a filter change, a mount
    /// move, anything unknown), so the refocus after a filter change always runs.</summary>
    internal static RunAutofocus? NextPlannedAutofocus(ISequenceContainer target) => NextStepThatMatters(target) as RunAutofocus;

    private static ISequenceEntity? NextStepThatMatters(ISequenceContainer block) {
        foreach (var step in block.GetItemsSnapshot()) {
            if (step.Status is not (SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING)) {
                continue;
            }
            switch (step) {
                case ISequenceContainer inner and not ParallelContainer:
                    if (NextStepThatMatters(inner) is { } found) {
                        return found;
                    }
                    if (inner is IConditionable { Conditions.Count: > 0 }) {
                        return inner; // a loop: its finished steps may come round again first
                    }
                    break;
                case StartGuiding or StopGuiding or Dither or SetTracking or CoolCamera or SetReadoutMode or SetUSBLimit or DewHeater
                        or Annotation or WaitForTime or WaitForTimeSpan or WaitForAltitudeBase or WaitUntilSafe:
                    break;
                default:
                    return step;
            }
        }
        return null;
    }

    /// <summary>Gives up the claim and opens the gate. Unless the user tapped Pause meanwhile (#1589): then
    /// the run stays paused here, on the same target, and says so. A hold for the user that came meanwhile (a
    /// tracking stop), or a parallel step that needs the user, lands awaiting the user; all but a plan's own
    /// prompt start the §58.12 unattended clock, as OnPauseEntered does.</summary>
    private void EndResumeRefinement(Guid id, RunState run, ISequenceContainer? target) {
        run.SkippedFlip = null; // the mount is in use: a target skipped meanwhile left nothing to undo
        // #2344 — a watch that stopped the mount meanwhile did not end the re-center, and its last go-to turned tracking on again.
        Interlocked.Increment(ref _runsSetGoing);
        // #2067 — whatever Resume did last, the gate stays shut after a person's stop. The pause that Stop Mount asks for may
        // still be on its way here.
        if (HoldAfterStopSinceResume(id, run)) {
            run.RequestDaemonPause(interruptFrames: false);
        }
        if (run.EndResumeRefinement(target) is { } heldAs) {
            LogResumeRefinementEndedPaused(id);
            // The words of the step that needs the user stay ("… press Resume to try again").
            if (heldAs == OpenAstroAra.Sequencer.Utility.PauseKind.User || run.CurrentInstructionDescription is ResumedDescription or TrackingOnDescription) {
                run.SetDescription(PausedDescription);
            }
            AnnouncePause(id, run, needsUser: heldAs == OpenAstroAra.Sequencer.Utility.PauseKind.AwaitingUser);
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never delay or mask the gate release. Log-and-recover boundary.")]
    private async Task NotifyTargetTooLowAsync(double altitudeDeg, double limitDeg, bool recenterRequested, bool refocusRequested) {
        if (_notifications is null) return;
        // Name only what was actually requested (review #875 r2 — a
        // refocus-only resume must not claim a re-center was skipped).
        var skipped = (recenterRequested, refocusRequested) switch {
            (true, true) => "the re-center and refocus were",
            (true, false) => "the re-center was",
            _ => "the refocus was",
        };
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: NotificationSeverity.Warning,
                Category: NotificationCategory.Sequence,
                Title: "Sequence resumed — target is low",
                Message: $"The paused target now sits at {altitudeDeg:F0}°, below your "
                    + $"{limitDeg:F0}° horizon limit, so {skipped} skipped. "
                    + "The plan's altitude conditions decide whether imaging continues.",
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogResumeNotifyFailed(ex);
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never delay or mask the gate release. Log-and-recover boundary.")]
    private async Task NotifyResumeRefinementAsync(string centeringOutcome, string focusOutcome, bool refocusRequested) {
        if (_notifications is null) return;
        var pointing = centeringOutcome switch {
            "recentered" => "The target was re-centered by plate solve, so pointing is confirmed.",
            "timeout" => "The re-center timed out — verify the pointing before trusting new frames.",
            "unconfigured" => "No plate solver is configured, so the re-center was skipped — verify the pointing.",
            "failed" => "The re-center did not converge — verify the pointing before trusting new frames.",
            _ => "No re-center was attempted.",
        };
        var focus = !refocusRequested ? string.Empty
            : focusOutcome == "focused"
                ? " Autofocus converged before imaging continued."
                : " The requested autofocus did not complete — check focus on the next frames.";
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: centeringOutcome is "recentered" or "skipped" && (focusOutcome is "focused" or "skipped")
                    ? NotificationSeverity.Info
                    : NotificationSeverity.Warning,
                Category: NotificationCategory.Sequence,
                Title: "Sequence resumed",
                Message: pointing + focus,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogResumeNotifyFailed(ex);
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault must not affect the refinement or the release. Same boundary as EmitAsync.")]
    private async Task EmitResumeRecenteringAsync(Guid sequenceId, RunState run, bool recenter, bool refocus) {
        if (_ws is null) return;
        try {
            var payload = new JsonObject {
                ["sequence_id"] = sequenceId.ToString(),
                ["run_id"] = run.RunId.ToString(),
                ["recenter"] = recenter,
                ["refocus"] = refocus,
            };
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(WsEventCatalog.SequenceResumeRecentering, doc.RootElement.Clone(), CancellationToken.None);
        } catch (Exception) {
            // Best-effort; the refinement itself proceeds.
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10a resume refinement on run {SequenceId}: target sits at {AltitudeDeg}° — below the {LimitDeg}° horizon limit; re-center/refocus skipped")]
    private partial void LogResumeTargetTooLow(Guid sequenceId, double altitudeDeg, double limitDeg);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10 resume refinement on run {SequenceId}: a service resolver faulted during the probe — resuming without refinement")]
    private partial void LogResumeRefinementProbeFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§38.10 resume refinement on run {SequenceId}: skipped — {Reason}")]
    private partial void LogResumeRefinementSkipped(Guid sequenceId, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§38.10 resume refinement on run {SequenceId}: re-centering the paused target before releasing the gate")]
    private partial void LogResumeRecenterStarted(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10 resume refinement on run {SequenceId}: re-center timed out — resuming with a verify-pointing warning")]
    private partial void LogResumeRecenterTimedOut(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§38.10 resume refinement on run {SequenceId}: no plate solver configured — re-center skipped")]
    private partial void LogResumeRecenterUnconfigured(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10 resume refinement on run {SequenceId}: the mount was stopped — the re-center and the refocus end")]
    private partial void LogResumeMountStopped(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "The mount was stopped after Resume of run {SequenceId} — the run waits for another Resume")]
    private partial void LogResumeOvertakenByMountStop(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10 resume refinement on run {SequenceId}: re-center failed — resuming with a verify-pointing warning")]
    private partial void LogResumeRecenterFailed(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10 resume refinement on run {SequenceId}: the requested autofocus failed — imaging continues at the prior focus")]
    private partial void LogResumeRefocusFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§38.10 resume refinement on run {SequenceId}: a Pause arrived while it ran — the run stays paused")]
    private partial void LogResumeRefinementEndedPaused(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§38.10 failed to post the resume-refinement notification — the resume itself proceeded")]
    private partial void LogResumeNotifyFailed(Exception ex);
}
