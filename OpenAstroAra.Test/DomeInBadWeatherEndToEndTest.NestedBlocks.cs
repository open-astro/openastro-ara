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
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    // #2501 — a Deep Sky Object block inside another one: the mount goes back to the target of the block that runs.
    public partial class DomeInBadWeatherEndToEndTest {

        private static ITelescopeMediator MountThatSlews() {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            return mount.Object;
        }

        private static HeadlessSequencerFactory FactoryThatSlews() => HeadlessSequencerFactory.WithDefaults(telescopeMediator: MountThatSlews());

        /// <summary>Where the plan waits, with the 2 s step it is stopped in. The outer block is at RA 83.8°, the inner one at 10.7°.</summary>
        public enum Waits { InTheInnerBlock, InAnInnerBlockWithoutATarget, AfterTheInnerBlock, BeforeTheInnerBlock }

        private static DeepSkyObjectContainer Block(double? ra, params ISequenceItem[] steps) {
            var block = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "Block" };
            if (ra is { } degrees) {
                block.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByDegree(degrees), Angle.ByDegree(41.3), Epoch.J2000));
            }
            foreach (var step in steps) {
                block.Items.Add(step);
            }
            return block;
        }

        private static (DeepSkyObjectContainer Plan, int WaitsAt) Nested(Waits at) {
            static SlewScopeToRaDec GoTo() => new(MountThatSlews(), Mock.Of<IGuiderRole>()) { Inherited = true };
            static WaitForTimeSpan Wait() => new() { Time = 2 };
            return at switch {
                Waits.InTheInnerBlock => (Block(83.8, Block(10.7, GoTo(), Wait(), new Light())), 1),
                Waits.InAnInnerBlockWithoutATarget => (Block(83.8, GoTo(), Block(null, Wait(), GoTo()), new Light()), 1),
                Waits.AfterTheInnerBlock => (Block(83.8, GoTo(), Block(10.7, GoTo(), new Light()), Wait(), new Light()), 3),
                _ => (Block(83.8, Wait(), new Light(), Block(10.7, GoTo(), new Light())), 0),
            };
        }

        private static void IsTheTargetOfTheBlockItWaitsIn(Coordinates? place, Waits at) =>
            Assert.That(place?.RADegrees, Is.EqualTo(at == Waits.InTheInnerBlock ? 10.7 : 83.8).Within(1e-6));

        [Test]
        public async Task A_Resume_with_a_block_inside_another_one_centers_on_the_target_of_the_block_it_is_in([Values] Waits at) {
            await StartAsync(withDome: false, nested: Nested(at));
            await sequencer.PauseAsync(id, null, CancellationToken.None);
            await PausedAsync();

            await ResumeAsync();
            await CompletedAsync();

            IsTheTargetOfTheBlockItWaitsIn(centredOn, at);
        }

        [Test]
        public async Task After_bad_weather_a_plan_with_a_block_inside_another_one_goes_back_to_the_target_of_the_block_it_is_in([Values] Waits at) {
            await StartAsync(withDome: false, nested: Nested(at));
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
            IsTheTargetOfTheBlockItWaitsIn(centredByTheWeather, at);
        }

        [Test]
        public async Task The_persons_Resume_after_bad_weather_goes_back_to_the_target_of_the_block_the_plan_is_in([Values] Waits at) {
            await StartAsync(nested: Nested(at));
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);

            await ResumeAsync();
            await CompletedAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "out of the park");
            IsTheTargetOfTheBlockItWaitsIn(centredOn, at);
        }

        [Test]
        public async Task A_lost_guide_star_is_looked_for_on_the_target_of_the_block_the_plan_is_in([Values] Waits at) {
            await using var star = await GuidedPlanAsync(autoResume: true, nested: Nested(at));
            await star.LosesItsStarAsync();
            await PausedAsync();

            await DomeRigForSafety.UntilAsync(() => star.Tries > 0, "the go-to of the recovery");

            IsTheTargetOfTheBlockItWaitsIn(star.WentTo, at);
        }
    }
}
