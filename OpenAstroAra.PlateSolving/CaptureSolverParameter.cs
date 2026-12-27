#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;

namespace OpenAstroAra.PlateSolving {

    /// <summary>What the capture-and-solve loop does with the stars of a frame that did not solve.</summary>
    public enum StarCheck {
        /// <summary>Nothing: every try is used and the result names no cause.</summary>
        None,
        /// <summary>Every try is used; the last frame's stars go into <see cref="PlateSolveResult.Stars"/>.</summary>
        NameTheCause,
        /// <summary>As <see cref="NameTheCause"/>, and the loop ends at the first frame whose stars are blurred: the same
        /// exposure again cannot solve either.</summary>
        StopWhenBlurred,
    }

    public class CaptureSolverParameter : PlateSolveParameter {
        public int Attempts { get; set; }
        public TimeSpan ReattemptDelay { get; set; }
        public StarCheck StarCheck { get; set; }
    }
}