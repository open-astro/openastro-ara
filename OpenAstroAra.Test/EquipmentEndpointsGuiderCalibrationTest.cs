#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Http.HttpResults;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary><c>POST /equipment/guider/live/calibration/clear</c>: the Guiding step guides on the calibration it makes.</summary>
    [TestFixture]
    public class EquipmentEndpointsGuiderCalibrationTest {

        [Test]
        public async Task A_calibration_is_not_cleared_while_the_Guiding_step_runs() {
            var live = new Mock<IGuiderLiveService>();
            var stepRuns = true;
            var occupancy = new RigOccupancy().Register(RigOccupancy.GuidingStep, RigHolding.Mount, () => stepRuns);

            var refused = await Assert.ThrowsAsync<RefusalException>(
                () => EquipmentEndpoints.ClearGuiderCalibrationAsync(live.Object, occupancy, CancellationToken.None));
            Assert.That(refused!.Cause, Is.EqualTo(RefusalCatalog.AnotherRoutineRunning));
            Assert.That(refused.Parameters["routine"], Is.EqualTo("guiding_step"));
            live.Verify(l => l.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Never);

            stepRuns = false;
            Assert.That(await EquipmentEndpoints.ClearGuiderCalibrationAsync(live.Object, occupancy, CancellationToken.None), Is.InstanceOf<NoContent>());
            live.Verify(l => l.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Once);
        }
    }
}
