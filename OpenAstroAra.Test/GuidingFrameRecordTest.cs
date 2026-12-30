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
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Services;

namespace OpenAstroAra.Test {

    /// <summary>The live RMS (around the mean, reset on a new target) and the per-frame guiding recording.</summary>
    [TestFixture]
    public class GuidingFrameRecordTest {

        private static GuiderService NewService() =>
            new(new HeadlessProfileService(), new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(),
                    Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(), NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());

        [Test]
        public void Live_rms_is_measured_around_the_mean_like_phd2() {
            // A star sitting steadily 2 px off the lock point in RA, wobbling ±1 px: PHD2 reads 1 px, not √5.
            var steps = new[] { (3.0, 0.5), (1.0, 0.5), (3.0, 0.5), (1.0, 0.5) };
            var (total, ra, dec) = GuiderService.ComputeRms(steps);
            Assert.That(ra!.Value, Is.EqualTo(1.0).Within(1e-9));
            Assert.That(dec!.Value, Is.EqualTo(0.0).Within(1e-9), "a steady Dec offset is not guiding error");
            Assert.That(total!.Value, Is.EqualTo(1.0).Within(1e-9));
        }

        [Test]
        public void The_live_rms_window_starts_over_when_guiding_starts_on_a_new_target() {
            using var svc = NewService();
            (double, double)? mount = (5.0, 20.0);
            svc.MountRaDec = () => mount;
            svc.NoteGuidingStartForRmsWindow();
            svc.AddToRmsWindow(2, 0);
            svc.AddToRmsWindow(-2, 0);

            // A restart on the same target (a dither's restart, a flip's resume) keeps the window.
            mount = (5.0005, 20.001);
            svc.NoteGuidingStartForRmsWindow();
            Assert.That(svc.CurrentRmsPx().Ra, Is.EqualTo(2.0).Within(1e-9));

            // Guiding starts on the next target: the last target's errors no longer count.
            mount = (7.0, 40.0);
            svc.NoteGuidingStartForRmsWindow();
            Assert.That(svc.CurrentRmsPx().Total, Is.Null);
            svc.AddToRmsWindow(0.5, 0);
            svc.AddToRmsWindow(-0.5, 0);
            Assert.That(svc.CurrentRmsPx().Ra, Is.EqualTo(0.5).Within(1e-9));
        }

        [Test]
        public void A_start_with_an_unknown_mount_position_keeps_the_window() {
            Assert.That(GuiderService.IsNewTarget(null, (1, 2)), Is.False);
            Assert.That(GuiderService.IsNewTarget((1, 2), null), Is.False);
            Assert.That(GuiderService.IsNewTarget((1, 2), (1, 3)), Is.True);
        }

        [TestCase(true, 5, 20, true)]
        [TestCase(false, 5, 20, false)]
        [TestCase(true, double.NaN, 20, false)]
        [TestCase(true, 5, double.NaN, false)]
        public void The_guider_takes_no_position_from_a_mount_that_gives_none(bool connected, double raHours, double decDeg, bool known) {
            // #2436 — a 0 for a missing position read as the real place 0h/0°.
            using var svc = NewService();
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo {
                Connected = connected, RightAscension = raHours, Declination = decDeg, SiderealTime = 23,
            });
            svc.ReadMountPositionFrom(() => mount.Object);

            Assert.That(svc.MountRaDec!(), known ? Is.EqualTo((5.0, 20.0)) : Is.Null);
            Assert.That(svc.MountPointing!(), known ? Is.EqualTo((20.0, -6.0)) : Is.Null, "Dec, and 6 h before the meridian");
        }

        [Test]
        public void A_frame_recording_measures_ra_dec_total_and_peak_in_arcsec() {
            var rec = new GuidingFrameRecorder();
            var before = rec.Start();
            rec.Add(1, 0, 2.0); // seen only by the first frame
            var frame = rec.Start();
            // RA ±1 px around a 1 px offset, Dec ±0.5 px around 0, at 2″/px.
            rec.Add(2, 0.5, 2.0);
            rec.Add(0, -0.5, 2.0);
            rec.Add(2, 0.5, 2.0);
            rec.Add(0, -0.5, 2.0);
            var stats = rec.Stop(frame);
            Assert.That(stats, Is.Not.Null);
            Assert.That(stats!.RaRmsArcsec, Is.EqualTo(2.0).Within(1e-9));
            Assert.That(stats.DecRmsArcsec, Is.EqualTo(1.0).Within(1e-9));
            Assert.That(stats.TotalRmsArcsec, Is.EqualTo(System.Math.Sqrt(5)).Within(1e-9));
            Assert.That(stats.PeakArcsec, Is.EqualTo(System.Math.Sqrt(17)).Within(1e-9), "peak = largest error from the lock point");
            Assert.That(stats.Steps, Is.EqualTo(4));
            Assert.That(rec.Stop(before)!.Steps, Is.EqualTo(5));
        }

        [Test]
        public void A_frame_with_no_guided_step_records_nothing() {
            var rec = new GuidingFrameRecorder();
            var frame = rec.Start();
            rec.Add(1, 1, 0); // no pixel scale: no honest arcsec value
            Assert.That(rec.Stop(frame), Is.Null);
            Assert.That(rec.Stop(frame), Is.Null, "a stopped handle is gone");
        }
    }
}
