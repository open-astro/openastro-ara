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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2344 — a target with a framing angle on a rig without a rotator: the solve that centers the target is compared
    /// with the plan's angle, and the run waits before the first frame until a person turned the camera or chose the angle
    /// it has.</summary>
    [TestFixture]
    public class CameraTurnTest {

        private sealed class Exposure : SequenceItem {
            public int Ran { get; private set; }

            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Ran++;
                return Task.CompletedTask;
            }

            public override object Clone() => new Exposure();
        }

        private sealed class Said : IProgress<ApplicationStatus> {
            private volatile string? _last;
            public string? Last => _last;
            public void Report(ApplicationStatus value) { if (!string.IsNullOrEmpty(value.Status)) { _last = value.Status; } }
        }

        /// <summary>The camera as somebody turns it: <see cref="Angle"/> is what every solve finds.</summary>
        private sealed class HandTurnedCamera : ICenteringExecutor {
            public double Angle { get; set; }
            public double Tolerance { get; set; } = 1;
            public List<Coordinates> CenteredOn { get; } = [];
            public int Rotated { get; private set; }

            public Task<CenteringResult> CenterAsync(Coordinates target, IProgress<ApplicationStatus> progress, CancellationToken token) {
                CenteredOn.Add(target);
                return Task.FromResult(new CenteringResult(Camera: new CameraAngle(Angle, Tolerance)));
            }

            public Task<CenteringResult> CenterAndRotateAsync(Coordinates target, double positionAngleDeg, IProgress<ApplicationStatus> progress, CancellationToken token) {
                Rotated++;
                return Task.FromResult(new CenteringResult(Camera: new CameraAngle(Angle, Tolerance)));
            }

            public Task<CenteringResult> CenterAgainAsync(Coordinates target, double? positionAngleDeg, IProgress<ApplicationStatus> progress, CancellationToken token) =>
                CenterAsync(target, progress, token);
        }

        private static InputCoordinates At(double raHours, double decDeg) =>
            new(new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(decDeg), Epoch.J2000));

        private sealed class Night {
            public HandTurnedCamera Camera { get; } = new();
            public Mock<IRotatorRole> Rotator { get; } = new();
            public Mock<IEquipmentConnections> Connections { get; } = new();
            public Mock<IGuiderRole> Guider { get; } = new();
            public PauseGate Gate { get; } = new();
            public Said Said { get; } = new();
            public List<Exposure> Frames { get; } = [];
            private readonly SequenceRootContainer _root;
            private Task? _run;

            public Night() {
                _root = new SequenceRootContainer { PauseGate = Gate };
            }

            public CenterAndRotate Target(string name, double? angle, double raHours = 0.71, double decDeg = 41.3) {
                var goTo = new CenterAndRotate(Camera, Rotator.Object, null, Connections.Object, Guider.Object) {
                    Coordinates = At(raHours, decDeg), PositionAngle = angle ?? 0, Inherited = angle is null,
                };
                var target = new DeepSkyObjectContainer(new OpenAstroAra.Server.Services.HeadlessProfileService()) { Name = name };
                target.Target.TargetName = name;
                target.Target.InputCoordinates = At(raHours, decDeg);
                target.Add(goTo);
                var frame = new Exposure();
                Frames.Add(frame);
                target.Add(frame);
                _root.Add(target);
                return goTo;
            }

            public CameraTurn? Asked => Gate.IsPauseRequested ? Gate.CameraTurns.Pending : null;

            public void Start(CancellationToken token = default) => _run = _root.Run(Said, token);

            public async Task<CameraTurn> UntilAsked() {
                for (var i = 0; i < 250 && Asked is null; i++) {
                    Assert.That(_run!.IsFaulted, Is.False, _run.Exception?.ToString());
                    await Task.Delay(20);
                }
                Assert.That(Asked, Is.Not.Null, "the run never asked");
                Assert.That(Gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
                return Asked!;
            }

            public Task UntilEnd() => _run!.WaitAsync(TimeSpan.FromSeconds(10));

            /// <summary>Per target, in the order of the plan: "1 0".</summary>
            public string FramesTaken => string.Join(' ', Frames.Select(f => f.Ran));
        }

        [Test]
        public async Task A_camera_off_the_plans_angle_holds_the_run_before_its_first_frame() {
            var night = new Night();
            night.Camera.Angle = 2.6;
            night.Target("M 31", 35);

            night.Start();
            var asked = await night.UntilAsked();

            Assert.That((asked.TargetName, asked.PositionAngleDeg, asked.CameraAngleDeg, asked.TurnDeg), Is.EqualTo(("M 31", 35d, 2.6, 32.4)));
            Assert.That(night.Frames[0].Ran, Is.Zero, "no frame at the wrong angle");
            Assert.That(night.Said.Last, Is.EqualTo("M 31: the camera is 32.4° off the angle in the plan. Turn it by hand, then press Resume"));

            night.Camera.Angle = 34.6;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Frames[0].Ran, Is.EqualTo(1));
            Assert.That(night.Camera.CenteredOn, Has.Count.EqualTo(2), "one solve per look; Resume centers again, as the turn can move the telescope");
            Assert.That(night.Gate.CameraTurns.Pending, Is.Null, "a later pause of another kind does not ask it again");
        }

        [TestCase(35.0)]
        [TestCase(35.9)]
        [TestCase(215.0)] // the same framing upside down
        [TestCase(-145.8)]
        public async Task A_camera_within_the_tolerance_or_half_a_turn_away_is_not_asked_about(double camera) {
            var night = new Night();
            night.Camera.Angle = camera;
            night.Target("M 31", 35);

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Frames[0].Ran, Is.EqualTo(1));
            Assert.That(night.Camera.CenteredOn, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task Resume_with_the_camera_still_off_asks_again_with_the_new_angle() {
            var night = new Night();
            night.Camera.Angle = 5;
            night.Target("M 31", 35);

            night.Start();
            await night.UntilAsked();
            night.Camera.Angle = 40;
            night.Gate.Resume();
            var again = await night.UntilAsked();

            Assert.That(again.TurnDeg, Is.EqualTo(-5));
            Assert.That(night.Frames[0].Ran, Is.Zero);
            night.Camera.Angle = 35;
            night.Gate.Resume();
            await night.UntilEnd();
            Assert.That(night.Frames[0].Ran, Is.EqualTo(1));
        }

        [TestCase(80, true)]
        [TestCase(35, false)]
        [TestCase(215, false)]
        public async Task The_next_target_asks_only_for_another_angle(double nextAngle, bool asks) {
            var night = new Night();
            night.Camera.Angle = 0;
            night.Target("M 31", 35);
            night.Target("M 33", nextAngle, 1.56, 30.7);

            night.Start();
            await night.UntilAsked();
            night.Camera.Angle = 35;
            night.Gate.Resume();
            if (asks) {
                Assert.That((await night.UntilAsked()).TargetName, Is.EqualTo("M 33"));
                Assert.That(night.FramesTaken, Is.EqualTo("1 0"));
                night.Camera.Angle = nextAngle;
                night.Gate.Resume();
            }
            await night.UntilEnd();
            Assert.That(night.FramesTaken, Is.EqualTo("1 1"));
        }

        [Test]
        public async Task The_angle_the_person_settled_for_is_not_asked_about_again_for_that_target() {
            var night = new Night();
            night.Camera.Angle = 10;
            night.Target("M 31", 35);
            night.Target("M 31 again", 35); // later in the night: the same place and angle
            night.Target("M 33", 80, 1.56, 30.7);

            night.Start();
            await night.UntilAsked();
            Assert.That(night.Gate.CameraTurns.KeepAngle(), Is.True);
            night.Camera.Angle = 190; // the mount flipped meanwhile
            night.Gate.Resume();
            var asked = await night.UntilAsked();

            Assert.That(asked.TargetName, Is.EqualTo("M 33"), "an answer is for its own angle");
            Assert.That(night.FramesTaken, Is.EqualTo("1 1 0"));
        }

        [Test]
        public async Task The_panels_of_a_mosaic_ask_once() {
            var night = new Night();
            night.Camera.Angle = 10;
            for (var panel = 0; panel < 3; panel++) {
                night.Target($"M 31 {panel + 1}", 35, 0.71 + 0.1 * panel);
            }

            night.Start();
            await night.UntilAsked();
            night.Gate.CameraTurns.KeepAngle();
            night.Camera.Angle = 12; // a part of the way, then "use the angle it has now"
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.FramesTaken, Is.EqualTo("1 1 1"));
        }

        [Test]
        public async Task A_camera_that_moved_since_the_answer_is_asked_about_at_the_next_panel() {
            var night = new Night();
            night.Camera.Angle = 10;
            night.Target("M 31 1", 35);
            night.Target("M 31 2", 35, 0.81);

            night.Start();
            await night.UntilAsked();
            night.Gate.CameraTurns.KeepAngle();
            night.Gate.Resume();
            for (var i = 0; i < 250 && night.Frames[0].Ran == 0; i++) {
                await Task.Delay(1);
            }
            Assert.That(night.Gate.CameraTurns.Check("M 31 2", At(0.81, 41.3).Coordinates, 35, new CameraAngle(60, 1), false)?.TurnDeg, Is.EqualTo(-25));
            await night.UntilEnd();
        }

        /// <summary>NINA writes an inherited 0° on every Center and Rotate of a target nobody framed.</summary>
        [Test]
        public async Task An_angle_nobody_set_is_not_checked() {
            var night = new Night();
            night.Camera.Angle = 62;
            night.Target("Imported", null);

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Frames[0].Ran, Is.EqualTo(1));
        }

        /// <summary>Simple Mode sends the framing centre with the dial's 0° when nobody turned the frame. The mark has to come
        /// through the plan's file, and the copy that runs.</summary>
        [TestCase(0, false)]
        [TestCase(35, true)] // turned in the step editor later
        public async Task A_frame_whose_angle_nobody_touched_is_not_checked(double angle, bool asks) {
            var night = new Night();
            night.Camera.Angle = 62;
            var converter = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults());
            var plan = new SequentialContainer { Name = "plan" };
            plan.Add(new CenterAndRotate { Coordinates = At(0.71, 41.3), PositionAngle = angle, AngleChosen = false });
            var read = (CenterAndRotate)((CenterAndRotate)converter.Deserialize(converter.Serialize(plan)).Items[0]).Clone();
            night.Target("M 31", read.PositionAngle).AngleChosen = read.AngleChosen;

            night.Start();
            if (asks) {
                await night.UntilAsked();
                night.Gate.CameraTurns.KeepAngle();
                night.Gate.Resume();
            }
            await night.UntilEnd();

            Assert.That((night.Frames[0].Ran, night.Camera.CenteredOn.Count), Is.EqualTo((1, asks ? 2 : 1)));
        }

        /// <summary>#2501 — whether a step takes the target of its block says nothing about an angle somebody chose.</summary>
        [TestCase(false, null, false, "a new step, as the app adds it")]
        [TestCase(true, true, true, "0° was chosen, then the step went back to the target of the block")]
        public async Task A_step_that_goes_to_the_blocks_target_keeps_what_its_angle_means(bool inherited, bool? chosen, bool asks, string why) {
            var night = new Night();
            night.Camera.Angle = 62;
            var step = night.Target("M 31", 0);
            step.Coordinates = new InputCoordinates();
            step.Inherited = inherited;
            step.AngleChosen = chosen;
            step.AfterParentChanged();

            night.Start();
            if (asks) {
                await night.UntilAsked();
                night.Gate.CameraTurns.KeepAngle();
                night.Gate.Resume();
            }
            await night.UntilEnd();

            Assert.That(night.Camera.CenteredOn, Has.Count.EqualTo(asks ? 2 : 1), why);
            Assert.That(night.Camera.CenteredOn[0].RA, Is.EqualTo(0.71).Within(1e-3));
            Assert.That(step.Inherited, Is.EqualTo(inherited), "the plan says the same after the run");
        }

        [TestCase(0, false, "Ara's own plan framed at 0°")]
        [TestCase(35, true, "imported, and framed in NINA")]
        public async Task An_angle_somebody_set_is_checked(double angle, bool inherited, string why) {
            var night = new Night();
            night.Camera.Angle = 62;
            night.Target("M 31", angle).Inherited = inherited;

            night.Start();
            Assert.That((await night.UntilAsked()).PositionAngleDeg, Is.EqualTo(angle), why);
            night.Gate.CameraTurns.KeepAngle();
            night.Gate.Resume();
            await night.UntilEnd();
        }

        [Test]
        public async Task A_connected_rotator_turns_the_camera_and_nobody_is_asked() {
            var night = new Night();
            night.Camera.Angle = 2;
            night.Rotator.SetupGet(r => r.IsConnected).Returns(true);
            night.Target("M 31", 35);

            night.Start();
            await night.UntilEnd();

            Assert.That((night.Camera.Rotated, night.Frames[0].Ran), Is.EqualTo((1, 1)));
        }

        [TestCase(true, false, "M 31: the camera is 33° off the angle in the plan. The rotator is not connected. Connect it or turn the camera by hand, then press Resume")]
        [TestCase(true, true, "M 31: the camera is 33° off the angle in the plan. Turn it by hand, then press Resume")]
        [TestCase(false, false, "M 31: the camera is 33° off the angle in the plan. Turn it by hand, then press Resume")]
        public async Task A_rotator_that_should_be_there_is_named(bool known, bool disconnectedByUser, string says) {
            var night = new Night();
            night.Camera.Angle = 2;
            night.Connections.Setup(c => c.IsKnown(EquipmentRole.Rotator)).Returns(known);
            night.Connections.Setup(c => c.IsDisconnectedByUser(EquipmentRole.Rotator)).Returns(disconnectedByUser);
            night.Target("M 31", 35);

            night.Start();
            Assert.That((await night.UntilAsked()).RotatorNotConnected, Is.EqualTo(known && !disconnectedByUser));
            Assert.That(night.Said.Last, Is.EqualTo(says));

            night.Rotator.SetupGet(r => r.IsConnected).Returns(true);
            night.Gate.Resume();
            await night.UntilEnd();
            Assert.That((night.Camera.Rotated, night.Frames[0].Ran), Is.EqualTo((1, 1)), "back again, the rotator does it");
        }

        [Test]
        public async Task Guiding_stops_while_the_camera_is_turned_and_comes_back() {
            var night = new Night();
            night.Camera.Angle = 2;
            var calls = new List<string>();
            night.Guider.Setup(g => g.GetReading()).Returns(new GuiderReading(true));
            night.Guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                if (calls.Contains("stop")) {
                    return false; // stopped already: each go-to of the step asks
                }
                calls.Add("stop");
                return true;
            });
            night.Guider.Setup(g => g.StartGuidingAsync(false, It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask).Callback(() => calls.Add("start"));
            night.Target("M 31", 35);

            night.Start();
            await night.UntilAsked();
            Assert.That(string.Join(' ', calls), Is.EqualTo("stop"));
            night.Camera.Angle = 35;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(string.Join(' ', calls), Is.EqualTo("stop start"));
        }

        /// <summary>An off-axis guider turns with the camera. How the camera stands after the wait it hears from the next plate
        /// solve (<see cref="CameraAngleFeed"/>).</summary>
        [Test]
        public async Task The_guider_is_told_that_the_run_asked_for_a_turn() {
            var night = new Night();
            night.Camera.Angle = 2;
            var told = new List<string>();
            night.Guider.Setup(g => g.CameraTurnAsked(It.IsAny<double>())).Callback<double>(deg => told.Add($"asked at {deg}"));
            night.Target("M 31", 35);

            night.Start();
            await night.UntilAsked();
            Assert.That(string.Join(", ", told), Is.EqualTo("asked at 2"));
            night.Camera.Angle = 35;
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(told, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task Stopping_the_run_while_it_waits_ends_it_and_takes_the_question_back() {
            using var stop = new CancellationTokenSource();
            var night = new Night();
            night.Camera.Angle = 2;
            night.Target("M 31", 35);

            night.Start(stop.Token);
            await night.UntilAsked();
            await stop.CancelAsync();
            try {
                await night.UntilEnd();
            } catch (OperationCanceledException) {
                // either way of ending is a stop
            }

            Assert.That(night.Gate.CameraTurns.Pending, Is.Null);
            Assert.That(night.Frames[0].Ran, Is.Zero);
        }

        [Test]
        public async Task Unsafe_weather_while_the_run_waits_leaves_the_question_standing() {
            var night = new Night();
            night.Camera.Angle = 2;
            night.Target("M 31", 35);

            night.Start();
            await night.UntilAsked();
            night.Gate.RequestPause(PauseKind.User); // as the safety pause does: it stops the step in progress
            await Task.Delay(100);
            Assert.That(night.Asked?.TargetName, Is.EqualTo("M 31"));
            Assert.That(night.Gate.TryResume(), Is.False, "safe weather alone does not answer it");

            night.Camera.Angle = 35;
            night.Gate.Resume();
            await night.UntilEnd();
            Assert.That(night.Frames[0].Ran, Is.EqualTo(1));
        }
    }
}
