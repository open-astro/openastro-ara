#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Utility;
using System;

namespace OpenAstroAra.PlateSolving {

    public class PlateSolveResult : BaseINPC {

        public PlateSolveResult() {
            Success = true;
            SolveTime = DateTime.Now;
        }
        public PlateSolveResult(DateTime solveTime) {
            Success = true;
            SolveTime = solveTime;
        }

        public DateTime SolveTime { get; }

        /// <summary>When the solved frame's exposure started, as the camera's capture stamped it; null when a file was
        /// solved or the capture gave no time.</summary>
        public DateTimeOffset? ExposureStart { get; set; }

        [Obsolete("Use PositionAngle instead")]
        public double Orientation {
            get => AstroUtil.EuclidianModulus(360 - PositionAngle, 360);
            set => PositionAngle = 360 - value;
        }

        private double positionAngle;
        public double PositionAngle {

            get => positionAngle;
            set => positionAngle = AstroUtil.EuclidianModulus(value, 360);
        }

        public double Pixscale { get; set; }

        public double Radius { get; set; }

        private Coordinates? coordinates;

        public Coordinates? Coordinates {
            get => coordinates;
            set => coordinates = value?.Transform(Epoch.J2000);
        }

        public bool Flipped { get; set; }

        public bool Success { get; set; }

        /// <summary>What the stars of the frame looked like when it did not solve and the caller asked
        /// (<see cref="CaptureSolverParameter.StarCheck"/>).</summary>
        public FrameStars Stars { get; set; }

        private Separation? separation;

        public Separation? Separation {
            get => separation;
            set {
                if (SetProperty(ref separation, value)) {
                    RaisePropertyChanged(nameof(RaErrorString));
                    RaisePropertyChanged(nameof(RaPixError));
                    RaisePropertyChanged(nameof(DecPixError));
                    RaisePropertyChanged(nameof(DecErrorString));
                }
            }
        }

        public string RaErrorString => Separation == null ? "--" : AstroUtil.DegreesToHMS(Separation.RA.Degree);

        public double RaPixError => Separation == null ? double.NaN : Math.Round(Separation.RA.ArcSeconds / Pixscale, 2);

        public double DecPixError => Separation == null ? double.NaN : Math.Round(Separation.Dec.ArcSeconds / Pixscale, 2);

        public string DecErrorString => Separation == null ? "--" : AstroUtil.DegreesToDMS(Separation.Dec.Degree);
    }
}