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
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#1185 — one plan at a time: two plans share the mount, the camera, the filter wheel and the guider.</summary>
public sealed partial class SequencerService {

    private readonly object _reserveGate = new();

    /// <summary><see cref="TryReserveRun"/>, unless <paramref name="other"/>, a run of another plan, is not over (ADR 0025
    /// rule 3). The look and the reservation are one step: of two plans started at the same moment, one wins.</summary>
    private RunState? TryReserveOnlyRun(Guid id, out (Guid Id, SequenceRunState State)? other) {
        lock (_reserveGate) {
            other = null;
            foreach (var (otherId, run) in _runs) {
                var state = run.State;
                if (otherId != id && !IsTerminal(state)) {
                    other = (otherId, state);
                    return null;
                }
            }
            return TryReserveRun(id);
        }
    }

    private async Task<OperationAcceptedDto> RefuseSecondPlanAsync(Guid runningId, SequenceRunState state) {
        var name = await PlanNameAsync(runningId).ConfigureAwait(false);
        var plan = name is null ? "Another plan" : $"The plan \"{name}\"";
        throw new RefusalException(RefusalCatalog.AnotherPlanRunning,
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

    /// <summary>How long an aborted run may take to let go of its last step. The engine gives a step 2 minutes and the last
    /// frames get 20 seconds, but a trigger (a meridian flip, an autofocus) has no limit of its own.</summary>
    internal TimeSpan AbortedRunWait { get; set; } = TimeSpan.FromMinutes(5);

    /// <summary>An aborting run holds the rig, so a step that never ends must not hold it for good: after
    /// <see cref="AbortedRunWait"/> the run is over, and the person is told.</summary>
    private async Task EndStuckAbortAsync(Guid id, RunState run) {
        await Task.Delay(AbortedRunWait).ConfigureAwait(false);
        run.EndReported = run.State == SequenceRunState.Aborting; // before the change, which the worker may see at once
        if (!run.TryTransition(SequenceRunState.Aborting, SequenceRunState.Stopped)) {
            return;
        }
        // Rig Occupancy reads this register too: a Home, a park or a profile switch would stay refused for a plan that
        // nobody can stop any more. The worker takes its session out itself when it ends after all.
        if (run.CaptureSessionId is Guid session) {
            _runSessions?.Exit(session);
        }
        LogAbortGivenUp(id, AbortedRunWait.TotalSeconds);
        await EmitAsync(WsEventCatalog.SequenceAborted, id, run).ConfigureAwait(false);
        await NotifyQuietlyAsync("A plan did not stop as it should",
            "The last step of the plan did not end after it was stopped, and Ara no longer waits for it. "
            + "Check the mount and the camera before you start another plan.", sequenceId: id).ConfigureAwait(false);
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The name of the running sequence {SequenceId} could not be read for a refusal")]
    private partial void LogPlanNameReadFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Error, Message = "Sequence run {SequenceId}: its last step did not end {Seconds} s after the abort; the run is reported as over")]
    private partial void LogAbortGivenUp(Guid sequenceId, double seconds);
}
