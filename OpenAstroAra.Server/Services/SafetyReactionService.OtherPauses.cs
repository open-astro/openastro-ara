#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2368 — what the sky means for a run that another reaction paused (a lost device). This reaction parks the mount for it too,
/// but it brings back only the runs it paused itself. The sequencer asks here before it lets such a run go on.
/// </summary>
public sealed partial class SafetyReactionService {

    // All under _lock.
    private long _badSkies;                          // the turns to unsafe that the policy acts on
    private bool _takesRuns;                         // a reaction pauses the runs now, and has not written them down yet
    private IReadOnlyCollection<Guid> _bringsBack = []; // the automatic resume has them in hand

    /// <summary>Null = the sky reads unsafe now. Else a number that is a new one after each turn to unsafe: the same number
    /// before and after a pause means that the sky was safe all the time. With the policy "take no action" it stays the same.
    /// </summary>
    internal long? GoodSky {
        get {
            long badSkies;
            lock (_lock) {
                if (!ReadsUnsafeLocked()) {
                    return _badSkies;
                }
                badSkies = _badSkies;
            }
            return ParseAction(ReadPolicies()?.OnUnsafe) is UnsafeAction.Ignore ? badSkies : null;
        }
    }

    // A source that is lost, or misses a poll, leaves the conditions unsafe.
    private bool ReadsUnsafeLocked() => _lastSafe == false || (_unsafeReactionLatched && _lastSafe is null);

    /// <summary>This reaction paused run <paramref name="id"/> or took its pause over, and has not let go of it.</summary>
    internal bool Has(Guid id) {
        lock (_lock) {
            return _takesRuns || _pausedRunIds.Contains(id) || _bringsBack.Contains(id);
        }
    }

    /// <summary>Whether run <paramref name="id"/> goes on by itself when it is safe again. Behind a dome the person opens it first.</summary>
    internal bool BringsBack(Guid id) {
        lock (_lock) {
            if (_behindDome || !(_pausedRunIds.Contains(id) || _bringsBack.Contains(id))) {
                return false;
            }
        }
        return ReadPolicies() is { AutoResumeWhenSafe: true };
    }

    /// <summary>It is safe again, and this reaction has no run of its own: a run that another reaction paused still waits.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort notice: a sequencer that cannot say sends none; logged, never rethrown.")]
    private async Task<bool> TellThatAnotherPauseWaitsAsync() {
        try {
            if (_sequencerResolver?.Invoke() is not { } sequencer
                    || !(await sequencer.ActiveRunIdsAsync(CancellationToken.None).ConfigureAwait(false)).Any(id => sequencer.WaitsForTheSky(id) == SkyHold.WaitsForThePerson)) {
                return false;
            }
        } catch (Exception ex) {
            LogRungFailed("another_pause", ex);
            return false;
        }
        await NotifyQuietlyAsync(NotificationSeverity.Warning, PlanStaysPausedTitle,
            "The sky was unsafe while the plan was paused for a device fault, so the plan does not go on by itself. "
            + "Get the rig ready (device connected, dome open, mount unparked), then press Resume.", NotificationConditions.Unsafe).ConfigureAwait(false);
        return true;
    }
}
