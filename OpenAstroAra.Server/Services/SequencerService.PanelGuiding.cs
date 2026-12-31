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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

public sealed partial class SequencerService {

    private readonly Func<IGuiderPort?>? _guiderResolver;

    /// <summary>The guider a Resume asks, as the daemon wired it (tests).</summary>
    internal IGuiderPort? GuiderForResume => _guiderResolver?.Invoke();

    internal const string WaitsForGuiderDescription = "Resumed — waiting for the guider to finish starting";
    internal const string GuiderStartingLine = "The guider is still starting or calibrating, so Ara does not move the mount. Press Resume when it guides";
    internal const string StillPausedTitle = "The run is still paused";
    internal const string StillPausedMessage = "Guiding works. The run is still paused: press Resume.";

    private static readonly TimeSpan GuiderStartPoll = TimeSpan.FromMilliseconds(500);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs on the request path of a Resume: a guider that cannot be asked must not stop the run from going on. Log-and-recover boundary.")]
    private bool GuiderIsStarting(Guid id) {
        try {
            return _guiderResolver?.Invoke()?.IsStartingGuiding == true;
        } catch (Exception ex) {
            LogGuiderNotAsked(ex, id);
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Beside a person's Stop Mount: a guider that cannot be asked must not hold the stop up. Log-and-recover boundary.")]
    private void EndGuiderStartAfterMountStop() {
        try {
            _guiderResolver?.Invoke()?.EndStartAfterMountStop();
        } catch (Exception ex) {
            LogGuiderStartNotEnded(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The mount was stopped, but the guider could not be asked to end its start")]
    private partial void LogGuiderStartNotEnded(Exception ex);

    /// <summary>2026-12-15 — the user started guiding on the panel while the run waited and it calibrated for minutes. A
    /// Resume meanwhile must not move the mount under the calibration. A start ends by itself: one that makes no progress is
    /// given up by the guider client. False when the run must not go on: it was stopped, or the user tapped Pause.</summary>
    private async Task<bool> WaitForGuiderStartAsync(Guid id, RunState run, CancellationToken runToken) {
        if (!GuiderIsStarting(id)) {
            return true;
        }
        LogResumeWaitsForGuider(id);
        while (GuiderIsStarting(id)) {
            try {
                await Task.Delay(GuiderStartPoll, runToken).ConfigureAwait(false);
            } catch (OperationCanceledException) {
                return false;
            }
            if (run.PauseAskedDuringRefinement) {
                return false;
            }
        }
        run.SetDescription(ResumedDescription);
        _ = EmitAsync(WsEventCatalog.SequenceProgress, id, run);
        return true;
    }

    /// <summary>#2449 — before Resume centers the target again: the mount moves. The run owes that guiding from here on, whatever
    /// the re-center does, and its next light starts it.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A guider that cannot be asked must not stop the run from going on, and a cancelled run ends in the re-center that follows. Log-and-recover boundary.")]
    private async Task StopGuidingForRecenterAsync(Guid id, RunState run, CancellationToken runToken) {
        try {
            await OwedGuiding.StopForAsync(run.Gate, step: null, _guiderResolver?.Invoke(), runToken).ConfigureAwait(false);
        } catch (Exception ex) {
            LogGuidingNotStoppedForRecenter(ex, id);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Resume of run {SequenceId}: guiding was not stopped before the re-center; going on")]
    private partial void LogGuidingNotStoppedForRecenter(Exception ex, Guid sequenceId);

    /// <summary>A Resume with nothing to re-center or refocus keeps the gate shut until the guider has started, too: the
    /// plan's next step may be a go-to. True = a background task owns the gate now.</summary>
    private bool TryHoldResumeForGuider(Guid id, RunState run) {
        if (!GuiderIsStarting(id) || !run.TryClaimResumeRefinement()) {
            return false;
        }
        _ = Task.Run(async () => {
            var target = run.Root is ISequenceContainer root ? FindActiveTarget(root) : null;
            try {
                await WaitForGuiderStartAsync(id, run, run.Cts.Token).ConfigureAwait(false);
            } catch (ObjectDisposedException) {
                // the run reached a terminal state and was disposed
            } finally {
                EndResumeRefinement(id, run, target);
            }
        }, CancellationToken.None);
        return true;
    }

    public async Task PanelGuidingStartEndedAsync(bool guiding, CancellationToken ct) {
        foreach (var (id, run) in _runs) {
            if (run.State is not (SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser)) {
                continue;
            }
            if (guiding) {
                await NotifyFlipResumeAsync(NotificationSeverity.Info, StillPausedTitle, StillPausedMessage).ConfigureAwait(false);
            }
            // The person who tapped on the panel still gets the full wait, however long the calibration took. Only a countdown
            // moves: a shutdown that has begun stops the guider itself, and that end is no sign of the person.
            if (_unattendedShutdown?.IsCountingDown == true && WaitsBecauseOfFailure(run)) {
                _unattendedShutdown.NotifyUserActivity("guider.start_ended");
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Resume of run {SequenceId} waits: the guider is still starting or calibrating")]
    private partial void LogResumeWaitsForGuider(Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Resume of run {SequenceId}: the guider could not be asked whether it is starting; going on")]
    private partial void LogGuiderNotAsked(Exception ex, Guid sequenceId);
}
