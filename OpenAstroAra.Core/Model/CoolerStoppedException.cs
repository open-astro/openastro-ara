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

namespace OpenAstroAra.Core.Model {

    /// <summary>
    /// A light or dark refused because the camera's cooler stopped and the sensor is warm. The
    /// sequencer parks the run awaiting the user on this, and Resume tries the cooler again. The message
    /// is written for the user and says what to do next.
    /// </summary>
    public sealed class CoolerStoppedException : InvalidOperationException {

        public CoolerStoppedException() : base("The camera's cooler stopped. Check the camera's 12 V cable, then press Resume.") {
        }

        public CoolerStoppedException(string message) : base(message) {
        }

        public CoolerStoppedException(string message, Exception inner) : base(message, inner) {
        }
    }
}
