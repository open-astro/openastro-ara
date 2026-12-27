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
using System.Globalization;
using System.Linq;

namespace OpenAstroAra.Test.PolarAlign {

    /// <summary>
    /// The solved live photos of two polar alignments on one night (2026-12-25), with everything that says where they were taken
    /// removed: for each photo the seconds since tracking went off, the turns of the altitude and azimuth knobs its
    /// pointing shows (arcminutes; the azimuth's bearing grows), and how far its roll is from what those two turns give
    /// (degrees, from north through east). On a mount that only the knobs moved, the last is the solver's noise. In the first
    /// run the RA axis turned about 5.5′ under a knob turn of a degree and a half, between the sixth and the seventh photo;
    /// the readout said 2.3′ at Done and the check 29′. In the second run nothing slipped. <see cref="MountOfParts"/> turns
    /// the rows back into solves at a made-up site.
    /// </summary>
    internal static class RecordedKnobRuns {

        internal readonly record struct Photo(double Seconds, double AltitudeTurnArcmin, double AzimuthTurnArcmin, double RollDeg);

        /// <summary>The axis error each run measured before the knobs were turned (arcminutes).</summary>
        internal static readonly (double Alt, double Az) FirstSeed = (66.9, 91.6);
        internal static readonly (double Alt, double Az) SecondSeed = (19.1, 17.7);

        /// <summary>The roll of the three photos of each measurement's last point, about their median (degrees).</summary>
        internal static readonly double?[] FirstSeedRolls = { 0.0, -0.0031, 0.0050 };
        internal static readonly double?[] SecondSeedRolls = { -0.0093, 0.0106, 0.0 };

        /// <summary>Where the camera looked (degrees): west of the meridian, far from the pole.</summary>
        internal const double HourAngleDeg = 45.0;
        internal const double DecDeg = 15.0;

        /// <summary>The first photo of the first run after the axis turned.</summary>
        internal const int FirstPhotoAfterTheTurn = 6;

        internal static Photo[] First => Parse(FirstRows);
        internal static Photo[] Second => Parse(SecondRows);

        private static Photo[] Parse(string rows) =>
            rows.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
                .Select(row => row.Split(',').Select(v => double.Parse(v, CultureInfo.InvariantCulture)).ToArray())
                .Select(v => new Photo(v[0], v[1], v[2], v[3])).ToArray();

        private const string FirstRows = """
            1.1,0.2,0.2,0.034 4.1,0.1,0.1,0.025 6.9,0.1,0.1,-0.017 9.8,-0.2,-0.1,0.015 12.6,-5.6,-22.3,0.054 15.5,-4.0,-20.8,0.070 34.6,-92.6,-80.4,0.394
            41.6,-91.9,-78.1,0.389 44.5,-92.0,-78.2,0.460 47.3,-91.8,-78.0,0.492 50.1,-91.9,-78.1,0.457 53.0,-91.9,-78.1,0.546 55.9,-73.5,-77.4,0.498 58.7,-74.3,-78.2,0.461
            61.5,-74.4,-78.2,0.494 64.4,-73.8,-82.0,0.448 67.3,-73.8,-82.0,0.453 70.1,-73.8,-81.9,0.361 72.9,-73.8,-82.0,0.482 75.8,-73.8,-82.0,0.476 78.6,-74.0,-82.1,0.488
            81.5,-73.8,-85.3,0.495 84.3,-73.6,-88.5,0.442 95.2,-73.7,-94.1,0.524 98.0,-70.5,-94.1,0.455 104.9,-70.3,-94.0,0.458 107.8,-70.4,-94.0,0.414 114.7,-67.5,-96.4,0.504
            117.6,-66.7,-95.8,0.290 121.5,-67.9,-96.6,0.389 136.5,-63.5,-99.2,0.327 143.3,-63.6,-99.4,0.374 146.2,-63.8,-99.5,0.334 161.2,-63.3,-99.2,0.472 164.1,-63.1,-98.6,0.418
            166.9,-63.2,-98.7,0.479 169.8,-63.1,-98.6,0.473 172.7,-62.9,-98.5,0.354 175.5,-63.2,-98.7,0.447 178.4,-63.3,-98.6,0.582 189.4,-63.8,-97.3,0.445 196.3,-64.0,-97.3,0.459
            199.1,-63.5,-95.9,0.419 202.0,-63.8,-96.2,0.415 204.9,-63.3,-94.4,0.433 207.7,-63.6,-94.6,0.497 214.6,-63.5,-90.5,0.443 217.5,-63.7,-90.6,0.473 220.3,-63.7,-90.6,0.426
            223.2,-63.7,-90.7,0.465 226.0,-64.4,-90.4,0.397 232.9,-64.0,-90.1,0.214 235.8,-64.5,-90.5,0.478 238.7,-65.8,-90.2,0.561 249.6,-66.1,-90.8,0.450 264.7,-66.3,-90.9,0.730
            267.5,-66.0,-90.7,0.396 274.4,-66.1,-90.8,0.445 277.3,-65.9,-90.6,0.614 280.2,-66.0,-90.7,0.476 283.0,-66.4,-91.0,0.158 285.8,-66.0,-90.7,0.465 288.6,-66.0,-90.7,0.429
            291.5,-66.1,-90.8,0.441 294.4,-65.9,-90.6,0.384 297.2,-66.1,-90.8,0.437 300.1,-66.2,-90.8,0.466 302.9,-66.1,-90.7,0.452 305.8,-66.1,-90.8,0.467 308.6,-66.1,-90.7,0.473
            311.5,-66.1,-90.8,0.421 314.3,-66.0,-90.7,0.454 317.2,-65.8,-91.7,0.438 320.1,-66.1,-93.3,0.478 322.9,-66.0,-93.2,0.416 325.8,-66.2,-93.3,0.445 328.6,-66.9,-93.3,0.776
            331.4,-66.8,-93.2,0.421 338.3,-67.3,-92.8,0.348 341.1,-67.9,-93.2,0.454 344.0,-67.9,-93.2,0.443 346.8,-68.9,-93.9,0.942 353.8,-68.1,-94.0,0.446 356.6,-68.2,-94.1,0.337
            359.5,-68.2,-94.1,0.418 362.3,-68.7,-94.4,0.472 365.2,-68.0,-94.2,0.468 368.0,-68.0,-94.2,0.484 370.9,-67.9,-94.2,0.389 377.8,-68.1,-94.4,0.505 380.6,-68.0,-94.2,0.400
            383.4,-67.9,-94.2,0.499 386.3,-68.0,-94.3,0.473 389.2,-69.5,-95.4,0.547
            """;

        private const string SecondRows = """
            9.1,0.1,0.0,0.004 12.0,0.3,0.2,0.084 18.9,-1.0,-0.5,0.065 21.8,-1.2,-0.6,-0.059 28.7,-5.6,-4.9,-0.064 39.9,-5.7,-5.1,0.035 42.9,-5.6,-5.0,-0.014
            45.9,-5.4,-4.9,-0.006 53.1,-5.6,-10.4,0.007 64.7,-9.9,-10.6,-0.025 67.7,-9.5,-10.3,-0.018 70.7,-9.8,-10.5,0.016 73.6,-12.6,-10.8,-0.063 76.7,-12.4,-14.3,0.147
            79.7,-12.2,-14.2,-0.032 82.7,-12.7,-14.6,0.042 85.8,-16.0,-18.5,0.026 88.7,-16.2,-18.6,0.072 95.9,-16.5,-18.9,0.047 98.8,-17.2,-18.5,-0.007 101.9,-17.3,-18.6,-0.005
            116.4,-18.4,-19.6,0.056 119.4,-18.1,-19.5,-0.041 122.4,-18.2,-19.5,-0.018 133.6,-18.3,-19.7,0.025 136.6,-18.3,-19.7,0.040 143.7,-18.3,-19.7,0.048 146.7,-18.3,-19.8,0.019
            149.7,-18.8,-20.2,0.100 152.7,-18.4,-19.4,-0.021 172.1,-18.5,-18.2,0.288
            """;
    }
}
