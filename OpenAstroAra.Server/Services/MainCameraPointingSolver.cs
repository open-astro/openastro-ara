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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>The frame source of a polar-align measurement on the main camera: one main-camera snapshot, solved with the
/// main optics, returned as an apparent-of-date pointing. Failure to solve is <c>Success=false</c>;
/// a busy camera throws a <see cref="RefusalException"/> (<c>camera-busy</c>), unset optics
/// <see cref="PlateSolverConfigurationException"/>.</summary>
public interface IPolarAlignMainCameraSolver {
    /// <param name="blindFailover">Walk the staged search (wider radii, then the blind solver) when the near
    /// solve misses: right for a measurement's point (the mount may be degrees off), wrong for the live loop, whose
    /// contract is fail fast and shoot again (#1136) — a blind cascade there freezes the readout for minutes.</param>
    Task<PolarAlignSolveOutcome> CaptureAndSolveAsync(
        double exposureSeconds, (double RaDeg, double DecDeg)? hintJnow, bool blindFailover, CancellationToken ct);

    /// <summary>Why the main camera cannot shoot right now (not connected), or null when it can — or
    /// when the daemon has no camera service to ask. A main-camera Start checks this before it
    /// moves the mount, so a camera that is off refuses at once instead of turning the mount and then
    /// blaming the sky.</summary>
    Task<string?> UnavailableReasonAsync(CancellationToken ct);
}

/// <summary>
/// One main-camera snapshot (SNAPSHOT type — never catalogued), plate-solved with the profile's main
/// optics and the mount's reported pointing as the hint. The shared capture-and-solve behind §57.4
/// Verify Position and a main-camera polar-align measurement: both only LOOK — one attempt, no sync, no slew.
/// </summary>
public sealed class MainCameraPointingSolver : IPolarAlignMainCameraSolver {
    /// <summary>The camera-busy sentence. A main-camera polar-align measurement shows the exception's message, so it stays.</summary>
    public const string CameraBusyMessage = "The camera is busy with an exposure — try Verify Position again once it has read out.";

    private readonly IProfileService _profileService;
    private readonly IProfileStore? _profileStore;
    private readonly IPlateSolverFactory _plateSolverFactory;
    private readonly IImagingMediator _imagingMediator;
    private readonly ITelescopeMediator _telescopeMediator;
    private readonly IFilterWheelMediator _filterWheelMediator;
    private readonly ICameraService? _camera;

    public MainCameraPointingSolver(
            IProfileService profileService,
            IPlateSolverFactory plateSolverFactory,
            IImagingMediator imagingMediator,
            ITelescopeMediator telescopeMediator,
            IFilterWheelMediator filterWheelMediator,
            IProfileStore? profileStore = null,
            ICameraService? camera = null) {
        _profileService = profileService;
        _plateSolverFactory = plateSolverFactory;
        _imagingMediator = imagingMediator;
        _telescopeMediator = telescopeMediator;
        _filterWheelMediator = filterWheelMediator;
        _profileStore = profileStore;
        _camera = camera;
    }

    public async Task<string?> UnavailableReasonAsync(CancellationToken ct) {
        // The same optics check the capture makes, so a focal length left at 0 refuses before the
        // mount moves instead of after Home and the move off the axis (the 2026-11-07 first attempt).
        LegacyProfileBridge.SyncPlateSolve(_profileService, _profileStore);
        var profile = _profileService.ActiveProfile;
        if (profile is null) {
            return "Cannot polar-align: no active profile is loaded.";
        }
        var (focalLength, pixelSize) = PlateSolveService.ResolveSolveGeometry(
            _profileStore?.GetOpticsSettings(), profile.TelescopeSettings.FocalLength, profile.CameraSettings.PixelSize);
        if (PlateSolveService.MissingOptics(focalLength, pixelSize).Length > 0) {
            return $"Cannot polar-align: telescope focal length ({focalLength}) and camera pixel size ({pixelSize}) must both be configured (> 0) — set them in Options → Imaging → Optics.";
        }
        if (_camera is null) {
            return null;
        }
        var camera = await _camera.GetAsync(ct).ConfigureAwait(false);
        if (camera?.State != OpenAstroAra.Server.Contracts.EquipmentConnectionState.Connected) {
            return "the main camera is not connected — connect it, or start polar alignment at the fine stage";
        }
        // A live view or a sequence holding the camera would fail every rough frame as "camera busy"
        // after the mount has homed and slewed; say so first (an unnamed start falls back to fine).
        return _camera.IsFreeToCapture(this)
            ? null
            : "the main camera is busy (a live view or a sequence holds it) — stop it, or start polar alignment at the fine stage";
    }

    /// <summary>False when no profile is loaded (unreachable in the daemon; a fault, never a refusal).</summary>
    public bool HasActiveProfile => _profileService.ActiveProfile is not null;

    /// <summary>The optics the capture's solve geometry still lacks (see <see cref="PlateSolveService.MissingOptics"/>);
    /// empty when both are set, and on no active profile (that fault is not a refusal).</summary>
    public string[] MissingOptics() {
        LegacyProfileBridge.SyncPlateSolve(_profileService, _profileStore);
        if (_profileService.ActiveProfile is not { } profile) {
            return [];
        }
        var (focalLength, pixelSize) = PlateSolveService.ResolveSolveGeometry(
            _profileStore?.GetOpticsSettings(), profile.TelescopeSettings.FocalLength, profile.CameraSettings.PixelSize);
        return PlateSolveService.MissingOptics(focalLength, pixelSize);
    }

    /// <summary>The mount's reported pointing, or null when it is not connected.</summary>
    public Coordinates? MountPointing() {
        var info = _telescopeMediator.GetInfo();
        return info?.Connected == true ? info.Coordinates : null;
    }

    /// <summary>Where the last slew was aimed, or null when the mount is not connected.</summary>
    public Coordinates? MountTarget() {
        var info = _telescopeMediator.GetInfo();
        return info?.Connected == true ? info.TargetCoordinates : null;
    }

    /// <summary>Capture one snapshot and solve it. <paramref name="purpose"/> prefixes the
    /// configuration messages ("Cannot verify the position", "Cannot polar-align"). <paramref name="exposed"/>
    /// (#2173) runs once, synchronously, when the frame is read out and before it is solved.
    /// <paramref name="quietWhenUnsolved"/> keeps a frame that does not solve out of the messages.</summary>
    public async Task<PlateSolveResult> CaptureAndSolveRawAsync(
            double exposureSeconds, Coordinates? hint, bool blindFailover, string purpose, CancellationToken ct, Action? exposed = null,
            bool quietWhenUnsolved = false) {
        LegacyProfileBridge.SyncPlateSolve(_profileService, _profileStore);
        var profile = _profileService.ActiveProfile
            ?? throw new PlateSolverConfigurationException($"{purpose}: no active profile is loaded.");
        var settings = profile.PlateSolveSettings;
        var (focalLength, pixelSize) = PlateSolveService.ResolveSolveGeometry(
            _profileStore?.GetOpticsSettings(), profile.TelescopeSettings.FocalLength, profile.CameraSettings.PixelSize);
        if (PlateSolveService.MissingOptics(focalLength, pixelSize).Length > 0) {
            throw new PlateSolverConfigurationException(
                $"{purpose}: telescope focal length ({focalLength}) and camera pixel size ({pixelSize}) must both be configured (> 0) — set them in Options → Imaging → Optics.");
        }

        // Fail fast while another exposure holds the camera: the capture path would otherwise wait
        // on the gate for up to 20 minutes, long past any client's timeout (review of #1346).
        if (_camera is not null && !_camera.IsFreeToCapture(this)) {
            throw new RefusalException(RefusalCatalog.CameraBusy, CameraBusyMessage);
        }

        var captureSolver = _plateSolverFactory.GetCaptureSolver(
            _plateSolverFactory.GetPlateSolver(settings), _plateSolverFactory.GetBlindSolver(settings), _imagingMediator, _filterWheelMediator);
        // SNAPSHOT: never catalogued, like the centering exposures.
        var sequence = new CaptureSequence(exposureSeconds, ImageTypes.SNAPSHOT, filterType: null,
            binning: new BinningMode(settings.Binning, settings.Binning), exposureCount: 1) { Gain = settings.Gain };
        var parameter = new CaptureSolverParameter {
            Coordinates = hint,              // the hint: where the mount THINKS it is
            FocalLength = focalLength,
            PixelSize = pixelSize,
            SearchRadius = settings.SearchRadius,
            Regions = settings.Regions,
            DownSampleFactor = settings.DownSampleFactor,
            MaxObjects = settings.MaxObjects,
            Timeout = PlateSolveService.TimeoutFrom(settings),
            Binning = settings.Binning,
            BlindFailoverEnabled = blindFailover,
            StagedSearchEnabled = blindFailover, // no widening either when the caller wants one fast look
            Attempts = 1,                    // one look; the caller decides what to do next
            ReattemptDelay = TimeSpan.Zero,
            QuietWhenUnsolved = quietWhenUnsolved,
        };
        var solveProgress = exposed is null ? null : new ExposedOnce(exposed);
        return await captureSolver.Solve(sequence, parameter, solveProgress, null, ct).ConfigureAwait(false);
    }

    // #2173 — CaptureSolver reports the frame's thumbnail once it is read out, before it solves: the caller's hook runs
    // then, inline (a Progress<T> would post it later).
    private sealed class ExposedOnce(Action exposed) : IProgress<PlateSolveProgress> {
        private int _done;

        public void Report(PlateSolveProgress value) {
            if (value?.PlateSolveResult is null && Interlocked.Exchange(ref _done, 1) == 0) {
                exposed();
            }
        }
    }

    /// <summary>Coarse-stage frame. A seed frame keeps the blind fallback (the mount at Home may be degrees
    /// off); a live frame takes one near look and lets the loop shoot again.</summary>
    public async Task<PolarAlignSolveOutcome> CaptureAndSolveAsync(
            double exposureSeconds, (double RaDeg, double DecDeg)? hintJnow, bool blindFailover, CancellationToken ct) {
        Coordinates? hint = hintJnow is { } h
            ? new Coordinates(h.RaDeg, h.DecDeg, Epoch.JNOW, Coordinates.RAType.Degrees)
            : MountPointing();
        var result = await CaptureAndSolveRawAsync(exposureSeconds, hint, blindFailover, "Cannot polar-align", ct,
            quietWhenUnsolved: !blindFailover).ConfigureAwait(false); // a live frame: a turning knob blurs it, and the loop shows that itself
        if (result?.Success != true || result.Coordinates is null) {
            return new PolarAlignSolveOutcome(false, 0, 0);
        }
        var apparent = result.Coordinates.Transform(Epoch.JNOW);
        return new PolarAlignSolveOutcome(true, apparent.RADegrees, apparent.Dec, PolarAlignSolveOutcome.PositionAngleOf(result),
            PixelScaleArcsec: SolvePixelScaleArcsec(), ExposureStart: result.ExposureStart,
            PositionAngleJnowDeg: PolarAlignSolveOutcome.PositionAngleOfDate(result, apparent));
    }

    /// <summary>#2072 — the arcsec per pixel of the frame the capture solves: the main optics and the plate-solve
    /// binning it was told (<see cref="CaptureAndSolveRawAsync"/>); null with no profile or unset optics.</summary>
    private double? SolvePixelScaleArcsec() {
        if (_profileService.ActiveProfile is not { } profile) {
            return null;
        }
        var (focalLength, pixelSize) = PlateSolveService.ResolveSolveGeometry(
            _profileStore?.GetOpticsSettings(), profile.TelescopeSettings.FocalLength, profile.CameraSettings.PixelSize);
        return PolarAlignFrameSolver.PixelScaleArcsecOrNull(pixelSize * Math.Max((short)1, profile.PlateSolveSettings.Binning), focalLength);
    }
}
