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
using System.Collections.Generic;

namespace OpenAstroAra.Server.Services;

/// <summary>How well the guider held the star while one light frame was exposed, in arcseconds. The RMS values are
/// measured around the frame's mean error, as PHD2 does: a steady offset from the lock point does not blur stars.
/// <see cref="PeakArcsec"/> is the largest single error (RA and Dec together) from the lock point.</summary>
public sealed record GuidingFrameStats(
    double RaRmsArcsec,
    double DecRmsArcsec,
    double TotalRmsArcsec,
    double PeakArcsec,
    int Steps);

/// <summary>What the camera asks of the guider for each light frame: start recording when the shutter opens, stop
/// when the exposure ends. <see cref="StopFrameRecording"/> returns null when nothing was guided during the frame
/// (no guider, not guiding, or no pixel scale to turn pixels into arcseconds).</summary>
public interface IFrameGuidingRecorder {
    Guid StartFrameRecording();
    GuidingFrameStats? StopFrameRecording(Guid handle);

    /// <summary>True once for the first frame after a dither whose settle ran out: the frame started unsettled.
    /// Reading it clears it, so only that frame is marked.</summary>
    bool TakeStartedUnsettled() => false;
}

/// <summary>
/// Collects guide errors for every open recording (a frame being exposed). Thread-safe; the guider's listener thread
/// feeds <see cref="Add"/> and the camera's capture path starts and stops recordings.
/// </summary>
public sealed class GuidingFrameRecorder {

    private sealed class Sums {
        public int N;
        public double Ra, Ra2, Dec, Dec2, Peak;
    }

    private readonly object _gate = new();
    private readonly Dictionary<Guid, Sums> _open = new();

    public Guid Start() {
        var handle = Guid.NewGuid();
        lock (_gate) {
            _open[handle] = new Sums();
        }
        return handle;
    }

    /// <summary>One guide step: the star's RA and Dec error in guide-camera pixels and the guider's arcsec per pixel.
    /// A step with no pixel scale or a non-finite error is skipped: there is no honest arcsec value for it.</summary>
    public void Add(double raPx, double decPx, double pixelScaleArcsec) {
        if (!(pixelScaleArcsec > 0) || !double.IsFinite(raPx) || !double.IsFinite(decPx)) {
            return;
        }
        var ra = raPx * pixelScaleArcsec;
        var dec = decPx * pixelScaleArcsec;
        var dist = Math.Sqrt(ra * ra + dec * dec);
        lock (_gate) {
            foreach (var s in _open.Values) {
                s.N++;
                s.Ra += ra;
                s.Ra2 += ra * ra;
                s.Dec += dec;
                s.Dec2 += dec * dec;
                s.Peak = Math.Max(s.Peak, dist);
            }
        }
    }

    /// <summary>Ends a recording. Null when it saw no guide step (or the handle is unknown).</summary>
    public GuidingFrameStats? Stop(Guid handle) {
        Sums? s;
        lock (_gate) {
            if (!_open.Remove(handle, out s)) {
                return null;
            }
        }
        if (s.N == 0) {
            return null;
        }
        var raVar = Math.Max(0, s.Ra2 / s.N - (s.Ra / s.N) * (s.Ra / s.N));
        var decVar = Math.Max(0, s.Dec2 / s.N - (s.Dec / s.N) * (s.Dec / s.N));
        return new GuidingFrameStats(
            RaRmsArcsec: Math.Sqrt(raVar),
            DecRmsArcsec: Math.Sqrt(decVar),
            TotalRmsArcsec: Math.Sqrt(raVar + decVar),
            PeakArcsec: s.Peak,
            Steps: s.N);
    }
}

/// <summary>Resolves the recorder on first use, so the camera and the guider can be built in either order.</summary>
public sealed class LazyFrameGuidingRecorder(Func<IFrameGuidingRecorder?> resolve) : IFrameGuidingRecorder {
    public Guid StartFrameRecording() => resolve()?.StartFrameRecording() ?? Guid.Empty;

    public GuidingFrameStats? StopFrameRecording(Guid handle) =>
        handle == Guid.Empty ? null : resolve()?.StopFrameRecording(handle);
}
