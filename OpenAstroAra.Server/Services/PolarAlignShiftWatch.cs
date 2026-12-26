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
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §45.8 — tells whether something besides the two knobs moved while the user turned them. The live readout takes every
/// change of the photos for a knob turn. When the RA axis slips a little under a big turn (5.5′ on a tester's rig on
/// 2026-12-25: the readout said 2.3′, the check 29′), the tripod leans or the camera turns in its holder, that is wrong. Each
/// solved live photo gives the readout twice, from the pointing alone (<see cref="PolarAlignGeometry.KnobTurns"/>) and from
/// pointing and roll together (<see cref="PolarAlignGeometry.AxisCarriedByCamera"/>), and this watch gets the difference, in
/// arcminutes of readout. So the same slip counts for much far from the pole, where it spoils the readout, and for nothing
/// near it, where it does not.
/// <para>The roll of one photo is noisy (a few arcminutes of readout, one in fifty far more), so the median of the last
/// <see cref="Photos"/> counts, per axis, and it must pass both <see cref="FloorArcmin"/> and <see cref="SigmaFactor"/> times
/// its own 1σ, which comes from how much one photo differs from the next. A shift smaller than that stays unseen here; the
/// check after Done measures afresh and finds it. Once seen it stays seen (<see cref="Shifted"/>): the reference it is told
/// from is lost until the next measurement, and the user is told once, not after each knob turn.</para>
/// Not thread-safe: the run task's own.
/// </summary>
internal sealed class PolarAlignShiftWatch {

    /// <summary>How many photos the median is taken over: the fewest that outvote two bad ones.</summary>
    internal const int Photos = 5;

    /// <summary>The least change of the readout (arcminutes) that counts, however quiet the photos.</summary>
    internal const double FloorArcmin = 5.0;

    /// <summary>How many times its own 1σ the median must be.</summary>
    internal const double SigmaFactor = 4.0;

    // How many photo-to-photo differences the noise is taken from.
    private const int NoisePhotos = 15;

    // The median of |difference| of two readings of 1σ noise: 0.6745·√2.
    private const double MedianDifferenceOfUnitNoise = 0.95387;

    private readonly double _referenceSpreadArcmin;
    private readonly double _referenceShare;
    private readonly Queue<(double Alt, double Az)> _last = new();
    private readonly Queue<double> _steps = new();

    /// <param name="referenceSpreadArcmin">The scatter of the reference photos' roll, in arcminutes of readout; 0 when one
    /// photo is all there is.</param>
    /// <param name="referencePhotos">How many photos the reference is the median of.</param>
    internal PolarAlignShiftWatch(double referenceSpreadArcmin, int referencePhotos) {
        _referenceSpreadArcmin = Math.Max(0.0, referenceSpreadArcmin);
        _referenceShare = MedianVariance(referencePhotos);
    }

    /// <summary>Something besides the knobs moved; stays true.</summary>
    internal bool Shifted { get; private set; }

    /// <summary>The last median and the limit it was held to (arcminutes of readout), for the log.</summary>
    internal (double AltArcmin, double AzArcmin, double LimitArcmin) Last { get; private set; }

    /// <summary>One photo's difference of readout (arcminutes). True once: on the photo that shows the shift.</summary>
    internal bool Add(double altArcmin, double azArcmin) {
        if (Shifted || !double.IsFinite(altArcmin) || !double.IsFinite(azArcmin)) {
            return false;
        }
        if (_last.Count > 0) {
            var (alt, az) = _last.Last();
            _steps.Enqueue(Math.Sqrt(((altArcmin - alt) * (altArcmin - alt)) + ((azArcmin - az) * (azArcmin - az))));
            if (_steps.Count > NoisePhotos) {
                _steps.Dequeue();
            }
        }
        _last.Enqueue((altArcmin, azArcmin));
        if (_last.Count > Photos) {
            _last.Dequeue();
        }
        if (_last.Count < Photos) {
            return false;
        }
        var medianAlt = Median(_last.Select(p => p.Alt));
        var medianAz = Median(_last.Select(p => p.Az));
        var photo = Median(_steps) / MedianDifferenceOfUnitNoise;
        var reference = Math.Max(photo, _referenceSpreadArcmin);
        var sigma = Math.Sqrt((photo * photo * MedianVariance(Photos)) + (reference * reference * _referenceShare));
        var limit = Math.Max(FloorArcmin, SigmaFactor * sigma);
        Last = (medianAlt, medianAz, limit);
        Shifted = Math.Sqrt((medianAlt * medianAlt) + (medianAz * medianAz)) > limit;
        return Shifted;
    }

    // The variance of a median of n readings, over one reading's.
    private static double MedianVariance(int n) => Math.Min(1.0, Math.PI / (2.0 * Math.Max(1, n)));

    /// <summary>The median (the mean of the middle two of an even count).</summary>
    internal static double Median(IEnumerable<double> values) {
        var sorted = values.Order().ToArray();
        var middle = sorted.Length / 2;
        return sorted.Length % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2.0;
    }
}
