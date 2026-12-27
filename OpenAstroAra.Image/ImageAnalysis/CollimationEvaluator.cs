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
    /// shadow that looks centred in a ring that is brighter on one side.</summary>
    public enum CollimationSeverity {
        Insufficient,
        Good,
        Slight,
        Significant,
    }

    /// <summary>§59.10 collimation health verdict aggregated over a calibration's donut stars.</summary>
    /// <param name="Severity">The banded verdict (see <see cref="CollimationSeverity"/>).</param>
    /// <param name="OffsetPercent">Magnitude of the vector-averaged obstruction-shadow decentering, as a percent of
    /// the donut diameter. 0 when <see cref="CollimationSeverity.Insufficient"/>.</param>
    /// <param name="DirectionDegrees">Where the shadow sits seen from the middle of the donut, as an angle in the RAW
    /// IMAGE frame (0° = +x, 90° = +y, which is DOWN as the pixels are stored), or <see cref="double.NaN"/> when
    /// insufficient. A direction in that one picture: a shadow off the axis changes sides when the focuser crosses
    /// focus, so it means nothing without the focuser position the picture was taken at.</param>
    /// <param name="StarsUsed">How many near-centre donut stars fed the average.</param>
    public readonly record struct CollimationVerdict(
        CollimationSeverity Severity,
        double OffsetPercent,
        double DirectionDegrees,
        int StarsUsed);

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
        /// Coma that puts the shadow 5% off makes the ring this lopsided; in a small donut the seeing hides the first
        /// and not the second.</summary>
        public const double LopsidedLimitPercent = 2.5;

        /// <summary>Reduce a calibration's donut stars (one or more defocus steps, flattened) into a collimation
        /// verdict. Stars without a closed ring round a shadow (<see cref="DetectedStar.DonutOutlineDiameter"/> is 0 —
        /// refractors, in-focus stars) and off-axis stars are ignored.</summary>
        public static CollimationVerdict Evaluate(IReadOnlyList<DetectedStar> stars, int width, int height) {
            ArgumentNullException.ThrowIfNull(stars);
            if (width <= 0 || height <= 0) {
                return Insufficient(0);
            }

            double sumFx = 0, sumFy = 0, sumF2 = 0; // Σ of per-star offset vectors normalised by donut diameter (image frame), and of their squared lengths
            double sumLx = 0, sumLy = 0;            // Σ of per-star lopsidedness, normalised the same way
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
                sumLx += s.DonutLopsidedX * inv;
                sumLy += s.DonutLopsidedY * inv;
                used++;
            }
            if (used < MinStars) {
                return Insufficient(used);
            }

            double meanFx = sumFx / used, meanFy = sumFy / used;
            double percent = Math.Sqrt((meanFx * meanFx) + (meanFy * meanFy)) * 100.0;
            if (percent < SlightThresholdPercent) {
                double lopsided = Math.Sqrt((sumLx * sumLx) + (sumLy * sumLy)) / used * 100.0;
                if (lopsided >= LopsidedLimitPercent) {
                    return Insufficient(used);
                }
            } else {
                // Two standard errors of the average: a scatter that could make this offset out of a centred shadow
                // must not send anybody to the collimation screws.
                double scatter = Math.Max(0.0, (sumF2 / used) - (meanFx * meanFx) - (meanFy * meanFy));
                double doubt = 2.0 * Math.Sqrt(scatter / (used - 1)) * 100.0;
                if (percent - doubt < SlightThresholdPercent) {
                    return Insufficient(used);
                }
            }
            double direction = Math.Atan2(meanFy, meanFx) * (180.0 / Math.PI);
            CollimationSeverity severity =
                percent < SlightThresholdPercent ? CollimationSeverity.Good
                : percent <= SignificantThresholdPercent ? CollimationSeverity.Slight
                : CollimationSeverity.Significant;
            return new CollimationVerdict(severity, percent, direction, used);
        }

        /// <summary>Is a star at this place near enough to the middle of the picture to say anything about collimation?</summary>
        internal static bool IsNearCentre(double x, double y, int width, int height) {
            double cx = width / 2.0, cy = height / 2.0, dx = x - cx, dy = y - cy;
            return (dx * dx) + (dy * dy) <= NearCentreRadiusFraction * NearCentreRadiusFraction * ((cx * cx) + (cy * cy));
        }

        private static CollimationVerdict Insufficient(int used) =>
            new(CollimationSeverity.Insufficient, 0.0, double.NaN, used);
    }
}
