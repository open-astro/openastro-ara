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
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §45 — solve one guider-saved polar-align FITS into an apparent-of-date pointing. The seam the
/// <see cref="PolarAlignService"/> loop calls per frame; faked in tests so the state machine is
/// exercised without ASTAP or files. A solve failure (no stars, clouds) is a NORMAL outcome
/// (<c>Success=false</c>), not an exception — the loop pauses and retries; configuration problems
/// (no guide optics, no solver path) throw <see cref="PlateSolverConfigurationException"/> so Start
/// can fail fast with an actionable message.
/// </summary>
public interface IPolarAlignFrameSolver {

    /// <summary>
    /// Solve the FITS at <paramref name="fitsPath"/>. <paramref name="hintRaDegJnow"/>/<paramref name="hintDecDegJnow"/>
    /// (apparent-of-date degrees), when supplied, seed a near solve around where the frame is expected —
    /// essential for the small guide-cam FOV. Returns apparent-of-date degrees (precessed from the
    /// solver's J2000 output — precession is arcmin-scale since J2000 and may not be skipped, §45.8).
    /// </summary>
    /// <param name="binning">The binning the frame was captured at (§45.4). The guider saves the
    /// binned frame, so its pixel scale is the guide pixel size × this; the solver must be told, or a
    /// 2×2 frame is searched at half its true scale and never solves.</param>
    Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct);

    /// <summary><see cref="SolveAsync(string, int, double?, double?, CancellationToken)"/> for a photo of the live loop: a
    /// knob that turns blurs some of them, and the loop counts and shows those itself, so one that plainly does not solve
    /// posts no message.</summary>
    Task<PolarAlignSolveOutcome> SolveLiveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) =>
        SolveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, ct);

    /// <summary>#2173 — <see cref="SolveAsync(string, int, double?, double?, CancellationToken)"/> that may widen to the
    /// staged search and the blind solver when the near solve misses (<paramref name="blindFailover"/>): the plate-solve
    /// check of an unverified mount, whose hint may be a false zero degrees away. Never the §45 loop's frames.</summary>
    Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, bool blindFailover,
            CancellationToken ct) =>
        SolveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, ct);

    /// <summary>
    /// Solve a frame that would not solve at the configured scale once more with no scale hint, and report the
    /// guide focal length (mm) its measured scale implies; null when it does not solve either (#1715). Run once,
    /// after the seed frames fail, to tell a wrong guide focal length from a bad sky.
    /// </summary>
    Task<double?> MeasureFocalLengthAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) =>
        Task.FromResult<double?>(null);
}

/// <summary>One solved (or unsolved) §45 frame. Coordinates are apparent-of-date degrees, valid only
/// when <see cref="Success"/> is true. <see cref="PositionAngleDeg"/> is the solve's position angle (the
/// image's rotation from celestial north, degrees), null when the solver gave none; the plate-solve check of the
/// mount's position reads the pier side from it. <c>SigmaArcsec</c> (#2072) is set on a point averaged from several solves: the
/// 1σ of its mean per axis on the sky, from their scatter (<see cref="PolarAlignGeometry.MeanStandardErrorArcsec"/>);
/// null on a single solve, which has no scatter to measure. <c>Solves</c> is how many solves the point averages (1 for a
/// single solve): the fit never counts a point surer than the solver's own precision of that mean
/// (<see cref="PolarAlignService.PointSigmaArcsec"/>). <c>PixelScaleArcsec</c> (#2072) is the arcsec per (binned) pixel of
/// the frame, from the optics the solver was given (the guide camera's or the main camera's, whichever took it); it
/// scales that precision floor. Null when unknown. <c>ExposureStart</c> is when the main camera's exposure started; null when
/// it is not known, and from the guide camera's solver, which only sees the file. <c>PositionAngleJnowDeg</c> is the position
/// angle from north of date, the frame of the coordinates (<see cref="PositionAngleOfDate"/>): with them it gives the camera's
/// whole attitude, which tells a knob turn from a turn of anything else. On a point averaged from several solves it is
/// their median, and <c>PositionAngleSpreadDeg</c> their scatter about it (one frame's 1σ, null on a single solve).</summary>
public sealed record PolarAlignSolveOutcome(bool Success, double RaDegJnow, double DecDegJnow, double? PositionAngleDeg = null,
    double? SigmaArcsec = null, int Solves = 1, double? PixelScaleArcsec = null, DateTimeOffset? ExposureStart = null,
    double? PositionAngleJnowDeg = null, double? PositionAngleSpreadDeg = null) {

    /// <summary>The position angle of a solver's result, or null when it is not a finite number.</summary>
    public static double? PositionAngleOf(PlateSolveResult result) =>
        double.IsFinite(result.PositionAngle) ? result.PositionAngle : null;

    /// <summary>The solver's position angle counted from north of date instead of J2000's north, at <paramref name="apparent"/>
    /// (the result's coordinates of date): the two differ by precession, more the nearer the pole. A second point along the
    /// J2000 angle is moved to the date too, and the angle is read between the two. Null when the solver gave none.</summary>
    public static double? PositionAngleOfDate(PlateSolveResult result, Coordinates apparent) {
        if (PositionAngleOf(result) is not double angle || result.Coordinates is null) {
            return null;
        }
        var from = result.Coordinates.Transform(Epoch.J2000);
        var (ra, dec) = PolarAlignGeometry.AlongPositionAngle(from.RADegrees, from.Dec, angle, distanceDeg: 0.5);
        var along = new Coordinates(ra, dec, Epoch.J2000, Coordinates.RAType.Degrees).Transform(Epoch.JNOW);
        return PolarAlignGeometry.PositionAngleDeg(apparent.RADegrees, apparent.Dec, along.RADegrees, along.Dec);
    }
}

/// <summary>
/// §45 — the real frame solver: read the guider's 16-bit FITS, wrap it as <c>IImageData</c>, and run
/// the profile-configured solver (ASTAP) with the GUIDE optics — <c>Phd2SettingsDto.GuideFocalLength</c>
/// / <c>GuidePixelSize</c> (§63.19), not the main scope's, because the PA frames come from the guide
/// camera through the guider's <c>capture_single_frame</c>.
/// </summary>
public sealed class PolarAlignFrameSolver : IPolarAlignFrameSolver {

    private readonly IProfileService _profileService;
    private readonly IProfileStore _store;
    private readonly IPlateSolverFactory _solverFactory;
    private readonly Func<CancellationToken, Task<(double PixelSizeUm, double PixelScaleArcsec)?>>? _guiderOptics;

    /// <param name="guiderOptics">The connected guider's camera pixel size (its Alpaca driver, through the
    /// guider) and its working pixel scale, for a profile that leaves the guide optics unset; null when the
    /// guider can't say.</param>
    public PolarAlignFrameSolver(IProfileService profileService, IProfileStore store, IPlateSolverFactory solverFactory,
            Func<CancellationToken, Task<(double PixelSizeUm, double PixelScaleArcsec)?>>? guiderOptics = null,
            TimeProvider? clock = null) {
        _profileService = profileService;
        _store = store;
        _solverFactory = solverFactory;
        _guiderOptics = guiderOptics;
        _clock = clock ?? TimeProvider.System;
    }

    private readonly TimeProvider _clock;

    // The guider's last answer, reused for a minute: frames come about once a second and each ask is three
    // guider RPCs (ALP-4982). A minute still picks up a swapped guide camera within a routine.
    private static readonly TimeSpan GuiderOpticsLife = TimeSpan.FromMinutes(1);
    // Unsynchronised on purpose: SolveAsync runs one frame at a time per routine and the solver
    // isn't shared. Share it across concurrent solves and these two need a lock (or one record).
    private (double PixelSizeUm, double PixelScaleArcsec)? _lastGuiderOptics;
    private DateTimeOffset _lastGuiderOpticsAt;

    private async Task<(double PixelSizeUm, double PixelScaleArcsec)?> GuiderOpticsAsync(CancellationToken ct) {
        var now = _clock.GetUtcNow();
        if (_lastGuiderOptics is { } last && now - _lastGuiderOpticsAt < GuiderOpticsLife) {
            return last;
        }
        var read = await _guiderOptics!(ct).ConfigureAwait(false);
        if (read is not null) {
            _lastGuiderOptics = read;
            _lastGuiderOpticsAt = now;
        }
        return read;
    }

    public Task<PolarAlignSolveOutcome> SolveAsync(
            string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) =>
        SolveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, blindFailover: false, ct);

    public Task<PolarAlignSolveOutcome> SolveLiveAsync(
            string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) =>
        SolveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, blindFailover: false, quietWhenUnsolved: true, ct);

    public Task<PolarAlignSolveOutcome> SolveAsync(
            string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, bool blindFailover, CancellationToken ct) =>
        SolveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, blindFailover, quietWhenUnsolved: false, ct);

    private async Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow,
            bool blindFailover, bool quietWhenUnsolved, CancellationToken ct) {
        var (result, binnedPixelSizeUm, focalLengthMm) = await SolveCoreAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, searchScale: false, ct,
            blindFailover, quietWhenUnsolved).ConfigureAwait(false);
        if (result?.Success != true || result.Coordinates is null) {
            return new PolarAlignSolveOutcome(false, 0, 0);
        }
        var apparent = result.Coordinates.Transform(Epoch.JNOW);
        // #2072 — the scale the solver was told (guide optics × binning), for the fit's precision floor.
        return new PolarAlignSolveOutcome(true, apparent.RADegrees, apparent.Dec, PolarAlignSolveOutcome.PositionAngleOf(result),
            PixelScaleArcsec: PixelScaleArcsecOrNull(binnedPixelSizeUm, focalLengthMm),
            PositionAngleJnowDeg: PolarAlignSolveOutcome.PositionAngleOfDate(result, apparent));
    }

    /// <summary>#2072 — the arcsec per pixel of a frame from its (binned) pixel size and focal length; null when the
    /// optics give no finite, positive scale (a focal length of 0, say), so no reader sees an infinite or NaN scale.</summary>
    internal static double? PixelScaleArcsecOrNull(double binnedPixelSizeUm, double focalLengthMm) {
        var scale = 206.265 * binnedPixelSizeUm / focalLengthMm;
        return double.IsFinite(scale) && scale > 0 ? scale : null;
    }

    public async Task<double?> MeasureFocalLengthAsync(
            string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
        var (result, binnedPixelSizeUm, _) = await SolveCoreAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, searchScale: true, ct).ConfigureAwait(false);
        var focalLength = result?.Success == true ? SolveTuning.FocalLengthFromScale(binnedPixelSizeUm, result.Pixscale) : double.NaN;
        return double.IsFinite(focalLength) ? focalLength : null;
    }

    // searchScale: ask the solver to find the pixel scale itself (ASTAP -fov 0) instead of trusting the profile's.
    private async Task<(PlateSolveResult? Result, double BinnedPixelSizeUm, double FocalLengthMm)> SolveCoreAsync(
            string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, bool searchScale, CancellationToken ct,
            bool blindFailover = false, bool quietWhenUnsolved = false) {
        ArgumentException.ThrowIfNullOrWhiteSpace(fitsPath);
        ArgumentOutOfRangeException.ThrowIfLessThan(binning, 1);

        // ARA store → legacy settings first (same rule and reason as PlateSolveService).
        LegacyProfileBridge.SyncPlateSolve(_profileService, _store);
        var profile = _profileService.ActiveProfile
            ?? throw new PlateSolverConfigurationException("Cannot polar-align: no active profile is loaded.");
        var settings = profile.PlateSolveSettings;

        // §63.19 guide optics — the PA frame is a guide-camera frame, so its pixel scale comes from
        // the guide focal length + guide pixel size. Fresh profiles leave both 0; fail fast with the
        // fix (they're set in Options → Guiding, or derived automatically for an OAG).
        var phd2 = _store.GetPhd2Settings();
        double focalLength = phd2.GuideFocalLength;
        double pixelSize = phd2.GuidePixelSize;
        // Unset in the profile: read them, as the main camera's are read, from the guider's camera
        // (AlpacaBridge) and the guider's own pixel scale, which fixes the focal length.
        if ((!(focalLength > 0) || !(pixelSize > 0)) && _guiderOptics is not null
            && await GuiderOpticsAsync(ct).ConfigureAwait(false) is { } optics) {
            if (!(pixelSize > 0)) {
                pixelSize = optics.PixelSizeUm;
            }
            if (!(focalLength > 0) && pixelSize > 0 && optics.PixelScaleArcsec > 0) {
                focalLength = 206.265 * pixelSize / optics.PixelScaleArcsec;
            }
        }
        if (!(focalLength > 0) || !(pixelSize > 0)) {
            throw new PlateSolverConfigurationException(
                $"Cannot polar-align: the guide focal length ({focalLength}) and guide-camera pixel size ({pixelSize}) " +
                "must both be configured (> 0) — set them in Options → Guiding (an OAG derives the focal length automatically).");
        }

        var image = LoadImageData(fitsPath);

        // Near-solver only, twice: the §45 loop must fail FAST on a cloudy/starless frame and retry
        // (~1 s cadence), so the long blind-solve fallback the imaging path uses is wrong here — the
        // hint (the pole, then the last solve) is always available to a running routine.
        var plateSolver = _solverFactory.GetPlateSolver(settings);
        var imageSolver = _solverFactory.GetImageSolver(plateSolver, blindFailover ? _solverFactory.GetBlindSolver(settings) : plateSolver);

        Coordinates? hint = null;
        if (hintRaDegJnow is double ra && hintDecDegJnow is double dec) {
            hint = new Coordinates(ra, dec, Epoch.JNOW, Coordinates.RAType.Degrees).Transform(Epoch.J2000);
        }

        var parameter = new PlateSolveParameter {
            FocalLength = focalLength,
            PixelSize = pixelSize,
            SearchRadius = settings.SearchRadius,
            Regions = settings.Regions,
            DownSampleFactor = settings.DownSampleFactor,
            MaxObjects = settings.MaxObjects,
            Timeout = PlateSolveService.TimeoutFrom(settings),
            // No staged search either (#1136): same fail-fast contract as the blind fallback below.
            StagedSearchEnabled = blindFailover,
            // The guider saves the binned frame: the solver's scale is pixel size × binning.
            Binning = binning,
            Coordinates = hint,
            // No blind fallback — it defaults to TRUE and would turn every cloudy frame into a
            // whole-sky solve that stalls the ~1s loop (and the lease-renew cadence) for its full
            // duration. The §45 loop's contract is fail-fast-and-retry; a failed near solve is one
            // failed iteration, not a cue to search the entire sky near the sparse pole field.
            BlindFailoverEnabled = blindFailover, // #2173: only the plate-solve check of an unverified mount asks for it
            QuietWhenUnsolved = quietWhenUnsolved,
            SearchScale = searchScale,
        };

        var result = await imageSolver.Solve(image, parameter, progress: null, ct).ConfigureAwait(false);
        return (result, pixelSize * binning, focalLength);
    }

    // The guider writes 16-bit unsigned FITS (openastro-guider POLAR_ALIGNMENT_DESIGN.md §12.1 spike
    // gate); same wrap the frame repository uses for catalogued frames. Guide cams are mono in
    // practice and the solver ignores CFA anyway → isBayered false.
    private OpenAstroAra.Image.ImageData.BaseImageData LoadImageData(string fitsPath) {
        using var fits = OpenAstroAra.Fits.FitsImage.Open(fitsPath);
        var (w, h) = fits.GetDimensions();
        var pixels = fits.ReadImageData16();
        return new OpenAstroAra.Image.ImageData.BaseImageData(
            pixels, w, h, bitDepth: 16, isBayered: false,
            new OpenAstroAra.Image.ImageData.ImageMetaData(), _profileService, null!, null!);
    }
}
