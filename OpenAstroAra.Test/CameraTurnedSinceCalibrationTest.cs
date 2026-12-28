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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;

namespace OpenAstroAra.Test {

    /// <summary>#2361 — an off-axis guider turns with the camera, so its calibration is wrong after a turn. Ara compares the
    /// camera's angle in each plate solve with the angle it had when the guider calibrated, whoever turned it and when.</summary>
    [TestFixture]
    public class CameraTurnedSinceCalibrationTest {

        private static readonly DateTimeOffset Night = new(2026, 12, 18, 4, 0, 0, TimeSpan.Zero);
        private InMemoryProfileStore _store = null!;
        private DateTimeOffset _now;
        private double? _rotator;
        private GuiderService _svc = null!;

        [SetUp]
        public void SetUp() {
            _store = new InMemoryProfileStore();
            _now = Night;
            _rotator = null;
            Setup("oag");
            _svc = Daemon(_store);
        }

        [TearDown]
        public void TearDown() => _svc.Dispose();

        private void Setup(string setup) =>
            _store.PutPhd2Settings(_store.GetPhd2Settings() with { GuiderCamera = "ZWO ASI220MM Mini", GuiderSetupType = setup });

        private GuiderService Daemon(IProfileStore store) =>
            new(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), profileStore: store) {
                CalibrationNightClock = () => _now,
                RotatorMechanicalDeg = () => _rotator,
            };

        private void RestartTheDaemon() {
            _svc.Dispose();
            _svc = Daemon(_store);
        }

        private void Look(double angle, double dec = 20, bool mirrored = false) => _svc.CameraAngleSeen(angle, dec, mirrored);

        [TestCase(10, 10.9, null)]
        [TestCase(10, 11.2, "camera")]
        [TestCase(10, 45, "camera")]
        [TestCase(10, 190.4, null, Description = "a meridian flip")]
        [TestCase(10, 191.5, "camera", Description = "a meridian flip and a turn")]
        [TestCase(359.8, 0.4, null)]
        [TestCase(0.3, 179.9, null)]
        [TestCase(-179.7, 180.2, null)]
        [TestCase(89.8, 270.3, null)]
        public void A_look_at_the_camera_is_compared_with_the_calibration(double then, double now, string? stale) {
            Look(then);
            _svc.RecordCalibratedTonight();
            Assert.That(_svc.CalibrationTonightStale(), Is.Null);

            Look(now);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo(stale));
            Assert.That(_svc.WhyCalibrationNoLongerFits, Is.EqualTo(stale is null ? null : "the camera was turned, or may have been"));

            _svc.RecordCalibratedTonight();
            Look(now);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "calibrated at this angle");
        }

        [TestCase(false)]
        [TestCase(true)]
        public void A_camera_that_was_turned_back_does_not_make_the_calibration_fit_again(bool restarted) {
            // The last look before the calibration can be from last night, and the camera remounted since: then the camera
            // stood at 75 when the guider calibrated, and 30 is the angle at which the calibration is wrong.
            Look(30);
            _svc.RecordCalibratedTonight();
            RestartTheDaemon();
            _now = Night.AddDays(1);
            _svc.RecordCalibratedTonight();
            Look(75);
            if (restarted) {
                RestartTheDaemon();
            }
            Look(30);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));

            _svc.RecordCalibratedTonight();
            Look(30.2);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "calibrated at this angle");
        }

        [TestCase(true)]
        [TestCase(false)]
        public void A_turn_is_noticed_after_a_restart_of_the_server_and_on_another_night(bool lookedBeforeTheRestart) {
            Look(10);
            _svc.RecordCalibratedTonight();
            if (lookedBeforeTheRestart) {
                Look(35);
            }
            RestartTheDaemon();
            if (!lookedBeforeTheRestart) {
                Assert.That(_svc.CalibrationTonightStale(), Is.Null, "nobody looked since");
                Look(35);
            }
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));

            _now = Night.AddDays(1);
            Assert.That(_svc.CalibrationTonight(), Is.Null);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"), "a plain Start Guiding would use last night's calibration");
        }

        [Test]
        public void A_new_night_with_the_camera_as_it_was_has_no_calibration_yet_and_nothing_against_the_old_one() {
            Look(10);
            _svc.RecordCalibratedTonight();
            RestartTheDaemon();
            _now = Night.AddDays(1);
            Look(10.4);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("none"));
            Assert.That(_svc.WhyCalibrationNoLongerFits, Is.Null);
        }

        [Test]
        public void A_guide_scope_keeps_its_calibration_and_no_look_is_written() {
            Setup("guide_scope");
            Look(10);
            _svc.RecordCalibratedTonight();
            Look(55);

            Assert.That(_svc.CalibrationTonightStale(), Is.Null);
            Assert.That(_store.GetCalibrationState().CameraAngle, Is.Null);
        }

        [Test]
        public void A_connected_rotator_says_itself_how_far_it_turned() {
            _rotator = 10;
            Look(10);
            _svc.RecordCalibratedTonight();
            Look(40);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "the rotator did not turn");
            _rotator = 40;
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("rotator"));

            _rotator = null; // not connected any more: only the picture tells
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));
        }

        [Test]
        public void A_calibration_without_a_known_angle_is_made_again_once_at_the_first_look() {
            _svc.RecordCalibratedTonight();
            RestartTheDaemon();
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "without a look (no solver, a solve that failed) nothing changes");

            Look(10);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"), "nobody knows whether it was turned before this look");

            _svc.RecordCalibratedTonight();
            RestartTheDaemon();
            foreach (var angle in new[] { 10.3, 190.1, 9.6 }) {
                Look(angle);
                Assert.That(_svc.CalibrationTonightStale(), Is.Null, "once");
            }
            _now = Night.AddDays(1);
            _svc.RecordCalibratedTonight();
            Look(10);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "nor the next night: the angle is known now");
        }

        [Test]
        public void A_first_look_with_no_calibration_on_record_is_not_a_turn() {
            Look(10);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("none"));
        }

        [TestCase(0, 0, 1.5, "camera")]
        [TestCase(70, 70, 2.7, null)]
        [TestCase(70, 0, 2.7, null, Description = "the calibration's look was near the pole")]
        [TestCase(0, -70, 2.7, null)]
        [TestCase(70, 70, 3.2, "camera")]
        [TestCase(89.9, 89.9, 80, null)]
        [TestCase(90, 90, 80, null)]
        public void Near_the_pole_the_angle_says_less(double decThen, double decNow, double turn, string? stale) {
            Look(10, decThen);
            _svc.RecordCalibratedTonight();
            Look(10 + turn, decNow);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo(stale));
        }

        [Test]
        public void A_look_at_another_field_replaces_one_near_the_pole() {
            Look(10, 85);
            Look(10, 20);
            _svc.RecordCalibratedTonight();
            Look(15, 20);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"), "5° counts at this declination");
        }

        [TestCase(20, "camera", Description = "10° count at this declination, whatever the look near the pole said")]
        [TestCase(85, null)]
        public void A_look_near_the_pole_that_agrees_does_not_replace_a_better_one(double decNow, string? stale) {
            Look(10, 20);
            Look(14, 85);
            _svc.RecordCalibratedTonight();
            Look(20, decNow);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo(stale));
        }

        [TestCase(88, 10, 35, 20, "camera", Description = "the calibration's own look alone would allow 28°")]
        [TestCase(88, 10, 10.8, 20, null)]
        [TestCase(88, 10, 190.5, 20, null, Description = "a meridian flip")]
        [TestCase(88, 30, 50, 88, "camera", Description = "a look that is not kept is compared too")]
        [TestCase(20, 10, 35, 20, "camera")]
        public void After_a_calibration_near_the_pole_a_turn_between_two_better_looks_is_noticed(
                double calibrationDec, double first, double second, double secondDec, string? stale) {
            Look(10, calibrationDec);
            _svc.RecordCalibratedTonight();
            Look(first, 20);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "within the limit so far");

            Look(second, secondDec);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo(stale));
            RestartTheDaemon();
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo(stale));
        }

        [TestCase(89.9)]
        [TestCase(-90)]
        public void A_look_at_the_pole_itself_counts_as_none(double dec) {
            // Rotate camera at the home position, before the first target.
            Look(10, dec);
            Assert.That(_store.GetCalibrationState().CameraAngle, Is.Null);
            _svc.RecordCalibratedTonight();
            Assert.That(_svc.CalibrationTonightStale(), Is.Null);

            Look(10, 20);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"), "nobody knows how it stood when the guider calibrated");

            _svc.RecordCalibratedTonight();
            Look(100, dec);
            Look(10, 20);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "once");
        }

        [Test]
        public void A_large_turn_is_noticed_near_the_pole_too_and_calibrates_once() {
            Look(10, 20);
            _svc.RecordCalibratedTonight();
            Look(55, 85);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));

            _svc.RecordCalibratedTonight();
            Look(57, 85);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null);
        }

        [Test]
        public void One_mirrored_look_is_a_wrong_solve_and_two_that_agree_are_another_camera() {
            Look(10);
            _svc.RecordCalibratedTonight();

            Look(170, mirrored: true);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null);
            Look(10.1);
            Look(170, mirrored: true);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "a good look between them");
            Look(100, mirrored: true);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null, "two wrong solves");
            Look(100.3, mirrored: true);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));

            _svc.RecordCalibratedTonight();
            Look(100, mirrored: true);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null);
        }

        [Test]
        public void A_mirrored_look_does_not_answer_a_run_that_asked_for_the_turn() {
            Look(10);
            _svc.CameraTurnAsked(10);
            Look(10, mirrored: true);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));

            Look(10);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("none"), "nobody turned it, and there is no calibration yet");
        }

        [Test]
        public void A_look_while_the_run_waits_does_not_answer_its_question() {
            // Rotate camera is open while the person turns the camera: the turn may go on after the last picture.
            var waits = true;
            _svc.RunWaitsForTheCamera = () => waits;
            Look(10);
            _svc.RecordCalibratedTonight();
            _svc.CameraTurnAsked(10);
            Look(10);
            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"));

            waits = false; // Resume
            Look(10);
            Assert.That(_svc.CalibrationTonightStale(), Is.Null);
        }

        [Test]
        public void Looks_at_a_camera_that_stands_still_are_written_once() {
            Look(10);
            var writes = 0;
            _store.Changed += (_, _) => writes++;
            foreach (var angle in new[] { 10.02, 9.97, 190.04, 10 }) {
                Look(angle);
            }
            Assert.That(writes, Is.Zero);

            Look(12);
            Assert.That(writes, Is.EqualTo(1));
        }

        [TestCase(double.NaN, 20)]
        [TestCase(10, double.NaN)]
        public void A_look_without_an_angle_says_nothing(double angle, double dec) {
            Look(10);
            _svc.RecordCalibratedTonight();
            _svc.CameraTurnAsked(10);
            Look(angle, dec);

            Assert.That(_svc.CalibrationTonightStale(), Is.EqualTo("camera"), "the run's question is open");
            Assert.That(_store.GetCalibrationState().CameraAngle, Is.EqualTo(new CameraAngleDto(10, 20, false)));
        }

        [Test]
        public void A_profile_that_cannot_be_written_does_not_disturb_the_centering() {
            var broken = new Mock<IProfileStore>();
            broken.Setup(s => s.GetCalibrationState()).Throws(new InvalidOperationException("disk"));
            using var svc = Daemon(broken.Object);

            Assert.That(() => svc.CameraAngleSeen(10, 20, false), Throws.Nothing);
        }
    }
}
