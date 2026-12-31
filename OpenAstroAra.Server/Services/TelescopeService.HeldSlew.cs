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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#2503 — the GoTo of a routine that holds the mount, and whose slew the mount makes: this one, or the one of a plan
/// or a Center.</summary>
public sealed partial class TelescopeService {

    private static readonly TimeSpan HeldSlewPoll = TimeSpan.FromMilliseconds(20);

    public async Task<IHeldSlew> SlewWhileHoldingAsync(SlewRequestDto request, string holder, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        ThrowIfMountHeld(holder);
        var note = new PendingMotion();
        await SlewAdmittedAsync(request, idempotencyKey: null, ct, note).ConfigureAwait(false);
        return new HeldSlew(this, note);
    }

    public void ThrowIfMountHeld(string holder) => ThrowUnlessPersonAdmitted(MoveKind.Slew, "slew", asker: holder);

    private HeldSlewState StateOf(PendingMotion note) {
        lock (_abortReasonsGate) {
            if (AbortedSince(note.From)) {
                return HeldSlewState.Stopped;
            }
            if (note.Outcome is MotionOutcome.NotCalled or MotionOutcome.Called) {
                return HeldSlewState.Undecided;
            }
            if (note.Outcome is MotionOutcome.NotTaken) {
                return HeldSlewState.NotTaken;
            }
            if (MayBeReplaced(note)) {
                return HeldSlewState.Replaced;
            }
            if (NewerMove(note) is NewerMotionState.Pending) {
                return HeldSlewState.Undecided; // the mount may yet refuse it
            }
            return note.Outcome is MotionOutcome.Taken ? HeldSlewState.HasTheMount : HeldSlewState.MayHaveTheMount;
        }
    }

    private sealed class HeldSlew(TelescopeService mount, PendingMotion note) : IHeldSlew {
        public HeldSlewState State => mount.StateOf(note);

        public async Task AbortAsync(string reason, CancellationToken takenOver) {
            bool IsToAbort(HeldSlewState state) => state is HeldSlewState.HasTheMount or HeldSlewState.MayHaveTheMount
                || (state is HeldSlewState.Undecided && takenOver.IsCancellationRequested);
            note.Withdrawn = true;
            for (var state = State; state is HeldSlewState.Undecided || IsToAbort(state); state = State) {
                if (IsToAbort(state)) {
                    // Asked again in the step that counts the stop: a newer move may have come since. Once counted, it is Stopped.
                    await mount.AbortSlewCoreAsync(mount.RequireConnectedClient(), reason, rethrow: true, onlyIf: () => IsToAbort(State)).ConfigureAwait(false);
                } else {
                    await Task.Delay(HeldSlewPoll, CancellationToken.None).ConfigureAwait(false);
                }
            }
        }
    }
}
