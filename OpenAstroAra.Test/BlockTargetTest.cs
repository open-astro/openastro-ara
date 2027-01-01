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
using Newtonsoft.Json.Linq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Trigger.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2501 — a Deep Sky Object block without a target never sends the mount to RA 0h / Dec 0°, and a step with
    /// coordinates of its own keeps them. The plans go through the stored JSON, as on the rig.</summary>
    [TestFixture]
    public class BlockTargetTest {

        private const double M31Ra = 0.7123, M31Dec = 41.269, HelixRa = 22.494, HelixDec = -20.837;

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        private static InputCoordinates At(double raHours, double decDeg) =>
            new(new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(decDeg), Epoch.J2000));

        /// <summary>A rig that notes every place the mount is sent to.</summary>
        private sealed class Rig {
            public List<Coordinates> WentTo { get; } = [];
            public List<string> Failures { get; } = [];
            private readonly HeadlessSequencerFactory _factory;

            public Rig() {
                var mount = new Mock<ITelescopeMediator>();
                mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
                mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Callback<Coordinates, MoveAsker, CancellationToken>((c, _, _) => WentTo.Add(c)).ReturnsAsync(true);
                var centering = new Mock<ICenteringExecutor>();
                centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback<Coordinates, IProgress<ApplicationStatus>, CancellationToken>((c, _, _) => WentTo.Add(c)).ReturnsAsync(CenteringResult.Ok);
                _factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: mount.Object, guider: new Mock<IGuiderRole>().Object,
                    profileService: new HeadlessProfileService(), centeringExecutor: centering.Object);
            }

            /// <summary>The plan as the rig loads it from its stored JSON.</summary>
            public SequenceRootContainer Load(params DeepSkyObjectContainer[] blocks) => Load(json => json, blocks);

            public SequenceRootContainer Load(Func<string, string> stored, params DeepSkyObjectContainer[] blocks) {
                var root = new SequenceRootContainer { Name = "Night" };
                foreach (var block in blocks) {
                    root.Items.Add(block);
                }
                var json = new SequenceJsonConverter(_factory);
                var loaded = (SequenceRootContainer)json.Deserialize(stored(json.Serialize(root)))!;
                loaded.FailureEvent += (_, e) => {
                    if (!Failures.Contains(e.Exception.Message)) { // the engine tells one failure more than once
                        Failures.Add(e.Exception.Message);
                    }
                    return Task.CompletedTask;
                };
                return loaded;
            }
        }

        private static ISequenceItem GoTo(string kind, InputCoordinates? own, bool inherited) => kind == "slew"
            ? new SlewScopeToRaDec(Mock.Of<ITelescopeMediator>(m => m.GetInfo() == new TelescopeInfo()), Mock.Of<IGuiderRole>()) { Coordinates = own ?? new(), Inherited = inherited }
            : new CenterAndRotate() { Coordinates = own ?? new(), Inherited = inherited };

        private static DeepSkyObjectContainer Block(string name, InputCoordinates? target, params ISequenceItem[] steps) {
            var block = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = name };
            foreach (var step in steps) {
                block.Items.Add(step); // not Add: the step must reach the JSON as the app wrote it
            }
            if (target is not null) {
                block.Target.InputCoordinates = target;
            }
            return block;
        }

        private static SequentialContainer Set(params ISequenceItem[] steps) {
            var set = new SequentialContainer { Name = "Set" };
            foreach (var step in steps) {
                set.Items.Add(step);
            }
            return set;
        }

        private static void AssertWentTo(Rig rig, params (double Ra, double Dec)[] places) {
            Assert.That(rig.WentTo.Select(c => (Math.Round(c.RA, 3), Math.Round(c.Dec, 3))),
                Is.EqualTo(places.Select(p => (Math.Round(p.Ra, 3), Math.Round(p.Dec, 3)))));
        }

        [TestCase("slew", false)]
        [TestCase("slew", true)]
        [TestCase("center", false)]
        [TestCase("center", true)]
        public async Task A_block_without_a_target_sends_no_move_and_the_plan_goes_on(string kind, bool inherited) {
            var rig = new Rig();
            var plan = rig.Load(
                Block("New block", null, GoTo(kind, null, inherited)),
                Block("M31", At(M31Ra, M31Dec), GoTo(kind, null, inherited)));

            await plan.Run(NoProgress, CancellationToken.None);

            AssertWentTo(rig, (M31Ra, M31Dec));
            Assert.That(rig.Failures, Has.Count.EqualTo(1));
            Assert.That(rig.Failures[0], Does.Contain("New block").And.Contain("no target"));
        }

        // The second set would image on, wherever the mount points: its own go-to stands for its lights.
        [Test]
        public async Task A_block_without_a_target_runs_no_other_set(
                [Values(InstructionErrorBehavior.ContinueOnError, InstructionErrorBehavior.SkipInstructionSetOnError)] InstructionErrorBehavior onError,
                [Values] bool withHorizon) {
            var rig = new Rig();
            var goTo = GoTo("slew", null, inherited: true);
            goTo.ErrorBehavior = onError;
            var first = Set(goTo);
            if (withHorizon) {
                var horizon = new AboveHorizonCondition(new HeadlessProfileService());
                horizon.Data.Offset = -90;
                first.Conditions.Add(horizon);
            }
            var plan = rig.Load(
                Block("New block", null, first, Set(GoTo("slew", At(HelixRa, HelixDec), inherited: false))),
                Block("M31", At(M31Ra, M31Dec), GoTo("slew", null, inherited: true)));

            await plan.Run(NoProgress, CancellationToken.None);

            AssertWentTo(rig, (M31Ra, M31Dec));
            Assert.That(rig.Failures.Single(), Does.Contain("New block"));
        }

        private sealed class Mark(List<string> ran) : SequenceItem {
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                ran.Add("ran");
                return Task.CompletedTask;
            }
            public override object Clone() => new Mark(ran);
        }

        // Each set between the step and the block has to end too, or it starts its next step: a race, so many tries.
        [Test]
        public async Task A_block_without_a_target_starts_no_later_step_of_the_sets_around_the_go_to(
                [Values(InstructionErrorBehavior.ContinueOnError, InstructionErrorBehavior.SkipInstructionSetOnError)] InstructionErrorBehavior onError,
                [Values] bool deeper) {
            var ran = new List<string>();
            for (var i = 0; i < 50; i++) {
                var goTo = GoTo("slew", null, inherited: true);
                goTo.ErrorBehavior = onError;
                SequentialContainer around = new() { Name = "Set" };
                around.Add(goTo);
                around.Add(new Mark(ran));
                for (var outer = deeper ? 2 : 0; outer > 0; outer--) {
                    var inner = around;
                    around = new() { Name = "Set" };
                    around.Add(inner);
                    around.Add(new Mark(ran));
                }
                var block = Block("New block", null);
                block.Add(around);
                block.Add(new Mark(ran));
                var plan = new SequenceRootContainer { Name = "Night" };
                plan.Add(block);
                await plan.Run(NoProgress, CancellationToken.None);
            }

            Assert.That(ran, Is.Empty);
        }

        // A move to no target: the plan goes back to the target of the block, as when it has no go-to.
        [Test]
        public async Task After_a_move_to_no_target_a_resume_goes_to_the_target_of_the_block() {
            var panel = ToThePanel();
            var block = Block("M31", At(M31Ra, M31Dec), GoTo("slew", null, inherited: true), panel);
            block.Status = SequenceEntityStatus.RUNNING;
            await NestedBlocks.RanAsync(block.Items[0], panel);

            Assert.That(ItemUtility.BlockTargetCoordinates(block)?.RA, Is.EqualTo(M31Ra).Within(1e-3));
        }

        // The mount did not move, so a flip in the block around it does not have to take the place where the mount points.
        [Test]
        public async Task A_go_to_that_failed_without_a_target_leaves_the_mount_on_the_target_of_the_block_around_it() {
            var goTo = GoTo("slew", null, inherited: true);
            var inner = Block("New block", null);
            inner.Add(goTo);
            var outer = Block("M31", At(M31Ra, M31Dec));
            outer.Add(inner);
            await NestedBlocks.RanAsync(inner);
            Assert.That(goTo.Status, Is.EqualTo(SequenceEntityStatus.FAILED));

            Assert.That(ItemUtility.RetrieveTargetCoordinates(outer)?.RA, Is.EqualTo(M31Ra).Within(1e-3));
        }

        // The app writes a copy of the target into the step ("Go to M31 instead"), and the plan has an $id on each object.
        // NINA writes Items before Target.
        [Test]
        public async Task A_step_with_a_copy_of_the_blocks_target_loads_in_a_plan_with_ids([Values] bool itemsFirst) {
            var rig = new Rig();
            var plan = rig.Load(json => {
                var root = JObject.Parse(json);
                var block = (JObject)root.SelectToken("Items.$values[0]")!;
                var place = (JObject)block.SelectToken("Target.InputCoordinates")!.DeepClone();
                Assert.That(place.Remove("$id"), Is.True, "precondition: the target has an $id");
                block.SelectToken("Items.$values[0]")!["Coordinates"] = place;
                var late = block.Property(itemsFirst ? "Target" : "Items", StringComparison.Ordinal)!;
                late.Remove();
                block.Add(late);
                return root.ToString();
            }, Block("M31", At(M31Ra, M31Dec), GoTo("slew", At(HelixRa, HelixDec), inherited: true)));

            await plan.Run(NoProgress, CancellationToken.None);

            Assert.That(rig.Failures, Is.Empty);
            AssertWentTo(rig, (M31Ra, M31Dec));
        }

        // An older plan has no Target at all, and the app writes this one in a new block (instruction_catalog.dart).
        [TestCase(null)]
        [TestCase("null")]
        [TestCase("{'$type':'OpenAstroAra.Astrometry.InputTarget, OpenAstroAra.Astrometry','Expanded':true,'TargetName':'','PositionAngle':0.0,'InputCoordinates':"
            + "{'$type':'OpenAstroAra.Astrometry.InputCoordinates, OpenAstroAra.Astrometry','RAHours':0,'RAMinutes':0,'RASeconds':0.0,'NegativeDec':false,'DecDegrees':0,'DecMinutes':0,'DecSeconds':0.0}}")]
        public async Task A_stored_block_that_never_had_a_target_sends_no_move(string? target) {
            var rig = new Rig();
            var plan = rig.Load(json => {
                var root = JObject.Parse(json);
                var block = (JObject)root.SelectToken("Items.$values[0]")!;
                block.Remove("Target");
                if (target is not null) {
                    block["Target"] = JToken.Parse(target);
                }
                return root.ToString();
            }, Block("Old block", null, GoTo("slew", null, inherited: false)));

            await plan.Run(NoProgress, CancellationToken.None);

            AssertWentTo(rig);
            Assert.That(rig.Failures.Single(), Does.Contain("Old block"));
        }

        [Test]
        public async Task The_failure_names_a_target_that_has_a_name_and_no_coordinates() {
            var rig = new Rig();
            var block = Block("Deep Sky Object", null, GoTo("slew", null, inherited: false));
            block.Target.TargetName = "M 31";

            await rig.Load(block).Run(NoProgress, CancellationToken.None);

            Assert.That(rig.Failures.Single(), Does.Contain("\"M 31\""));
        }

        [TestCase("slew")]
        [TestCase("center")]
        public async Task A_step_with_its_own_coordinates_keeps_them(string kind) {
            var rig = new Rig();
            var plan = rig.Load(
                Block("New block", null, GoTo(kind, At(HelixRa, HelixDec), inherited: false)),
                Block("M31", At(M31Ra, M31Dec), Set(GoTo(kind, At(HelixRa, HelixDec), inherited: false))));

            await plan.Run(NoProgress, CancellationToken.None);

            AssertWentTo(rig, (HelixRa, HelixDec), (HelixRa, HelixDec));
        }

        [TestCase("slew")]
        [TestCase("center")]
        public async Task A_step_that_takes_the_blocks_target_follows_it_when_it_was_changed(string kind) {
            var rig = new Rig();
            // Inside another set: the step is attached to that set before the block around it is known.
            var plan = rig.Load(
                Block("M31", At(M31Ra, M31Dec), Set(GoTo(kind, At(HelixRa, HelixDec), inherited: true))),
                Block("New block", null, Set(GoTo(kind, At(HelixRa, HelixDec), inherited: true))));

            await plan.Run(NoProgress, CancellationToken.None);

            AssertWentTo(rig, (M31Ra, M31Dec));
            Assert.That(rig.Failures, Has.Count.EqualTo(1), "a block whose target is gone does not go to the copy on the step");
        }

        [Test]
        public void A_block_without_a_target_gives_a_resume_and_a_dither_no_place_to_center() {
            var rig = new Rig();
            var plan = rig.Load(Block("New block", null, GoTo("slew", null, inherited: false)));
            var block = (ISequenceContainer)plan.Items[0];

            Assert.That(ItemUtility.BlockTargetCoordinates(block), Is.Null);
            Assert.That(ItemUtility.RetrieveContextCoordinates(block), Is.Null);
        }

        // The copies are what the step and the condition held in the block they were in before.
        [Test]
        public async Task Old_copies_in_a_block_without_a_target_name_no_place([Values("slew", "center")] string kind, [Values] bool ran) {
            var goTo = GoTo(kind, At(HelixRa, HelixDec), inherited: true);
            var block = Block("New block", null, goTo);
            var horizon = new AboveHorizonCondition(new HeadlessProfileService());
            horizon.Data.Coordinates = At(HelixRa, HelixDec);
            block.Add(horizon);
            goTo.AttachNewParent(block);
            if (ran) {
                block.Status = SequenceEntityStatus.RUNNING;
                await NestedBlocks.RanAsync(goTo);
            }

            Assert.That(ItemUtility.BlockTargetCoordinates(block), Is.Null, "Resume");
            Assert.That(ItemUtility.RetrieveTargetCoordinates(block), Is.Null, "a flip, a drift and a dither");
            Assert.That(ItemUtility.CarriesTarget(block), Is.True, "the step is still a go-to");
        }

        [Test]
        public void A_resume_centers_where_the_blocks_own_go_to_points() {
            var rig = new Rig();
            var plan = rig.Load(Block("M31", At(M31Ra, M31Dec), GoTo("slew", At(HelixRa, HelixDec), inherited: false)));

            Assert.That(ItemUtility.BlockTargetCoordinates((ISequenceContainer)plan.Items[0])?.RA, Is.EqualTo(HelixRa).Within(1e-3));
        }

        // The loop of the lights has the usual "while above the horizon", which holds the target of the block.
        [Test]
        public async Task Center_after_drift_stays_where_the_step_with_its_own_coordinates_went([Values] bool inALoop) {
            var goTo = GoTo("slew", At(HelixRa, HelixDec), inherited: false);
            var block = Block("M31", At(M31Ra, M31Dec), goTo);
            ISequenceContainer lights = block;
            if (inALoop) {
                var loop = new SequentialContainer { Name = "Lights" };
                block.Add(loop);
                loop.Add(new AboveHorizonCondition(new HeadlessProfileService()));
                lights = loop;
            }
            var light = new TakeExposure(new Mock<ICameraRole>().Object, new Mock<IImagingRole>().Object) { ImageType = "LIGHT" };
            lights.Add(light);
            await NestedBlocks.RanAsync(goTo);
            var frames = 0L;
            var solvedAt = At(HelixRa, HelixDec).Coordinates;
            var feed = new Mock<IFrameSolveFeed>();
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => solvedAt);
            feed.SetupGet(f => f.LatestLight).Returns(() => new SavedLight(Guid.NewGuid(), frames, DateTimeOffset.UtcNow));
            Coordinates? centeredOn = null;
            var centering = new Mock<ICenteringExecutor>();
            centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, IProgress<ApplicationStatus>, CancellationToken>((c, _, _) => centeredOn = c).ReturnsAsync(CenteringResult.Ok);
            var drift = new CenterAfterDriftTrigger(feed.Object, centering.Object);
            block.Add(drift);
            drift.SequenceBlockInitialize();

            async Task<bool> NextLightAsync() {
                frames++;
                drift.ShouldTrigger(light, light);
                for (var i = 0; i < 500 && drift.SolveInFlight; i++) {
                    await Task.Delay(5);
                }
                return drift.ShouldTrigger(null, light);
            }
            Assert.That(await NextLightAsync(), Is.False, "the mount is where the step sent it");
            solvedAt = At(HelixRa, HelixDec + 1).Coordinates;
            Assert.That(await NextLightAsync(), Is.True, "one degree off");
            await drift.Execute(lights, NoProgress, CancellationToken.None);

            Assert.That(centeredOn?.RA, Is.EqualTo(HelixRa).Within(1e-3));
        }

        [Test]
        public async Task Center_after_drift_measures_nothing_in_a_block_without_a_target() {
            var frame = new SavedLight(Guid.NewGuid(), 1, DateTimeOffset.UtcNow);
            var feed = new Mock<IFrameSolveFeed>();
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync(At(HelixRa, HelixDec).Coordinates);
            var drift = new CenterAfterDriftTrigger(feed.Object);
            var block = Block("New block", null);
            block.Add(drift);
            drift.SequenceBlockInitialize();
            feed.SetupGet(f => f.LatestLight).Returns(frame);
            var light = new TakeExposure(new Mock<ICameraRole>().Object, new Mock<IImagingRole>().Object) { ImageType = "LIGHT" };

            drift.ShouldTrigger(light, light);
            for (var i = 0; i < 500 && drift.SolveInFlight; i++) {
                await Task.Delay(5);
            }

            Assert.That(drift.ShouldTrigger(null, light), Is.False);
        }

        private static SlewScopeToAltAz ToThePanel() =>
            new(new HeadlessProfileService(), Mock.Of<ITelescopeMediator>(m => m.GetInfo() == new TelescopeInfo()), Mock.Of<IGuiderRole>());

        /// <summary>A Center After Drift on the plan itself, with the coordinates <paramref name="own"/>. The steps of
        /// <paramref name="block"/> have run, and its first light solves one degree off M 31. <paramref name="then"/> runs before
        /// the next light.</summary>
        private static async Task<(bool Due, Coordinates? CenteredOn)> DriftOnThePlan(SequentialContainer block, InputCoordinates? own, SlewScopeToAltAz? then = null) {
            var plan = new SequenceRootContainer { Name = "Night" };
            plan.Add(block);
            foreach (var step in block.Items) {
                step.AttachNewParent(block);
                await NestedBlocks.RanAsync(step);
            }
            var light = new TakeExposure(new Mock<ICameraRole>().Object, new Mock<IImagingRole>().Object) { ImageType = "LIGHT" };
            block.Add(light);
            var frames = 0L;
            var feed = new Mock<IFrameSolveFeed>();
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync(At(M31Ra, M31Dec + 1).Coordinates);
            feed.SetupGet(f => f.LatestLight).Returns(() => new SavedLight(Guid.NewGuid(), frames, DateTimeOffset.UtcNow));
            Coordinates? centeredOn = null;
            var centering = new Mock<ICenteringExecutor>();
            centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, IProgress<ApplicationStatus>, CancellationToken>((c, _, _) => centeredOn = c).ReturnsAsync(CenteringResult.Ok);
            var drift = new CenterAfterDriftTrigger(feed.Object, centering.Object);
            if (own is not null) {
                drift.Coordinates = own;
            }
            plan.Add(drift);
            plan.Status = SequenceEntityStatus.RUNNING;
            block.Status = SequenceEntityStatus.RUNNING;
            drift.SequenceBlockInitialize();
            frames++;
            drift.ShouldTrigger(light, light);
            for (var i = 0; i < 500 && drift.SolveInFlight; i++) {
                await Task.Delay(5);
            }
            if (then is not null) {
                block.Add(then);
                await NestedBlocks.RanAsync(then);
            }
            var due = drift.ShouldTrigger(null, light);
            if (due) {
                await drift.Run(block, NoProgress, CancellationToken.None);
            }
            return (due, centeredOn);
        }

        [Test]
        public async Task Center_after_drift_on_the_plan_centers_the_block_that_runs([Values] bool hasOldCoordinates) {
            var (due, centeredOn) = await DriftOnThePlan(
                Block("M31", At(M31Ra, M31Dec), GoTo("slew", null, inherited: true)), hasOldCoordinates ? At(HelixRa, HelixDec) : null);

            Assert.That(due, Is.True, "one degree off");
            Assert.That(centeredOn?.RA, Is.EqualTo(M31Ra).Within(1e-3));
        }

        [Test]
        public async Task A_drift_measured_before_a_move_to_no_target_centers_nothing_after_it() {
            var (due, centeredOn) = await DriftOnThePlan(Set(GoTo("slew", At(M31Ra, M31Dec), inherited: false)), null, then: ToThePanel());

            Assert.That((due, centeredOn), Is.EqualTo((false, (Coordinates?)null)));
        }

        [Test]
        public async Task Center_after_drift_uses_its_own_coordinates_in_a_plan_without_a_target([Values] bool afterAMoveToNoTarget) {
            var (due, centeredOn) = await DriftOnThePlan(afterAMoveToNoTarget ? Set(ToThePanel()) : Set(), At(HelixRa, HelixDec));

            Assert.That(due, Is.True);
            Assert.That(centeredOn?.RA, Is.EqualTo(HelixRa).Within(1e-3));
        }
    }
}
