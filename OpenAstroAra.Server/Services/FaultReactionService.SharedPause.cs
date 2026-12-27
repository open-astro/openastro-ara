#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1871 — one USB hub takes several devices at once, and each has its own episode. A run is paused once, by the first of
/// them. An episode whose device is needed just as much joins that pause: the run goes on when the last of them has its
/// device back. Without this the first device back resumed the run without the other one, and a guided run went on
/// unguided because the guider's episode had found no run to pause.
/// </summary>
public sealed partial class FaultReactionService {

    private sealed class SharedPause {
        public readonly HashSet<object> Holders = []; // the episodes (their keys) that still need the run paused
        public bool LeftPaused; // one of them ended without its device: only the user goes on from there
    }

    private readonly Dictionary<Guid, SharedPause> _sharedPauses = []; // under _gate
    private readonly SemaphoreSlim _pauseTurn = new(1, 1); // a pause and a resume never overlap

    private const string WaitsForOthersText = "The sequence stays paused until the rest of the equipment is back, and then goes on by itself.";
    private const string StillPausedText = "The sequence is still paused. Press Resume when the rig is ready.";

    // The runs this episode holds paused: those it pauses now and, with [join], those another episode under way has paused.
    private async Task<IReadOnlyList<Guid>> PauseOrJoinAsync(object key, bool join, bool adoptable = false, bool interruptFrames = false) {
        await _pauseTurn.WaitAsync(_cts.Token).ConfigureAwait(false);
        try {
            Guid[] shared;
            lock (_gate) {
                shared = [.. _sharedPauses.Keys];
            }
            // Before the new pause: one the user ended meanwhile is nobody's any more.
            var held = await StillDaemonPausedAsync(shared).ConfigureAwait(false);
            var paused = await PauseActiveRunsAsync(adoptable, interruptFrames).ConfigureAwait(false);
            IReadOnlyList<Guid> mine = join ? [.. paused.Union(held)] : paused;
            lock (_gate) {
                foreach (var id in mine) {
                    if (!held.Contains(id) || !_sharedPauses.TryGetValue(id, out var pause)) {
                        _sharedPauses[id] = pause = new SharedPause();
                    }
                    pause.Holders.Add(key);
                }
            }
            return mine;
        } finally {
            _pauseTurn.Release();
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read: with no answer from the sequencer an episode joins no pause, as if it were alone. CA1031's log-and-recover boundary applies.")]
    private async Task<IReadOnlyList<Guid>> StillDaemonPausedAsync(Guid[] ids) {
        if (ids.Length == 0 || _sequencerResolver?.Invoke() is not { } sequencer) {
            return [];
        }
        try {
            return await sequencer.DaemonPausedRunsAsync(ids, CancellationToken.None).ConfigureAwait(false) ?? [];
        } catch (Exception ex) {
            LogRungFailed("custody", ex);
            return [];
        }
    }

    // Resumes the runs that no other episode still needs paused.
    private async Task<int> ResumeRunsAsync(IReadOnlyList<Guid> ids, object? key = null) {
        await _pauseTurn.WaitAsync(_cts.Token).ConfigureAwait(false);
        try {
            var free = new List<Guid>();
            lock (_gate) {
                foreach (var id in ids) {
                    if (_sharedPauses.TryGetValue(id, out var pause)) {
                        if (key is not null) {
                            pause.Holders.Remove(key);
                        }
                        if (pause.Holders.Count > 0 || pause.LeftPaused) {
                            continue;
                        }
                        _sharedPauses.Remove(id);
                    }
                    free.Add(id);
                }
            }
            return free.Count == 0 ? 0 : await ResumeRunsQuietlyAsync(free).ConfigureAwait(false);
        } finally {
            _pauseTurn.Release();
        }
    }

    // The episode ends. A run it still holds stays paused, as before, also when another device of the same hub is back.
    private void LeavePausedRuns(object key) {
        lock (_gate) {
            foreach (var (id, pause) in _sharedPauses.ToArray()) {
                if (pause.Holders.Remove(key)) {
                    pause.LeftPaused = true;
                }
                if (pause.Holders.Count == 0) {
                    _sharedPauses.Remove(id);
                }
            }
        }
    }

    // After a resume that left runs out: whether one is still paused, and whether it goes on by itself once another
    // episode has its device back. The holders are read first: the person can have stopped or resumed the run since
    // they joined, and the other episode can end meanwhile. Then nothing is paused any more.
    private async Task<(bool Paused, bool ForOthers)> StillPausedAsync(IReadOnlyList<Guid> ids) {
        var others = WaitsForOthers(ids);
        return await AnyStillDaemonPausedAsync(ids).ConfigureAwait(false) ? (true, others) : (false, false);
    }

    // Whether another episode still needs one of these runs paused, and none has left it to the user.
    private bool WaitsForOthers(IReadOnlyList<Guid> ids) {
        lock (_gate) {
            return ids.Any(id => _sharedPauses.TryGetValue(id, out var pause) && pause.Holders.Count > 0 && !pause.LeftPaused);
        }
    }
}
