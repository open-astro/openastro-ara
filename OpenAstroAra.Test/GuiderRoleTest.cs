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
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The steps of the factory that take the guider role (#1545).</summary>
    [TestFixture]
    public class GuiderRoleTest {
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        [Test]
        public async Task A_sequencer_built_without_a_guider_refuses_to_guide_and_still_parks() {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true, CanPark = true });
            mount.Setup(m => m.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: mount.Object);

            await Assert.ThatAsync(() => factory.GetItem<StartGuiding>()!.Execute(NoProgress, CancellationToken.None),
                Throws.InstanceOf<SequenceEntityFailedException>().With.Message.Contain("built without a guider"));
            await factory.GetItem<ParkScope>()!.Execute(NoProgress, CancellationToken.None);

            mount.Verify(m => m.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Once);
        }

        [TestCase("UnparkScope")]
        [TestCase("ParkScope")]
        [TestCase("FindHome")]
        [TestCase("SlewScopeToRaDec")]
        [TestCase("StartGuiding")]
        [TestCase("StopGuiding")]
        public void The_factory_has_the_mount_and_guiding_steps(string step) =>
            Assert.That(HeadlessSequencerFactory.WithDefaults().Items.Select(i => i.GetType().Name), Does.Contain(step));
    }
}
