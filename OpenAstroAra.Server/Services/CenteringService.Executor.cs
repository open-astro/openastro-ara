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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §28/§38 — the service also serves the sequencer's <see cref="ICenteringExecutor"/> seam
/// (one singleton for both surfaces, per the §8.1 mediator-unification pattern), so a
/// sequence's <c>CenterAndRotate</c> drives the SAME capture → plate-solve → sync → re-slew
/// loop the REST surface and the §58.4 meridian-flip recenter use — including its internal
/// serialization (concurrent centre requests queue rather than fight over the mount).
/// </summary>
public sealed partial class CenteringService : ICenteringExecutor {

    // Rotation-convergence bound, deliberately independent of PlateSolveSettings.NumberOfAttempts:
    // that setting is the SOLVE-retry-on-failure count (CaptureSolverParameter.Attempts, consumed
    // inside CaptureSolver.Solve), and the centring loop's own re-slew bound is likewise a
    // hardcoded 10 inside CenteringSolver — a user tuning solve retries down to fail fast must
    // not also starve rotation convergence (review finding).
    private const int MaxRotationMoves = 10;

    /// <inheritdoc/>
    public Task<CenteringResult> CenterAsync(Coordinates target, IProgress<ApplicationStatus> progress, CancellationToken token) =>
        GoToForSequenceAsync(target, slewFirst: true, positionAngleDeg: null, progress, token);

    private async Task<CenteringResult> CentreForSequenceAsync(Coordinates target, Action beforeSlew, IProgress<ApplicationStatus> progress, CancellationToken token) {
        var result = await CenterCoreAsync(target, StarCheck.StopWhenBlurred, options: null, beforeSlew, solveProgress: null, progress, token);
        orientation?.Record(result);
        CameraAngles?.Report(result);
        if (result.Success) {
            // #2344 — the picture that centred the target also says how the camera stands.
            return new CenteringResult(Camera: double.IsFinite(result.PositionAngle) && profileService.ActiveProfile is { } profile
                ? new CameraAngle(result.PositionAngle, profile.PlateSolveSettings.RotationTolerance)
                : null);
        }
        // The solver answers "not solved" when a Stop kills it: that is a cancel, not a picture that failed.
        token.ThrowIfCancellationRequested();
        return new CenteringResult(CenteringStep.Centre, result.Stars,
            PictureMatched: result is { Coordinates: not null } and not CenteringSolveResult { OffsetRefused: true });
    }

    /// <inheritdoc/>
    public Task<CenteringResult> CenterAndRotateAsync(Coordinates target, double positionAngleDeg,
            IProgress<ApplicationStatus> progress, CancellationToken token) =>
        GoToForSequenceAsync(target, slewFirst: true, positionAngleDeg, progress, token);

    /// <inheritdoc/>
    public Task<CenteringResult> CenterAgainAsync(Coordinates target, double? positionAngleDeg,
            IProgress<ApplicationStatus> progress, CancellationToken token) =>
        GoToForSequenceAsync(target, slewFirst: false, positionAngleDeg, progress, token);

    private async Task<CenteringResult> GoToForSequenceAsync(Coordinates target, bool slewFirst, double? positionAngleDeg,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(target);
        if (positionAngleDeg is not null && rotator is null) {
            throw new PlateSolverConfigurationException("Cannot rotate: no rotator is wired into the centering service.");
        }
        using var stoppable = Stoppable(token);
        token = stoppable.Token;
        var beforeSlew = HoldAfterMountStop();
        await _centeringGate.WaitAsync(token);
        try {
            if (slewFirst) {
                beforeSlew(); // a stop while this one waited for its turn
            }
            if (slewFirst && !await SlewToTargetAsync(target, token)) {
                return CenteringResult.Failed(CenteringStep.Slew);
            }
            if (positionAngleDeg is { } angle) {
                // NINA's rotate-first order (Center&Rotate): settle the position angle before the
                // centre — a rotator move shifts the field centre on off-axis rigs, so rotating
                // after centring would immediately un-centre what the loop just converged.
                var rotated = await RotateToPositionAngleAsync(rotator!, angle, token);
                if (!rotated.Success) {
                    return rotated;
                }
            }
            return await CentreForSequenceAsync(target, beforeSlew, progress, token);
        } finally {
            _centeringGate.Release();
        }
    }

    // NINA's Center / Center and Rotate slew to the target before the first solve. Without it the
    // rotation solve and the centring solve both run wherever the mount happens to be (the pole after
    // unpark), the hinted solve misses, and the mount only moves after a slow blind solve — or never,
    // when that fails too (rig night 2026-10-17).
    private async Task<bool> SlewToTargetAsync(Coordinates target, CancellationToken token) {
        Logger.Info($"Centering: slewing to {target} before the first solve");
        if (await mount.SlewToCoordinatesAsync(target, MoveAsker.Center, token)) {
            return true;
        }
        Logger.Warning($"Centering: the slew to {target} was refused (mount not connected, parked, at a limit or the target below the horizon) — not solving off target");
        return false;
    }

    // Solve → sync the rotator to the solved sky angle → move by the folded delta, until the
    // solved position angle is within the profile's RotationTolerance (NINA parity, including
    // the once-more-than-attempts loop shape: attempt N's move gets verified by solve N+1).
    private async Task<CenteringResult> RotateToPositionAngleAsync(IRotatorPort rotator,
            double positionAngleDeg, CancellationToken token) {
        // Rotation runs before the centre, so it needs the same ARA store → legacy sync.
        LegacyProfileBridge.SyncPlateSolve(profileService, profileStore);
        var profile = profileService.ActiveProfile
            ?? throw new PlateSolverConfigurationException("Cannot rotate: no active profile is loaded.");
        var settings = profile.PlateSolveSettings;
        // ARA-store optics first, legacy fallback — the legacy focal length stays NaN on a
        // configured rig, so reading it alone failed every Center and Rotate.
        var (focalLength, pixelSize) = PlateSolveService.ResolveSolveGeometry(
            profileStore?.GetOpticsSettings(), profile.TelescopeSettings.FocalLength, profile.CameraSettings.PixelSize);
        if (!(focalLength > 0) || !(pixelSize > 0)) {
            throw new PlateSolverConfigurationException(
                $"Cannot rotate: telescope focal length ({focalLength}) and camera pixel size ({pixelSize}) must both be configured (> 0) — set them in Options → Imaging → Optics.");
        }
        var plateSolver = plateSolverFactory.GetPlateSolver(settings);
        var blindSolver = plateSolverFactory.GetBlindSolver(settings);
        var captureSolver = plateSolverFactory.GetCaptureSolver(plateSolver, blindSolver, camera, filterWheel);
        var sequence = new CaptureSequence(
            settings.ExposureTime, ImageTypes.SNAPSHOT, filterType: null,
            binning: new BinningMode(settings.Binning, settings.Binning), exposureCount: 1) {
            Gain = settings.Gain,
        };
        var parameter = new CaptureSolverParameter {
            FocalLength = focalLength,
            PixelSize = pixelSize,
            SearchRadius = settings.SearchRadius,
            Regions = settings.Regions,
            DownSampleFactor = settings.DownSampleFactor,
            MaxObjects = settings.MaxObjects,
            Timeout = PlateSolveService.TimeoutFrom(settings),
            BlindFailoverEnabled = settings.BlindFailoverEnabled, // #1589 — the user's blind-fallback switch, as for the centre
            Binning = settings.Binning,
            Attempts = settings.NumberOfAttempts,
            StarCheck = StarCheck.StopWhenBlurred,
            QuietWhenUnsolved = true, // the failed step says so
            ReattemptDelay = TimeSpan.FromMinutes(settings.ReattemptDelay),
            Coordinates = mount.GetCurrentPosition(),
        };
        for (var attempt = 0; attempt <= MaxRotationMoves; attempt++) {
            token.ThrowIfCancellationRequested();
            var solve = await captureSolver.Solve(sequence, parameter, solveProgress: null, progress: null, token);
            if (!solve.Success) {
                token.ThrowIfCancellationRequested(); // a Stop, not a picture that failed
                Logger.Warning("Center-and-rotate: the rotation solve failed — the position angle cannot be verified");
                return new CenteringResult(CenteringStep.Rotate, solve.Stars);
            }
            if (!double.IsFinite(solve.PositionAngle)) {
                Logger.Warning("Center-and-rotate: the rotation solve gave no position angle, so nothing says how far to turn");
                return CenteringResult.Failed(CenteringStep.Rotate);
            }
            await SyncRotatorAsync(rotator, solve.PositionAngle, token);
            var delta = FoldRotationDelta(positionAngleDeg, solve.PositionAngle);
            if (Math.Abs(delta) <= settings.RotationTolerance) {
                Logger.Info($"Center-and-rotate: solved position angle {solve.PositionAngle:0.##}°, target {positionAngleDeg:0.##}° — within ±{settings.RotationTolerance:0.##}° after {attempt} move(s) (§38)");
                return CenteringResult.Ok;
            }
            if (attempt == MaxRotationMoves) {
                break; // the last solve only verifies — no un-verified trailing move
            }
            Logger.Info($"Center-and-rotate: solved position angle {solve.PositionAngle:0.##}°, target {positionAngleDeg:0.##}° — rotating by {delta:0.##}° (§38)");
            // With rotator limits in the profile, the frame may only be reachable turned by 180 degrees (the same framing).
            await rotator.TurnToFramingAsync((float)delta, token);
        }
        Logger.Warning($"Center-and-rotate: rotation did not converge within {MaxRotationMoves} move(s) to ±{settings.RotationTolerance:0.##}°");
        return CenteringResult.Failed(CenteringStep.Rotate);
    }

    // Feeds the solved angle back so the rotator's sky-angle frame tracks reality. The turn after it is relative, so a
    // rotator that does not take the angle still reaches the plan's.
    private static async Task SyncRotatorAsync(IRotatorPort rotator, double positionAngleDeg, CancellationToken token) {
        try {
            await rotator.SyncSkyAsync((float)positionAngleDeg, token);
        } catch (SequenceEntityFailedException ex) {
            Logger.Warning($"Center-and-rotate: {ex.Message}");
        }
    }

    /// <summary>
    /// The signed shortest rotation from the solved to the target position angle, folded into
    /// (-90°, +90°]: a frame rotated by 180° is the SAME framing (the sensor is a rectangle),
    /// so 350° → 172° is an 2° move, not 178°. The plan's own check of the angle uses the same one.
    /// </summary>
    internal static double FoldRotationDelta(double targetPositionAngleDeg, double solvedPositionAngleDeg) =>
        CameraTurns.Fold(targetPositionAngleDeg, solvedPositionAngleDeg);
}