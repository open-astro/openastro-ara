#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using System;

namespace OpenAstroAra.Equipment.Equipment.MyRotator {

    /// <summary>A rotator move that the profile's rotator limits (the camera's cables) do not allow, or that was stopped
    /// before it arrived. The camera is not at the angle that was asked for, and no retry changes that, so a run waits for
    /// the user instead of imaging on.</summary>
    public class RotatorRangeException : SequenceEntityFailedException {

        public RotatorRangeException() : base("The rotator cannot turn to that angle.") {
        }

        public RotatorRangeException(string message) : base(message) {
        }

        public RotatorRangeException(string message, Exception inner) : base(message, inner) {
        }
    }
}
