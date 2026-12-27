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
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §57.4 — the panic-stop contract behind <c>POST /api/v1/telescope/abort</c>, extracted so the
/// ordering is pinned by tests rather than code review (#836 r5): the device abort goes out
/// first, and the sequence pause runs UNCONDITIONALLY — even when the device abort throws
/// (driver error, disconnect), the user hit the panic button and the run must not keep firing
/// exposures at a mount that may still be moving.
/// #2067 — the pause does not wait for the mount's answer. The stop is counted at once, which ends a GoTo or a re-center that
/// is on its way, and an AbortSlew takes a second on a slow link: a run that heard of the stop only then had sent its next move.
/// </summary>
public static class MountStopHandler {

    /// <param name="abortSlew">Counts the stop and sends it before it first gives way (<see cref="ITelescopeService.AbortSlewAsync(System.Threading.CancellationToken)"/>).</param>
    /// <param name="pauseActiveRuns">Expected to be quick and non-throwing (gate-arm semantics — see
    /// <c>SequencerService.HoldRunsAfterMountStopAsync</c>). A failed device abort is what the caller hears of.</param>
    /// <param name="holdPlanMoves">Drops what a plan sends between the count and the pause
    /// (<see cref="IMountMotionControl.HoldPlanMovesWhileRunsAreTold"/>).</param>
    public static async Task ExecuteAsync(Func<Task> abortSlew, Func<Task> pauseActiveRuns, Func<IDisposable?>? holdPlanMoves = null) {
        ArgumentNullException.ThrowIfNull(abortSlew);
        ArgumentNullException.ThrowIfNull(pauseActiveRuns);
        Task? abort = null;
        try {
            using (holdPlanMoves?.Invoke()) {
                try {
                    abort = abortSlew();
                } finally {
                    await pauseActiveRuns().ConfigureAwait(false);
                }
            }
        } finally {
            if (abort is not null) {
                await abort.ConfigureAwait(false);
            }
        }
    }
}
