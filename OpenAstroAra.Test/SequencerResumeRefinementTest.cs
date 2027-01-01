#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.FilterWheel;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §38.10 — resume refinement: a user resume of a run still paused on the
    /// SAME target plate-solves + re-centers (and optionally refocuses) BEFORE
    /// the pause gate releases; every fault path still releases the gate.
    /// </summary>
    [TestFixture]
    public class SequencerResumeRefinementTest {

        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        /// <summary>A target on the celestial equator: see <see cref="PolarSite"/>.</summary>
        private static DeepSkyObjectContainer DsoTarget() {
            var dso = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "Target A" };
            dso.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByHours(5.5), Angle.Zero, Epoch.J2000));
            return dso;
        }

        /// <summary>Root holding one DSO target block with two slow leaves — pause
        /// during the first, and the boundary suspension leaves the DSO RUNNING.</summary>
        private static JsonElement DsoBody(HeadlessSequencerFactory factory) {
            var converter = new SequenceJsonConverter(factory);
            var root = new SequentialContainer { Name = "resume-test root" };
            var dso = DsoTarget();
            dso.Items.Add(new WaitForTimeSpan { Time = 1 });
            dso.Items.Add(new WaitForTimeSpan { Time = 1 });
            root.Items.Add(dso);
            using var doc = JsonDocument.Parse(converter.Serialize(root));
            return doc.RootElement.Clone();
        }

        /// <summary>A near-pole site (89.9°N): the dec-0° target hugs the
        /// horizon (altitude ≈ ±0.1° regardless of time), so the guard's verdict
        /// is decided purely by the flat [floorDeg] horizon floor: +20° → too
        /// low, −20° → clears it. No custom horizon, no NOVAS involved.</summary>
        private static Mock<IProfileStore> PolarSite(double floorDeg) {
            var store = new Mock<IProfileStore>();
            store.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto(
                SiteName: "pole", LatitudeDeg: 89.9, LongitudeDeg: 0, ElevationM: 0,
                TimeZone: "UTC", UseCustomHorizon: false, DefaultHorizonAltitudeDeg: floorDeg,
                BortleClass: 4, TypicalSeeingArcsec: 2.0, TwilightDefinition: "astronomical"));
            store.Setup(p => p.GetCustomHorizon()).Returns(new CustomHorizonDto([]));
            return store;
        }

        private sealed class FakeAutofocus : IAutofocusExecutor {
            public int Runs;
            public bool Converge = true;
            public FocusPlace? Place = new(55109, "L");
            public FocusPlace? CurrentFocus => Place;
            public Task<bool> RunAutofocusAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Interlocked.Increment(ref Runs);
                return Task.FromResult(Converge);
            }
        }

        /// <summary>Simple Mode's shape (imaging_run_body.dart): a plain SequentialContainer named after
        /// the target, a SlewScopeToRaDec holding its coordinates, two slow waits.</summary>
        private static SequentialContainer SimpleBlock(string name, double raHours, double decDeg) {
            var block = new SequentialContainer { Name = name };
            block.Items.Add(new SlewScopeToRaDec(Mock.Of<ITelescopeMediator>(), Mock.Of<IGuiderRole>()) {
                Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(decDeg), Epoch.J2000)),
            });
            block.Items.Add(new WaitForTimeSpan { Time = 1 });
            block.Items.Add(new WaitForTimeSpan { Time = 1 });
            return block;
        }

        private static JsonElement SimpleModeBody(HeadlessSequencerFactory factory) {
            var converter = new SequenceJsonConverter(factory);
            var root = new SequentialContainer { Name = "resume-test root" };
            root.Items.Add(SimpleBlock("M42", 5.5, -5.0));
            using var doc = JsonDocument.Parse(converter.Serialize(root));
            return doc.RootElement.Clone();
        }

        private static (SequencerService Svc, Mock<ICenteringService> Centering, FakeAutofocus Af) BuildService(
                Guid id, Func<CancellationToken, Task<PlateSolveResult>>? centerBehaviour = null,
                IProfileStore? profileStore = null, Func<HeadlessSequencerFactory, JsonElement>? bodyBuilder = null,
                Microsoft.Extensions.Logging.ILogger<SequencerService>? logger = null, bool wireServices = true,
                Func<bool>? guiderIsStarting = null, UnattendedShutdownService? shutdown = null, INotificationService? notifications = null) {
            var af = new FakeAutofocus();
            // A mount that goes where it is sent: a run stops at a go-to that fails.
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo { Connected = true });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var factory = HeadlessSequencerFactory.WithDefaults(autofocusExecutor: af, telescopeMediator: mount.Object);
            factory.Items.Add(new AsksDuringTheSolveItem());
            var body = (bodyBuilder ?? DsoBody)(factory);
            var store = new FakeStore(id, body);
            var centering = new Mock<ICenteringService>();
            centering.Setup(c => c.CenterOnTarget(
                    It.IsAny<OpenAstroAra.Astrometry.Coordinates>(),
                    It.IsAny<CenterOptions>(),
                    It.IsAny<IProgress<PlateSolveProgress>?>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(),
                    It.IsAny<CancellationToken>()))
                .Returns<OpenAstroAra.Astrometry.Coordinates, CenterOptions, IProgress<PlateSolveProgress>?, IProgress<ApplicationStatus>?, CancellationToken>(
                    (_, _, _, _, ct) => centerBehaviour is null
                        ? Task.FromResult(new PlateSolveResult { Success = true })
                        : centerBehaviour(ct));
            var svc = new SequencerService(new SequenceBodyDeserializer(factory),
                ws: null, sequencesResolver: () => store, checkpoint: null,
                profileStore: profileStore, logger: logger,
                centeringResolver: wireServices ? () => centering.Object : null,
                autofocusResolver: wireServices ? () => af : null,
                unattendedShutdown: shutdown, notifications: notifications,
                guiderResolver: () => Mock.Of<IGuiderPort>(g => g.IsStartingGuiding == (guiderIsStarting != null && guiderIsStarting())));
            return (svc, centering, af);
        }

        private static async Task PauseAtBoundaryAsync(SequencerService svc, Guid id, int afterSteps = 0) {
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            for (var i = 0; i < 250; i++) {
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s?.State == SequenceRunState.Running && s.InstructionsCompleted >= afterSteps) break;
                await Task.Delay(20);
            }
            await svc.PauseAsync(id, null, CancellationToken.None);
            for (var i = 0; i < 250; i++) {
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s?.State == SequenceRunState.Paused) return;
                await Task.Delay(20);
            }
            Assert.Fail("the engine never suspended");
        }

        private static async Task<SequenceRunStateDto?> WaitForTerminalAsync(SequencerService svc, Guid id) {
            for (var i = 0; i < 500; i++) {
                var s = await svc.GetRunStateAsync(id, CancellationToken.None);
                if (s is not null && s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped) {
                    return s;
                }
                await Task.Delay(20);
            }
            return await svc.GetRunStateAsync(id, CancellationToken.None);
        }

        [Test]
        public async Task A_resume_in_a_block_without_a_target_ignores_the_old_copy_on_its_go_to() {
            // #2501 — the step was dragged here from the block of M 42: it says that it takes the target of its block.
            var id = Guid.NewGuid();
            var (svc, centering, _) = BuildService(id, bodyBuilder: factory => {
                var goTo = (SlewScopeToRaDec)SimpleBlock("M42", 5.5, -5.0).Items[0];
                goTo.Inherited = true;
                var block = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "New block" };
                block.Items.Add(new WaitForTimeSpan { Time = 1 });
                block.Items.Add(goTo);
                var root = new SequentialContainer { Name = "resume-test root" };
                root.Items.Add(block);
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
                return doc.RootElement.Clone();
            });
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: false), null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);

            centering.Verify(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task Resume_replaces_the_pause_description_at_once() {
            // The run paused with an instruction's pause text in its description ("Guiding did not
            // start … press Resume"); that text stood for minutes after Resume on 2026-10-16 while the
            // run was already calibrating. Resume writes its own line before the gate opens. The
            // centering is held on a TCS so the gate stays shut and nothing else can write the
            // description while it is read.
            var id = Guid.NewGuid();
            var hold = new TaskCompletionSource<PlateSolveResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            var (svc, _, _) = BuildService(id, _ => hold.Task);
            await PauseAtBoundaryAsync(svc, id);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(paused!.CurrentInstructionDescription, Is.Not.EqualTo(SequencerService.ResumedDescription));

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: false), null, CancellationToken.None);
            var resumed = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(resumed!.State, Is.EqualTo(SequenceRunState.Running));
            Assert.That(resumed.CurrentInstructionDescription, Is.EqualTo(SequencerService.ResumedDescription));

            hold.SetResult(new PlateSolveResult { Success = true });
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_Pause_tapped_while_Resume_re_centres_keeps_the_run_paused_when_the_re_centre_ends() {
            // #1589 — during the re-centre the run is Running with its gate still shut, so a Pause
            // changed nothing and the end of the re-centre opened the gate over it: the run went on.
            var id = Guid.NewGuid();
            var hold = new TaskCompletionSource<PlateSolveResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            var (svc, centering, _) = BuildService(id, _ => hold.Task);
            await PauseAtBoundaryAsync(svc, id);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: false), null, CancellationToken.None);
            await svc.PauseAsync(id, null, CancellationToken.None); // the user changes their mind during the plate solve
            hold.SetResult(new PlateSolveResult { Success = true });

            SequenceRunStateDto? held = null;
            for (var i = 0; i < 250 && held?.State != SequenceRunState.Paused; i++) {
                await Task.Delay(20);
                held = await svc.GetRunStateAsync(id, CancellationToken.None);
            }
            await Task.Delay(200);
            held = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(held!.State, Is.EqualTo(SequenceRunState.Paused), "the run stays paused");
            Assert.That(held.CurrentInstructionDescription, Is.EqualTo(SequencerService.PausedDescription));
            Assert.That(held.InstructionsCompleted, Is.EqualTo(paused!.InstructionsCompleted), "no step ran");

            // The next Resume is an ordinary one, and may re-centre again on the same target.
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(
                It.IsAny<OpenAstroAra.Astrometry.Coordinates>(),
                It.IsAny<CenterOptions>(),
                It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(),
                It.IsAny<CancellationToken>()), Times.Exactly(2), "the held pause kept its target for the next Resume");
        }

        // #2344 — the stop before the meridian does not end the re-center: its next go-to turned tracking on again, and the watch
        // had used its one stop.
        [Test]
        public async Task A_mount_that_the_meridian_stop_stopped_during_the_re_center_is_stopped_again_after_it() {
            var id = Guid.NewGuid();
            var info = new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo {
                Connected = true, TrackingEnabled = true, SiderealTime = 3.25, Coordinates = new Coordinates(Angle.ByHours(3.4), Angle.ByDegree(30), Epoch.JNOW),
            };
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(info);
            mount.Setup(m => m.SetTrackingEnabled(false)).Callback(() => info.TrackingEnabled = false).Returns(true);
            var solving = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var hold = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var (svc, _, _) = BuildService(id, async _ => {
                solving.TrySetResult();
                await hold.Task;
                info.TrackingEnabled = true; // the re-slew
                return new PlateSolveResult { Success = true };
            });
            var profiles = new InMemoryProfileStore();
            profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { MeridianFlipAuto = false, StopBeforeMeridianMin = 10 });
            using var watch = new MeridianStopWatch(profiles, mount.Object, () => svc, null, NullLogger<MeridianStopWatch>.Instance);
            await PauseAtBoundaryAsync(svc, id);
            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await solving.Task.WaitAsync(TimeSpan.FromSeconds(5));

            await watch.TickAsync(CancellationToken.None);
            Assert.That(info.TrackingEnabled, Is.False, "9 minutes before the meridian");
            hold.SetResult();
            for (var i = 0; i < 250 && (await svc.GetRunStateAsync(id, CancellationToken.None))?.State != SequenceRunState.Paused; i++) {
                await Task.Delay(20);
            }
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.Paused));
            Assert.That(info.TrackingEnabled, Is.True, "the paused mount tracks");
            await watch.TickAsync(CancellationToken.None);

            Assert.That(info.TrackingEnabled, Is.False);
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task Default_resume_recenters_the_paused_target_then_completes() {
            var id = Guid.NewGuid();
            var (svc, centering, af) = BuildService(id);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(
                It.IsAny<OpenAstroAra.Astrometry.Coordinates>(),
                It.IsAny<CenterOptions>(),
                It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(),
                It.IsAny<CancellationToken>()), Times.Once,
                "an absent body defaults to re-center on a same-target resume");
            Assert.That(af.Runs, Is.Zero, "refocus defaults to off");
        }

        [Test]
        public async Task The_active_target_coordinates_of_a_paused_Simple_Mode_run_come_from_its_block() {
            // The §35 safety auto-resume and the star-lost recovery read this; their tests mock the
            // sequencer, so only this one runs the real finder through the service.
            var id = Guid.NewGuid();
            var (svc, _, _) = BuildService(id, bodyBuilder: SimpleModeBody);
            await PauseAtBoundaryAsync(svc, id);

            var coords = await svc.GetActiveTargetCoordinatesAsync(id, CancellationToken.None);

            Assert.That(coords, Is.Not.Null);
            Assert.That(coords!.RADegrees, Is.EqualTo(5.5 * 15).Within(1e-6));
            Assert.That(coords.Dec, Is.EqualTo(-5.0).Within(1e-6));
            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
        }

        [Test]
        public async Task A_Simple_Mode_run_recenters_on_Recenter_and_refocus() {
            var id = Guid.NewGuid();
            var (svc, centering, af) = BuildService(id, bodyBuilder: SimpleModeBody);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: true), null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(
                It.Is<Coordinates>(k => Math.Abs(k.RADegrees - 5.5 * 15) < 1e-6 && Math.Abs(k.Dec + 5.0) < 1e-6),
                It.IsAny<CenterOptions>(),
                It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(),
                It.IsAny<CancellationToken>()), Times.Once,
                "the paused Simple Mode target was re-centered on its slew coordinates before imaging continued");
            Assert.That(af.Runs, Is.EqualTo(1), "the requested refocus ran");
        }

        [Test]
        public void The_Simple_Mode_finder_follows_the_running_block_so_a_moved_on_plan_is_not_the_paused_target() {
            var root = new SequentialContainer { Name = "root" };
            var a = SimpleBlock("A", 1, 10);
            var b = SimpleBlock("B", 2, 20);
            root.Items.Add(a);
            root.Items.Add(b);
            a.Status = SequenceEntityStatus.RUNNING;
            var paused = SequencerService.FindActiveTarget(root);
            Assert.That(paused, Is.SameAs(a));

            a.Status = SequenceEntityStatus.FINISHED;
            b.Status = SequenceEntityStatus.RUNNING;

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(b).And.Not.SameAs(paused),
                "the resume's ReferenceEquals guard sees the plan moved on");
            Assert.That(ItemUtility.BlockTargetCoordinates(b)!.Dec, Is.EqualTo(20).Within(1e-6));
        }

        [Test]
        public void The_Simple_Mode_finder_skips_blocks_that_already_ran() {
            var root = new SequentialContainer { Name = "root" };
            var a = SimpleBlock("A", 1, 10);
            var b = SimpleBlock("B", 2, 20);
            root.Items.Add(a);
            root.Items.Add(b);
            a.Status = SequenceEntityStatus.FINISHED;
            b.Status = SequenceEntityStatus.CREATED;

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(b),
                "a pause between two blocks must not slew back to the finished one");

            b.Status = SequenceEntityStatus.FINISHED;
            Assert.That(SequencerService.FindActiveTarget(root), Is.Null, "every block has run");
        }

        [Test]
        public void The_Simple_Mode_finder_skips_a_disabled_block_between_a_finished_and_a_created_one() {
            var root = new SequentialContainer { Name = "root" };
            var a = SimpleBlock("A", 1, 10);
            var b = SimpleBlock("B", 2, 20);
            var c = SimpleBlock("C", 3, 30);
            root.Items.Add(a);
            root.Items.Add(b);
            root.Items.Add(c);
            a.Status = SequenceEntityStatus.FINISHED;
            b.Status = SequenceEntityStatus.DISABLED;
            c.Status = SequenceEntityStatus.CREATED;

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(c),
                "a disabled block never runs, so a resume must not re-center on it");
        }

        [Test]
        public void A_Simple_Mode_block_without_a_slew_takes_its_coordinates_from_the_AboveHorizonCondition() {
            var block = new SequentialContainer { Name = "framed" };
            block.Items.Add(new CenterAndRotate());
            var profile = new Mock<OpenAstroAra.Profile.Interfaces.IProfileService>();
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Latitude).Returns(-33.856784);
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Longitude).Returns(151.215297);
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Elevation).Returns(42);
            var condition = new OpenAstroAra.Sequencer.Conditions.AboveHorizonCondition(profile.Object);
            condition.Data.Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(3), Angle.ByDegree(-12), Epoch.J2000));
            block.Conditions.Add(condition);
            var root = new SequentialContainer { Name = "root" };
            root.Items.Add(block);

            var found = SequencerService.FindActiveTarget(root);

            Assert.That(found, Is.SameAs(block));
            Assert.That(ItemUtility.BlockTargetCoordinates(found!)!.Dec, Is.EqualTo(-12).Within(1e-6));
        }

        private static OpenAstroAra.Sequencer.Conditions.AboveHorizonCondition HorizonOf(double raHours, double decDeg) {
            var profile = new Mock<OpenAstroAra.Profile.Interfaces.IProfileService>();
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Latitude).Returns(40);
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings.Longitude).Returns(0);
            var condition = new OpenAstroAra.Sequencer.Conditions.AboveHorizonCondition(profile.Object);
            condition.Data.Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(decDeg), Epoch.J2000));
            return condition;
        }

        [Test]
        public void An_edited_go_to_wins_over_the_horizon_condition_that_kept_the_old_target() {
            var block = SimpleBlock("edited", 2, 61);
            block.Conditions.Add(HorizonOf(1.3, 58));

            Assert.That(ItemUtility.BlockTargetCoordinates(block)!.RA, Is.EqualTo(2).Within(1e-6), "before it ran");
            block.Items[0].Status = SequenceEntityStatus.FINISHED;
            Assert.That(ItemUtility.BlockTargetCoordinates(block)!.RA, Is.EqualTo(2).Within(1e-6));
        }

        [Test]
        public void A_panel_is_the_active_target_not_the_block_around_it() {
            var outer = new SequentialContainer { Name = "mosaic" };
            var first = SimpleBlock("panel 1", 1.9, 61);
            var second = SimpleBlock("panel 2", 2, 61);
            outer.Items.Add(first);
            outer.Items.Add(second);
            outer.Conditions.Add(HorizonOf(1.3, 58));
            var root = new SequentialContainer { Name = "root" };
            root.Items.Add(outer);
            outer.Status = SequenceEntityStatus.RUNNING;
            first.Status = SequenceEntityStatus.FINISHED;
            second.Status = SequenceEntityStatus.RUNNING;
            second.Items[0].Status = SequenceEntityStatus.FINISHED;

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(second));
            Assert.That(ItemUtility.BlockTargetCoordinates(second)!.RA, Is.EqualTo(2).Within(1e-6));
        }

        [Test]
        public void A_block_that_moved_on_to_its_flats_has_no_place_to_go_back_to() {
            var profile = new Mock<OpenAstroAra.Profile.Interfaces.IProfileService>();
            profile.SetupGet(p => p.ActiveProfile.AstrometrySettings).Returns(Mock.Of<OpenAstroAra.Profile.Interfaces.IAstrometrySettings>());
            var block = SimpleBlock("target and flats", 2, 61);
            block.Conditions.Add(HorizonOf(2, 61));
            block.Items.Add(new SlewScopeToAltAz(profile.Object, Mock.Of<ITelescopeMediator>(), Mock.Of<IGuiderRole>()));
            block.Items.Add(new WaitForTimeSpan { Time = 1 });
            foreach (var step in block.Items.Take(4)) {
                step.Status = SequenceEntityStatus.FINISHED;
            }
            block.Status = SequenceEntityStatus.RUNNING;
            var root = new SequentialContainer { Name = "root" };
            root.Items.Add(block);
            root.Items.Add(SimpleBlock("next", 3, 30));

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(block), "not the next target");
            Assert.That(ItemUtility.BlockTargetCoordinates(block), Is.Null);
        }

        private sealed class CapturingLogger : Microsoft.Extensions.Logging.ILogger<SequencerService> {
            private readonly System.Collections.Generic.List<string> _lines = new();
            public string[] Lines { get { lock (_lines) { return _lines.ToArray(); } } }
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(Microsoft.Extensions.Logging.LogLevel logLevel) => true;
            public void Log<TState>(Microsoft.Extensions.Logging.LogLevel logLevel, Microsoft.Extensions.Logging.EventId eventId,
                    TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                lock (_lines) { _lines.Add(formatter(state, exception)); }
            }
        }

        /// <summary>A root with no target block at all: nothing for the pause to snapshot.</summary>
        private static JsonElement NoTargetBody(HeadlessSequencerFactory factory) {
            var converter = new SequenceJsonConverter(factory);
            var root = new SequentialContainer { Name = "resume-test root" };
            root.Items.Add(new WaitForTimeSpan { Time = 1 });
            root.Items.Add(new WaitForTimeSpan { Time = 1 });
            using var doc = JsonDocument.Parse(converter.Serialize(root));
            return doc.RootElement.Clone();
        }

        [Test]
        public async Task A_resume_with_no_target_at_the_pause_logs_why_the_refinement_was_skipped() {
            var id = Guid.NewGuid();
            var log = new CapturingLogger();
            var (svc, centering, _) = BuildService(id, bodyBuilder: NoTargetBody, logger: log);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            await WaitForTerminalAsync(svc, id);
            Assert.That(log.Lines, Has.Some.Contains("skipped").And.Contains("no target was found at the pause"));
            centering.VerifyNoOtherCalls();
        }

        [Test]
        public async Task A_resume_with_no_centering_service_wired_logs_why_the_refinement_was_skipped() {
            var id = Guid.NewGuid();
            var log = new CapturingLogger();
            var (svc, _, _) = BuildService(id, logger: log, wireServices: false);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            await WaitForTerminalAsync(svc, id);
            Assert.That(log.Lines, Has.Some.Contains("skipped").And.Contains("no centering or autofocus service is wired"));
        }

        [Test]
        public async Task Refocus_option_runs_autofocus_before_imaging_continues() {
            var id = Guid.NewGuid();
            var (svc, centering, af) = BuildService(id);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: true), null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(af.Runs, Is.EqualTo(1), "the requested autofocus ran");
        }

        /// <summary>A target paused in the step before its own Run Autofocus (Start Guiding on 2026-12-15, a wait here).</summary>
        private static JsonElement FocusNextBody(HeadlessSequencerFactory factory) {
            var root = new SequentialContainer { Name = "resume-test root" };
            var block = SimpleBlock("M42", 5.5, -5.0);
            block.Items.RemoveAt(2);
            block.Items.Add(new RunAutofocus());
            root.Items.Add(block);
            using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
            return doc.RootElement.Clone();
        }

        [TestCase(true, true, 1, "the plan's own autofocus right after it is skipped")]
        [TestCase(true, false, 4, "a Resume autofocus that failed stands in for nothing: the plan's step runs (it tries 3 times)")]
        [TestCase(false, true, 1, "with no refocus asked the plan's own autofocus runs")]
        public async Task A_refocus_on_Resume_stands_in_for_the_plans_next_autofocus(bool refocus, bool converges, int sweeps, string why) {
            var id = Guid.NewGuid();
            var (svc, _, af) = BuildService(id, bodyBuilder: FocusNextBody);
            af.Converge = converges;
            await PauseAtBoundaryAsync(svc, id, afterSteps: 1);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: refocus), null, CancellationToken.None);

            if (converges) {
                Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
            } else {
                await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            }
            Assert.That(af.Runs, Is.EqualTo(sweeps), why);
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task A_run_parked_in_its_own_autofocus_goes_on_after_a_refocus_that_worked() {
            var id = Guid.NewGuid();
            var (svc, _, af) = BuildService(id, bodyBuilder: FocusNextBody);
            af.Converge = false;
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            Assert.That(af.Runs, Is.EqualTo(3), "precondition: the plan's autofocus failed and parked the run");

            af.Converge = true;
            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: true), null, CancellationToken.None);

            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(af.Runs, Is.EqualTo(4), "the refocus the user asked for, and no second one");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task Resume_during_a_calibration_from_the_panel_moves_nothing_until_it_has_ended(bool recenter) {
            // 2026-12-15 — Start Guiding paused the run, the user started guiding on the panel and it calibrated (332 s).
            var id = Guid.NewGuid();
            var calibrating = true;
            var (svc, centering, _) = BuildService(id, bodyBuilder: SimpleModeBody, guiderIsStarting: () => Volatile.Read(ref calibrating));
            await PauseAtBoundaryAsync(svc, id);
            var paused = await svc.GetRunStateAsync(id, CancellationToken.None);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: recenter, Refocus: false), null, CancellationToken.None);
            await Task.Delay(1500);

            var waiting = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(waiting!.State, Is.EqualTo(SequenceRunState.Running));
            Assert.That(waiting.CurrentInstructionDescription, Is.EqualTo(SequencerService.WaitsForGuiderDescription));
            Assert.That(waiting.InstructionsCompleted, Is.EqualTo(paused!.InstructionsCompleted), "no step ran");
            centering.VerifyNoOtherCalls();

            Volatile.Write(ref calibrating, false);
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(It.IsAny<OpenAstroAra.Astrometry.Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()), recenter ? Times.Once() : Times.Never());
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_Stop_or_a_Pause_ends_a_Resume_that_waits_for_the_guider(bool stop) {
            var id = Guid.NewGuid();
            var calibrating = true;
            var (svc, centering, _) = BuildService(id, guiderIsStarting: () => Volatile.Read(ref calibrating));
            await PauseAtBoundaryAsync(svc, id);
            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            if (stop) {
                await svc.StopAsync(id, null, CancellationToken.None);
                Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Stopped));
            } else {
                await svc.PauseAsync(id, null, CancellationToken.None);
                await WaitForStateAsync(svc, id, SequenceRunState.Paused);
                Volatile.Write(ref calibrating, false);
                await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
                Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
            }
            centering.VerifyNoOtherCalls();
        }

        [TestCase(true, TestName = "Guiding_started_on_the_panel_says_the_run_is_still_paused_and_restarts_the_unattended_clock")]
        [TestCase(false, TestName = "A_panel_start_that_failed_restarts_the_unattended_clock_and_says_nothing_works")]
        public async Task A_panel_start_of_guiding_leaves_the_run_paused(bool guiding) {
            var id = Guid.NewGuid();
            var told = new System.Collections.Concurrent.ConcurrentQueue<NotificationDto>();
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => told.Enqueue(n)).Returns(Task.FromResult<NotificationDto>(null!));
            SequencerService? sequencer = null;
            var clock = new HandMovedClock();
            using var shutdown = new UnattendedShutdownService(sequencerResolver: () => sequencer, time: clock);
            var (svc, _, af) = BuildService(id, bodyBuilder: FocusNextBody, shutdown: shutdown, notifications: notifications.Object);
            sequencer = svc;
            af.Converge = false;
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            shutdown.NotifyUserActivity("equipment.post"); // the tap on Guide, as the endpoint filter reports it
            clock.Now += TimeSpan.FromMinutes(4); // the calibration

            await svc.PanelGuidingStartEndedAsync(guiding, CancellationToken.None);

            Assert.That(shutdown.ShutdownAt, Is.EqualTo(clock.Now + TimeSpan.FromMinutes(30)), "nobody has resumed the run yet: the full wait from here");
            Assert.That((await svc.GetRunStateAsync(id, CancellationToken.None))!.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(told.Where(n => n.Message == "Guiding works. The run is still paused: press Resume.").Count(), Is.EqualTo(guiding ? 1 : 0));
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        private sealed class HandMovedClock : TimeProvider {
            public DateTimeOffset Now { get; set; } = new(2026, 12, 29, 0, 0, 0, TimeSpan.Zero);
            public override DateTimeOffset GetUtcNow() => Now;
        }

        [Test]
        public async Task A_panel_start_of_guiding_with_no_paused_run_says_nothing_and_a_users_own_pause_gets_no_clock() {
            var id = Guid.NewGuid();
            var notifications = new Mock<INotificationService>();
            using var shutdown = new UnattendedShutdownService();
            var (svc, _, _) = BuildService(id, shutdown: shutdown, notifications: notifications.Object);

            await svc.PanelGuidingStartEndedAsync(true, CancellationToken.None);
            notifications.VerifyNoOtherCalls();

            await PauseAtBoundaryAsync(svc, id);
            await svc.PanelGuidingStartEndedAsync(true, CancellationToken.None);
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == SequencerService.StillPausedTitle), It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(shutdown.IsCountingDown, Is.False, "the user paused this run; no failure holds it");
            await svc.AbortAsync(id, null, CancellationToken.None);
        }

        [Test]
        public async Task A_later_Resume_lets_the_plans_autofocus_run_again() {
            var id = Guid.NewGuid();
            var (svc, _, af) = BuildService(id, bodyBuilder: FocusNextBody);
            await PauseAtBoundaryAsync(svc, id, afterSteps: 1);
            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: true), null, CancellationToken.None);
            for (var i = 0; i < 250 && af.Runs == 0; i++) {
                await Task.Delay(10);
            }
            // Paused again before the plan's autofocus: the user may have touched the rig meanwhile.
            await svc.PauseAsync(id, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.Paused);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: false), null, CancellationToken.None);

            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(af.Runs, Is.EqualTo(2));
        }

        [Test]
        public void Only_an_autofocus_that_comes_before_a_frame_a_filter_change_or_a_mount_move_is_the_next_one() {
            SequentialContainer Block(params OpenAstroAra.Sequencer.SequenceItem.ISequenceItem[] steps) {
                var block = new SequentialContainer { Name = "M42" };
                foreach (var step in steps) {
                    block.Items.Add(step);
                }
                return block;
            }
            StartGuiding Guide() => new(Mock.Of<IGuiderRole>());
            SlewScopeToRaDec GoTo(SequenceEntityStatus status) => new(Mock.Of<ITelescopeMediator>(), Mock.Of<IGuiderRole>()) { Status = status };
            var focus = new RunAutofocus();

            Assert.That(SequencerService.NextPlannedAutofocus(Block(GoTo(SequenceEntityStatus.FINISHED), Guide(), focus)), Is.SameAs(focus), "the plan of 2026-12-15");
            Assert.That(SequencerService.NextPlannedAutofocus(Block(Guide(), Block(new WaitForTimeSpan(), focus))), Is.SameAs(focus), "in a nested block");
            Assert.That(SequencerService.NextPlannedAutofocus(Block(Guide(), new SwitchFilter(Mock.Of<IProfileService>(), Mock.Of<IFilterWheelRole>(), Mock.Of<IEquipmentConnections>()), focus)), Is.Null, "a filter change comes first");
            Assert.That(SequencerService.NextPlannedAutofocus(Block(GoTo(SequenceEntityStatus.CREATED), focus)), Is.Null, "a mount move comes first");
            Assert.That(SequencerService.NextPlannedAutofocus(Block(Block(Frame()), focus)), Is.Null, "a frame comes first");
            Assert.That(SequencerService.NextPlannedAutofocus(Block(new RunAutofocus { Status = SequenceEntityStatus.FINISHED }, Guide())), Is.Null, "the plan has no other autofocus");

            static OpenAstroAra.Sequencer.SequenceItem.ISequenceItem Frame() =>
                (OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure)HeadlessSequencerFactory.WithDefaults().Items
                    .First(i => i is OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure).Clone();
        }

        [Test]
        public async Task Declining_recenter_releases_the_gate_without_touching_the_solver() {
            var id = Guid.NewGuid();
            var (svc, centering, af) = BuildService(id);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.VerifyNoOtherCalls();
            Assert.That(af.Runs, Is.Zero);
        }

        [Test]
        public async Task A_centering_fault_still_releases_the_gate_and_completes() {
            var id = Guid.NewGuid();
            var (svc, _, _) = BuildService(id,
                _ => throw new InvalidOperationException("solver exploded"));
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed),
                "a solve fault degrades to resume-with-warning, never a stuck gate");
        }

        [Test]
        public async Task An_unconfigured_solver_skips_gracefully() {
            var id = Guid.NewGuid();
            var (svc, _, _) = BuildService(id,
                _ => throw new PlateSolverConfigurationException("no solver configured"));
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_target_below_the_horizon_limit_skips_the_refinement_with_a_warning() {
            // §38.10a — near-pole site: the dec-0° target sits at ~0° altitude,
            // below the +20° floor — the re-center must be skipped entirely.
            var id = Guid.NewGuid();
            var (svc, centering, af) = BuildService(id,
                profileStore: PolarSite(floorDeg: 20.0).Object);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: true, Refocus: true), null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(
                It.IsAny<OpenAstroAra.Astrometry.Coordinates>(),
                It.IsAny<CenterOptions>(),
                It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(),
                It.IsAny<CancellationToken>()), Times.Never,
                "no re-center on a target below the horizon limit");
            Assert.That(af.Runs, Is.Zero, "no refocus either — the plan may abandon the target next");
        }

        [Test]
        public async Task The_custom_horizon_skyline_decides_when_enabled() {
            // §36 custom horizon at the polar site: a flat +10° skyline (all
            // vertices) sits above the ~0° target → too low, refinement
            // skipped — even though the flat DefaultHorizonAltitudeDeg floor
            // of −20° would have let it through. Proves the custom-horizon
            // branch (CustomHorizonValidator.AltitudeAtAzimuth) is consulted.
            var id = Guid.NewGuid();
            var store = new Mock<IProfileStore>();
            store.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto(
                SiteName: "pole", LatitudeDeg: 89.9, LongitudeDeg: 0, ElevationM: 0,
                TimeZone: "UTC", UseCustomHorizon: true, DefaultHorizonAltitudeDeg: -20.0,
                BortleClass: 4, TypicalSeeingArcsec: 2.0, TwilightDefinition: "astronomical"));
            store.Setup(p => p.GetCustomHorizon()).Returns(new CustomHorizonDto([
                new CustomHorizonPointDto(0, 10),
                new CustomHorizonPointDto(120, 10),
                new CustomHorizonPointDto(240, 10),
            ]));
            var (svc, centering, _) = BuildService(id, profileStore: store.Object);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(
                It.IsAny<OpenAstroAra.Astrometry.Coordinates>(),
                It.IsAny<CenterOptions>(),
                It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(),
                It.IsAny<CancellationToken>()), Times.Never,
                "the custom skyline (+10° everywhere) beats the −20° flat floor");
        }

        [Test]
        public async Task A_target_above_the_horizon_limit_still_recenters() {
            // Same site + target, but a −20° floor: ~0° altitude clears it, so
            // the refinement proceeds normally.
            var id = Guid.NewGuid();
            var (svc, centering, _) = BuildService(id,
                profileStore: PolarSite(floorDeg: -20.0).Object);
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
            centering.Verify(c => c.CenterOnTarget(
                It.IsAny<OpenAstroAra.Astrometry.Coordinates>(),
                It.IsAny<CenterOptions>(),
                It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(),
                It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_throwing_resolver_probe_degrades_to_a_plain_resume() {
            // Review #873 r3 — the probe runs on the request path between the
            // resume CAS and the gate release: a factory fault must degrade to
            // plain-resume, never 500 the request with the gate never released.
            var id = Guid.NewGuid();
            var factory = HeadlessSequencerFactory.WithDefaults();
            var store = new FakeStore(id, DsoBody(factory));
            var svc = new SequencerService(new SequenceBodyDeserializer(factory),
                ws: null, sequencesResolver: () => store, checkpoint: null,
                centeringResolver: () => throw new InvalidOperationException("provider disposed"),
                autofocusResolver: () => throw new InvalidOperationException("provider disposed"));
            await PauseAtBoundaryAsync(svc, id);

            Assert.That(await svc.ResumeAsync(id, null, null, CancellationToken.None), Is.Not.Null,
                "the resume request itself must not fault");

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed),
                "the gate was released and the run finished without refinement");
        }

        [Test]
        public async Task Safety_auto_resume_cannot_release_the_gate_mid_refinement() {
            // Review #873 — §35's ResumeRunsAsync must not yank the gate open
            // while the user-resume refinement still holds it: imaging would
            // continue mid-plate-solve. The refinement's own release (after the
            // solve completes) is the ONE release.
            var id = Guid.NewGuid();
            using var solveStarted = new SemaphoreSlim(0);
            using var solveHold = new SemaphoreSlim(0);
            var (svc, _, _) = BuildService(id, async ct => {
                solveStarted.Release();
                await solveHold.WaitAsync(ct);
                return new PlateSolveResult { Success = true };
            });
            await PauseAtBoundaryAsync(svc, id);
            // A pause stops the wait in progress (2026-11-11), so count from the pause itself.
            var atPause = (await svc.GetRunStateAsync(id, CancellationToken.None))!.InstructionsCompleted;

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That(await solveStarted.WaitAsync(TimeSpan.FromSeconds(5)), Is.True);

            // The safety engine's auto-resume lands mid-solve (state is Running).
            await svc.ResumeRunsAsync([id], CancellationToken.None);
            await Task.Delay(300);
            var during = await svc.GetRunStateAsync(id, CancellationToken.None);
            Assert.That(during!.State, Is.EqualTo(SequenceRunState.Running));
            Assert.That(during.InstructionsCompleted, Is.EqualTo(atPause),
                "the engine must still be suspended at the boundary — the safety resume must not release the held gate");

            solveHold.Release();
            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task Abort_during_the_recenter_still_ends_the_run() {
            var id = Guid.NewGuid();
            using var started = new SemaphoreSlim(0);
            var (svc, _, _) = BuildService(id, async ct => {
                started.Release();
                await Task.Delay(TimeSpan.FromSeconds(30), ct);
                return new PlateSolveResult { Success = true };
            });
            await PauseAtBoundaryAsync(svc, id);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            Assert.That(await started.WaitAsync(TimeSpan.FromSeconds(5)), Is.True, "the re-center began");
            await svc.AbortAsync(id, null, CancellationToken.None);

            var terminal = await WaitForTerminalAsync(svc, id);
            Assert.That(terminal!.State, Is.EqualTo(SequenceRunState.Stopped));
        }

        /// <summary>A step in a parallel branch that is still at work when Resume starts the plate solve, then
        /// needs the user: a failure, or the plan's own prompt.</summary>
        [Newtonsoft.Json.JsonObject(Newtonsoft.Json.MemberSerialization.OptIn)]
        private sealed class AsksDuringTheSolveItem : OpenAstroAra.Sequencer.SequenceItem.SequenceItem {
            internal const string Says = "Dither failed — check the guider, then press Resume to try again";
            internal static TaskCompletionSource Solving = new();
            internal static TaskCompletionSource Asked = new();
            internal static PauseKind Kind;

            public AsksDuringTheSolveItem() { }

            private AsksDuringTheSolveItem(AsksDuringTheSolveItem cloneMe) : base(cloneMe) { }

            public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                await Solving.Task.WaitAsync(token);
                progress.Report(new ApplicationStatus { Status = Says });
                var gate = ItemUtility.GetPauseGate(Parent)!;
                gate.RequestPause(Kind);
                Asked.TrySetResult();
                await gate.WaitWhilePausedAsync(token);
            }

            public override object Clone() => new AsksDuringTheSolveItem(this);
        }

        private static JsonElement ParallelBody(HeadlessSequencerFactory factory, bool asksAgain) {
            var root = new SequentialContainer { Name = "resume-test root" };
            var dso = DsoTarget();
            var both = new ParallelContainer { Name = "side by side" };
            var prompted = new SequentialContainer { Name = "prompted" };
            prompted.Items.Add(new WaitForUser { Text = "Switch to the Ha filter" });
            prompted.Items.Add(new Annotation { Name = "after the prompt" });
            both.Items.Add(prompted);
            if (asksAgain) both.Items.Add(new AsksDuringTheSolveItem());
            dso.Items.Add(both);
            root.Items.Add(dso);
            using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
            return doc.RootElement.Clone();
        }

        private static async Task<SequenceRunStateDto> WaitForStateAsync(SequencerService svc, Guid id, SequenceRunState state) {
            SequenceRunStateDto? s = null;
            for (var i = 0; i < 250 && s?.State != state; i++) {
                await Task.Delay(20);
                s = await svc.GetRunStateAsync(id, CancellationToken.None);
            }
            Assert.That(s?.State, Is.EqualTo(state));
            return s!;
        }

        /// <summary>The run is past its first prompt and Resume re-centres; the parallel step now needs the user.
        /// The plate solve ends when the test sets the returned source.</summary>
        private static async Task<(SequencerService Svc, TaskCompletionSource<PlateSolveResult> Solve)> AskDuringTheSolveAsync(
                Guid id, PauseKind kind, UnattendedShutdownService? shutdown = null) {
            AsksDuringTheSolveItem.Solving = new(TaskCreationOptions.RunContinuationsAsynchronously);
            AsksDuringTheSolveItem.Asked = new(TaskCreationOptions.RunContinuationsAsynchronously);
            AsksDuringTheSolveItem.Kind = kind;
            var hold = new TaskCompletionSource<PlateSolveResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            var (svc, _, _) = BuildService(id, _ => {
                AsksDuringTheSolveItem.Solving.TrySetResult();
                return hold.Task;
            }, bodyBuilder: f => ParallelBody(f, asksAgain: true), shutdown: shutdown);
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);
            await AsksDuringTheSolveItem.Asked.Task.WaitAsync(TimeSpan.FromSeconds(5));
            return (svc, hold);
        }

        [TestCase(PauseKind.AwaitingUser, true)]
        [TestCase(PauseKind.Prompt, false)]
        public async Task A_parallel_failure_during_the_re_centre_holds_the_run(PauseKind kind, bool startsTheClock) {
            // The re-centre's end opened the gate over it: the run went on past the failure with nobody told.
            using var shutdown = new UnattendedShutdownService();
            var id = Guid.NewGuid();
            var (svc, solve) = await AskDuringTheSolveAsync(id, kind, shutdown);
            solve.SetResult(new PlateSolveResult { Success = true });

            var held = await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);
            Assert.That(held.CurrentInstructionDescription, Is.EqualTo(AsksDuringTheSolveItem.Says), "the step's own words stay");
            Assert.That(shutdown.IsCountingDown, Is.EqualTo(startsTheClock), "only a failure starts the unattended clock");

            await svc.ResumeAsync(id, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed), "the next Resume goes on");
        }

        [Test]
        public async Task A_second_tap_settles_that_failure() {
            var id = Guid.NewGuid();
            var (svc, solve) = await AskDuringTheSolveAsync(id, PauseKind.AwaitingUser);

            await svc.ResumeAsync(id, null, null, CancellationToken.None); // the last tap wins, as over a Pause
            solve.SetResult(new PlateSolveResult { Success = true });

            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
        }

        [Test]
        public async Task A_re_centre_after_a_prompt_does_not_ask_again() {
            var id = Guid.NewGuid();
            var (svc, centering, _) = BuildService(id, bodyBuilder: f => ParallelBody(f, asksAgain: false));
            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);

            await svc.ResumeAsync(id, null, null, CancellationToken.None);

            Assert.That((await WaitForTerminalAsync(svc, id))!.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(centering.Invocations, Has.Count.EqualTo(1), "precondition: it re-centred");
        }

        /// <summary>Minimal store: serves the body; live-edit persistence unused here.</summary>
        private sealed class FakeStore : ISequenceService {
            private readonly Guid _id;
            private readonly JsonElement _body;
            public FakeStore(Guid id, JsonElement body) { _id = id; _body = body; }
            public Task<SequenceDto?> GetAsync(Guid id, CancellationToken ct) =>
                Task.FromResult<SequenceDto?>(id == _id
                    ? new SequenceDto(id, "Test", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, _body, null)
                    : null);
            public Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceUpdateResult> UpdateAsync(Guid id, SequenceUpdateRequestDto request, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDeleteResult> DeleteAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceShareDto?> ShareExportAsync(Guid id, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto?> ReplaceRunBodyAsync(Guid id, JsonElement body, CancellationToken ct) => throw new NotSupportedException();
        }
    }
}
