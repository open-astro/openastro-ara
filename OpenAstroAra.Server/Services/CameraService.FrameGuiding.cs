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
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>Who wants to hear about each light frame's guiding and star shape as they land (Ara's guiding
/// self-tuning judges its changes by them).</summary>
public interface IFrameGuidingObserver {
    void FrameGuided(Guid frameId, DateTimeOffset capturedUtc, GuidingFrameStats? guiding);
    void FrameShape(Guid frameId, double hfr, double eccentricity);
}

/// <summary>One light frame's guiding recording, opened when the shutter opens and closed when the exposure ends.
/// <see cref="End"/> may be called more than once; only the first closes the recording.</summary>
internal sealed class FrameGuidingCapture(IFrameGuidingRecorder recorder) {
    private Guid? _handle;
    private bool _ended;

    public GuidingFrameStats? Stats { get; private set; }

    /// <summary>The frame started before the last dither settled (true), or after it did (null: nothing to mark).</summary>
    public bool? StartedUnsettled { get; private set; }

    public void Begin() {
        if (_handle is null && !_ended) {
            _handle = recorder.StartFrameRecording();
            StartedUnsettled = recorder.TakeStartedUnsettled() ? true : null;
        }
    }

    public void End() {
        if (_ended) {
            return;
        }
        _ended = true;
        if (_handle is Guid h) {
            Stats = recorder.StopFrameRecording(h);
        }
    }
}

/// <summary>
/// Per light frame: the guiding while it was exposed (FITS GUIDRMS/GUIDRMSR/GUIDRMSD/GUIDPEAK, the catalog, Stats) and
/// where North-South ran in the picture (for the stars' stretch direction in RA/Dec terms).
/// </summary>
public sealed partial class CameraService {

    /// <summary>The guider's per-frame recording. Program.cs wires it to the guider service; null records nothing.</summary>
    public IFrameGuidingRecorder? FrameGuiding { get; set; }

    /// <summary>Where North-South runs in the picture (degrees, see <see cref="SkyAxes.NorthAxisImageDeg"/>) for a frame
    /// at this J2000 RA/Dec (degrees), or null when no plate solve near it says so. Program.cs wires it.</summary>
    public Func<double?, double?, double?>? SkyNorthImageDeg { get; set; }

    /// <summary>Told about every light frame's guiding and star shape. Program.cs wires Ara's guiding self-tuning.</summary>
    public IFrameGuidingObserver? GuidingObserver { get; set; }

    private FrameGuidingCapture? NewFrameGuidingCapture(FrameType frameType) =>
        frameType == FrameType.Light && FrameGuiding is { } recorder ? new FrameGuidingCapture(recorder) : null;

    internal static void WriteGuidingHeaders(FiniteHeaderWriter fits, GuidingFrameStats? guiding) {
        if (guiding is null) {
            return;
        }
        // Ara's own keys (NINA writes none for guiding): RMS around the frame's mean, as PHD2 measures it.
        fits.SetHeader("GUIDRMS", Math.Round(guiding.TotalRmsArcsec, 3), "[arcsec] guiding RMS during exposure");
        fits.SetHeader("GUIDRMSR", Math.Round(guiding.RaRmsArcsec, 3), "[arcsec] RA guiding RMS during exposure");
        fits.SetHeader("GUIDRMSD", Math.Round(guiding.DecRmsArcsec, 3), "[arcsec] Dec guiding RMS during exposure");
        fits.SetHeader("GUIDPEAK", Math.Round(guiding.PeakArcsec, 3), "[arcsec] largest guide error during exposure");
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Enrichment after a saved frame: a catalog fault for the guiding columns must never fail the save.")]
    private async Task RecordFrameGuidingBestEffortAsync(FrameSaveJob job) {
        if (job.FrameType != FrameType.Light) {
            return;
        }
        try {
            if (_frames is not null && (job.Guiding is not null || job.SkyNorthImageDeg is not null || job.StartedUnsettled is not null)) {
                await _frames.UpdateFrameGuidingAsync(job.FrameId, job.Guiding, job.StartedUnsettled, job.SkyNorthImageDeg,
                    CancellationToken.None).ConfigureAwait(false);
            }
            GuidingObserver?.FrameGuided(job.FrameId, job.CapturedAt, job.Guiding);
        } catch (Exception ex) {
            LogFrameEnrichmentFailed(ex, job.FrameId);
        }
    }

    private double? SkyNorthFor(FramePointing? pointing) {
        var hook = SkyNorthImageDeg;
        if (hook is null) {
            return null;
        }
        double? ra = pointing is { IsJ2000: true } p ? OpenAstroAra.Astrometry.AstroUtil.HoursToDegrees(p.RaHours) : null;
        double? dec = pointing is { IsJ2000: true } q ? q.DecDegrees : null;
        return hook(ra, dec);
    }
}

/// <summary>Resolves the observer on first use, so the camera and the guider can be built in either order.</summary>
public sealed class LazyFrameGuidingObserver(Func<IFrameGuidingObserver?> resolve) : IFrameGuidingObserver {
    public void FrameGuided(Guid frameId, DateTimeOffset capturedUtc, GuidingFrameStats? guiding) =>
        resolve()?.FrameGuided(frameId, capturedUtc, guiding);

    public void FrameShape(Guid frameId, double hfr, double eccentricity) => resolve()?.FrameShape(frameId, hfr, eccentricity);
}
