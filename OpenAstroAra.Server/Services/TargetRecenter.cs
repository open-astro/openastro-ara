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
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Astrometry;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

public enum TargetRecenterOutcome {
    /// <summary>No coordinate-bearing target to centre on (or no sequencer to ask).</summary>
    NotAttempted,
    /// <summary>No centering service is wired on this daemon.</summary>
    NoCenteringService,
    /// <summary>The plate solver is not configured (<see cref="PlateSolverConfigurationException"/>).</summary>
    Unconfigured,
    /// <summary>§38.10a — the target sits below the horizon limit; nothing was slewed.</summary>
    TargetTooLow,
    Recentered,
    Failed,
    /// <summary>The caller's own bound expired.</summary>
    Timeout,
    /// <summary>The caller's token was cancelled.</summary>
    Cancelled,
}

public readonly record struct TargetRecenterResult(TargetRecenterOutcome Outcome, double AltitudeDeg = double.NaN, double LimitDeg = double.NaN) {
    public static TargetRecenterResult Of(TargetRecenterOutcome outcome) => new(outcome);
}

/// <summary>
/// The ONE bounded, best-effort "plate solve and re-center on the run's target" used by the §35
/// safety auto-resume, the §38.10 resume refinement, the §42.2 star-lost recovery and a dither
/// restart after a long guiding gap. The §38.10a horizon guard runs first (a target that has sunk
/// below the limit is never slewed to), then <see cref="ICenteringService.CenterOnTarget"/> under
/// the caller's timeout. Nothing here throws except on a programming error: every rig fault maps
/// to an outcome the caller turns into an honest notification.
/// </summary>
public sealed partial class TargetRecenter {

    private readonly Func<ICenteringService?> _centering;
    private readonly IProfileStore? _profiles;
    private readonly ILogger<TargetRecenter> _logger;

    public TargetRecenter(Func<ICenteringService?> centering, IProfileStore? profiles = null, ILogger<TargetRecenter>? logger = null) {
        _centering = centering ?? throw new ArgumentNullException(nameof(centering));
        _profiles = profiles;
        _logger = logger ?? NullLogger<TargetRecenter>.Instance;
    }

    /// <summary>The first of <paramref name="runIds"/> whose live plan carries a coordinate target is
    /// centred on; with a single mount the other runs inherit whatever pointing results.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A coordinate read fault (including a timeout of the read's own, which is not the caller's cancellation) is logged and the next run is tried; only the caller's token ends the attempt.")]
    public async Task<TargetRecenterResult> RecenterActiveTargetAsync(ISequencerService? sequencer, IReadOnlyList<Guid> runIds, TimeSpan timeout, CancellationToken ct) {
        if (sequencer is null) {
            return TargetRecenterResult.Of(TargetRecenterOutcome.NotAttempted);
        }
        Coordinates? target = null;
        foreach (var id in runIds) {
            if (ct.IsCancellationRequested) {
                return TargetRecenterResult.Of(TargetRecenterOutcome.Cancelled);
            }
            try {
                target = await sequencer.GetActiveTargetCoordinatesAsync(id, ct).ConfigureAwait(false);
            } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
                return TargetRecenterResult.Of(TargetRecenterOutcome.Cancelled);
            } catch (Exception ex) {
                LogTargetReadFailed(ex, id);
            }
            if (target is not null) {
                break;
            }
        }
        if (target is null) {
            return TargetRecenterResult.Of(TargetRecenterOutcome.NotAttempted);
        }
        return await RecenterAsync(target, timeout, ct).ConfigureAwait(false);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort refinement boundary: a centering fault (camera busy, driver error, solver crash) degrades to a Failed outcome the caller reports; logged, never rethrown.")]
    public async Task<TargetRecenterResult> RecenterAsync(Coordinates target, TimeSpan timeout, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(target);
        if (ct.IsCancellationRequested) {
            return TargetRecenterResult.Of(TargetRecenterOutcome.Cancelled);
        }
        // #2139 — asked up front (record 0026): a target too low is skipped, not refused mid-Center.
        if (MoveAdmission.TargetTooLow(MoveAsker.TargetRecenter, _profiles, target, _logger) is { } low) {
            LogTargetTooLow(low.AltitudeDeg, low.LimitDeg);
            return new TargetRecenterResult(TargetRecenterOutcome.TargetTooLow, low.AltitudeDeg, low.LimitDeg);
        }
        ICenteringService? centering;
        try {
            centering = _centering();
        } catch (Exception ex) {
            LogCenteringFailed(ex);
            return TargetRecenterResult.Of(TargetRecenterOutcome.Failed);
        }
        if (centering is null) {
            return TargetRecenterResult.Of(TargetRecenterOutcome.NoCenteringService);
        }
        using var bounded = CancellationTokenSource.CreateLinkedTokenSource(ct);
        bounded.CancelAfter(timeout);
        try {
            LogStarted(target.RADegrees, target.Dec);
            // Blurred stars end it at the first picture: the same picture again cannot match the sky either.
            var result = await centering.CenterOnTarget(target, new CenterOptions(StopWhenBlurred: true), solveProgress: null, progress: null, bounded.Token).ConfigureAwait(false);
            return TargetRecenterResult.Of(result?.Success == true ? TargetRecenterOutcome.Recentered : TargetRecenterOutcome.Failed);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            return TargetRecenterResult.Of(TargetRecenterOutcome.Cancelled);
        } catch (OperationCanceledException) {
            LogTimedOut((int) timeout.TotalSeconds);
            return TargetRecenterResult.Of(TargetRecenterOutcome.Timeout);
        } catch (PlateSolverConfigurationException ex) {
            LogUnconfigured(ex);
            return TargetRecenterResult.Of(TargetRecenterOutcome.Unconfigured);
        } catch (Exception ex) {
            LogCenteringFailed(ex);
            return TargetRecenterResult.Of(TargetRecenterOutcome.Failed);
        }
    }

    [LoggerMessage(EventId = 4240, Level = LogLevel.Information, Message = "Re-centering on the run's target (RA {RaDeg:F3}°, Dec {DecDeg:F3}°) by plate solve")]
    private partial void LogStarted(double raDeg, double decDeg);

    [LoggerMessage(EventId = 4241, Level = LogLevel.Warning, Message = "Re-center timed out after {TimeoutSec} s")]
    private partial void LogTimedOut(int timeoutSec);

    [LoggerMessage(EventId = 4242, Level = LogLevel.Warning, Message = "Re-center skipped: no plate solver configured")]
    private partial void LogUnconfigured(Exception exception);

    [LoggerMessage(EventId = 4243, Level = LogLevel.Warning, Message = "Re-center failed")]
    private partial void LogCenteringFailed(Exception exception);

    [LoggerMessage(EventId = 4244, Level = LogLevel.Warning, Message = "Re-center: reading run {RunId}'s target failed")]
    private partial void LogTargetReadFailed(Exception exception, Guid runId);

    [LoggerMessage(EventId = 4245, Level = LogLevel.Information, Message = "§38.10a re-center skipped: target at {AltitudeDeg:F1}° is below the {LimitDeg:F1}° horizon limit")]
    private partial void LogTargetTooLow(double altitudeDeg, double limitDeg);

}
