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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §59.10 — the collimation verdict on pictures of a telescope whose collimation is known (<see cref="DonutSky"/>),
    /// through the real star detection, and through a whole autofocus sweep with the real measurements. The angles are
    /// those of the picture: 0° = right, 90° = down.
    /// </summary>
    [TestFixture]
    public class CollimationPicturesTest {

        // Focus lies here; the outermost probes of a sweep over ±400 steps are doughnuts of about 9 pixels radius.
        private const int BestFocus = 10_000;
        private const double StepsPerPixel = 45;

        private static CollimationVerdict Read(AnalysisFrame frame) =>
            CollimationEvaluator.Evaluate(AutofocusSweepService.DefaultMetric(frame, CancellationToken.None).StarList, frame.Width, frame.Height);

        // The shadow `percent` of the doughnut's diameter off centre, toward `degrees` in the picture taken above focus.
        private static (double X, double Y) Toward(double degrees, double amount) =>
            (Math.Cos(degrees * Math.PI / 180) * amount, Math.Sin(degrees * Math.PI / 180) * amount);

        private static double AngleBetween(double a, double b) => Math.Abs(Math.IEEERemainder(a - b, 360));

        private static void AssertReads(CollimationVerdict verdict, CollimationSeverity severity, double percent, double degrees) {
            using (Assert.EnterMultipleScope()) {
                Assert.That(verdict.Severity, Is.EqualTo(severity), $"{verdict}");
                Assert.That(verdict.OffsetPercent, Is.EqualTo(percent).Within(0.2 * percent), $"{verdict}");
                Assert.That(AngleBetween(verdict.DirectionDegrees, degrees), Is.LessThan(12), $"{verdict}");
            }
        }

        // ---- One picture ----

        [TestCase(8, 0.10, 0, CollimationSeverity.Slight)]
        [TestCase(9, 0.10, 135, CollimationSeverity.Slight)]
        [TestCase(12, 0.10, -60, CollimationSeverity.Slight)]
        [TestCase(9, 0.20, 90, CollimationSeverity.Significant)]
        [TestCase(12, 0.20, 180, CollimationSeverity.Significant)]
        [TestCase(20, 0.20, -120, CollimationSeverity.Significant)]
        public void A_shadow_off_centre_is_read_with_its_size_and_side(double defocus, double shift, double degrees, CollimationSeverity expected) {
            var scope = new DonutSky { Shadow = Toward(degrees, shift), StarCount = 150 };
            var verdict = Read(scope.Picture(defocus));
            AssertReads(verdict, expected, shift * 100, degrees);
            Assert.That(verdict.AtLeast, Is.False, "no mirror is tilted, so the shadow shows all of it");
        }

        [Test]
        public void On_the_other_side_of_focus_the_shadow_is_on_the_other_side() {
            var scope = new DonutSky { Shadow = Toward(30, 0.15), StarCount = 150 };
            AssertReads(Read(scope.Picture(-12)), CollimationSeverity.Slight, 14, 210);
        }

        [Test]
        public void Coma_from_a_tilted_mirror_is_read_on_the_side_a_person_sees() {
            // The shadow lies against the coma. By geometry 4 px of it put the shadow 1.5 × (1 - 0.35²) × 4 / 2 / 16 px = 16% off.
            // A picture shows less, because the far edge of the ring is dim: 13% without seeing, and about 10% with it.
            var scope = new DonutSky { TiltComa = Toward(90, 4), StarCount = 70, FaintestFlux = 400_000 };
            var verdict = Read(scope.Picture(16));
            AssertReads(verdict, CollimationSeverity.Slight, 10, -90);
            Assert.That(verdict.AtLeast, Is.True, "a mirror that is 16% off must not read as exactly 10%");
        }

        [Test]
        public void A_tilted_mirror_is_a_lower_limit_in_steady_air_too([Values(1, 2, 3, 4)] int seed) {
            // By geometry 16% off. In steady air the shadow itself shows about 11%, a little more than the light says.
            var scope = new DonutSky { TiltComa = Toward(90, 3), Seeing = 1, StarCount = 70, FaintestFlux = 400_000, Seed = seed };
            var verdict = Read(scope.Picture(12));
            Assert.That(verdict.Severity, Is.EqualTo(CollimationSeverity.Slight), $"{verdict}");
            Assert.That(verdict.AtLeast, Is.True, $"{verdict}");
        }

        [TestCase(8, 4)]
        [TestCase(9, 3)]
        public void Coma_that_the_seeing_hides_in_a_small_doughnut_is_read_from_the_bright_side(double defocus, double coma) {
            var scope = new DonutSky { Obstruction = 0.45, TiltComa = Toward(90, coma), StarCount = 150 };
            var verdict = Read(scope.Picture(defocus));
            Assert.That(verdict.Severity, Is.EqualTo(CollimationSeverity.Slight), $"{verdict}");
            Assert.That(AngleBetween(verdict.DirectionDegrees, -90), Is.LessThan(12), $"{verdict}");
        }

        [Test]
        public void Only_a_picture_of_an_autofocus_has_its_dark_middles_measured() {
            // Nothing else reads them, and measuring them takes as long as all the rest of a big doughnut.
            var frame = new DonutSky { StarCount = 150 }.Picture(12);
            var autofocus = AutofocusSweepService.DefaultMetric(frame, CancellationToken.None);
            var plan = StarDetector.Detect(frame.Pixels.Span, frame.Width, frame.Height, CameraService.AnalysisDetectionParams());
            using (Assert.EnterMultipleScope()) {
                Assert.That(autofocus.StarList.Count(s => s.DonutOutlineDiameter > 0), Is.GreaterThanOrEqualTo(CollimationEvaluator.MinStars));
                Assert.That(plan.StarList.Count(s => s.DonutOutlineDiameter > 0), Is.Zero);
                Assert.That(plan.DetectedStars, Is.EqualTo(autofocus.DetectedStars));
                Assert.That(plan.AverageHFR, Is.EqualTo(autofocus.AverageHFR));
            }
        }

        [Test]
        public void A_mount_that_still_settles_raises_no_alarm([Values(-9, 9, 12)] double defocus, [Values(6, 15)] double start) {
            // The first fifth of the exposure smears every star the same way.
            var verdict = Read(new DonutSky { Obstruction = 0.4, StarCount = 150, Settling = (start, 0) }.Picture(defocus));
            Assert.That(verdict.Severity, Is.AnyOf(CollimationSeverity.Good, CollimationSeverity.Insufficient), $"{verdict}");
        }

        private static IEnumerable<TestCaseData> OtherCameras() {
            yield return new TestCaseData(new DonutSky { Colour = (0.55, 1, 0.7) }).SetArgDisplayNames("one-shot colour");
            yield return new TestCaseData(new DonutSky { Gradient = 100, Vignetting = 0.2 }).SetArgDisplayNames("gradient and vignetting");
            yield return new TestCaseData(new DonutSky { SensorTilt = 5 }).SetArgDisplayNames("tilted camera");
            yield return new TestCaseData(new DonutSky { CornerComa = 6, CornerDefocus = 4 }).SetArgDisplayNames("coma and curvature toward the corners");
            yield return new TestCaseData(new DonutSky { Transparency = 0.35 }).SetArgDisplayNames("thin cloud");
            yield return new TestCaseData(new DonutSky { Trail = (2, 1) }).SetArgDisplayNames("trailed");
            yield return new TestCaseData(new DonutSky { HotPixels = 1_000 }).SetArgDisplayNames("hot pixels");
            yield return new TestCaseData(new DonutSky { StarCount = 600 }).SetArgDisplayNames("crowded");
        }

        [TestCaseSource(nameof(OtherCameras))]
        public void Neither_the_camera_nor_the_sky_changes_the_verdict(object sky) {
            var scope = (DonutSky)sky with { StarCount = Math.Max(150, ((DonutSky)sky).StarCount) };
            var good = Read(scope.Picture(12));
            Assert.That(good.Severity, Is.EqualTo(CollimationSeverity.Good), $"{good}");
            AssertReads(Read((scope with { Shadow = Toward(45, 0.12) }).Picture(12)), CollimationSeverity.Slight, 11.5, 45);
        }

        [Test]
        public void A_binned_picture_gives_the_same_verdict() {
            var scope = new DonutSky { Shadow = Toward(-45, 0.2), StarCount = 150 };
            AssertReads(Read(scope.Binned(20, 2)), CollimationSeverity.Significant, 19, -45);
            Assert.That(Read((scope with { Shadow = (0, 0) }).Binned(20, 2)).Severity, Is.EqualTo(CollimationSeverity.Good));
        }

        [Test]
        public void A_good_telescope_never_raises_an_alarm([Values(7, 9, 12, 20, -9, -16)] double defocus, [Values(12, 40, 300)] int stars) {
            // Few stars, some cut by the edge, stars grown together, and coma that belongs to the corners.
            for (var seed = 1; seed <= 4; seed++) {
                var scope = new DonutSky { Seed = seed, StarCount = stars, CornerComa = 5, CornerDefocus = 2 };
                var verdict = Read(scope.Picture(defocus));
                Assert.That(verdict.Severity, Is.AnyOf(CollimationSeverity.Good, CollimationSeverity.Insufficient), $"seed {seed}: {verdict}");
            }
        }

        [Test]
        public void A_refractor_shows_no_shadow([Values(-12, -9, 9, 12, 20)] double defocus, [Values(0, 2)] double spherical) {
            var scope = new DonutSky { Obstruction = 0, Spherical = spherical, StarCount = 150, CornerComa = 3 };
            var verdict = Read(scope.Picture(defocus));
            Assert.That(verdict.Severity, Is.EqualTo(CollimationSeverity.Insufficient), $"{verdict}");
        }

        // ---- A whole sweep ----

        private sealed record Night(bool Focused, JsonElement? Verdict, IReadOnlyList<NotificationDto> Posted);

        private static async Task<Night> Sweep(DonutSky scope, string telescopeType = "newtonian") {
            var settings = new AutofocusSettingsDto(
                Method: "hfr_v_curve", Steps: 4, StepSize: 100, ExposureSeconds: 2, Binning: 1, AfFilter: "L",
                RunAfterFilterChange: false, TriggerTempDeltaC: 1.0, TriggerHfrDriftPct: 10, EveryNHours: 0,
                AbortSequenceOnAfFailure: false, RestorePositionOnFailure: true, StepSizeAuto: false, TelescopeType: telescopeType);
            var profiles = new Mock<IProfileStore>();
            profiles.Setup(p => p.GetAutofocusSettings()).Returns(settings);
            var position = BestFocus + 60;
            var focuser = new Mock<IFocuserPort>();
            focuser.SetupReading(() => position);
            focuser.SetupMoves((p, _) => { position = p; return Task.FromResult(p); });
            var exposure = 0;
            var frames = new Mock<IAnalysisFrameSource>();
            frames.Setup(f => f.CaptureForAnalysisAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => scope.Picture((position - BestFocus) / StepsPerPixel, exposure++));
            JsonElement? verdict = null;
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(WsEventCatalog.AutofocusCollimationVerdict, It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Returns<WsEvent, JsonElement, CancellationToken>((_, p, _) => { verdict = p.Clone(); return Task.CompletedTask; });
            var posted = new List<NotificationDto>();
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Returns<NotificationDto, CancellationToken>((d, _) => { posted.Add(d); return Task.CompletedTask; });
            using var sweep = new AutofocusSweepService(profiles.Object, focuser.Object, frames.Object,
                ws: ws.Object, notifications: notifications.Object);
            var focused = await sweep.RunAutofocusAsync(new Progress<ApplicationStatus>(), CancellationToken.None);
            await TestContext.Out.WriteLineAsync($"focused {focused} at {position}, {exposure} pictures, verdict {verdict}");
            return new Night(focused, verdict, posted);
        }

        [TestCase(0.10, 0, "slight", "3 o'clock", NotificationSeverity.Warning)]
        [TestCase(0.10, 120, "slight", "7 o'clock", NotificationSeverity.Warning)]
        [TestCase(0.20, -90, "significant", "12 o'clock", NotificationSeverity.Critical)]
        public async Task A_sweep_says_how_far_off_which_way_and_in_which_picture(
                double shift, double degrees, string severity, string hour, NotificationSeverity alarm) {
            var night = await Sweep(new DonutSky { Shadow = Toward(degrees, shift), StarCount = 150 });

            Assert.That(night.Focused, Is.True);
            Assert.That(night.Verdict, Is.Not.Null);
            var verdict = night.Verdict!.Value;
            var position = verdict.GetProperty("focuser_position").GetInt32();
            using (Assert.EnterMultipleScope()) {
                Assert.That(verdict.GetProperty("severity").GetString(), Is.EqualTo(severity));
                Assert.That(verdict.GetProperty("offset_percent").GetDouble(), Is.EqualTo(shift * 100).Within(shift * 20));
                Assert.That(AngleBetween(verdict.GetProperty("direction_degrees").GetDouble(), degrees), Is.LessThan(12));
                Assert.That(position, Is.GreaterThan(BestFocus + 200), "always a picture from above focus: the side means the same after every run");
                Assert.That(night.Posted, Has.Count.EqualTo(1));
                Assert.That(night.Posted[0].Severity, Is.EqualTo(alarm));
                Assert.That(night.Posted[0].Message, Does.Contain($"toward {hour} in the picture taken at focuser position {position} "));
            }
        }

        [TestCase(0.35, 3)]
        [TestCase(0.35, 4)]
        [TestCase(0.45, 6)]
        public async Task A_sweep_with_a_tilted_mirror_raises_the_alarm_on_the_right_side(double obstruction, double coma) {
            var night = await Sweep(new DonutSky { Obstruction = obstruction, TiltComa = Toward(90, coma), StarCount = 120 });
            Assert.That(night.Verdict, Is.Not.Null);
            Assert.That(night.Verdict!.Value.GetProperty("offset_percent").GetDouble(), Is.InRange(7, 18));
            Assert.That(night.Posted, Has.Count.EqualTo(1));
            Assert.That(night.Posted[0].Message, Does.Contain("toward 12 o'clock in the picture"));
        }

        // Star fields where one picture of the sweep looks good and another shows rings that are brighter on one side.
        [TestCase(0.25, 2, 15)]
        [TestCase(0.35, 2, 15)]
        [TestCase(0.45, 2, 15)]
        [TestCase(0.35, 1.5, 24)]
        public async Task A_sweep_with_a_slightly_tilted_mirror_does_not_say_good(double obstruction, double coma, int seed) {
            var night = await Sweep(new DonutSky { Obstruction = obstruction, TiltComa = Toward(90, coma), StarCount = 120, Seed = seed });
            Assert.That(night.Focused, Is.True);
            Assert.That(night.Verdict, Is.Null);
        }

        [Test]
        public async Task A_sweep_on_a_good_telescope_says_good_and_posts_nothing() {
            var night = await Sweep(new DonutSky { StarCount = 150, CornerComa = 4, CornerDefocus = 2, Gradient = 100, Vignetting = 0.1 });
            Assert.That(night.Focused, Is.True);
            Assert.That(night.Verdict?.GetProperty("severity").GetString(), Is.EqualTo("good"));
            Assert.That(night.Posted, Is.Empty);
        }

        [Test]
        public async Task A_refractor_in_the_profile_gets_no_verdict_whatever_the_picture_shows() {
            var night = await Sweep(new DonutSky { Shadow = Toward(0, 0.2), StarCount = 150 }, telescopeType: "refractor");
            Assert.That(night.Focused, Is.True);
            Assert.That(night.Verdict, Is.Null);
            Assert.That(night.Posted, Is.Empty);
        }

        [Test]
        public async Task A_sweep_with_few_stars_says_nothing() {
            // Four stars near the middle say the same, and eight more lie too far out to count.
            var stars = new[] { (520.0, 400.0), (680, 410), (530, 510), (690, 500), (150, 150), (400, 120), (800, 130), (1050, 160), (140, 740), (390, 780), (810, 770), (1060, 750) };
            var night = await Sweep(new DonutSky { Shadow = Toward(0, 0.2), Stars = [.. stars.Select(s => (s.Item1, s.Item2, 600_000.0))] });
            Assert.That(night.Focused, Is.True);
            Assert.That(night.Verdict, Is.Null);
            Assert.That(night.Posted, Is.Empty);
        }
    }
}
