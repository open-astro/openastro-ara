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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Camera;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The plan's Cool Camera step: by default it waits for the target; with
    /// WaitForTemperature off it starts the cool and the plan moves on (Simple Mode slews and
    /// focuses meanwhile, and waits on that cool before the first light).</summary>
    [TestFixture]
    public class CoolCameraStepTest {

        [Test]
        public async Task Without_waiting_the_step_starts_the_cool_and_leaves_nothing_running() {
            var camera = new Mock<ICameraRole>();
            var step = new CoolCamera(camera.Object) { Temperature = -10, WaitForTemperature = false };

            await step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(5));

            camera.Verify(c => c.StartCoolingAsync(-10, It.IsAny<CancellationToken>()), Times.Once);
            camera.Verify(c => c.CoolAsync(It.IsAny<double>(), It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()),
                Times.Never, "no cool runs on after the step");
            Assert.That(step.GetEstimatedDuration(), Is.EqualTo(TimeSpan.Zero), "it takes no time in the plan");
        }

        [Test]
        public async Task By_default_the_step_waits_for_the_target_and_fails_when_it_isnt_reached() {
            var camera = new Mock<ICameraRole>();
            camera.Setup(c => c.CoolAsync(-10, It.IsAny<TimeSpan>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new OpenAstroAra.Core.Model.SequenceEntityFailedException("the sensor stays warm"));
            var step = new CoolCamera(camera.Object) { Temperature = -10 };

            Assert.That(step.WaitForTemperature, Is.True);
            await Assert.ThatAsync(
                () => step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None),
                Throws.InstanceOf<OpenAstroAra.Core.Model.SequenceEntityFailedException>().With.Message.EqualTo("the sensor stays warm"));
        }

        // The Cool Camera that waits, before the first light, says it when the sensor stays warm.
        [Test]
        public async Task A_cooler_that_does_not_start_lets_the_plan_go_on_when_the_step_does_not_wait() {
            var camera = new Mock<ICameraRole>();
            camera.Setup(c => c.StartCoolingAsync(-10, It.IsAny<CancellationToken>()))
                .ThrowsAsync(new EquipmentRefusedException(EquipmentRefusalCause.NotConnected, "no camera"));
            var step = new CoolCamera(camera.Object) { Temperature = -10, WaitForTemperature = false };

            await Assert.DoesNotThrowAsync(() => step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None));
        }

        [Test]
        public void A_clone_keeps_whether_it_waits() {
            var step = new CoolCamera(new Mock<ICameraRole>().Object) { Temperature = -10, WaitForTemperature = false };
            Assert.That(((CoolCamera)step.Clone()).WaitForTemperature, Is.False);
        }
    }
}
