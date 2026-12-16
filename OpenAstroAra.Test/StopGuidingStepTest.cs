#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>Stop Guiding opens a target that is imaged without guiding. The plan is often made by day, so
    /// the step is there whether or not the guider is connected when it runs.</summary>
    [TestFixture]
    public class StopGuidingStepTest {

        [Test]
        public async Task With_no_guider_connected_the_step_finishes_there_is_nothing_to_stop([Values] bool connected) {
            var guider = new Mock<IGuiderMediator>();
            guider.Setup(g => g.GetInfo()).Returns(new GuiderInfo { Connected = connected });
            var step = new StopGuiding(guider.Object);

            await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(step.Status, Is.EqualTo(SequenceEntityStatus.FINISHED));
            guider.Verify(g => g.StopGuiding(It.IsAny<CancellationToken>()), connected ? Times.Once() : Times.Never());
        }
    }
}
