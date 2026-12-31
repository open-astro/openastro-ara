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
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// A camera that gives way while the mount turns (#2519). On 2026-12-31 a tester's guide scope bent by about 1′ as RA turned.
    /// The axis fit goes by where the photos point, and from Home the camera looks along the axis: a slip of 1′ moves the
    /// fitted axis by 4′ to 9′ there. Ara said 4.5′ ± 0.1′, "good", three times over, and the mount stood 21′ off. Every photo
    /// also carries its roll, and the turn of the whole photo gives the axis without that magnifying
    /// (<see cref="PolarAlignGeometry.CameraTurnAxis"/>). On clean nights the two agree within about 0.5′.
    /// <para>So every measurement (the first one, the check, each part of a repeat test) works out both. When they are too far apart,
    /// or the photo turns do not agree with each other, the number shown is the photo turn's with an honest 1σ, it gets no rating
    /// (<see cref="NotRated"/>) and the app says that the guide scope or the camera moves. A camera that bends evenly with the
    /// turn looks to both like a mount axis that stands elsewhere: no photo can tell that.</para>
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The <see cref="PolarAlignCheckResultDto.Verdict"/> of a measurement whose camera moved.</summary>
        internal const string NotRated = "not_rated";

        /// <summary>Two axes that are no further apart than this never count as different (arcminutes): four times what the
        /// clean measurements of 2026-12-30 showed.</summary>
        internal const double CameraBendsMinArcmin = 2.0;

        /// <summary>Beyond that they differ when they are this many times their combined 1σ apart.</summary>
        internal const double CameraBendsSigmaFactor = 3.0;

        /// <summary>The least 1σ of a photo's roll (degrees). Solves of one field scatter by about 0.01°; the air squeezes a low
        /// field by as much again, which turns it a little.</summary>
        internal const double MinRollSigmaDeg = 0.02;

        /// <summary>How much of the distance between the two axes the photo turn's own 1σ holds at least: what bends the camera
        /// moves that axis too, only less.</summary>
        internal const double CameraBendsGapShare = 0.25;

        // The camera moved in its mounting during this run's current measurement. Guarded by _gate.
        private bool _measurementCameraMoves;

        /// <summary>The axis the photos' own turn shows, as the two errors of <see cref="PolarAlignGeometry.AxisErrorAt"/>, and
        /// how it compares with the axis fitted to where they point. <paramref name="GapArcmin"/>: how far apart the two are.
        /// <paramref name="ScatterArcmin"/>: how far the axes of the single turns are from the one of the whole sweep, at most.
        /// The limits are what each may be.</summary>
        internal readonly record struct PhotoAxis(double AltArcmin, double AzArcmin, double SigmaArcmin,
                double GapArcmin, double GapLimitArcmin, double ScatterArcmin, double ScatterLimitArcmin) {
            public bool CameraMoves => GapArcmin > GapLimitArcmin || ScatterArcmin > ScatterLimitArcmin;
        }

        /// <summary>Null when it cannot be told: a photo without a roll.</summary>
        /// <param name="points">The photos of one measurement, in order, all turned the same way.</param>
        /// <param name="fitted">The axis fitted to where they point, and what the solves alone leave open of it.</param>
        internal static PhotoAxis? AxisOfPhotoTurns(IReadOnlyList<(PolarAlignSolveOutcome S, DateTimeOffset At)> points,
                (double AltArcmin, double AzArcmin, double SigmaArcmin) fitted, SiteSettingsDto site) {
            ArgumentNullException.ThrowIfNull(points);
            ArgumentNullException.ThrowIfNull(site);
            if (points.Any(p => p.S.PositionAngleJnowDeg is not double roll || !double.IsFinite(roll))) {
                return null;
            }
            (double Alt, double Az, double Sigma)? Between(int from, int to) {
                static PolarAlignCameraPose Pose((PolarAlignSolveOutcome S, DateTimeOffset At) p) =>
                    new(p.S.RaDegJnow, p.S.DecDegJnow, p.S.PositionAngleJnowDeg!.Value, p.At);
                if (PolarAlignGeometry.CameraTurnAxis(Pose(points[from]), Pose(points[to]), site.LatitudeDeg, site.LongitudeDeg) is not { } axis) {
                    return null;
                }
                var (alt, az) = PolarAlignGeometry.AxisErrorAt(axis.AltDeg, axis.AzDeg, site.LatitudeDeg);
                // A photo off by a small angle tilts the axis by that over the chord of the turn. A roll that is off turns the photo about
                // its line of sight, which moves the axis only as far as the camera looks away from it.
                var perPhoto = Math.Sqrt(Square(PhotoSigmaArcmin(points[from].S, axis.CameraOffAxisDeg)) + Square(PhotoSigmaArcmin(points[to].S, axis.CameraOffAxisDeg)));
                return (alt, az, perPhoto / (2.0 * Math.Sin(axis.TurnDeg * Math.PI / 360.0)));
            }
            if (Between(0, points.Count - 1) is not { } whole) {
                return null;
            }
            var turns = Enumerable.Range(0, points.Count - 1).Select(i => Between(i, i + 1)).ToList();
            if (turns.Any(t => t is null)) {
                return null;
            }
            var away = turns.Select(t => Length(t!.Value.Alt - whole.Alt, t.Value.Az - whole.Az)).ToList();
            var gap = Length(whole.Alt - fitted.AltArcmin, whole.Az - fitted.AzArcmin);
            static double Limit(double sigma) => Math.Max(CameraBendsMinArcmin, CameraBendsSigmaFactor * sigma);
            return new PhotoAxis(whole.Alt, whole.Az,
                Math.Max(whole.Sigma, Math.Max(CameraBendsGapShare * gap, Math.Sqrt(away.Average(Square)))),
                gap, Limit(Length(whole.Sigma, fitted.SigmaArcmin)),
                away.Max(), Limit(turns.Max(t => Length(t!.Value.Sigma, whole.Sigma))));
        }

        private static double PhotoSigmaArcmin(PolarAlignSolveOutcome photo, double cameraOffAxisDeg) =>
            Length(PointSigmaArcsec(photo) / 60.0,
                60.0 * Math.Max(MinRollSigmaDeg, photo.PositionAngleSpreadDeg ?? 0.0) * Math.Sin(cameraOffAxisDeg * Math.PI / 180.0));

        private static double Square(double v) => v * v;

        private static double Length(double a, double b) => Math.Sqrt((a * a) + (b * b));

        /// <summary>A measurement's axis errors and their 1σ, as the run goes on with them: the fitted ones, or the photo turn's when
        /// the camera moved, which the status, each progress event and the verdict then say.</summary>
        /// <param name="solvesOnly">The fit's 1σ from its solves alone; null when that is <paramref name="sigma"/>.</param>
        private (double AltArcmin, double AzArcmin, FitUncertainty Sigma, bool CameraMoves) CheckedByPhotoTurns(
                int gen, IReadOnlyList<(PolarAlignSolveOutcome S, DateTimeOffset At)> points, double altArcmin, double azArcmin,
                FitUncertainty sigma, SiteSettingsDto site, FitUncertainty? solvesOnly = null) {
            if (AxisOfPhotoTurns(points, (altArcmin, azArcmin, (solvesOnly ?? sigma).TotalSigmaArcmin), site) is not { } photos) {
                LogNoPhotoAxis();
                return (altArcmin, azArcmin, sigma, false);
            }
            LogPhotoAxis(photos.AltArcmin, photos.AzArcmin, photos.GapArcmin, photos.GapLimitArcmin, photos.ScatterArcmin, photos.ScatterLimitArcmin);
            if (!photos.CameraMoves) {
                return (altArcmin, azArcmin, sigma, false);
            }
            LogCameraMoves(altArcmin, azArcmin, photos.AltArcmin, photos.AzArcmin, photos.SigmaArcmin);
            lock (_gate) {
                if (_generation == gen) {
                    _measurementCameraMoves = true;
                }
            }
            var perAxis = photos.SigmaArcmin / Math.Sqrt(2.0);
            return (photos.AltArcmin, photos.AzArcmin, sigma with { AltSigmaArcmin = perAxis, AzSigmaArcmin = perAxis, TotalSigmaArcmin = photos.SigmaArcmin }, true);
        }

        [LoggerMessage(EventId = 4650, Level = LogLevel.Information, Message = "§45 polar-align: the photos' own turn puts the axis at alt {AltArcmin:F2}′ az {AzArcmin:F2}′, {GapArcmin:F2}′ from the fit (limit {GapLimitArcmin:F2}′); its single turns are up to {ScatterArcmin:F2}′ from it (limit {ScatterLimitArcmin:F2}′)")]
        private partial void LogPhotoAxis(double altArcmin, double azArcmin, double gapArcmin, double gapLimitArcmin, double scatterArcmin, double scatterLimitArcmin);

        [LoggerMessage(EventId = 4651, Level = LogLevel.Information, Message = "§45 polar-align: the photos' own turn cannot be compared with the fit: a photo has no position angle")]
        private partial void LogNoPhotoAxis();

        [LoggerMessage(EventId = 4652, Level = LogLevel.Warning, Message = "§45 polar-align: the guide scope or the camera moves while the mount turns: the fit's alt {FitAltArcmin:F2}′ az {FitAzArcmin:F2}′ does not count, the photos' own turn says alt {AltArcmin:F2}′ az {AzArcmin:F2}′ ± {SigmaArcmin:F2}′ (1σ)")]
        private partial void LogCameraMoves(double fitAltArcmin, double fitAzArcmin, double altArcmin, double azArcmin, double sigmaArcmin);
    }
}
