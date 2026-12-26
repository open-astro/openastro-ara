#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.PlateSolving;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §28 centering — slew-then-plate-solve-then-sync until the mount is on target. Wraps the ported
/// <see cref="OpenAstroAra.PlateSolving.Interfaces.ICenteringSolver"/> (capture → solve → sync → re-slew loop)
/// behind a single call, building the capture sequence + solve parameters from the active profile. This is
/// the §28 "slew and center" capability and what the §58.4 meridian-flip recenter step will call.
///
/// Mount-gated to live-validate (the loop syncs/re-slews the telescope); the orchestration is unit-testable
/// with mocked equipment + a mocked solver. Needs a solver backend (ASTAP) installed + configured.
/// </summary>
public interface ICenteringService {

    /// <summary>
    /// Centre the mount on <paramref name="target"/>: capture, plate-solve, sync, and re-slew until the centre
    /// is within the profile's centering threshold (or attempts are exhausted). Returns the final solve result
    /// (its <see cref="PlateSolveResult.Success"/> reflects whether centering converged). Throws
    /// <see cref="CenteringStoppedException"/> when <see cref="StopAsync"/> ended it, not <paramref name="token"/>.
    /// <paramref name="solveProgress"/> surfaces per-solve sub-progress (the inner loop) and
    /// <paramref name="progress"/> the overall status; both optional. Concurrent calls are serialized
    /// internally (each one drives the mount) — a second caller waits for the first to complete.
    /// </summary>
    Task<PlateSolveResult> CenterOnTarget(Coordinates target, IProgress<PlateSolveProgress>? solveProgress,
        IProgress<ApplicationStatus>? progress, CancellationToken token);

    /// <summary>
    /// #1589 — <see cref="CenterOnTarget(Coordinates, IProgress{PlateSolveProgress}?, IProgress{ApplicationStatus}?, CancellationToken)"/>
    /// with per-call <paramref name="options"/> laid over the profile's values. An overload, not an optional
    /// parameter: Moq setups are expression trees, which cannot leave an optional argument out (CS0854).
    /// </summary>
    Task<PlateSolveResult> CenterOnTarget(Coordinates target, CenterOptions options, IProgress<PlateSolveProgress>? solveProgress,
        IProgress<ApplicationStatus>? progress, CancellationToken token);

    /// <summary>A centering is under way (#2141): Center's reading in <see cref="RigOccupancy"/>.</summary>
    bool IsCentering { get; }

    /// <summary>#2142 — Center's stop in <see cref="RigOccupancy"/>: ends the centering under way and any queued behind
    /// it (each ends cancelled, so its next attempt does not slew), then returns once none is under way, or when
    /// <paramref name="ct"/> is cancelled. A Center started after the call is not stopped.</summary>
    Task StopAsync(CancellationToken ct);
}

/// <summary>#2142 — <see cref="ICenteringService.StopAsync"/> ended this centering, not its caller's token: a stop ladder
/// (the safety or fault park, the shutdown, Emergency Stop) has the mount now. A caller that only knows cancels sees one;
/// the meridian flip tells it from a Stop of its run.</summary>
public sealed class CenteringStoppedException : OperationCanceledException {
    public CenteringStoppedException() : base("The centering was stopped from outside.") { }
    public CenteringStoppedException(string message) : base(message) { }
    public CenteringStoppedException(string message, Exception innerException) : base(message, innerException) { }
}

/// <summary>#1589 — per-call centering options. A null value keeps the profile's.</summary>
/// <param name="Attempts">Solve tries per centering pass (the profile's <c>max_iterations</c> otherwise).</param>
/// <param name="MaxSolveOffsetDeg">A solve farther than this from the target stops centering at once, with no
/// sync or slew; the result is a failed <see cref="CenteringSolveResult"/> with <see cref="CenteringSolveResult.OffsetRefused"/> set.</param>
/// <param name="RefocusWhenBlurred">When the stars are far out of focus: do not take the same exposure again, run autofocus
/// once if a focuser is connected and nothing else has it or the main camera, then center once more. Without this and <paramref name="StopWhenBlurred"/> every try is used.</param>
/// <param name="StopWhenBlurred">For a run's re-center (<see cref="TargetRecenter"/>): do not take the same exposure again when the
/// stars are far out of focus, and run no autofocus; the run's own steps decide about that. The solver's message stays, because not
/// every such re-center tells the user that it failed.</param>
public sealed record CenterOptions(int? Attempts = null, double? MaxSolveOffsetDeg = null, bool RefocusWhenBlurred = false, bool StopWhenBlurred = false);
