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

namespace OpenAstroAra.Image.ImageAnalysis {

    /// <summary>§59.10 collimation verdict severity, from the aggregate centroid offset as a % of donut diameter:
    /// <see cref="Good"/> &lt; 5%, <see cref="Slight"/> 5–15%, <see cref="Significant"/> &gt; 15%. <see cref="Insufficient"/>
    /// means no verdict, not "collimation is fine": too few near-centre donut stars, stars that do not agree, or a
    /// shadow that looks centred in a ring that is a little brighter on one side.</summary>
    public enum CollimationSeverity {
        Insufficient,
        Good,
        Slight,
        Significant,
    }

    /// <summary>§59.10 collimation health verdict aggregated over a calibration's donut stars.</summary>
    /// <param name="Severity">The banded verdict (see <see cref="CollimationSeverity"/>).</param>
    /// <param name="OffsetPercent">Magnitude of the vector-averaged obstruction-shadow decentering, as a percent of
    /// the donut diameter; what the ring's brighter side implies when the seeing hides the shift itself. 0 when <see cref="CollimationSeverity.Insufficient"/>.</param>
    /// <param name="DirectionDegrees">Where the shadow sits seen from the middle of the donut, as an angle in the RAW
    /// IMAGE frame (0° = +x, 90° = +y, which is DOWN as the pixels are stored), or <see cref="double.NaN"/> when
    /// insufficient. A direction in that one picture: a shadow off the axis changes sides when the focuser crosses
    /// focus, so it means nothing without the focuser position the picture was taken at.</param>
    /// <param name="StarsUsed">How many near-centre donut stars fed the average.</param>
    /// <param name="Lopsided">No verdict, and one side of the rings is brighter than <see cref="CollimationSeverity.Good"/>
    /// allows: a mirror may be tilted. Another picture of the same sweep must not overrule this with "good".</param>
    /// <param name="AtLeast"><paramref name="OffsetPercent"/> is a lower limit: the ring's brighter side shows a tilted
    /// mirror, and then both the shadow and the light read too small. The real offset, and so the severity,
    /// can be larger. That holds for a tilted mirror alone: an obstruction that also sits off centre the other way can make
    /// the real shift of the shadow smaller.</param>
    public readonly record struct CollimationVerdict(
        CollimationSeverity Severity,
        double OffsetPercent,
        double DirectionDegrees,
        int StarsUsed,
        bool Lopsided = false,
        bool AtLeast = false);

    /// <summary>
    /// §59.10 collimation health — a free byproduct of a Smart Focus calibration (PORT_PLAYBOOK.md §59.10). A
    /// defocused star on an obstructed scope (SCT/Mak/RC/Newtonian) images as a donut; a decentered secondary
    /// (mirror tilt) shifts the central obstruction shadow off the ring centre. <see cref="StarDetector"/> already
    /// measures that per-star shift as <see cref="DetectedStar.DonutCentroidOffsetX"/>/<c>Y</c>; this reduces a
    /// calibration's worth of those into one verdict.
    /// <para><b>False-positive resistance is the priority</b> (§59.10): only stars near the FOV centre are trusted
    /// (off-axis stars carry coma / field curvature that mimics miscollimation), each star's pixel offset is
    /// normalised by its own donut diameter (so stars — and defocus steps — of different sizes are comparable and
    /// the result is a scope-independent percent), and the offsets are <b>vector</b>-averaged: uncorrelated
    /// per-star and atmospheric offsets cancel while a real, fixed secondary tilt adds coherently. When the stars
    /// scatter so much that the average could be under the alarm level by chance, there is no verdict.</para>
    /// <para>Pure math over an already-measured star list — no hardware.</para>
    /// </summary>
    public static class CollimationEvaluator {

        /// <summary>Lower edge of the 5–15% "slight" band; below this is <see cref="CollimationSeverity.Good"/>.</summary>
        public const double SlightThresholdPercent = 5.0;

        /// <summary>Upper edge of the "slight" band; above this is <see cref="CollimationSeverity.Significant"/>.</summary>
        public const double SignificantThresholdPercent = 15.0;

        /// <summary>Only stars within this fraction of the frame half-diagonal from the centre are trusted — off-axis
        /// stars carry coma / field curvature that masquerades as miscollimation (§59.10 "near the center of the FOV").</summary>
        public const double NearCentreRadiusFraction = 0.3;

        /// <summary>Minimum near-centre donut stars for a confident verdict; below it the read is
        /// <see cref="CollimationSeverity.Insufficient"/> so a two-star fluke can't raise a false alarm.</summary>
        public const int MinStars = 5;

        /// <summary>How lopsided the ring's brightness may be, as a percent of the donut diameter, for the word "good".
        /// Coma that puts the shadow 5% off makes the ring about this lopsided in a small donut that the seeing widened;
        /// the seeing hides the shadow's shift there, and not the bright side.</summary>
        public const double LopsidedLimitPercent = 2.5;

        /// <summary>How far coma moves the shadow for each percent that it moves the middle of the light. By geometric
        /// optics coma of c moves the ring's outline by 1.5·c, the shadow by 1.5·c·o² and the light by c·(1 + o²)/2 for an
        /// obstruction of o. Seen from the outline, shadow and light move to the same side, 1.5·(1 − o²)/(1 − o²/2) to 1:
        /// 1.45 for o = 0.25 and 1.33 for o = 0.45.</summary>
        private const double ShadowPerLopsided = 1.4;

        /// <summary>Reduce a calibration's donut stars (one or more defocus steps, flattened) into a collimation
        /// verdict. Stars without a closed ring round a shadow (<see cref="DetectedStar.DonutOutlineDiameter"/> is 0 —
        /// refractors, in-focus stars) and off-axis stars are ignored.</summary>
        public static CollimationVerdict Evaluate(IReadOnlyList<DetectedStar> stars, int width, int height) {
            ArgumentNullException.ThrowIfNull(stars);
            if (width <= 0 || height <= 0) {
                return Insufficient(0);
            }

            double sumFx = 0, sumFy = 0, sumF2 = 0; // Σ of per-star offset vectors normalised by donut diameter (image frame), and of their squared lengths
            double sumLx = 0, sumLy = 0, sumL2 = 0; // the same for the lopsidedness of the ring's light
            int used = 0;
            foreach (var s in stars) {
                // Only a genuine donut with a resolved obstruction shadow carries a collimation signal.
                if (s.DonutOutlineDiameter <= 0) {
                    continue;
                }
                var (x, y) = s.Unpack(width);
                if (!IsNearCentre(x, y, width, height)) {
                    continue; // off-axis — coma / field curvature, not collimation
                }
                // Normalise by this star's donut diameter so a fixed tilt reads the same percent regardless of how
                // far out of focus the step is (a wider donut has a proportionally wider absolute shadow shift).
                double inv = 1.0 / s.DonutOutlineDiameter;
                double fx = s.DonutCentroidOffsetX * inv, fy = s.DonutCentroidOffsetY * inv;
                sumFx += fx;
                sumFy += fy;
                sumF2 += (fx * fx) + (fy * fy);
                double lx = s.DonutLopsidedX * inv, ly = s.DonutLopsidedY * inv;
                sumLx += lx;
                sumLy += ly;
                sumL2 += (lx * lx) + (ly * ly);
                used++;
            }
            if (used < MinStars) {
                return Insufficient(used);
            }

            var shadow = new Average(sumFx, sumFy, sumF2, used);
            var light = new Average(sumLx, sumLy, sumL2, used);
            // A tilted mirror gives coma: one side of the ring is brighter, and the shadow lies toward that side. In a small
            // donut the seeing hides the shadow's shift, so read it from the light. A shadow that is off centre without
            // coma pushes the light to the other side: then only the shadow itself counts.
            double shadowTowardLight = light.Percent > 0 ? ((shadow.X * light.X) + (shadow.Y * light.Y)) / light.Percent : 0;
            if (light.IsAtLeast(SlightThresholdPercent / ShadowPerLopsided) && shadowTowardLight > -LopsidedLimitPercent
                    && ShadowPerLopsided * light.Percent > shadow.Percent) {
                return Verdict(ShadowPerLopsided * light.Percent, light, used, atLeast: true);
            }
            bool clear = shadow.Percent < SlightThresholdPercent
                ? light.Percent < LopsidedLimitPercent
                : shadow.IsAtLeast(SlightThresholdPercent);
            // Coma also dims the far edge of the ring, so the shadow's own size reads too small as well.
            bool tilted = shadowTowardLight > 0 && light.IsAtLeast(LopsidedLimitPercent);
            return clear ? Verdict(shadow.Percent, shadow, used, atLeast: tilted)
                : Insufficient(used, lopsided: light.Percent >= LopsidedLimitPercent);
        }

        /// <summary>The average of the stars' vectors, in percent of the donut diameter.</summary>
        private readonly struct Average {
            private readonly double _standardError;

            internal Average(double sumX, double sumY, double sumOfSquares, int count) {
                double x = sumX / count, y = sumY / count;
                X = x * 100.0;
                Y = y * 100.0;
                Percent = Math.Sqrt((X * X) + (Y * Y));
                double scatter = Math.Max(0.0, (sumOfSquares / count) - (x * x) - (y * y));
                _standardError = Math.Sqrt(scatter / (count - 1)) * 100.0;
            }

            internal double X { get; }
            internal double Y { get; }
            internal double Percent { get; }

            // Two standard errors of the average: a scatter that could make this much out of nothing must not send
            // anybody to the collimation screws.
            internal bool IsAtLeast(double percent) => Percent - (2.0 * _standardError) >= percent;
        }

        private static CollimationVerdict Verdict(double percent, Average toward, int used, bool atLeast) =>
            new(percent < SlightThresholdPercent ? CollimationSeverity.Good
                    : percent <= SignificantThresholdPercent ? CollimationSeverity.Slight
                    : CollimationSeverity.Significant,
                percent, Math.Atan2(toward.Y, toward.X) * (180.0 / Math.PI), used, AtLeast: atLeast);

        /// <summary>Is a star at this place near enough to the middle of the picture to say anything about collimation?</summary>
        internal static bool IsNearCentre(double x, double y, int width, int height) {
            double cx = width / 2.0, cy = height / 2.0, dx = x - cx, dy = y - cy;
            return (dx * dx) + (dy * dy) <= NearCentreRadiusFraction * NearCentreRadiusFraction * ((cx * cx) + (cy * cy));
        }

        private static CollimationVerdict Insufficient(int used, bool lopsided = false) =>
            new(CollimationSeverity.Insufficient, 0.0, double.NaN, used, lopsided);
    }
}
