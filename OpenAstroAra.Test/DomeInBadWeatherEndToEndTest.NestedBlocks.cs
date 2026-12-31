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
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    // #2501 — a Deep Sky Object block inside another one: the mount is on the target of the inner block.
    public partial class DomeInBadWeatherEndToEndTest {

        private static ITelescopeMediator MountThatSlews() {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            return mount.Object;
        }

        private static HeadlessSequencerFactory FactoryThatSlews() => HeadlessSequencerFactory.WithDefaults(telescopeMediator: MountThatSlews());

        /// <summary><paramref name="target"/> with a slew to it first, in a block with a target elsewhere.</summary>
        private static DeepSkyObjectContainer InsideAnotherBlock(DeepSkyObjectContainer target) {
            target.Items.Insert(0, new SlewScopeToRaDec(MountThatSlews(), Mock.Of<IGuiderRole>()) { Inherited = true });
            var outer = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "Mosaic" };
            outer.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByDegree(83.8), Angle.ByDegree(-5.4), Epoch.J2000));
            outer.Items.Add(target);
            return outer;
        }

        private static void IsTheInnerTarget(Coordinates? place) => Assert.That(place?.RADegrees, Is.EqualTo(10.7).Within(1e-6));

        [Test]
        public async Task A_Resume_in_a_block_inside_another_one_centers_on_the_inner_target() {
            await StartAsync(withDome: false, aimed: true, nested: true);
            await sequencer.PauseAsync(id, null, CancellationToken.None);
            await PausedAsync();

            await ResumeAsync();
            await CompletedAsync();

            IsTheInnerTarget(centredOn);
        }

        [Test]
        public async Task After_bad_weather_a_block_inside_another_one_goes_back_to_the_inner_target() {
            await StartAsync(withDome: false, aimed: true, nested: true);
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
            IsTheInnerTarget(centredByTheWeather);
        }

        [Test]
        public async Task The_persons_Resume_after_bad_weather_takes_a_block_inside_another_one_back_to_the_inner_target() {
            await StartAsync(aimed: true, nested: true);
            await ItRainsAsync();
            await ItIsSafeAgainAsync();
            await gear.ByHandAsync(AscomShutter.Open, DomeShutter.Open);

            await ResumeAsync();
            await CompletedAsync();

            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "out of the park");
            IsTheInnerTarget(centredOn);
        }

        [Test]
        public async Task A_lost_guide_star_in_a_block_inside_another_one_is_looked_for_on_the_inner_target() {
            await using var star = await GuidedPlanAsync(autoResume: true, nested: true);
            await star.LosesItsStarAsync();
            await PausedAsync();

            await DomeRigForSafety.UntilAsync(() => star.Tries > 0, "the go-to of the recovery");

            IsTheInnerTarget(star.WentTo);
        }
    }
}
