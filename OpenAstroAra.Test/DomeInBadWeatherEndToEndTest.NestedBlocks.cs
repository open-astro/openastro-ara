#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.Trigger.Platesolving;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using static OpenAstroAra.Test.NestedBlocks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    // #2501 — a Deep Sky Object block inside another one. Where the mount belongs: the place the step of the running block sent it
    // to, else the target of the innermost running block that has one.
    public static class NestedBlocks {

        /// <summary>Where the plan waits.</summary>
        public enum Waits { BeforeTheInnerBlock, InTheInnerBlock, AfterTheInnerBlock }

        /// <summary>The inner block: with a target, without a target and with a go-to that fails, or without a target and with
        /// coordinates on its go-to.</summary>
        public enum Inner { OwnTarget, NoTarget, TypedCoordinates }

        public const double OuterRa = 83.8, InnerRa = 10.7, TypedRa = 337.4;

        public static ITelescopeMediator Mount(Action<Coordinates> moved) {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback((Coordinates place, MoveAsker _, CancellationToken _) => moved(place)).ReturnsAsync(true);
            return mount.Object;
        }

        internal static InputCoordinates At(double ra) => new(new Coordinates(Angle.ByDegree(ra), Angle.ByDegree(41.3), Epoch.J2000));

        public static DeepSkyObjectContainer Block(double? ra, params ISequenceItem[] steps) {
            var block = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "Block" };
            if (ra is { } degrees) {
                block.Target.InputCoordinates = At(degrees);
            }
            foreach (var step in steps) {
                block.Add(step);
            }
            return block;
        }

        /// <summary>The steps ran, one after the other: only a step that started can have moved the mount.</summary>
        public static async Task RanAsync(params ISequenceItem[] steps) {
            foreach (var step in steps) {
                await step.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
            }
        }

        /// <summary>The plan, with <paramref name="wait"/> where it waits, and the number of its first step.</summary>
        public static (DeepSkyObjectContainer Plan, int WaitsAt) Plan(Waits at, Inner inner, ITelescopeMediator mount, params ISequenceItem[] wait) {
            SlewScopeToRaDec GoTo() => new(mount, Mock.Of<IGuiderRole>()) { Inherited = true };
            var goTo = GoTo();
            if (inner == Inner.TypedCoordinates) {
                (goTo.Inherited, goTo.Coordinates) = (false, At(TypedRa));
            }
            double? target = inner == Inner.OwnTarget ? InnerRa : null;
            return (at, inner) switch {
                (Waits.BeforeTheInnerBlock, _) => (Block(OuterRa, [.. wait, new DomeInBadWeatherEndToEndTest.Light(), Block(target, goTo, new DomeInBadWeatherEndToEndTest.Light())]), 0),
                (Waits.InTheInnerBlock, Inner.NoTarget) => (Block(OuterRa, GoTo(), Block(target, [.. wait, goTo]), new DomeInBadWeatherEndToEndTest.Light()), 1),
                (Waits.InTheInnerBlock, _) => (Block(OuterRa, GoTo(), Block(target, [goTo, .. wait, new DomeInBadWeatherEndToEndTest.Light()]), new DomeInBadWeatherEndToEndTest.Light()), 2),
                _ => (Block(OuterRa, [GoTo(), Block(target, goTo, new DomeInBadWeatherEndToEndTest.Light()), .. wait, new DomeInBadWeatherEndToEndTest.Light()]), 3),
            };
        }

        public static void IsWhereTheMountBelongs(Coordinates? place, Waits at, Inner inner) =>
            Assert.That(place?.RADegrees, Is.EqualTo((at, inner) switch {
                (Waits.InTheInnerBlock, Inner.OwnTarget) => InnerRa,
                (Waits.InTheInnerBlock, Inner.TypedCoordinates) => TypedRa,
                _ => OuterRa,
            }).Within(1e-6));
    }

    /// <summary>The two steps of the plan itself that re-center: Center After Drift, and a Dither that starts guiding again.</summary>
    [TestFixture]
    public class NestedBlocksTest {

        /// <summary>A light that notes where it was taken, and lasts until <paramref name="until"/>.</summary>
        private sealed class WatchedLight(Action taken, Func<bool> until) : DomeInBadWeatherEndToEndTest.Light {
            public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                while (!until()) {
                    await Task.Delay(5, token);
                }
                taken();
            }
        }

        private static SequenceRootContainer Night(params DeepSkyObjectContainer[] blocks) {
            var root = new SequenceRootContainer { Name = "Night" };
            foreach (var block in blocks) {
                root.Add(block);
            }
            return root;
        }

        /// <summary>A mount, and a Center After Drift that solves each light where the mount took it, <paramref name="off"/> degrees away. A
        /// <paramref name="slow"/> solve ends when the light after its own is taken, else before it starts.</summary>
        private sealed class Sky(double off = 0, bool slow = false, bool solves = true) {
            private Coordinates _mountAt = new(Angle.ByDegree(OuterRa), Angle.ByDegree(41.3), Epoch.J2000);
            private Coordinates? _taken;
            private long _frames, _solving;
            private bool _over;
            private CenterAfterDriftTrigger _drift = null!;
            public List<double> Recentered { get; } = [];
            public List<(string Block, double Ra)> Lights { get; } = [];
            public ITelescopeMediator Mount => NestedBlocks.Mount(place => _mountAt = place);

            public async Task RunAsync(ISequenceContainer withTheTrigger, SequenceRootContainer root) {
                var feed = new Mock<IFrameSolveFeed>();
                feed.SetupGet(f => f.LatestLight).Returns(() => _frames == 0 ? null : new SavedLight(Guid.NewGuid(), _frames, DateTimeOffset.UtcNow));
                feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).Returns(async () => {
                    var (place, number) = (_taken!, _frames);
                    Volatile.Write(ref _solving, number);
                    while (slow && !Volatile.Read(ref _over) && Volatile.Read(ref _frames) == number) {
                        await Task.Delay(1);
                    }
                    return solves ? new Coordinates(place.RA, place.Dec + off, Epoch.J2000, Coordinates.RAType.Hours) : null;
                });
                var centering = new Mock<ICenteringExecutor>();
                centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync((Coordinates place, IProgress<ApplicationStatus> _, CancellationToken _) => {
                        Recentered.Add(Math.Round(place.RADegrees, 3));
                        _mountAt = place;
                        return CenteringResult.Ok;
                    });
                _drift = new CenterAfterDriftTrigger(feed.Object, centering.Object) { AfterExposures = 1, DistanceArcMinutes = 5 };
                ((SequenceContainer)withTheTrigger).Add(_drift);
                try {
                    await root.Run(new Progress<ApplicationStatus>(), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(30));
                } finally {
                    Volatile.Write(ref _over, true);
                }
            }

            public SlewScopeToRaDec GoTo() => new(Mount, Mock.Of<IGuiderRole>()) { Inherited = true };

            public ISequenceItem[] FourLights(string block) => LightsIn(block, 4);

            public ISequenceItem[] LightsIn(string block, int count) => [.. Enumerable.Range(0, count).Select(_ => new WatchedLight(() => {
                Lights.Add((block, Math.Round(_mountAt.RADegrees, 3)));
                _taken = _mountAt;
                Interlocked.Increment(ref _frames);
            }, () => !_drift.SolveInFlight || (slow && Volatile.Read(ref _solving) == _frames)))];

            public double[] LightsOf(string block) => [.. Lights.Where(l => l.Block == block).Select(l => l.Ra)];
        }

        [Test]
        public async Task Center_After_Drift_centers_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            var sky = new Sky(off: 1);
            var (plan, _) = Plan(at, inner, sky.Mount, sky.FourLights("here"));

            // The lights of the block before show that lights solve: until then the trigger does not know where the mount is.
            var night = Night(Block(OuterRa, [sky.GoTo(), .. sky.LightsIn("before", 3)]), plan);

            await sky.RunAsync(night, night);

            Assert.That(sky.Recentered, Is.Not.Empty);
            Assert.That(sky.LightsOf("here"), Has.Length.EqualTo(4));
            foreach (var ra in sky.LightsOf("here")) {
                IsWhereTheMountBelongs(new Coordinates(Angle.ByDegree(ra), Angle.Zero, Epoch.J2000), at, inner);
            }
        }

        // Until the last light of the inner block the mount was on its place, and no go-to stands before the lights of the outer block.
        [Test]
        public async Task Center_After_Drift_takes_all_lights_after_an_inner_block_on_the_outer_target([Values] Inner inner, [Values] bool slow) {
            var sky = new Sky(slow: slow);
            var goTo = sky.GoTo();
            var innerBlock = Plan(Waits.InTheInnerBlock, inner, sky.Mount, sky.FourLights("inner")).Plan.Items[1];
            var outer = Block(OuterRa, [goTo, innerBlock, .. sky.FourLights("outer")]);

            await sky.RunAsync(outer, Night(outer));

            var there = inner == Inner.OwnTarget ? InnerRa : TypedRa;
            Assert.That(sky.LightsOf("outer"), Is.EqualTo(new[] { OuterRa, OuterRa, OuterRa, OuterRa }));
            if (inner == Inner.NoTarget) {
                Assert.That(sky.Recentered, Is.Empty);
                return;
            }
            Assert.That(sky.LightsOf("inner"), Is.EqualTo(new[] { there, there, there, there }));
            Assert.That(sky.Recentered, Is.EqualTo(new[] { OuterRa }), "one time, and not before each light");
        }

        [Test]
        public async Task Center_After_Drift_also_brings_back_the_lights_after_an_inner_block_that_it_centered_itself() {
            var sky = new Sky();
            var outer = Block(OuterRa, [sky.GoTo(), .. sky.FourLights("before"),
                Block(InnerRa, sky.FourLights("inner")), .. sky.FourLights("outer")]);

            await sky.RunAsync(outer, Night(outer));

            Assert.That(sky.LightsOf("inner"), Is.EqualTo(new[] { InnerRa, InnerRa, InnerRa, InnerRa }));
            Assert.That(sky.LightsOf("outer"), Is.EqualTo(new[] { OuterRa, OuterRa, OuterRa, OuterRa }));
        }

        private static DeepSkyObjectContainer Repeat(int times, DeepSkyObjectContainer block) {
            block.Add(new LoopCondition { Iterations = times });
            return block;
        }

        // The go-to of each round comes right before the last light of that round, and no solve sees that light.
        [Test]
        public async Task Center_After_Drift_brings_back_the_lights_after_an_inner_block_that_repeats_one_light([Values(2, 3)] int times) {
            var sky = new Sky();
            var outer = Block(OuterRa, [sky.GoTo(), Repeat(times, Block(InnerRa, [sky.GoTo(), .. sky.LightsIn("inner", 1)])), .. sky.FourLights("outer")]);

            await sky.RunAsync(outer, Night(outer));

            Assert.That(sky.LightsOf("outer"), Is.EqualTo(new[] { OuterRa, OuterRa, OuterRa, OuterRa }));
        }

        [Test]
        public async Task Center_After_Drift_brings_back_the_lights_after_an_inner_block_with_one_light_and_no_go_to([Values] bool goToBefore) {
            var sky = new Sky();
            ISequenceItem[] goTo = goToBefore ? [sky.GoTo()] : [];
            var outer = Block(OuterRa, [.. goTo, .. sky.FourLights("before"), Block(InnerRa, sky.LightsIn("inner", 1)), .. sky.FourLights("outer")]);

            await sky.RunAsync(outer, Night(outer));

            Assert.That(sky.LightsOf("inner"), Is.EqualTo(new[] { InnerRa }));
            Assert.That(sky.LightsOf("outer"), Is.EqualTo(new[] { OuterRa, OuterRa, OuterRa, OuterRa }));
        }

        [Test]
        public async Task Center_After_Drift_brings_back_the_lights_after_an_inner_block_that_only_moved_the_mount() {
            var sky = new Sky();
            var outer = Block(OuterRa, [sky.GoTo(), .. sky.FourLights("before"), Block(InnerRa, sky.GoTo()), .. sky.FourLights("outer")]);

            await sky.RunAsync(outer, Night(outer));

            Assert.That(sky.LightsOf("outer"), Is.EqualTo(new[] { OuterRa, OuterRa, OuterRa, OuterRa }));
        }

        [Test]
        public async Task Center_After_Drift_moves_nothing_while_no_light_solves() {
            var sky = new Sky(solves: false);
            var outer = Block(OuterRa, [sky.GoTo(), Block(InnerRa, [sky.GoTo(), .. sky.FourLights("inner")]), .. sky.FourLights("outer")]);

            await sky.RunAsync(outer, Night(outer));

            Assert.That(sky.Lights, Has.Count.EqualTo(8));
            Assert.That(sky.Recentered, Is.Empty);
        }

        [Test]
        public async Task Center_After_Drift_brings_back_the_first_lights_of_its_block_in_the_next_round() {
            var sky = new Sky();
            var withTheTrigger = Block(OuterRa, [.. sky.FourLights("outer"), Block(InnerRa, [sky.GoTo(), .. sky.LightsIn("inner", 1)])]);

            await sky.RunAsync(withTheTrigger, Night(Repeat(2, Block(null, withTheTrigger))));

            Assert.That(sky.LightsOf("outer"), Is.EqualTo(Enumerable.Repeat(OuterRa, 8)));
        }

        private static SequentialContainer Set(params ISequenceItem[] steps) {
            var set = new SequentialContainer();
            foreach (var step in steps) {
                set.Add(step);
            }
            return set;
        }

        // In each round after the first one the mount is still where the go-to of the round before sent it, so there is nothing to do.
        [TestCase("the block repeats, go-to in a set, after a typed go-to")]
        [TestCase("the block repeats, go-to in a set")]
        [TestCase("the block around it repeats, the trigger on the block")]
        [TestCase("the block around it repeats, the trigger on that one")]
        [TestCase("the block around it repeats, typed coordinates")]
        public async Task Center_After_Drift_leaves_the_mount_for_lights_before_the_go_to_of_the_next_round(string plan) {
            var sky = new Sky();
            var typed = sky.GoTo();
            (typed.Inherited, typed.Coordinates) = (false, At(OuterRa));
            var goTo = sky.GoTo();
            if (plan.EndsWith("typed coordinates", StringComparison.Ordinal)) {
                (goTo.Inherited, goTo.Coordinates) = (false, At(TypedRa));
            }
            DeepSkyObjectContainer InASet() => Repeat(3, Block(InnerRa, Set([.. sky.LightsIn("before", 3), goTo]), sky.LightsIn("after", 1)[0]));
            DeepSkyObjectContainer Direct() => Block(InnerRa, [.. sky.LightsIn("before", 1), goTo, .. sky.LightsIn("after", 2)]);
            DeepSkyObjectContainer inner;
            SequenceRootContainer night;
            if (plan.StartsWith("the block repeats", StringComparison.Ordinal)) {
                inner = InASet();
                night = plan.EndsWith("typed go-to", StringComparison.Ordinal) ? Night() : Night(Block(OuterRa, sky.GoTo(), inner));
                if (inner.Parent is null) {
                    night.Add(typed);
                    night.Add(inner);
                }
            } else {
                inner = Direct();
                night = Night(Repeat(3, Block(OuterRa, inner)));
            }

            await sky.RunAsync(plan.EndsWith("on that one", StringComparison.Ordinal) ? inner.Parent! : inner, night);

            Assert.That(sky.LightsOf("before"), Is.Not.Empty);
            Assert.That(sky.Recentered, Is.Empty);
        }

        [Test]
        public async Task Center_After_Drift_keeps_the_block_on_its_target_when_a_round_ends_before_its_go_to([Values(1, 2, 3)] int cutRound) {
            var sky = new Sky();
            var round = 0;
            SequentialContainer set = null!;
            set = Set(new WatchedLight(() => {
                if (++round == cutRound) {
                    _ = set.Interrupt();
                }
            }, () => true), sky.GoTo());
            var night = Night(Block(OuterRa, [sky.GoTo(), .. sky.LightsIn("before", 3)]), Repeat(3, Block(InnerRa, [set, .. sky.LightsIn("after", 2)])));

            await sky.RunAsync(night, night);

            Assert.That(sky.LightsOf("after"), Is.EqualTo(Enumerable.Repeat(InnerRa, 6)));
        }

        [Test]
        public async Task Center_After_Drift_does_not_look_at_a_disabled_go_to_in_a_parallel_block() {
            var sky = new Sky();
            var off = sky.GoTo();
            (off.Inherited, off.Coordinates, off.Status) = (false, At(TypedRa), SequenceEntityStatus.DISABLED);
            var together = new ParallelContainer();
            together.Add(off);
            var block = Block(OuterRa, [sky.GoTo(), .. sky.FourLights("before"), together, .. sky.FourLights("after")]);

            await sky.RunAsync(block, Night(block));

            Assert.That(sky.Recentered, Is.Empty);
        }

        // In the second and third round the set does not run: its condition was true in the first round only, as with a time that has passed.
        [Test]
        public async Task Center_After_Drift_leaves_the_mount_when_the_go_to_of_a_set_is_skipped_in_this_round() {
            var sky = new Sky();
            var typed = sky.GoTo();
            (typed.Inherited, typed.Coordinates) = (false, At(InnerRa));
            var set = Set([.. sky.LightsIn("set", 1), typed, .. sky.LightsIn("set", 1)]);
            set.Add(new PlaceOfTheMountTest.BlockStart(null, 1));
            set.Add(new LoopCondition { Iterations = 1 });
            var block = Repeat(3, Block(OuterRa, [sky.GoTo(), .. sky.LightsIn("before", 2), set, .. sky.LightsIn("after", 2)]));

            await sky.RunAsync(block, Night(block));

            Assert.That(sky.LightsOf("after"), Is.EqualTo(new[] { InnerRa, InnerRa, OuterRa, OuterRa, OuterRa, OuterRa }));
            Assert.That(sky.Recentered, Is.Empty);
        }

        // Each block takes two lights before a block inside it, so the trigger knows where the mount is and that lights solve: then no light is
        // on a wrong place. Lights marked "later" stand before the go-to of their block: they are on its place from the second round on.
        [Test]
        [SuppressMessage("Security", "CA5394:Do not use insecure randomness", Justification = "A fixed seed builds the same plans each time.")]
        public async Task Center_After_Drift_takes_each_light_of_any_nested_plan_where_it_belongs([Range(1, 40)] int seed) {
            var random = new Random(seed);
            var sky = new Sky();
            DeepSkyObjectContainer Any(int depth, double outerPlace) {
                double? target = depth == 0 || random.Next(3) > 0 ? random.Next(1, 360) : null;
                var place = target ?? outerPlace;
                List<ISequenceItem> steps = [];
                ISequenceItem[] Later(int count) => sky.LightsIn(place.ToString(CultureInfo.InvariantCulture) + " later", count);
                var typed = depth == 2 && random.Next(3) == 0;
                if (depth == 0 || typed || (target is not null && random.Next(2) == 0)) {
                    var goTo = sky.GoTo();
                    if (typed) {
                        place = random.Next(1, 360);
                        (goTo.Inherited, goTo.Coordinates) = (false, At(place));
                    }
                    steps.AddRange(depth == 2 && random.Next(2) == 0 ? [Set([.. Later(random.Next(1, 4)), goTo])] : [goTo]);
                }
                ISequenceItem[] Here(int count, double where) => sky.LightsIn(where.ToString(CultureInfo.InvariantCulture), count);
                steps.AddRange(Here(depth == 2 ? random.Next(1, 4) : 2, place));
                for (var blocks = depth == 2 ? 0 : random.Next(1, 3); blocks > 0; blocks--) {
                    steps.Add(Any(depth + 1, place));
                    steps.AddRange(Here(random.Next(1, 4), place));
                }
                return Repeat(random.Next(1, 4), Block(target, [.. steps]));
            }
            var plan = Any(0, 0);

            await sky.RunAsync(plan, Night(plan));

            Assert.That(sky.Lights.Where((light, i) => {
                var ra = light.Ra.ToString(CultureInfo.InvariantCulture);
                return light.Block.EndsWith(" later", StringComparison.Ordinal)
                    ? light.Block == sky.Lights[i - 1].Block + " later" && light.Block != ra + " later"
                    : light.Block != ra;
            }), Is.Empty);
        }

        [Test]
        public async Task Center_After_Drift_on_the_plan_does_nothing_between_targets_that_have_a_go_to([Values] bool inParallel, [Values] bool slow) {
            var sky = new Sky(slow: slow);
            DeepSkyObjectContainer Target(double ra) {
                ISequenceItem goTo = sky.GoTo();
                if (inParallel) {
                    var together = new ParallelContainer();
                    together.Add(goTo);
                    goTo = together;
                }
                return Block(ra, [goTo, .. sky.FourLights("any")]);
            }
            var night = Night(Target(OuterRa), Target(InnerRa), Target(TypedRa));

            await sky.RunAsync(night, night);

            Assert.That(sky.Lights, Has.Count.EqualTo(12));
            Assert.That(sky.Recentered, Is.Empty);
        }

        [Test]
        public async Task A_re_center_before_guiding_starts_again_goes_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            var guider = new Mock<IGuiderRole>();
            guider.Setup(g => g.GetReading()).Returns(new GuiderReading(true, DateTimeOffset.UtcNow.AddMinutes(-20)));
            guider.SetupSequence(g => g.DitherAsync(It.IsAny<CancellationToken>()))
                .ThrowsAsync(new EquipmentRefusedException(EquipmentRefusalCause.NotGuiding, "the guider is not guiding")).ReturnsAsync(new DitherResult(null));
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(() => GuiderMocks.Start(false));
            Coordinates? centeredOn = null;
            var recenter = new Mock<IGuidingRestartRecenter>();
            recenter.Setup(r => r.RecenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, IProgress<ApplicationStatus>?, CancellationToken>((c, _, _) => centeredOn = c).ReturnsAsync(true);

            await Night(Plan(at, inner, Mount(_ => { }), new Dither(guider.Object, Mock.Of<IProfileService>(), recenter.Object)).Plan)
                .Run(new Progress<ApplicationStatus>(), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(30));

            IsWhereTheMountBelongs(centeredOn, at, inner);
        }
    }

    public partial class DomeInBadWeatherEndToEndTest {

        private static (DeepSkyObjectContainer Plan, int WaitsAt) Nested(Waits at, Inner inner) =>
            Plan(at, inner, Mount(_ => { }), new WaitForTimeSpan { Time = 2 });

        [Test]
        public async Task A_Resume_with_a_block_inside_another_one_centers_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            await StartAsync(withDome: false, nested: Nested(at, inner));
            await sequencer.PauseAsync(id, null, CancellationToken.None);
            await PausedAsync();

            await ResumeAsync();
            await CompletedAsync();

            IsWhereTheMountBelongs(centredOn, at, inner);
        }

        [Test]
        public async Task After_bad_weather_a_plan_with_a_block_inside_another_one_goes_back_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            await StartAsync(withDome: false, nested: Nested(at, inner));
            Coordinates? centredByTheWeather = null;
            var solver = new Mock<ICenteringService>();
            solver.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback((Coordinates place, CenterOptions _, IProgress<PlateSolveProgress>? _,
                    IProgress<ApplicationStatus>? _, CancellationToken _) => centredByTheWeather = place)
                .ReturnsAsync(new PlateSolveResult { Success = true });
            rig.Restart(sequencer: () => sequencer, dome: () => null, telescope: gear.Mount.Service, centering: () => solver.Object);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "out of the park");
            IsWhereTheMountBelongs(centredByTheWeather, at, inner);
        }

        [Test]
        public async Task The_persons_Resume_after_bad_weather_goes_back_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            await StartAsync(nested: Nested(at, inner));
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);

            await ResumeAsync();
            await CompletedAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "out of the park");
            IsWhereTheMountBelongs(centredOn, at, inner);
        }

        [Test]
        public async Task A_lost_guide_star_is_looked_for_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            await using var star = await GuidedPlanAsync(autoResume: true, nested: Nested(at, inner));
            await star.LosesItsStarAsync();
            await PausedAsync();

            await DomeRigForSafety.UntilAsync(() => star.Tries > 0, "the go-to of the recovery");

            IsWhereTheMountBelongs(star.WentTo, at, inner);
        }
    }
}
