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
/// The weather's pause is joined too. That run goes on through the weather reaction, which unparks the mount first, so that
/// reaction asks here whether a device is still away.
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
    // #2368 — the sky was unsafe during the pause.
    internal const string SkyText = "The sky was unsafe during the pause, so the sequence does not go on by itself. "
        + "When it is safe, get the rig ready (dome open, mount unparked), then press Resume.";
    internal const string SkyGoesOnText = "The sequence stays paused because of the weather, and goes on by itself when it is safe again.";
    internal const string SkyAndOthersText = "The sequence stays paused: the rest of the equipment is not back yet, and the sky was unsafe.";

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
            // After the pause: a run the weather paused a moment ago counts.
            IReadOnlyList<Guid> mine = join ? [.. paused.Union(held).Union(RunsPausedForTheWeather())] : paused;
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

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read: with no answer from the sequencer an episode joins no pause, as if it were alone. CA1031's log-and-recover boundary applies.")]
    private IReadOnlyList<Guid> RunsPausedForTheWeather() {
        try {
            return _sequencerResolver?.Invoke()?.RunsPausedForTheWeather() ?? [];
        } catch (Exception ex) {
            LogRungFailed("weather_pauses", ex);
            return [];
        }
    }

    // Under _gate. An episode that shares a pause is about a lost device, but for a guider that lost its star or ran away.
    private bool IsForALostDevice(object holder) =>
        !_recoveryWaiters.TryGetValue(holder, out var guider) || guider.Fault.Kind == EquipmentFaultKind.Disconnected;

    // Under _gate. A guider that is back starts guiding again only when the weather has let go of the run: it is not away.
    private bool IsAway(object holder) =>
        IsForALostDevice(holder) && !(_recoveryWaiters.TryGetValue(holder, out var guider) && guider.Recovered.Task.IsCompleted);

    /// <summary>A device that one of these runs still waits for; null = there is none.</summary>
    internal DeviceType? DeviceAwayFor(IReadOnlyCollection<Guid> ids) {
        lock (_gate) {
            foreach (var id in ids) {
                if (_sharedPauses.TryGetValue(id, out var pause) && pause.Holders.FirstOrDefault(IsAway) is DeviceType device) {
                    return device;
                }
            }
            return null;
        }
    }

    /// <summary>The weather reaction lets its runs go on with <paramref name="resume"/>, never between the loss of a device and
    /// the pause for it. Null = a device is away, and nothing was resumed.</summary>
    internal async Task<int?> ResumeUnlessADeviceIsAwayAsync(IReadOnlyCollection<Guid> ids, Func<Task<int>> resume) {
        await _pauseTurn.WaitAsync(_cts.Token).ConfigureAwait(false);
        try {
            return DeviceAwayFor(ids) is null ? await resume().ConfigureAwait(false) : null;
        } finally {
            _pauseTurn.Release();
        }
    }

    // Resumes the runs that no other episode still needs paused. The sequencer keeps one paused when the sky was unsafe (#2368).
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
        LeaveWithoutADeviceQuietly(key); // first: the weather reaction must not find the device neither away nor given up
        var left = new List<Guid>();
        lock (_gate) {
            foreach (var (id, pause) in _sharedPauses.ToArray()) {
                if (pause.Holders.Remove(key)) {
                    pause.LeftPaused = true;
                    left.Add(id);
                }
                if (pause.Holders.Count == 0) {
                    _sharedPauses.Remove(id);
                }
            }
        }
        LeaveToThePersonQuietly(left);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort note at the end of an episode: a sequencer fault must not keep the episode from ending. CA1031's log-and-recover boundary applies.")]
    private void LeaveToThePersonQuietly(IReadOnlyCollection<Guid> ids, bool alsoAdoptable = false) {
        try {
            _sequencerResolver?.Invoke()?.LeaveToThePerson(ids, alsoAdoptable);
        } catch (Exception ex) {
            LogRungFailed("leave_to_person", ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort note at the end of an episode: a sequencer fault must not keep the episode from ending. CA1031's log-and-recover boundary applies.")]
    private void LeaveWithoutADeviceQuietly(object key) {
        Guid[] ids;
        lock (_gate) {
            ids = IsForALostDevice(key) ? [.. _sharedPauses.Where(p => p.Value.Holders.Contains(key)).Select(p => p.Key)] : [];
        }
        try {
            if (ids.Length > 0) {
                _sequencerResolver?.Invoke()?.LeaveToThePersonWithoutADevice(ids);
            }
        } catch (Exception ex) {
            LogRungFailed("leave_without_device", ex);
        }
    }

    // What else a run waits for that goes on by itself.
    private string AndForTheSky(IReadOnlyList<Guid> ids) => WaitsForTheSky(ids) == SkyHold.GoesOnByItself ? " and it is safe again" : string.Empty;

    // After a resume that left runs out: why one is still paused (null = none is any more), and whether it needs the person's
    // Resume. The holders are read first: the person can have stopped or resumed the run since they joined, and the other
    // episode can end meanwhile. Then nothing is paused any more.
    private async Task<(string? Why, bool NeedsThePerson)> StillPausedAsync(IReadOnlyList<Guid> ids) {
        var others = WaitsForOthers(ids);
        return (WaitsForTheSky(ids), others) switch {
            (SkyHold.None, _) when !await AnyStillDaemonPausedAsync(ids).ConfigureAwait(false) => (null, false),
            (SkyHold.None, true) => (WaitsForOthersText, false),
            (SkyHold.None, false) => (StillPausedText, true),
            (_, true) => (SkyAndOthersText, false),
            (SkyHold.GoesOnByItself, false) => (SkyGoesOnText, false),
            _ => (SkyText, true),
        };
    }

    // #2368 — the person's Resume wins when the runs differ.
    private SkyHold WaitsForTheSky(IReadOnlyList<Guid> ids) =>
        _sequencerResolver?.Invoke() is { } sequencer && ids.Count > 0 ? ids.Max(sequencer.WaitsForTheSky) : SkyHold.None;

    // Whether another episode still needs one of these runs paused, and none has left it to the user.
    private bool WaitsForOthers(IReadOnlyList<Guid> ids) {
        lock (_gate) {
            return ids.Any(id => _sharedPauses.TryGetValue(id, out var pause) && pause.Holders.Count > 0 && !pause.LeftPaused);
        }
    }
}
