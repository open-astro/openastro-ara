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
            camera.Setup(c => c.StoreRefusal()).Returns((RefusalException?)null);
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
            sequencer.Setup(s => s.StartBeginsNothing(id)).Returns(false);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(true);

            var refusal = await Assert.ThrowsAsync<RefusalException>(() => SequenceEndpoints.StartSequenceAsync(id, Start, null,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified), "the go-to's own answer, which the app words");
            Assert.That(refusal.Parameters["position_unverified_reason"], Is.EqualTo("at_home_on_connect"));
            Assert.That(refusal.Message, Does.Contain("press Home"), "the way out");
            sequencer.Verify(s => s.StartBeginsNothing(id), Times.Once);
            sequencer.Verify(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>()), Times.Once);
            sequencer.VerifyNoOtherCalls();
        }

        [Test]
        public async Task Start_on_a_plan_that_is_already_running_answers_the_running_run_before_the_pose_check() {
            // The run is already under way (it started while the position was trusted); a second Start must get the
            // run's own answer (the start is idempotent), not a refusal that reads as if the run never started.
            var id = Guid.NewGuid();
            var accepted = new OperationAcceptedDto(Guid.NewGuid(), "sequencer.start", DateTimeOffset.UtcNow, null);
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            sequencer.Setup(s => s.StartBeginsNothing(id)).Returns(true);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(true);
            sequencer.Setup(s => s.StartAsync(id, Start, null, It.IsAny<CancellationToken>())).ReturnsAsync(accepted);

            var result = await SequenceEndpoints.StartSequenceAsync(id, Start, null,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object);

            Assert.That((result as Accepted<OperationAcceptedDto>)?.Value, Is.SameAs(accepted));
            sequencer.Verify(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_start_retried_with_its_Idempotency_Key_after_the_run_began_is_replayed_not_refused() {
            // The client's first Start reached the rig and the run began; the reply was lost and the client retries
            // with the same key. Meanwhile the position turned unverified: the retry still gets the 202 replay.
            var id = Guid.NewGuid();
            const string key = "start-7f3a";
            var accepted = new OperationAcceptedDto(Guid.NewGuid(), "sequencer.start", DateTimeOffset.UtcNow, key);
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            sequencer.Setup(s => s.StartBeginsNothing(id)).Returns(true);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(true);
            sequencer.Setup(s => s.StartAsync(id, Start, key, It.IsAny<CancellationToken>())).ReturnsAsync(accepted);

            var result = await SequenceEndpoints.StartSequenceAsync(id, Start, key,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object);

            Assert.That((result as Accepted<OperationAcceptedDto>)?.Value?.IdempotencyKey, Is.EqualTo(key));
        }

        [Test]
        public async Task A_second_Start_after_the_run_finished_is_pose_checked_like_a_first_one() {
            // The rig's own retry: the run read "Completed", the user pressed Start again. A finished run (Completed,
            // Failed or Stopped) holds no slot, so this Start would begin a new run: it gets the pose refusal.
            foreach (var finished in new[] { SequenceRunState.Completed, SequenceRunState.Failed, SequenceRunState.Stopped }) {
                var id = Guid.NewGuid();
                var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
                sequencer.Setup(s => s.StartBeginsNothing(id)).Returns(!SequencerService.IsTerminal(finished));
                sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(true);

                var refusal = await Assert.ThrowsAsync<RefusalException>(() => SequenceEndpoints.StartSequenceAsync(id, Start, null,
                    sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object),
                    $"a {finished} run is over: Start begins a new one");

                Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified), $"{finished}");
                sequencer.Verify(s => s.StartAsync(It.IsAny<Guid>(), It.IsAny<SequenceStartRequestDto>(), It.IsAny<string?>(),
                    It.IsAny<CancellationToken>()), Times.Never, $"{finished}: never started");
            }
        }

        [Test]
        public async Task Another_run_that_ends_while_the_gear_is_read_leaves_the_pose_check_in_place() {
            // #1185 — another plan's run was still stopping, so its own refusal was due. It ends during the gear read
            // (up to 5 s, and 5 s for the guider), and then nothing but the pose check stands before the start.
            var id = Guid.NewGuid();
            var stopping = true;
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            sequencer.Setup(s => s.StartBeginsNothing(id)).Returns(() => stopping);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(true);
            sequencer.Setup(s => s.StartAsync(id, Start, null, It.IsAny<CancellationToken>()))
                .ReturnsAsync(new OperationAcceptedDto(Guid.NewGuid(), "sequencer.start", DateTimeOffset.UtcNow, null));
            var gear = new Mock<IEquipmentIdentityReconciler>();
            gear.Setup(g => g.ReconcileConnectedAsync(It.IsAny<CancellationToken>()))
                .Returns(() => { stopping = false; return Task.CompletedTask; });

            var refusal = await Assert.ThrowsAsync<RefusalException>(() => SequenceEndpoints.StartSequenceAsync(id, Start, null,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, gear.Object, Unverified().Object));

            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.MountPositionUnverified));
            sequencer.Verify(s => s.StartAsync(It.IsAny<Guid>(), It.IsAny<SequenceStartRequestDto>(), It.IsAny<string?>(),
                It.IsAny<CancellationToken>()), Times.Never, "never started");
        }

        [Test]
        public async Task A_plan_that_does_not_move_the_mount_starts_with_an_unverified_position() {
            // Darks, flats on a panel, imaging where the scope already points: nothing to refuse.
            var id = Guid.NewGuid();
            var accepted = new OperationAcceptedDto(Guid.NewGuid(), "sequence.start", DateTimeOffset.UtcNow, null);
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            sequencer.Setup(s => s.StartBeginsNothing(id)).Returns(false);
            sequencer.Setup(s => s.PlanMovesMountAsync(id, It.IsAny<CancellationToken>())).ReturnsAsync(false);
            sequencer.Setup(s => s.StartAsync(id, Start, null, It.IsAny<CancellationToken>())).ReturnsAsync(accepted);

            var result = await SequenceEndpoints.StartSequenceAsync(id, Start, null,
                sequencer.Object, NoReadout().Object, Disk().Object, CancellationToken.None, telescope: Unverified().Object);

            Assert.That((result as Accepted<OperationAcceptedDto>)?.Value, Is.SameAs(accepted));
        }
    }
}
