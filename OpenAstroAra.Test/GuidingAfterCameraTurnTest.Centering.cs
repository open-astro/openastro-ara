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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2449 — the same for the two centerings of a plan that moved the mount with guiding still on: Center and Rotate,
    /// and the re-center after a drift. No camera question here: the camera stands at the plan's angle.</summary>
    public partial class GuidingAfterCameraTurnTest {

        private static readonly Coordinates DriftTarget = new(Angle.ByHours(0.71), Angle.ByDegree(41.3), Epoch.J2000);

        /// <summary>A night whose record also tells of each centering.</summary>
        private static Night CenteringNight(bool guiding = true) {
            var night = new Night { CameraAngle = 35, Guiding = guiding, GuidingStoppedUtc = guiding ? null : DateTimeOffset.UtcNow.AddMinutes(-1) };
            night.AtTheCentering = _ => {
                night.Note("center");
                return Task.CompletedTask;
            };
            return night;
        }

        /// <summary>The next centering stays under way until a person ends it. The ones after it work.</summary>
        private static Task TheNextCenteringHangs(Night night) {
            var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var works = night.AtTheCentering;
            night.AtTheCentering = async token => {
                night.AtTheCentering = works;
                night.Note("center");
                began.TrySetResult();
                await Task.Delay(Timeout.Infinite, token);
            };
            return began.Task.WaitAsync(TimeSpan.FromSeconds(10));
        }

        /// <summary>Somebody starts guiding while a centering is under way, which then fails.</summary>
        private static void TheNextCenteringFailsAndSomebodyGuides(Night night) {
            var works = night.AtTheCentering;
            night.AtTheCentering = _ => {
                night.AtTheCentering = works;
                night.Note("center");
                (night.Guiding, night.GuidingStoppedUtc) = (true, null);
                throw new SequenceEntityFailedException("no picture");
            };
        }

        /// <summary>A light, whose picture shows that the mount drifted, and the next light with the re-center before it.</summary>
        private static void PlanWithADrift(Night night) {
            var feed = new Mock<IFrameSolveFeed>();
            var light = new SavedLight(Guid.NewGuid(), 1, DateTimeOffset.UtcNow);
            feed.SetupGet(f => f.LatestLight).Returns(() => night.Record.Contains("LIGHT", StringComparison.Ordinal) ? light : null);
            feed.Setup(f => f.SolveFrameAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new Coordinates(DriftTarget.RADegrees, DriftTarget.Dec + 1, Epoch.J2000, Coordinates.RAType.Degrees));
            var trigger = new CenterAfterDriftTrigger(feed.Object, night.Centering.Object, guider: night.Guider.Object) {
                Coordinates = new InputCoordinates(DriftTarget),
            };
            var target = new SequentialContainer { Name = "target" };
            target.Add(night.Frame());
            target.Add(new Step(() => Assert.That(() => trigger.LastDistanceArcMinutes, Is.GreaterThan(10).After(5000, 10), "the drift is measured")));
            target.Add(night.Frame());
            target.Add(trigger);
            night.Root.Add(target);
        }

        [TestCase(true, "stop center start LIGHT")]
        [TestCase(false, "center LIGHT")]
        public async Task Center_and_Rotate_moves_the_mount_without_guiding_and_brings_back_only_what_was_on(bool guiding, string record) {
            var night = CenteringNight(guiding);
            night.Target(night.Frame());

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(record));
        }

        [Test]
        public async Task Each_try_of_Center_and_Rotate_stops_guiding() {
            var night = CenteringNight();
            TheNextCenteringFailsAndSomebodyGuides(night);
            night.Target(night.Frame());

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop center stop center start LIGHT"));
        }

        [Test]
        public async Task Center_and_Rotate_stops_guiding_again_after_a_camera_turn() {
            var night = CenteringNight();
            night.CameraAngle = 2;
            night.Target(night.Frame());

            night.Start();
            await Night.Until(() => night.Gate.CameraTurns.Pending is not null, "the run asks for the camera");
            (night.Guiding, night.GuidingStoppedUtc) = (true, null); // from the panel, to look at the star
            night.CameraAngle = 35;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop center stop center start LIGHT"));
        }

        [TestCase(true, "stop center step start LIGHT")]
        [TestCase(false, "stop center center start step LIGHT")] // Pause and Resume: the step runs again
        public async Task A_Skip_or_a_Pause_during_Center_and_Rotate_brings_guiding_back_before_the_frame(bool skip, string record) {
            var night = CenteringNight();
            var centers = TheNextCenteringHangs(night);
            night.Target(night.Marker("step"), night.Frame());

            night.Start();
            await centers;
            if (skip) {
                await night.Skip();
            } else {
                night.Gate.RequestPause(PauseKind.User);
                night.Gate.Resume();
            }
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(record));
        }

        [Test]
        public async Task A_Center_and_Rotate_that_failed_and_is_skipped_leaves_guiding_to_the_next_light() {
            var night = CenteringNight();
            var fails = night.AtTheCentering;
            night.AtTheCentering = async token => {
                await fails(token);
                throw new SequenceEntityFailedException("no picture");
            };
            night.Target(night.Marker("step"), night.Frame());

            night.Start();
            await Night.Until(() => night.Gate.IsPauseRequested, "the run waits for the user");
            await night.Skip();
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop center center step start LIGHT"));
        }

        [TestCase(true, "LIGHT stop center start LIGHT")]
        [TestCase(false, "LIGHT center LIGHT")]
        public async Task The_re_center_after_a_drift_moves_the_mount_without_guiding_and_brings_back_only_what_was_on(bool guiding, string record) {
            var night = CenteringNight(guiding);
            PlanWithADrift(night);

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(record));
        }

        [Test]
        public async Task Each_try_of_the_re_center_after_a_drift_stops_guiding() {
            var night = CenteringNight();
            TheNextCenteringFailsAndSomebodyGuides(night);
            PlanWithADrift(night);

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("LIGHT stop center stop center start LIGHT"));
        }

        [Test]
        public async Task A_Pause_during_the_re_center_after_a_drift_brings_guiding_back_before_the_frame() {
            var night = CenteringNight();
            var centers = TheNextCenteringHangs(night);
            PlanWithADrift(night);

            night.Start();
            await centers;
            night.Gate.RequestPause(PauseKind.User);
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("LIGHT stop center center start LIGHT"));
        }
    }
}
