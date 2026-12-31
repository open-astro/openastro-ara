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
using System.Linq;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#2503 — whose slew it is: the GoTo of a routine that holds the mount (<see cref="SlewWhileHoldingAsync"/>), after a
/// newer move may have replaced it.</summary>
public sealed partial class TelescopeService {

    // The note of the last such GoTo. Under _abortReasonsGate.
    private PendingMotion? _heldSlew;

    private static readonly TimeSpan HeldSlewPoll = TimeSpan.FromMilliseconds(20);

    /// <inheritdoc />
    public bool? HeldSlewHasTheMount {
        get {
            lock (_abortReasonsGate) {
                if (_heldSlew is not { } slew || AbortedSince(slew.From)) {
                    return false;
                }
                if (_pendingMotions.Values.Any(note => note.Order > slew.Order)) {
                    return null; // the mount may yet refuse it
                }
                if (_motionTaken <= slew.Order) {
                    return true;
                }
                return _pendingMotions.ContainsValue(slew) ? null : false; // still to be sent: it may come after the newer move
            }
        }
    }

    /// <inheritdoc />
    public async Task AbortHeldSlewAsync(string reason) {
        while (HeldSlewHasTheMount is not false) { // the abort's own count makes it false
            await AbortSlewCoreAsync(RequireConnectedClient(), reason, rethrow: true, onlyIf: () => HeldSlewHasTheMount == true).ConfigureAwait(false);
            await Task.Delay(HeldSlewPoll).ConfigureAwait(false);
        }
    }
}
