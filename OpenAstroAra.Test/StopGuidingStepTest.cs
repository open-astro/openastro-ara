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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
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
            var guider = new Mock<IGuiderRole>();
            guider.Setup(g => g.GetReading()).Returns(new GuiderReading(connected));
            var step = new StopGuiding(guider.Object);

            await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(step.Status, Is.EqualTo(SequenceEntityStatus.FINISHED));
            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), connected ? Times.Once() : Times.Never());
        }

        [Test]
        public async Task A_stop_that_the_guider_did_not_make_fails_the_step() {
            var guider = GuiderThatDoesNotStop();
            var step = new StopGuiding(guider.Object);

            await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);

            Assert.That(step.Status, Is.EqualTo(SequenceEntityStatus.FAILED), "the target is not imaged as an unguided one: the guider still moves the mount");
        }

        // The stop is a courtesy before a move: the move never depended on it, and the log has the reason.
        [Test]
        public async Task A_guider_that_does_not_stop_does_not_hold_back_the_mount([Values] bool homes) {
            var guider = GuiderThatDoesNotStop();
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.FindHome(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            mount.Setup(m => m.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            OpenAstroAra.Sequencer.SequenceItem.SequenceItem step = homes ? new FindHome(mount.Object, guider.Object) : new ParkScope(mount.Object, guider.Object);

            await step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None);

            guider.Verify(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(mount.Invocations, Has.Some.Property(nameof(IInvocation.Method)).Property("Name").EqualTo(homes ? "FindHome" : "ParkTelescope"));
        }

        private static Mock<IGuiderRole> GuiderThatDoesNotStop() {
            var guider = new Mock<IGuiderRole>();
            guider.Setup(g => g.GetReading()).Returns(new GuiderReading(true));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new SequenceEntityFailedException("the guider did not stop: no answer"));
            return guider;
        }
    }
}
