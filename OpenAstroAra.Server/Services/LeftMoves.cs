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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1185 — the moves that the flats Ara starts by itself after a night (twilight or panel) leave behind. A canceled step lets go of its device, but
/// the device goes on: a mount turns to the end of its GoTo, a filter wheel to its filter. The command module
/// (<see cref="DeviceCommand"/>) notes such a move here, with what ends it, and a plan that starts waits for all of them
/// before its first step (<c>SequencerService.WaitForTheRigAsync</c>). One for the sequencer, not one for each run: a move goes on when a person
/// starts the same flats again.
/// <para>AsyncLocal, as <see cref="CaptureSessionScope"/>: the value flows through the flats' own steps alone.</para>
/// </summary>
internal sealed class LeftMoves {

    private static readonly AsyncLocal<LeftMoves?> Ambient = new();

    /// <summary>Where the run this code belongs to notes the moves it leaves; null outside such flats.</summary>
    public static LeftMoves? Current => Ambient.Value;

    /// <summary>Binds <paramref name="moves"/> to the current async flow.</summary>
    public static void Enter(LeftMoves moves) => Ambient.Value = moves;

    /// <summary>For work of its own that a step of the flats can start and that may move a device later (a fault reaction, the
    /// unattended countdown): its moves are not the flats'.</summary>
    public static void Leave() => Ambient.Value = null;

    private readonly object _gate = new();
    private readonly List<(bool Mount, Func<CancellationToken, Task> End)> _moves = [];

    /// <summary>Whether a move of the mount is not over yet.</summary>
    public bool HasMountMove { get { lock (_gate) { return _moves.Exists(m => m.Mount); } } }

    /// <summary>A move of the mount takes the place of the flats' earlier one: the mount follows the newest, and waiting for
    /// the earlier one first would take the flats' own park for a move of somebody else.</summary>
    /// <param name="end">Comes back when the move is over; its token is the limit.</param>
    public void Add(bool mount, Func<CancellationToken, Task> end) {
        lock (_gate) {
            _moves.RemoveAll(m => mount && m.Mount);
            _moves.Add((mount, end));
        }
    }

    /// <summary>Comes back when every move is over. One that is not when <paramref name="ct"/> ends stays for the next time.</summary>
    public async Task EndAsync(CancellationToken ct) {
        (bool Mount, Func<CancellationToken, Task> End)[] moves;
        lock (_gate) {
            moves = [.. _moves];
        }
        foreach (var move in moves) {
            await move.End(ct).ConfigureAwait(false);
            lock (_gate) {
                _moves.Remove(move);
            }
        }
    }
}
