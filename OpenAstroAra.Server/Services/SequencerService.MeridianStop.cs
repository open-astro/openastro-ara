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
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2406 — with the meridian flip on, the flip trigger stops the mount before the meridian, but it is asked only between
/// two steps. While the plan waits for a person nobody asks it, so <see cref="MeridianStopWatch"/> stops the tracking here.
/// The flip trigger skips a mount that does not track, and an ordinary Resume turns no tracking on: the Resume after this
/// stop does so first, and takes no frame while the mount does not track.
/// </summary>
[System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1001:Types that own disposable fields should be disposable",
    Justification = "The semaphore is only awaited, so it holds no native handle; the service lives as long as the daemon.")]
public sealed partial class SequencerService {

    internal const string TrackingOnDescription = "Resumed — turning the mount's tracking on again";

    /// <summary>Held by the stop and by a Resume, one at a time: a stop never lands on a run that a person just took on.
    /// Not reentrant: nothing that runs under it may await <see cref="ResumeAsync"/> or <c>ResumeRunsAsync</c>.</summary>
    private readonly SemaphoreSlim _stopOrResume = new(1, 1);

    /// <summary>How long a Resume waits until the mount is seen to track: as the fault reaction's own re-enable (tests shorten it).</summary>
    internal TimeSpan TrackingConfirmTimeout { get; set; } = DeviceLifecycle<ITelescopeDevice>.DefaultRefreshInterval
        * (MountTrackingWatch.DefaultCommandGraceTicks + FaultReactionService.TrackingConfirmTicks + 3);

    /// <summary>How long a Resume waits for the end of a slew that is under way, the person's own go-to: as the mount service waits
    /// for one (tests shorten it).</summary>
    internal TimeSpan SlewEndsLimit { get; set; } = TelescopeService.SlewPolicy.PollInterval * TelescopeService.SlewPolicy.MaxPolls;

    private static readonly TimeSpan TrackingConfirmPoll = TimeSpan.FromMilliseconds(250);

    public void LeaveToThePerson(IReadOnlyCollection<Guid> ids, bool alsoAdoptable) {
        ArgumentNullException.ThrowIfNull(ids);
        foreach (var id in ids) {
            if (_runs.TryGetValue(id, out var run) && run.DaemonPaused && (alsoAdoptable || !run.AdoptablePause)) {
                run.OnlyAPersonEndsThePause = true;
            }
        }
    }

    public bool AsksAboutTheMountsSide =>
        _runs.Values.Any(run => IsAbortableRun(run.State) && run.Root is ISequenceContainer root && NextFlipTrigger(root) is { AsksAboutTheSide: true });

    public async Task<bool?> StopTrackingWhileAPersonIsAwaitedAsync(Func<bool> stopTracking, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(stopTracking);
        await _stopOrResume.WaitAsync(ct).ConfigureAwait(false);
        try {
            var active = _runs.Values.Where(run => IsAbortableRun(run.State)).ToArray();
            if (active.Length == 0 || !active.All(WaitsForAPerson)) {
                return null;
            }
            foreach (var run in active) {
                run.StoppedBeforeMeridian = true; // also for a stop that seems to fail: Resume looks at the mount itself
                run.DaemonPaused = false; // nothing but the person's Resume turns the tracking on again
                run.AdoptablePause = false;
            }
            var taken = stopTracking();
            foreach (var run in active) {
                await StopGuidingForTheWaitAsync(run, ct).ConfigureAwait(false);
            }
            return taken;
        } finally {
            _stopOrResume.Release();
        }
    }

    /// <summary>The run stands still until a person presses Resume. Not a pause that Ara can end itself, nor a run that a
    /// Resume is bringing back, nor a flip that is under way.</summary>
    private static bool WaitsForAPerson(RunState run) =>
        !run.ResumeRefinementInFlight
        && run.State switch {
            SequenceRunState.PausedAwaitingUser => true,
            SequenceRunState.Paused => !run.IsTheDaemons || run.OnlyAPersonEndsThePause,
            _ => false,
        }
        && run.MeridianFlipStatus()?.State != MeridianFlipStates.Flipping;

    /// <summary>Through the flip trigger, which then owes the run its guiding and brings it back before the next frame.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort step after the tracking stop: a guider fault must not hide the stop from the person; logged, never rethrown.")]
    private async Task StopGuidingForTheWaitAsync(RunState run, CancellationToken ct) {
        try {
            if (run.Root is ISequenceContainer root && NextFlipTrigger(root) is { } flip) {
                await flip.StopGuidingBeforeMountMove(ct).ConfigureAwait(false);
            }
        } catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested) {
            LogWaitGuidingNotStopped(ex);
        }
    }

    /// <summary>The flip trigger that the plan asks next: on the running branch, else in a block still to come. Not one of a target
    /// that is over: nobody asks it again, so guiding that it owes would never come back.</summary>
    private static IMeridianFlipTrigger? NextFlipTrigger(ISequenceContainer container) {
        var own = (container as ITriggerable)?.GetTriggersSnapshot().OfType<IMeridianFlipTrigger>().FirstOrDefault(t => t.Status != SequenceEntityStatus.DISABLED);
        IMeridianFlipTrigger? later = null;
        foreach (var child in container.GetItemsSnapshot().OfType<ISequenceContainer>()
                .Where(c => c.Status is SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING)) {
            var found = NextFlipTrigger(child);
            if (found is not null && child.Status == SequenceEntityStatus.RUNNING) {
                return found;
            }
            later ??= found;
        }
        return own ?? later;
    }

    /// <summary>True = this Resume is settled: a background task turns the tracking on and owns the gate. False = there is no
    /// mount to ask, or the run is not paused any more: the usual Resume goes on.</summary>
    private bool TryResumeAfterMeridianStop(Guid id, RunState run, SequenceResumeRequestDto? request, bool asksForTheCamera, ITelescopeService? mount) {
        if (!run.StoppedBeforeMeridian || mount is null || !IsPaused(run.State)) {
            return false;
        }
        if (run.Root is ISequenceContainer root && !NeedsTracking(root)) {
            run.StoppedBeforeMeridian = false; // only darks and flats are left, on a mount that may be parked by now
            return false;
        }
        if (!run.TryClaimResumeRefinement()) {
            return true; // a second tap: the first one's task owns the gate
        }
        var behindDome = run.PausedBehindDome;
        if (!TakeOnForUser(run, SequenceRunState.Paused) && !TakeOnForUser(run, SequenceRunState.PausedAwaitingUser)) {
            run.ReleaseResumeRefinementClaim();
            return false; // a Stop or Abort got in first
        }
        run.SetDescription(TrackingOnDescription);
        _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
        WriteCheckpointIfOwner(run, id);
        // The sky moved on over a mount that stood still, so the target is centered whatever the tap asked. A step that
        // asked for the camera goes to its target itself.
        var refinement = asksForTheCamera ? request : (request ?? new SequenceResumeRequestDto(null, null)) with { Recenter = true };
        _ = Task.Run(() => ResumeAfterMeridianStopAsync(id, run, refinement, mount, behindDome), CancellationToken.None);
        return true;
    }

    private async Task ResumeAfterMeridianStopAsync(Guid id, RunState run, SequenceResumeRequestDto? refinement, ITelescopeService mount, bool behindDome) {
        CancellationToken runToken;
        try {
            runToken = run.Cts.Token;
        } catch (ObjectDisposedException) {
            run.ReleaseResumeRefinementClaim(); // the run reached a terminal state and was disposed
            return;
        }
        string? failure;
        while (true) {
            var stopsAtResume = run.MountStopsAtResume;
            await using var stop = new MountStopWatch(MountStops(), runToken, stopsAtResume);
            failure = await WaitForGuiderStartAsync(id, run, stop.Token).ConfigureAwait(false)
                ? await TurnTrackingOnAgainAsync(id, mount, stop.Token).ConfigureAwait(false)
                : null;
            if (runToken.IsCancellationRequested) {
                run.ReleaseResumeRefinementClaim(); // Stop or Abort: the run ends through its own token
                return;
            }
            if (!stop.Stopped) {
                break;
            }
            if (run.MountStopsAtResume != stopsAtResume) {
                continue; // #2067 — a stop of the mount, and then another Resume
            }
            HoldAfterMountStopped(id, run, stopsAtResume, stop.ByPerson);
            EndResumeRefinement(id, run, run.PausedTarget);
            return;
        }
        if (failure is not null) {
            LogTrackingNotBack(id, failure);
            run.PausedBehindDome |= behindDome; // the way out of the weather's park stays open for the next Resume
            var line = $"Resume could not turn the mount's tracking on: {failure}. No frame is taken while the mount stands still. Check the mount, then press Resume";
            if (run.PauseAgainAfterRecovery(line, needsUser: true)) {
                AnnouncePause(id, run, needsUser: true);
                await NotifyFlipResumeAsync(NotificationSeverity.Critical, FlipHoldTitle, line + ".").ConfigureAwait(false);
            }
            return;
        }
        if (run.PauseAskedDuringRefinement) {
            EndResumeRefinement(id, run, run.PausedTarget);
            return;
        }
        run.StoppedBeforeMeridian = false;
        run.SetDescription(ResumedDescription);
        var flip = FlipOfTheTargetInHand(run);
        if (flip is not null && FlipDueNow(flip) && !MovedToAPlaceThatCrossesFirst(run, flip)) {
            // The flip goes to the plan's target and centers there itself. A re-center before it would let the mount track on
            // toward the pier through a plate solve.
            LogFlipBeforeAnythingElse(id);
            AskFlipFirstAlsoInAStep(run, flip);
            run.PausedTarget = null;
            EndResumeRefinement(id, run, null);
            return;
        }
        if (WantsRefinement(id, run, refinement) is { } wanted) {
            if (wanted.Recenter && flip is not null) {
                AskFlipFirstAlsoInAStep(run, flip); // the person moved the mount away: looked at once it is back on the target
            }
            await ResumeRefinementAsync(id, run, wanted.Target, wanted.Recenter, wanted.Refocus).ConfigureAwait(false);
        } else {
            EndResumeRefinement(id, run, run.PausedTarget);
        }
    }

    /// <summary>The flip trigger of the target in hand. One that is asked for another target only does not stand in for the
    /// re-center, nor does one of a target that the mount has not gone to yet.</summary>
    private static IMeridianFlipTrigger? FlipOfTheTargetInHand(RunState run) =>
        run.Root is ISequenceContainer root && NextFlipTrigger(root) is { } flip
        && (run.PausedTarget is not { } paused || (paused.Status == SequenceEntityStatus.RUNNING && ItemUtility.HasGoneToItsTarget(paused)
            && IsFor(flip, paused)))
        ? flip : null;

    /// <summary>The person moved the mount while the run waited, and the flip that is due there would be refused for the plan's target:
    /// the re-center takes the mount back first. A go-to that comes next does that itself, and the flip knows its target.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A trigger or mount-read fault degrades to the flip first, which checks the target's place itself. Log-and-recover boundary.")]
    private static bool MovedToAPlaceThatCrossesFirst(RunState run, IMeridianFlipTrigger flip) {
        try {
            return run.PausedTarget is { } target && !ItemUtility.GoesToItsTargetNext(target) && flip.TargetCrossesAfterTheMount();
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>The trigger sits in the target's block, or that block sits under the trigger's.</summary>
    private static bool IsFor(IMeridianFlipTrigger flip, ISequenceContainer target) => Encloses(target, flip) || Encloses(flip.Parent, target);

    /// <summary>The engine asks a trigger only at the steps of its own block, and the app puts the flip on the "Imaging" block after
    /// Start Guiding and the autofocus. A plan that waited at one of those would do it first, on a mount that tracks on toward
    /// the pier.</summary>
    private static void AskFlipFirst(RunState run, IMeridianFlipTrigger flip) {
        run.FlipAskedFirst = flip;
        run.Gate.AskFirst(flip);
    }

    /// <summary>The same for a run that may wait inside a step: that step is run again after the flip.</summary>
    private static void AskFlipFirstAlsoInAStep(RunState run, IMeridianFlipTrigger flip) {
        AskFlipFirst(run, flip);
        run.Gate.RequestPause(FrameInterrupt.All);
    }

    /// <summary><see cref="FindOwedFlip"/>, or the flip that was asked before its block started and failed there.</summary>
    private static IMeridianFlipTrigger? OwedFlip(RunState run, ISequenceContainer root) =>
        FindOwedFlip(root) ?? (run.FlipAskedFirst is { } asked && (asked.FlipOwed || asked.GuidingLostAfterFlip) && IsStillToStart(asked.Parent) ? asked : null);

    /// <summary>The block has not started, and the one around it still runs. A target that was skipped or has set ends with the block
    /// in it not started for good.</summary>
    private static bool IsStillToStart(ISequenceContainer? block) {
        if (block?.Status != SequenceEntityStatus.CREATED) {
            return false;
        }
        while (block is { Status: SequenceEntityStatus.CREATED }) {
            block = block.Parent;
        }
        return block?.Status == SequenceEntityStatus.RUNNING;
    }

    /// <summary>A Resume after the stop was cut short before it turned the tracking on: no reaction of the daemon takes the run on.</summary>
    private bool WaitsOnAMountThatStandsStill(RunState run) =>
        run.StoppedBeforeMeridian && run.State == SequenceRunState.Paused && _telescopeResolver?.Invoke()?.GetInfo() is { TrackingEnabled: false };

    /// <summary>Null = the mount tracks; else why not. Not the read right after the write: a bridge answers for 2 s with the
    /// value it was just given.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Mount boundary: the write can throw any driver, refusal or HTTP exception. Every one must end with the run paused and an honest reason, never a faulted background task. Log-and-recover boundary.")]
    private async Task<string?> TurnTrackingOnAgainAsync(Guid id, ITelescopeService mount, CancellationToken ct) {
        var sent = false;
        var failure = "the mount does not track";
        try {
            var asked = Stopwatch.StartNew();
            var waited = Stopwatch.StartNew();
            while (true) {
                if (_telescopeResolver?.Invoke() is { } reads) {
                    if (MovesNow(reads)) { // the person's own go-to: no command in the middle of it, and no steady tracking to see
                        if (asked.Elapsed >= SlewEndsLimit) {
                            if (sent) {
                                Interlocked.Increment(ref _runsSetGoing); // it may track after the slew: the watch looks again
                            }
                            return "the mount is still moving";
                        }
                        waited.Restart();
                        await Task.Delay(TrackingConfirmPoll, ct).ConfigureAwait(false);
                        continue;
                    }
                    var info = reads.GetInfo();
                    if (!info.Connected) {
                        failure = "the mount is not connected";
                        break;
                    }
                    if (info.AtPark) {
                        failure = "the mount is parked";
                        break;
                    }
                }
                if (mount.TrackingConfirmedTicks >= FaultReactionService.TrackingConfirmTicks) {
                    RearmTrackingWatchQuietly(mount, id); // as on every Resume that goes on
                    return null;
                }
                if (waited.Elapsed >= TrackingConfirmTimeout) {
                    break;
                }
                if (!sent && mount.TrackingConfirmedTicks == 0) { // else a person turned it on already
                    sent = true;
                    await mount.SetTrackingAsync(true, ct).WaitAsync(TrackingConfirmTimeout, ct).ConfigureAwait(false);
                }
                await Task.Delay(TrackingConfirmPoll, ct).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            return null; // the caller looks at what ended it
        } catch (Exception ex) {
            LogTrackingOnFailed(ex, id);
            failure = PlainFailure(ex);
        }
        if (sent) {
            await StopAgainAsync(id, mount).ConfigureAwait(false);
        }
        return failure;
    }

    /// <summary>The mount may take the command late and track on while the run waits. Off again, so that the watch need not look
    /// for that: it leaves alone a mount that a person then sets tracking.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Mount boundary on the failure path: a write that throws leaves the mount to the watch. Log-and-recover boundary.")]
    private async Task StopAgainAsync(Guid id, ITelescopeService mount) {
        try {
            await mount.SetTrackingAsync(false, CancellationToken.None).WaitAsync(ResumeTrackingTimeout).ConfigureAwait(false);
        } catch (Exception ex) {
            LogNotStoppedAgain(ex, id);
            Interlocked.Increment(ref _runsSetGoing); // the watch looks again
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#2406 the mount stopped before the meridian while the plan waits, but guiding could not be stopped")]
    private partial void LogWaitGuidingNotStopped(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#2406 Resume of run {SequenceId}: turning the mount's tracking on failed")]
    private partial void LogTrackingOnFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#2406 Resume of run {SequenceId}: the tracking command that did not work could not be taken back")]
    private partial void LogNotStoppedAgain(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#2406 Resume of run {SequenceId}: tracking did not come back after the stop before the meridian ({Reason}); the run stays paused")]
    private partial void LogTrackingNotBack(Guid sequenceId, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "#2406 Resume of run {SequenceId}: the mount tracks again and the meridian flip is due; it comes before anything else")]
    private partial void LogFlipBeforeAnythingElse(Guid sequenceId);
}
