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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// 2026-12-03 on the rig: Start was pressed with the mount's position unverified (it reported Home as soon as it
    /// connected). The run started, its first go-to was refused, the error behaviour skipped the only target and the run
    /// ended "Completed" with nothing saying why. A plan that moves the mount now refuses at Start with the same
    /// <c>mount-position-unverified</c> answer a go-to gets, which tells the user to press Home.
    /// </summary>
    [TestFixture]
    public class SequenceStartMountGuardTest {

        private static readonly SequenceStartRequestDto Start =
            new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        private static Mock<IBahtinovFocusService> NoReadout() {
            var readout = new Mock<IBahtinovFocusService>();
            readout.SetupGet(r => r.IsActive).Returns(false);
            return readout;
        }

        private static Mock<ICameraService> Disk() {
            var camera = new Mock<ICameraService>();
            camera.Setup(c => c.StoreRefusal()).Returns((string?)null);
            return camera;
        }

        private static Mock<ITelescopeService> Unverified() {
            var mount = new Mock<ITelescopeService>();
            mount.Setup(m => m.PositionUnverifiedRefusalAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(TelescopeService.PositionUnverifiedRefusal("at_home_on_connect", canFindHome: true));
            return mount;
        }

        [Test]
        public async Task A_plan_that_moves_an_unverified_mount_is_refused_and_never_started() {
            var id = Guid.NewGuid();
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(true);

            var refusal = await Assert.ThrowsAsync<RefusalException>(() => SequenceEndpoints.StartSequenceAsync(id, Start, null,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified), "the go-to's own answer, which the app words");
            Assert.That(refusal.Parameters["position_unverified_reason"], Is.EqualTo("at_home_on_connect"));
            Assert.That(refusal.Message, Does.Contain("press Home"), "the way out");
            sequencer.Verify(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>()), Times.Once);
            sequencer.VerifyNoOtherCalls();
        }

        [Test]
        public async Task A_plan_that_does_not_move_the_mount_starts_with_an_unverified_position() {
            // Darks, flats on a panel, imaging where the scope already points: nothing to refuse.
            var id = Guid.NewGuid();
            var accepted = new OperationAcceptedDto(Guid.NewGuid(), "sequence.start", DateTimeOffset.UtcNow, null);
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(false);
            sequencer.Setup(s => s.StartAsync(id, Start, null, It.IsAny<CancellationToken>())).ReturnsAsync(accepted);

            var result = await SequenceEndpoints.StartSequenceAsync(id, Start, null,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object);

            Assert.That((result as Accepted<OperationAcceptedDto>)?.Value, Is.SameAs(accepted));
        }
    }
}
