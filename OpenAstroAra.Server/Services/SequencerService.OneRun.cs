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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#1185 — one plan at a time: two plans share the mount, the camera, the filter wheel and the guider.</summary>
public sealed partial class SequencerService {

    private readonly object _reserveGate = new();

    /// <summary><see cref="TryReserveRun"/>, unless <paramref name="other"/>, a run of another plan, is not over (ADR 0025
    /// rule 3). The look and the reservation are one step: of two plans started at the same moment, one wins. Flats that Ara
    /// started by itself are not in the way of a plan that a person starts, which ends them before its first step
    /// (<see cref="WaitForTheRigAsync"/>); such flats themselves (<paramref name="ownFlats"/>) start beside no other run.</summary>
    private RunState? TryReserveOnlyRun(Guid id, bool ownFlats, bool nextDawnOnly, out (Guid Id, SequenceRunState State)? other) {
        lock (_reserveGate) {
            other = null;
            foreach (var (otherId, run) in _runs) {
                var state = run.State;
                if (otherId != id && !IsTerminal(state) && (ownFlats || !run.OwnFlats)) {
                    other = (otherId, state);
                    return null;
                }
            }
            return TryReserveRun(id, ownFlats, nextDawnOnly);
        }
    }

    private async Task<RefusalException> SecondPlanRefusalAsync(Guid runningId, SequenceRunState state) {
        var name = await PlanNameAsync(runningId).ConfigureAwait(false);
        var plan = name is null ? "Another plan" : $"The plan \"{name}\"";
        return new RefusalException(RefusalCatalog.AnotherPlanRunning,
            state == SequenceRunState.Aborting
                ? $"{plan} is still stopping. Wait a moment, then start this plan again."
                : $"{plan} is not over yet. Stop it first, then start this plan.",
            new Dictionary<string, object?> {
                ["running_sequence_id"] = runningId.ToString(),
                ["running_sequence_name"] = name,
                ["running_state"] = state.ToString().ToLowerInvariant(),
            });
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort lookup for the refusal's words: a store fault leaves the name out, and the refusal stands.")]
    private async Task<string?> PlanNameAsync(Guid id) {
        try {
            var plan = await (_sequencesResolver?.Invoke()?.GetAsync(id, CancellationToken.None) ?? Task.FromResult<SequenceDto?>(null)).ConfigureAwait(false);
            return string.IsNullOrWhiteSpace(plan?.Name) ? null : plan.Name;
        } catch (Exception ex) {
            LogPlanNameReadFailed(ex, id);
            return null;
        }
    }

    /// <summary>The reason code of a run that failed before its first step, because the run before it did not let go of the rig
    /// in time. Its plan did not begin, so a client keeps it ready to start.</summary>
    public const string RigNotFreeReasonCode = "rig_not_free";

    internal const string WaitsForFlatsDescription = "Waiting for the flats to stop";
    internal const string WaitsForStoppedPlanDescription = "Waiting for the last step of the stopped plan to end";
    internal const string FlatsMountNotAtRest = "The plan did not start: the telescope still turned for the flats and did not come to rest. Check the telescope, then start the plan again.";
    internal const string FlatsNotOver = "The plan did not start: the flats did not stop in time. Wait a moment, then start the plan again.";
    internal const string StoppedPlanNotOver = "The plan did not start: the last step of the stopped plan did not end in time. Wait a moment, then start the plan again.";

    /// <summary>How long a plan waits for the run before it to let go of the rig. The last frame of a stopped run may take 20 s
    /// to save, and a mount 2 s or more to come to rest.</summary>
    internal TimeSpan RigWaitLimit { get; set; } = TimeSpan.FromSeconds(30);

    /// <summary>For tests: ends that wait as the limit does, at the moment the test chooses. Never set by the daemon.</summary>
    internal CancellationToken RigWaitTimeUp { get; set; }

    // What the canceled steps of Ara's own flats left moving.
    private readonly LeftMoves _ownFlatsMoves = new();

    // The runs that were stopped or aborted and whose last step has not ended. Not in _runs alone: the same plan started
    // again takes the place of its old run there.
    private readonly ConcurrentDictionary<RunState, Guid> _lettingGo = new();

    /// <summary>A plan starts: flats that Ara started by itself end first, or they would use the rig beside it. Comes back when
    /// the last step of every run that was stopped has ended (a Stop reads as over at once), the mount stands still if Ara's
    /// flats had turned it, and a filter wheel, focuser or rotator they had moved is at rest; or when the new run is stopped.</summary>
    /// <returns>Null: the plan may begin. Else why it may not: they did not let go within <see cref="RigWaitLimit"/>.</returns>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Whatever keeps the run before from being confirmed over, the plan must not begin beside it, and its run must say so.")]
    private async Task<string?> WaitForTheRigAsync(Guid startedId, RunState started) {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(started.Cts.Token, RigWaitTimeUp);
        limit.CancelAfter(RigWaitLimit);
        foreach (var (id, flats) in _runs) {
            if (id == startedId || !flats.OwnFlats) {
                continue;
            }
            var framesTaken = flats.OnlyEndsTheNight();
            if (await RequestCancelAsync(id, SequenceRunState.Stopped).ConfigureAwait(false) && !framesTaken) {
                await OwnFlatsGiveWayAsync(id).ConfigureAwait(false);
            }
        }
        // No worker yet: the run was stopped before it began, and takes no step.
        var before = _lettingGo.Keys.Where(run => run != started && run.Worker is not null)
            .Select(run => (run.OwnFlats, LetGo: (Task)Task.WhenAny(run.Worker!, run.GivenUp.Task))).ToList();
        bool PlanGoesOn() => before.Exists(run => !run.OwnFlats && !run.LetGo.IsCompleted);
        try {
            var letGo = LetGoAsync(before.ConvertAll(run => run.LetGo), limit.Token);
            if (!letGo.IsCompleted) {
                started.SetDescription(PlanGoesOn() ? WaitsForStoppedPlanDescription : WaitsForFlatsDescription);
                await EmitAsync(WsEventCatalog.SequenceProgress, startedId, started).ConfigureAwait(false);
            }
            await letGo.ConfigureAwait(false);
            return null;
        } catch (Exception ex) {
            if (started.Cts.IsCancellationRequested) {
                return null; // the worker's own end says that it was stopped
            }
            var mount = before.TrueForAll(run => run.LetGo.IsCompleted) && _ownFlatsMoves.HasMountMove;
            LogRigNotFree(ex, startedId, mount);
            return mount ? FlatsMountNotAtRest : PlanGoesOn() ? StoppedPlanNotOver : FlatsNotOver;
        }
    }

    private async Task LetGoAsync(List<Task> runs, CancellationToken limit) {
        var steps = Task.WhenAll(runs);
        await steps.WaitAsync(limit).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        if (!steps.IsCompleted) {
            limit.ThrowIfCancellationRequested();
        }
        await _ownFlatsMoves.EndAsync(limit).ConfigureAwait(false);
    }

    /// <summary>How long a run that was stopped or aborted may take to let go of its last step. The engine gives a step 2
    /// minutes and the last frames get 20 seconds, but a trigger (a meridian flip, an autofocus) has no limit of its own.</summary>
    internal TimeSpan LastStepLimit { get; set; } = TimeSpan.FromMinutes(5);

    /// <summary>A run that was stopped or aborted holds the rig until its last step ends, so a step that never ends must not
    /// hold it for good: after <see cref="LastStepLimit"/> the run is over, no plan waits for it, and the person is told.</summary>
    private async Task WatchLastStepAsync(Guid id, RunState run) {
        await (run.Worker ?? Task.Delay(LastStepLimit)).WaitAsync(LastStepLimit).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        if (run.Worker is not { IsCompleted: false }) {
            _lettingGo.TryRemove(run, out _);
            return;
        }
        run.EndReported = true; // before the change, which the worker may see at once
        var aborted = run.TryTransition(SequenceRunState.Aborting, SequenceRunState.Stopped);
        // Rig Occupancy reads this register too: a Home, a park or a profile switch would stay refused for a plan that
        // nobody can stop any more. The worker takes its session out itself when it ends after all.
        if (run.CaptureSessionId is Guid session) {
            _runSessions?.Exit(session);
        }
        _lettingGo.TryRemove(run, out _);
        var next = _runs.Values.Any(r => r.State == SequenceRunState.Starting && r.CurrentInstructionDescription == WaitsForStoppedPlanDescription);
        run.GivenUp.TrySetResult(); // a plan that waits already goes on too
        LogLastStepGivenUp(id, LastStepLimit.TotalSeconds);
        await EmitAsync(aborted ? WsEventCatalog.SequenceAborted : WsEventCatalog.SequenceStopped, id, run).ConfigureAwait(false);
        await NotifyQuietlyAsync("A plan did not stop as it should",
            "The last step of the plan did not end after it was stopped, and Ara no longer waits for it. "
            + (next
                ? "The next plan starts now. Check the mount and the camera."
                : "Check the mount and the camera before you start another plan."), sequenceId: id).ConfigureAwait(false);
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The name of the running sequence {SequenceId} could not be read for a refusal")]
    private partial void LogPlanNameReadFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Error, Message = "Sequence run {SequenceId}: its last step did not end {Seconds} s after it was stopped; the run is reported as over")]
    private partial void LogLastStepGivenUp(Guid sequenceId, double seconds);

    [LoggerMessage(Level = LogLevel.Error, Message = "The plan {SequenceId} was not started: the run before it did not let go in time (the mount did not come to rest: {Mount})")]
    private partial void LogRigNotFree(Exception exception, Guid sequenceId, bool mount);
}
