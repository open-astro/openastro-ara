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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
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

        private static InputCoordinates At(double ra) => new(new Coordinates(Angle.ByDegree(ra), Angle.ByDegree(41.3), Epoch.J2000));

        private static DeepSkyObjectContainer Block(double? ra, params ISequenceItem[] steps) {
            var block = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "Block" };
            if (ra is { } degrees) {
                block.Target.InputCoordinates = At(degrees);
            }
            foreach (var step in steps) {
                block.Add(step);
            }
            return block;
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

        /// <summary>A light that ends when the frame before it is solved, and notes where it was taken.</summary>
        private sealed class WatchedLight(Action taken, Func<bool> solving) : DomeInBadWeatherEndToEndTest.Light {
            public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                while (solving()) {
                    await Task.Delay(5, token);
                }
                taken();
            }
        }

        private static async Task RunAsync(DeepSkyObjectContainer plan) {
            var root = new SequenceRootContainer { Name = "Night" };
            root.Add(plan);
            await root.Run(new Progress<ApplicationStatus>(), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(30));
        }

        /// <summary>Runs a plan with Center After Drift on the outer block. <paramref name="off"/>: how far off each light solves, in
        /// degrees. Gives where the trigger sent the mount last, and the place of each of the four lights it waits in.</summary>
        private static async Task<(Coordinates? CenteredOn, List<double> Lights)> WithDriftAsync(Waits at, Inner inner, double off) {
            var mountAt = new Coordinates(Angle.ByDegree(OuterRa), Angle.ByDegree(41.3), Epoch.J2000);
            var frames = 0L;
            Coordinates? centeredOn = null, taken = null, centeredAtTheLight = null;
            var lights = new List<double>();
            var feed = new Mock<IFrameSolveFeed>();
            feed.SetupGet(f => f.LatestLight).Returns(() => frames == 0 ? null : new SavedLight(Guid.NewGuid(), frames, DateTimeOffset.UtcNow));
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => taken);
            var centering = new Mock<ICenteringExecutor>();
            centering.Setup(e => e.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, IProgress<ApplicationStatus>, CancellationToken>((c, _, _) => mountAt = centeredOn = c).ReturnsAsync(CenteringResult.Ok);
            var drift = new CenterAfterDriftTrigger(feed.Object, centering.Object) { AfterExposures = 1, DistanceArcMinutes = 5 };
            WatchedLight Watched() => new(() => {
                lights.Add(Math.Round(mountAt.RADegrees, 3));
                centeredAtTheLight = centeredOn;
                taken = new Coordinates(mountAt.RA, mountAt.Dec + off, Epoch.J2000, Coordinates.RAType.Hours);
                frames++;
            }, () => drift.SolveInFlight);
            var (plan, _) = Plan(at, inner, Mount(place => mountAt = place), Watched(), Watched(), Watched(), Watched());
            plan.Add(drift);

            await RunAsync(plan);

            return (centeredAtTheLight, lights);
        }

        [Test]
        public async Task Center_After_Drift_centers_where_the_mount_belongs([Values] Waits at, [Values] Inner inner) {
            var (centeredOn, _) = await WithDriftAsync(at, inner, off: 1);

            IsWhereTheMountBelongs(centeredOn, at, inner);
        }

        // The mount is still on the inner target when the lights of the outer block start: no go-to stands before them.
        [Test]
        public async Task Center_After_Drift_brings_the_lights_after_an_inner_block_back_to_the_outer_target(
                [Values(Inner.OwnTarget, Inner.TypedCoordinates)] Inner inner) {
            var there = inner == Inner.OwnTarget ? InnerRa : TypedRa;

            Assert.That((await WithDriftAsync(Waits.InTheInnerBlock, inner, off: 0)).Lights, Is.EqualTo(new[] { there, there, there, there }));
            Assert.That((await WithDriftAsync(Waits.AfterTheInnerBlock, inner, off: 0)).Lights, Is.EqualTo(new[] { there, there, OuterRa, OuterRa }));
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

            await RunAsync(Plan(at, inner, Mount(_ => { }), new Dither(guider.Object, Mock.Of<IProfileService>(), recenter.Object)).Plan);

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
