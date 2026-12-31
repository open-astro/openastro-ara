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
using OpenAstroAra.Core.Model;
using System;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2437 — a focuser that dropped off USB during an autofocus (tester's night 2026-12-30: gone for 2.7 s, all three tries of the
/// plan failed in the same millisecond, and the night was over). Before each try a plan waits here until the focuser is back,
/// and the focuser goes back to where the failed run found it.
/// </summary>
public sealed partial class AutofocusSweepService {

    /// <summary>How long a plan waits for a lost focuser: the first four reconnects of
    /// <see cref="FaultPolicyMatrix.HotReconnectLadder"/> are over by then, also when each takes its time.</summary>
    internal TimeSpan FocuserBackTimeout { get; set; } = TimeSpan.FromMinutes(2);

    /// <summary>The time between two looks at the focuser: as often as its position is read.</summary>
    internal TimeSpan FocuserBackPoll { get; set; } = TimeSpan.FromSeconds(2);

    // A focuser that answers and still does not go back this many times is not away: the next run says what is wrong with it.
    private const int MaxRestoreMoves = 3;

    // Where the last run found the focuser, and the positions it used: set while it could not be put back there. Guarded by the sweep gate.
    private (int Start, int Lowest, int Highest)? _owedRestore;

    // The lowest and the highest position that the run sent the focuser to. Guarded by the sweep gate.
    private (int Lowest, int Highest) _used = NothingUsed;
    private static readonly (int Lowest, int Highest) NothingUsed = (int.MaxValue, int.MinValue);

    /// <inheritdoc/>
    public async Task<string?> BringFocuserBackAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
        await _sweepGate.WaitAsync(token).ConfigureAwait(false);
        try {
            NoteEmergencyStops();
            var waited = Stopwatch.StartNew();
            var said = false;
            for (var moves = 0; ;) {
                if (_focuser.GetPosition() is int at) {
                    if (_owedRestore is not { } owed) {
                        return null;
                    }
                    if (at < owed.Lowest || at > owed.Highest) {
                        // Some focusers count from 0 again after a power loss: a move to the old number would run them into their end.
                        _owedRestore = null; // said once: the next run starts from where the focuser stands
                        LogFocuserLostItsPlace(at, owed.Start);
                        return $"the focuser is back, but it says that it stands at {at} and not near {owed.Start} — check where it stands and focus roughly by hand";
                    }
                    if (await RestoreAsync(true, owed.Start, token).ConfigureAwait(false)) {
                        return null;
                    }
                    if (++moves == MaxRestoreMoves) {
                        _owedRestore = null;
                        return null;
                    }
                } else if (!_focuser.MayComeBack) {
                    return null; // nobody connected one, or the person let it go: the run says so at once
                }
                if (waited.Elapsed >= FocuserBackTimeout) {
                    return (_focuser.GetReading().Connected ? "the focuser does not say where it is" : "the focuser was lost and did not come back")
                        + " — check its cable and its power";
                }
                if (!said) {
                    said = true;
                    LogWaitForFocuser(FocuserBackTimeout.TotalSeconds);
                    Report(progress, "Autofocus: waiting for the focuser to come back");
                }
                await Task.Delay(FocuserBackPoll, token).ConfigureAwait(false);
            }
        } finally {
            _sweepGate.Release();
        }
    }

    // The restore after a run did not work. The overshoot is the room for the backlash that a reconnected focuser no longer counts.
    private void OweRestore(int startPosition) {
        var room = _restoreLanding?.Approach ?? 0;
        _owedRestore = (startPosition, Math.Min(startPosition, _used.Lowest) - room, Math.Max(startPosition, _used.Highest) + room);
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: the focuser is away — waiting up to {Seconds:0} s for it to come back (#2437)")]
    private partial void LogWaitForFocuser(double seconds);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Autofocus: the focuser came back at {Position}, far from where the run left it (start {Start}) — it is not moved (#2437)")]
    private partial void LogFocuserLostItsPlace(int position, int start);

    // #2500 — an Emergency Stop leaves the focuser where it is: the run it ends makes no move after it, also not the one
    // back to its start. Guarded by the sweep gate.
    private readonly Func<long>? _emergencyStops;
    private long _emergencyStopsAtStart;
    private void NoteEmergencyStops() => _emergencyStopsAtStart = _emergencyStops?.Invoke() ?? 0;
    private bool EmergencyStopped => (_emergencyStops?.Invoke() ?? 0) != _emergencyStopsAtStart;

    // Every move of a run goes through these two: the lowest and the highest position are where the focuser can stand if it is lost.
    private Task MoveFocuserAsync(int position, CancellationToken ct) {
        NoteMove(position);
        return _focuser.MoveToAsync(position, ct);
    }

    private Task<int> MoveFocuserAndReadAsync(int position, CancellationToken ct) {
        NoteMove(position);
        return _focuser.MoveAndReadAsync(position, ct);
    }

    private void NoteMove(int position) {
        if (EmergencyStopped) {
            throw new OperationCanceledException("Emergency Stop was pressed.");
        }
        _used = (Math.Min(_used.Lowest, position), Math.Max(_used.Highest, position));
    }
}
