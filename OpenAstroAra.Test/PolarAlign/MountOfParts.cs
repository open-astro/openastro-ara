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
using OpenAstroAra.Server.Services;
using System;

namespace OpenAstroAra.Test.PolarAlign {

    /// <summary>
    /// A mount of real parts with a camera on it, for the live readout: a base (level, or leaning) that carries the azimuth
    /// knob's turntable, the altitude knob's hinge, the RA axis, the camera's holder and the camera. Each part can be turned by
    /// itself, and a photo gives what a plate solve gives: the pointing and the roll of date, through the air. The model is
    /// arrows in east/north/up turned one after the other; it shares nothing with the readout's formulas but the sidereal clock.
    /// </summary>
    internal sealed class MountOfParts {

        /// <summary>An arrow: its east, north and up parts.</summary>
        internal readonly record struct Arrow(double E, double N, double U) {
            public static Arrow At(double altDeg, double azDeg) => new(
                Math.Cos(Rad(altDeg)) * Math.Sin(Rad(azDeg)), Math.Cos(Rad(altDeg)) * Math.Cos(Rad(azDeg)), Math.Sin(Rad(altDeg)));
            public double Alt => Deg(Math.Asin(Math.Clamp(U, -1.0, 1.0)));
            public double Az => Deg(Math.Atan2(E, N));
            public double On(Arrow o) => (E * o.E) + (N * o.N) + (U * o.U);
            /// <summary>Right-handed: east cross north is up.</summary>
            public Arrow Cross(Arrow o) => new((N * o.U) - (U * o.N), (U * o.E) - (E * o.U), (E * o.N) - (N * o.E));
            public Arrow Unit() {
                var length = Math.Sqrt(On(this));
                return new Arrow(E / length, N / length, U / length);
            }
            /// <summary>Turned about <paramref name="axis"/>, counterclockwise seen from its tip.</summary>
            public Arrow Turned(Arrow axis, double deg) {
                var (sin, cos) = Math.SinCos(Rad(deg));
                var (square, along) = (axis.Cross(this), On(axis) * (1.0 - cos));
                return new Arrow((E * cos) + (square.E * sin) + (axis.E * along), (N * cos) + (square.N * sin) + (axis.N * along),
                    (U * cos) + (square.U * sin) + (axis.U * along));
            }
        }

        private static double Rad(double d) => d * Math.PI / 180.0;
        private static double Deg(double r) => r * 180.0 / Math.PI;

        private readonly double _latDeg;
        private readonly double _lonDeg;
        private Arrow _turntable = new(0, 0, 1); // the azimuth knob's own axis: up on a level base
        private Arrow _axis;
        private Arrow _sight;
        private Arrow _top; // the image direction the position angle names

        private MountOfParts(double latDeg, double lonDeg, Arrow axis, Arrow sight, Arrow top) =>
            (_latDeg, _lonDeg, _axis, _sight, _top) = (latDeg, lonDeg, axis, sight, top);

        /// <summary>A mount whose axis is off the pole by the two errors, the camera looking at an hour angle and declination
        /// and rolled to a position angle.</summary>
        /// <param name="leanDeg">How far the base leans, toward <paramref name="leanTowardAzDeg"/>.</param>
        public static MountOfParts With(double latDeg, double lonDeg, (double Alt, double Az) axisErrorArcmin, double haDeg, double decDeg,
                double positionAngleDeg = 40.0, double leanDeg = 0.0, double leanTowardAzDeg = 90.0) {
            var axisAlt = Math.Abs(latDeg) + (axisErrorArcmin.Alt / 60.0);
            var axisAz = (latDeg > 0 ? 0.0 : 180.0) + ((latDeg > 0 ? 1 : -1) * axisErrorArcmin.Az / 60.0 / Math.Cos(Rad(axisAlt)));
            var (pole, meridian) = Sky(latDeg);
            var east = pole.Cross(meridian);
            var star = Sum(Sum(Times(meridian, Math.Cos(Rad(decDeg)) * Math.Cos(Rad(haDeg))), Times(east, -Math.Cos(Rad(decDeg)) * Math.Sin(Rad(haDeg)))),
                Times(pole, Math.Sin(Rad(decDeg))));
            var (toNorth, toEast) = Compass(pole, star);
            var top = Sum(Times(toNorth, Math.Cos(Rad(positionAngleDeg))), Times(toEast, Math.Sin(Rad(positionAngleDeg))));
            var (sight, lifted) = ThroughAir(star, top, up: true);
            return new MountOfParts(latDeg, lonDeg, Arrow.At(axisAlt, axisAz), sight, lifted) {
                _turntable = new Arrow(0, 0, 1).Turned(LevelLine(Arrow.At(0, leanTowardAzDeg)), -leanDeg),
            };
        }

        /// <summary>The same mount as it stands now.</summary>
        public MountOfParts Copy() => new(_latDeg, _lonDeg, _axis, _sight, _top) { _turntable = _turntable };

        // The level line a tilt toward a direction turns about: turning it up raises that direction.
        private static Arrow LevelLine(Arrow toward) => toward.Cross(new Arrow(0, 0, 1)).Unit();
        private static Arrow Times(Arrow a, double k) => new(a.E * k, a.N * k, a.U * k);
        private static Arrow Sum(Arrow a, Arrow b) => new(a.E + b.E, a.N + b.N, a.U + b.U);

        // The sky's pole, and where its equator crosses the meridian.
        private static (Arrow Pole, Arrow Meridian) Sky(double latDeg) =>
            (new Arrow(0, Math.Cos(Rad(latDeg)), Math.Sin(Rad(latDeg))), new Arrow(0, -Math.Sin(Rad(latDeg)), Math.Cos(Rad(latDeg))));

        // North and east of a star on the sky.
        private static (Arrow North, Arrow East) Compass(Arrow pole, Arrow star) {
            var east = pole.Cross(star).Unit();
            return (star.Cross(east), east);
        }

        // The air lifts what the tube sees along the vertical (Bennett, by the altitude the tube has).
        private static (Arrow Sight, Arrow Top) ThroughAir(Arrow sight, Arrow top, bool up) {
            static double Lift(double tubeAlt) => 1.0 / Math.Tan(Rad(tubeAlt + (7.31 / (tubeAlt + 4.4)))) / 60.0;
            var tube = sight.Alt;
            if (up) {
                for (var i = 0; i < 8; i++) {
                    tube = sight.Alt + Lift(tube);
                }
            }
            var (by, line) = (up ? tube - sight.Alt : -Lift(tube), LevelLine(sight));
            return (sight.Turned(line, by), top.Turned(line, by));
        }

        /// <summary>The two knobs: the axis raised on its hinge, then the turntable turned (its bearing grows).</summary>
        public MountOfParts TurnKnobs(double altitudeArcmin, double azimuthArcmin) {
            var hinge = _axis.Cross(_turntable).Unit();
            Turn(hinge, altitudeArcmin / 60.0);
            Turn(_turntable, -azimuthArcmin / 60.0);
            return this;
        }

        /// <summary>The RA axis gives way: the tube turns about it, the axis stays.</summary>
        public MountOfParts SlipInRa(double arcmin) {
            (_sight, _top) = (_sight.Turned(_axis, arcmin / 60.0), _top.Turned(_axis, arcmin / 60.0));
            return this;
        }

        /// <summary>The whole mount, tripod and all, sinks toward a bearing.</summary>
        public MountOfParts Sink(double arcmin, double towardAzDeg) {
            var line = LevelLine(Arrow.At(0, towardAzDeg));
            Turn(line, -arcmin / 60.0);
            _turntable = _turntable.Turned(line, -arcmin / 60.0);
            return this;
        }

        /// <summary>The camera turns in its holder.</summary>
        public MountOfParts TurnCamera(double deg) {
            _top = _top.Turned(_sight, deg);
            return this;
        }

        // What the knobs carry: the axis and the camera. The turntable's own axis stands on the base.
        private void Turn(Arrow about, double deg) =>
            (_axis, _sight, _top) = (_axis.Turned(about, deg), _sight.Turned(about, deg), _top.Turned(about, deg));

        /// <summary>Where the axis really is, as the readout counts it.</summary>
        public (double Alt, double Az) AxisErrorArcmin {
            get {
                var off = _axis.Az - (_latDeg > 0 ? 0.0 : 180.0);
                off -= 360.0 * Math.Round(off / 360.0);
                return ((_axis.Alt - Math.Abs(_latDeg)) * 60.0, off * Math.Cos(Rad(_axis.Alt)) * 60.0 * (_latDeg > 0 ? 1 : -1));
            }
        }

        /// <summary>The solve of a photo taken at <paramref name="at"/> with the mount standing still.</summary>
        /// <param name="rollNoiseDeg">How far off the solve's roll is, from north through east.</param>
        public PolarAlignSolveOutcome Photo(DateTimeOffset at, double rollNoiseDeg = 0.0) {
            var (star, top) = ThroughAir(_sight, _top, up: false);
            var (pole, meridian) = Sky(_latDeg);
            var (toNorth, toEast) = Compass(pole, star);
            var ra = SiteAstrometry.LocalSiderealTimeDeg(at, _lonDeg) + Deg(Math.Atan2(star.On(pole.Cross(meridian)), star.On(meridian)));
            var roll = Deg(Math.Atan2(top.On(toEast), top.On(toNorth))) + rollNoiseDeg;
            return new PolarAlignSolveOutcome(true, Around(ra), Deg(Math.Asin(Math.Clamp(star.On(pole), -1.0, 1.0))),
                PositionAngleDeg: Around(roll), PositionAngleJnowDeg: Around(roll));
        }

        private static double Around(double deg) => ((deg % 360.0) + 360.0) % 360.0;

        public SiteSettingsDto Site => new("site", _latDeg, _lonDeg, 0, "UTC", false, 0, 4, 2.0, "astronomical");
    }
}
