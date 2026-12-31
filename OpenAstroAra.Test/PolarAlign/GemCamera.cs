#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.PolarAlign {

    /// <summary>
    /// A camera bolted to the tube of <see cref="FakeGemMount"/>, whose solves tell its roll as a real plate solve does, on a
    /// mount axis that may stand off the pole. The fake turns about the true pole; the photo is taken with the whole mount
    /// tilted by the axis error, so a turn of its RA motor is a turn about the tilted axis. The camera may look off the tube
    /// (from Home the tube itself looks at the pole, where a right ascension means nothing).
    /// </summary>
    internal sealed class GemCamera(FakeGemMount mount) : IPolarAlignFrameSolver {
        /// <summary>The mount axis off the pole (arcminutes): altitude, azimuth.</summary>
        public (double Alt, double Az) AxisOffArcmin { get; set; }
        /// <summary>How far the camera looks from the tube, toward the equator (degrees).</summary>
        public double ConeDeg { get; set; }
        /// <summary>What a mounting that bends as the RA axis turns adds to <see cref="ConeDeg"/> (arcminutes), by how far the
        /// tube stands from Home (degrees, either way). Null: it is bolted tight.</summary>
        public Func<double, double>? BendArcmin { get; set; }
        /// <summary>Whether the solver tells the camera's roll.</summary>
        public bool TellsRoll { get; set; } = true;
        /// <summary>Called with each photo's file, before it is solved. False: it does not solve.</summary>
        public Func<string, bool>? OnPhoto { get; set; }

        /// <summary>The photo of a mount of this pose.</summary>
        public static PolarAlignSolveOutcome Photo(GemPose pose, double latDeg, double lonDeg, DateTimeOffset at,
                (double Alt, double Az) axisOffArcmin = default, double coneDeg = 0.0, double positionAngleDeg = 40.0) {
            var south = latDeg < 0;
            var looks = pose with { DecAxisDeg = pose.DecAxisDeg + (south ? coneDeg : -coneDeg) };
            var (ha, dec) = GemGeometry.Pointing(looks, south);
            // Through the pole the camera hangs upside down.
            var roll = positionAngleDeg + (GemGeometry.ThroughThePole(looks, south) ? 180.0 : 0.0);
            return MountOfParts.With(latDeg, lonDeg, (0.0, 0.0), ha, dec, roll).TurnKnobs(axisOffArcmin.Alt, axisOffArcmin.Az).Photo(at);
        }

        public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
            if (OnPhoto?.Invoke(fitsPath) == false) {
                return Task.FromResult(new PolarAlignSolveOutcome(false, 0.0, 0.0));
            }
            var pose = mount.TruePose;
            var fromHomeDeg = Math.Abs(GemGeometry.Wrap180(pose.MechHaDeg - GemGeometry.Home(mount.LatitudeDeg < 0).MechHaDeg));
            var photo = Photo(pose, mount.LatitudeDeg, mount.LongitudeDeg, DateTimeOffset.UtcNow, AxisOffArcmin, ConeDeg + ((BendArcmin?.Invoke(fromHomeDeg) ?? 0.0) / 60.0));
            return Task.FromResult(TellsRoll ? photo : photo with { PositionAngleJnowDeg = null });
        }
    }
}
