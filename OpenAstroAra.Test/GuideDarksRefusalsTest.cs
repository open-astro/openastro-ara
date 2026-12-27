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
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2321 — while a guide dark build runs, what would use the guide camera (or look through a covered scope) is
    /// refused with the declared reason, and nothing waits for the build.</summary>
    [TestFixture]
    public class GuideDarksRefusalsTest {

        /// <summary>A build that is in its first exposure until the end of <paramref name="during"/>.</summary>
        private static async Task WhileBuildingAsync(Func<GuideDarksService, FakeGuideDarksRig, Task> during, bool offAxis = false) {
            var rig = new FakeGuideDarksRig { OffAxis = offAxis };
            using var darks = new GuideDarksService(rig, new InMemoryProfileStore());
            var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.OnExposure = _ => { began.TrySetResult(); return goOn.Task; };
            await darks.StartAsync(null, CancellationToken.None);
            darks.Continue();
            await began.Task.WaitAsync(TimeSpan.FromSeconds(10));
            try {
                await during(darks, rig);
            } finally {
                goOn.SetResult();
                await darks.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
            }
        }

        private static readonly SequenceStartRequestDto Start = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        [Test]
        public Task A_plan_is_not_started_during_a_dark_build() => WhileBuildingAsync(async (darks, _) => {
            var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
            await Assert.ThatAsync(() => SequenceEndpoints.StartSequenceAsync(Guid.NewGuid(), Start, null, sequencer.Object,
                Mock.Of<IBahtinovFocusService>(), Mock.Of<ICameraService>(), CancellationToken.None, darks: darks), GuideDarksBuildTest.Refuses("guide_darks"));
            sequencer.VerifyNoOtherCalls();
        });

        [TestCase(true)]
        [TestCase(false)]
        public Task Autofocus_is_refused_during_a_dark_build_only_when_the_main_optics_are_covered(bool offAxis) => WhileBuildingAsync((darks, _) => {
            var executor = new Mock<IAutofocusExecutor>();
            executor.Setup(e => e.RunAutofocusAsync(It.IsAny<IProgress<OpenAstroAra.Core.Model.ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            Microsoft.AspNetCore.Http.IResult Run() => EquipmentEndpoints.RunAutofocus(executor.Object, new InMemoryBatchJobService(null), new InMemoryProfileStore(),
                new AutofocusRunTracker(), Mock.Of<IBahtinovFocusService>(), darks: darks);
            if (offAxis) {
                Assert.That(Run, GuideDarksBuildTest.Refuses("guide_darks"));
            } else {
                Assert.That(Run(), Is.InstanceOf<Accepted<BatchJobDto>>());
            }
            return Task.CompletedTask;
        }, offAxis);

        [Test]
        public Task The_Guiding_step_is_refused_during_a_dark_build() => WhileBuildingAsync((darks, _) => {
            var rig = new Mock<IGuidingTuneRig>(MockBehavior.Strict);
            using var tune = new GuidingTuneService(rig.Object, store: null, throwIfDarkBuild: () => darks.ThrowIfBuilding("The Guiding step can't start"));
            Assert.That(() => tune.Start(new GuidingTuneStartRequestDto(MoveConfirmed: true)), GuideDarksBuildTest.Refuses("guide_darks"));
            return Task.CompletedTask;
        });

        [Test]
        public Task The_guiders_darks_are_not_deleted_under_a_build() => WhileBuildingAsync(async (darks, _) => {
            var guider = new Mock<IGuiderService>(MockBehavior.Strict);
            await Assert.ThatAsync(() => EquipmentEndpoints.DeleteCalibrationFilesAsync(true, false, guider.Object, CancellationToken.None, darks), GuideDarksBuildTest.Refuses("guide_darks"));
            guider.VerifyNoOtherCalls();
        });

        // A guide camera that is away after a stopped build: Ara tries once a minute to put its binning back. No build runs then,
        // so the refusal must not ask the person to stop one.
        [Test]
        public async Task What_is_refused_during_a_put_back_is_not_told_that_a_build_runs() {
            var rig = new FakeGuideDarksRig();
            rig.Has(1, "old", 500, 1000);
            using var darks = new GuideDarksService(rig, new InMemoryProfileStore()) {
                FactsAge = TimeSpan.Zero, PutBackRetry = TimeSpan.FromMilliseconds(20), CameraRetry = TimeSpan.FromMilliseconds(20),
            };
            var occupancy = new RigOccupancy().RegisterGuideDarks(() => darks);
            var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var triesToGoBack = 0;
            rig.OnBinning = () => {
                if (rig.Binning == 1) {
                    return Task.CompletedTask; // the build goes to 2x2
                }
                rig.CameraOff = ++triesToGoBack == 1;
                if (rig.CameraOff) {
                    throw new OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException("set_connected", 1, "the guider's equipment did not reconnect.");
                }
                began.TrySetResult();
                return goOn.Task;
            };
            var exposing = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            rig.OnExposure = _ => { exposing.TrySetResult(); return Task.Delay(20); };
            await darks.StartAsync(new GuideDarksBuildRequestDto(Binnings: [2]), CancellationToken.None);
            darks.Continue();
            await exposing.Task.WaitAsync(TimeSpan.FromSeconds(10));
            Assert.That(occupancy.Running(RigHolding.GuideCamera), Is.EqualTo(new RunningRoutine("the guide dark build", "guide_darks")));
            await darks.StopAsync();
            await began.Task.WaitAsync(TimeSpan.FromSeconds(10));
            try {
                Assert.That(darks.RunTask.IsCompleted, Is.True);
                var sequencer = new Mock<ISequencerService>(MockBehavior.Strict);
                await Assert.ThatAsync(() => SequenceEndpoints.StartSequenceAsync(Guid.NewGuid(), Start, null, sequencer.Object,
                    Mock.Of<IBahtinovFocusService>(), Mock.Of<ICameraService>(), CancellationToken.None, darks: darks), GuideDarksBuildTest.Refuses("guide_darks_put_back"));
                // For what asks the register, as the focus offset calibration does.
                Assert.That(occupancy.Running(RigHolding.GuideCamera)?.Token, Is.EqualTo("guide_darks_put_back"));
            } finally {
                goOn.SetResult();
            }
            var until = DateTimeOffset.UtcNow + TimeSpan.FromSeconds(10);
            while (darks.IsRunning) {
                Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), "putting back never ended");
                await Task.Delay(10);
            }
            Assert.That(() => darks.ThrowIfBuilding("A plan can't start"), Throws.Nothing);
        }

        [TestCase(true, false)]
        [TestCase(false, true)]
        public async Task Deleting_the_darks_over_the_route_drops_their_record(bool deleteDarks, bool keepsRecord) {
            var store = new InMemoryProfileStore();
            store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = new GuideDarksRecordDto("cam", 50, null, [new GuideDarkSetDto(1, 500, 4000, DateTimeOffset.UtcNow)]) });
            using var darks = new GuideDarksService(new FakeGuideDarksRig(), store);
            await EquipmentEndpoints.DeleteCalibrationFilesAsync(deleteDarks, true, Mock.Of<IGuiderService>(), CancellationToken.None, darks);
            Assert.That(store.GetCalibrationState().GuideDarks is not null, Is.EqualTo(keepsRecord));
        }
    }
}
