#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Server.Services;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The cooler setpoint that CameraService records with a capture: present only when the cooler was on.
    /// </summary>
    [TestFixture]
    public class CameraServiceCoolerSetpointTest {

        [Test]
        public void Cooler_setpoint_is_recorded_only_while_the_cooler_is_on() {
            Assert.That(CameraService.CoolerSetpointFrom(true, -10), Is.EqualTo(-10));
            // SetCCDTemperature reads back the last target with the cooler off — that frame was warm.
            Assert.That(CameraService.CoolerSetpointFrom(false, -10), Is.Null);
            Assert.That(CameraService.CoolerSetpointFrom(null, -10), Is.Null, "an unreadable CoolerOn is not a cooled frame");
            Assert.That(CameraService.CoolerSetpointFrom(true, null), Is.Null);
        }
    }
}