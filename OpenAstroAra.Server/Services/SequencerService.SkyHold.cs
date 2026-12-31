#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2368 — a run that Ara paused for a lost device goes on by itself only when the sky was safe for the whole pause. The bad
/// weather parked the mount, and Ara unparks it only for the runs the weather reaction brings back itself. So every other run
/// waits for the person's Resume, also when it is safe again.
/// </summary>
public sealed partial class SequencerService {

    private long? GoodSkyNow() => _safetyReactionResolver?.Invoke() is { } safety ? safety.GoodSky : 0;

    private bool SkyWasSafeAllThePause(RunState run) => run.GoodSkyAtPause is { } then && GoodSkyNow() == then;

    // Paused, or still Running with the pause to land at the next step.
    private static bool PauseStands(RunState run) {
        var state = run.State; // read once: a pause that lands between two reads would look like no pause
        return state == SequenceRunState.Paused || (state == SequenceRunState.Running && run.Gate.IsPauseRequested);
    }

    public SkyHold WaitsForTheSky(Guid id) {
        if (!_runs.TryGetValue(id, out var run) || !PauseStands(run)) {
            return SkyHold.None;
        }
        if (run.LeftToThePersonByTheSky) {
            return SkyHold.WaitsForThePerson;
        }
        if (!run.IsTheDaemons || SkyWasSafeAllThePause(run)) {
            return SkyHold.None;
        }
        return !run.OnlyAPersonEndsThePause && _safetyReactionResolver?.Invoke()?.BringsBack(id) == true ? SkyHold.GoesOnByItself : SkyHold.WaitsForThePerson;
    }

    public IReadOnlyList<Guid> RunsPausedForTheWeather() => _safetyReactionResolver?.Invoke() is { } safety
        ? [.. _runs.Where(kv => kv.Value.IsTheDaemons && PauseStands(kv.Value) && safety.Has(kv.Key)).Select(kv => kv.Key)]
        : [];

    public bool OnlyAPersonEndsThePause(Guid id) => _runs.TryGetValue(id, out var run) && run.OnlyAPersonEndsThePause;

    public void LeaveToThePersonWithoutADevice(IReadOnlyCollection<Guid> ids) {
        ArgumentNullException.ThrowIfNull(ids);
        foreach (var id in ids) {
            if (_runs.TryGetValue(id, out var run) && run.DaemonPaused) {
                run.LeftWithoutADevice = true;
            }
        }
    }

    public bool WaitsWithoutADevice(Guid id) => _runs.TryGetValue(id, out var run) && run.LeftWithoutADevice && IsAbortableRun(run.State);

    /// <summary>The run stays paused for the sky. One the weather reaction has stays Ara's: that reaction, or the person who
    /// opens the dome, takes it on. Any other is the person's from now on, so nothing re-centers or resumes it later.</summary>
    private void KeepPausedForTheSky(Guid id, RunState run) {
        LogKeptPausedForTheSky(id);
        if (run.PausedBehindDome || _safetyReactionResolver?.Invoke()?.Has(id) == true) {
            return;
        }
        run.LeftToThePersonByTheSky = true; // before the custody ends: a look in between still finds the reason
        run.DaemonPaused = false;
        run.AdoptablePause = false;
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "#2368 run {SequenceId} stays paused: the sky was unsafe during its pause")]
    private partial void LogKeptPausedForTheSky(Guid sequenceId);
}
