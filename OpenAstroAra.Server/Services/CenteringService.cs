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
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>§28 centering — see <see cref="ICenteringService"/>. Builds the capture sequence + center-solve
/// parameters from the active profile and drives the ported centering loop over the live equipment.</summary>
public sealed partial class CenteringService : ICenteringService, IDisposable {
    // Serialize centering ops: each one slews/syncs the mount, so two concurrent calls (e.g. the §58.4 flip
    // recenter racing a REST caller) must not run at once. A second caller waits for the first to finish.
    private readonly SemaphoreSlim _centeringGate = new(1, 1);

    // Every centering path (CenterOnTarget, CenterAsync, CenterAndRotateAsync) holds this gate for its whole run,
    // and nothing else takes it: a held gate is a centering under way.
    public bool IsCentering => _centeringGate.CurrentCount == 0;

    // #2142 — every centering path links its token to this source; StopAsync cancels it and puts a fresh one in place,
    // so a Center queued on the gate ends too and the next Center starts clean.
    // shortcut: a replaced source is not disposed (it has no timer, so it holds nothing); disposing it could race a Center
    // that is just linking to it.
    private CancellationTokenSource _stop = new();

    public async Task StopAsync(CancellationToken ct) {
        await Interlocked.Exchange(ref _stop, new CancellationTokenSource()).CancelAsync().ConfigureAwait(false);
        while (IsCentering) {
            await Task.Delay(20, ct).ConfigureAwait(false);
        }
    }

    /// <summary>The caller's token, also cancelled by <see cref="StopAsync"/>.</summary>
    private CancellationTokenSource Stoppable(CancellationToken token) =>
        CancellationTokenSource.CreateLinkedTokenSource(token, Volatile.Read(ref _stop).Token);

    private readonly IProfileService profileService;
    private readonly IProfileStore? profileStore;
    private readonly IPlateSolverFactory plateSolverFactory;
    private readonly IImagingMediator imagingMediator;
    private readonly ITelescopeMediator telescopeMediator;
    private readonly IFilterWheelMediator filterWheelMediator;
    private readonly IDomeMediator domeMediator;
    private readonly IDomeFollower domeFollower;
    private readonly IRotatorMediator? rotatorMediator; // §38 rotation fidelity — null on rigs without a rotator
    // The main camera's orientation on the sky after each Center, for the stars' stretch direction on later lights.
    private readonly SkyOrientationMemo? orientation;
    internal CameraAngleFeed? CameraAngles { get; }
    // For a Center the user asked for whose stars are blurred: focus once, when nothing else has the focuser or the camera.
    private readonly IAutofocusExecutor? autofocus;
    private readonly RigOccupancy? occupancy;
    private readonly AutofocusRunTracker? autofocusRuns;

    public CenteringService(
            IProfileService profileService,
            IPlateSolverFactory plateSolverFactory,
            IImagingMediator imagingMediator,
            ITelescopeMediator telescopeMediator,
            IFilterWheelMediator filterWheelMediator,
            IDomeMediator domeMediator,
            IDomeFollower domeFollower,
            IRotatorMediator? rotatorMediator = null,
            IProfileStore? profileStore = null,
            SkyOrientationMemo? orientation = null,
            IAutofocusExecutor? autofocus = null,
            RigOccupancy? occupancy = null,
            AutofocusRunTracker? autofocusRuns = null,
            CameraAngleFeed? cameraAngles = null) {
        CameraAngles = cameraAngles;
        this.orientation = orientation;
        this.autofocus = autofocus;
        this.occupancy = occupancy;
        this.autofocusRuns = autofocusRuns;
        this.profileService = profileService;
        this.plateSolverFactory = plateSolverFactory;
        this.imagingMediator = imagingMediator;
        this.telescopeMediator = telescopeMediator;
        this.filterWheelMediator = filterWheelMediator;
        this.domeMediator = domeMediator;
        this.domeFollower = domeFollower;
        this.rotatorMediator = rotatorMediator;
            this.profileStore = profileStore;
    }

    public Task<PlateSolveResult> CenterOnTarget(Coordinates target, IProgress<PlateSolveProgress>? solveProgress,
            IProgress<ApplicationStatus>? progress, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(target);
        return CenterStoppableAsync(target, options: null, solveProgress, progress, token);
    }

    public Task<PlateSolveResult> CenterOnTarget(Coordinates target, CenterOptions options,
            IProgress<PlateSolveProgress>? solveProgress, IProgress<ApplicationStatus>? progress, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(target);
        ArgumentNullException.ThrowIfNull(options);
        return CenterStoppableAsync(target, options, solveProgress, progress, token);
    }

    /// <summary>#2067 — each re-slew looks for a stop of the mount only from its own start on. One that came while a picture was
    /// taken or solved (the mount stood still) must hold it too: this throws after any stop since now.</summary>
    private Action HoldAfterMountStop() {
        var stops = telescopeMediator as IMountMotionControl;
        var since = stops?.AbortEpoch;
        return () => {
            if (stops is not null && since is long from && stops.AbortEpoch != from) {
                throw new MountStoppedException { ByPerson = MountStopWatch.MadeByPerson(stops, from) };
            }
        };
    }

    // #2142 — a stop ladder ends this Center too (the flip's recenter). However the centering ends once StopAsync was
    // called, the caller is told it was stopped: the mount is the ladder's, also when the last solve had just succeeded.
    private async Task<PlateSolveResult> CenterStoppableAsync(Coordinates target, CenterOptions? options,
            IProgress<PlateSolveProgress>? solveProgress, IProgress<ApplicationStatus>? progress, CancellationToken token) {
        var stop = Volatile.Read(ref _stop).Token;
        using var stoppable = CancellationTokenSource.CreateLinkedTokenSource(token, stop);
        bool StoppedFromOutside() => stop.IsCancellationRequested && !token.IsCancellationRequested;
        var beforeSlew = HoldAfterMountStop();
        try {
            await _centeringGate.WaitAsync(stoppable.Token);
            PlateSolveResult result;
            try {
                var refocus = options?.RefocusWhenBlurred == true;
                var starCheck = refocus || options?.StopWhenBlurred == true ? StarCheck.StopWhenBlurred : StarCheck.NameTheCause;
                result = await CenterCoreAsync(target, starCheck, options, beforeSlew, solveProgress, progress, stoppable.Token);
                if (refocus && result is { Success: false, Stars: FrameStars.Blurred } && await FocusOnceAsync(progress, stoppable.Token)) {
                    result = await CenterCoreAsync(target, starCheck, options, beforeSlew, solveProgress, progress, stoppable.Token);
                }
                orientation?.Record(result);
                CameraAngles?.Report(result);
            } finally {
                _centeringGate.Release();
            }
            return StoppedFromOutside() ? throw new CenteringStoppedException() : result;
        } catch (Exception ex) when (ex is not CenteringStoppedException && StoppedFromOutside()) {
            throw new CenteringStoppedException("The centering was stopped from outside.", ex);
        }
    }

    /// <summary>One autofocus for a Center whose stars are blurred. False when there is no focuser, when something else has
    /// the focuser or the main camera (a Session focuses by its own plan), or when the autofocus failed.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The Center has failed already and says why. A focuser or camera fault here is logged and must not replace that reason; a cancel is rethrown.")]
    private async Task<bool> FocusOnceAsync(IProgress<ApplicationStatus>? progress, CancellationToken token) {
        if (autofocus?.CurrentFocus is null
                || occupancy?.Holders(RigHolding.Focuser | RigHolding.MainCamera).Any(name => name != RigOccupancy.Center) == true) {
            return false;
        }
        Logger.Info("Centering: the stars are blurred — running autofocus once before trying again");
        autofocusRuns?.StampNextTrigger("manual"); // the user's Center, not a sequence's step
        try {
            return await autofocus.RunAutofocusAsync(progress ?? new Progress<ApplicationStatus>(), token);
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Warning($"Centering: the autofocus for blurred stars failed: {ex.Message}");
            return false;
        }
    }

    private Task<PlateSolveResult> CenterCoreAsync(Coordinates target, StarCheck starCheck, CenterOptions? options,
            Action beforeSlew, IProgress<PlateSolveProgress>? solveProgress, IProgress<ApplicationStatus>? progress, CancellationToken token) {
        // ARA store → legacy settings first (same rule and reason as PlateSolveService).
        LegacyProfileBridge.SyncPlateSolve(profileService, profileStore);
        var profile = profileService.ActiveProfile
            ?? throw new PlateSolverConfigurationException("Cannot centre: no active profile is loaded.");
        var settings = profile.PlateSolveSettings;

        // ARA-store optics first, legacy fallback — same rule (and reason) as PlateSolveService.
        var (focalLength, pixelSize) = PlateSolveService.ResolveSolveGeometry(
            profileStore?.GetOpticsSettings(), profile.TelescopeSettings.FocalLength, profile.CameraSettings.PixelSize);
        if (!(focalLength > 0) || !(pixelSize > 0)) {
            throw new PlateSolverConfigurationException(
                $"Cannot centre: telescope focal length ({focalLength}) and camera pixel size ({pixelSize}) must both be configured (> 0) — set them in Options → Imaging → Optics.");
        }

        var plateSolver = plateSolverFactory.GetPlateSolver(settings);
        var blindSolver = plateSolverFactory.GetBlindSolver(settings);
        var centeringSolver = plateSolverFactory.GetCenteringSolver(
            plateSolver, blindSolver, imagingMediator, telescopeMediator, filterWheelMediator, domeMediator, domeFollower);

        // The solve exposure (SNAPSHOT so it isn't catalogued); the loop re-uses it each attempt.
        var sequence = new CaptureSequence(
            settings.ExposureTime, ImageTypes.SNAPSHOT, filterType: null,
            binning: new BinningMode(settings.Binning, settings.Binning), exposureCount: 1) {
            Gain = settings.Gain,
        };

        var parameter = new CenterSolveParameter {
            Asker = MoveAsker.Center,
            BeforeSlew = beforeSlew,
            Coordinates = target,
            Threshold = settings.Threshold, // centering tolerance (arcmin); loop converges below this
            FocalLength = focalLength,
            PixelSize = pixelSize,
            SearchRadius = settings.SearchRadius,
            Regions = settings.Regions,
            DownSampleFactor = settings.DownSampleFactor,
            MaxObjects = settings.MaxObjects,
            Timeout = PlateSolveService.TimeoutFrom(settings),
            // #1589 — the user's "Use blind solve as fallback" switch; the parameter's own default is on,
            // so without this copy centering ran slow whole-sky solves even with the switch off.
            BlindFailoverEnabled = settings.BlindFailoverEnabled,
            Binning = settings.Binning,
            Attempts = settings.NumberOfAttempts,
            StarCheck = starCheck,
            // A sequence's step, the user's Center and the flip say themselves that it failed; the re-centre of a dither
            // only logs it, so there the solver's message stays.
            QuietWhenUnsolved = options is not { StopWhenBlurred: true },
            // PlateSolveSettings.ReattemptDelay is in MINUTES (NINA's unit). Ara's default is 0 (retry at once);
            // the store's retry_delay_sec sets it (#1589).
            ReattemptDelay = TimeSpan.FromMinutes(settings.ReattemptDelay),
        };

        if (options?.Attempts is { } attempts) {
            parameter.Attempts = attempts;
        }
        parameter.MaxSolveOffsetDeg = options?.MaxSolveOffsetDeg;

        return centeringSolver.Center(sequence, parameter, solveProgress, progress, ct: token);
    }

    public void Dispose() {
        _centeringGate.Dispose();
        _stop.Dispose();
        GC.SuppressFinalize(this);
    }
}
