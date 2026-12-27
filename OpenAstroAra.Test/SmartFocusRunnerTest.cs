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
using OpenAstroAra.Equipment.Equipment.MyFocuser;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §59.2 slice C — the Smart Focus one-frame runner and its §59.11 fallback ladder: a calibrated
    /// profile predicts the focuser move from one exposure (2-3 shots total), every failure mode
    /// degrades to the Classic 9-probe sweep, and the run announces itself on the §59.15 WS events.
    /// The scripted rig drives HFR as a pure function of the focuser's CURRENT position, so the "real"
    /// best focus can be placed anywhere relative to what the stored calibration claims.
    /// </summary>
    [TestFixture]
    public class SmartFocusRunnerTest {

        private const int StartPosition = 10_150;
        private const int CalibratedBest = 10_000;
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        private static AutofocusSettingsDto Settings(bool restore = true, string telescopeType = "other") => new(
            Method: "hfr_v_curve", Steps: 4, StepSize: 100, ExposureSeconds: 2, Binning: 1,
            AfFilter: "L", RunAfterFilterChange: false, TriggerTempDeltaC: 1.0, TriggerHfrDriftPct: 10,
            EveryNHours: 0, AbortSequenceOnAfFailure: false, RestorePositionOnFailure: restore,
            TelescopeType: telescopeType);

        /// <summary>A stored calibration whose V-curve is HFR = 1.5 + 0.2·((p − best)/100)², parabolic
        /// about <paramref name="bestPosition"/> — 9 samples, same shape the scripted sky produces.</summary>
        private static FocusCalibrationDto Calibration(int bestPosition = CalibratedBest, double? temperatureC = 12.5) {
            var samples = new List<FocusCalibrationSampleDto>();
            for (int i = -4; i <= 4; i++) {
                int position = bestPosition + i * 100;
                samples.Add(FocusCalibrationSampleDto.From(position, Features(VCurveHfr(position, bestPosition), 42)));
            }
            return new FocusCalibrationDto(samples, new DateTimeOffset(2026, 7, 9, 3, 0, 0, TimeSpan.Zero), temperatureC, "L");
        }

        private static double VCurveHfr(double position, double best) {
            var delta = (position - best) / 100.0;
            return 1.5 + 0.2 * delta * delta;
        }

        private static FocusFeatureVector Features(double hfr, int stars) =>
            new(stars, hfr, hfr * 2.0, 0.9, 8.0, hfr * 2.0, 0, hfr * 2.0, 0, 0);

        private static List<DetectedStar> Stars(int count, double hfr, double skew = 0.0, double asymmetry = 0.0) {
            var stars = new List<DetectedStar>(count);
            for (int i = 0; i < count; i++) {
                stars.Add(new DetectedStar {
                    HFR = hfr, FWHM = hfr * 2.0, Roundness = 0.9, PeakToBackground = 8.0,
                    DonutOuterDiameter = hfr * 2.0, // consistent with Features() so a donut-keyed map reads it
                    RadialProfileSkew = skew,
                    RimCoreAsymmetry = asymmetry,
                });
            }
            return stars;
        }

        /// <summary>A calibration whose arms carry the §59.3 side signature: skew
        /// <paramref name="belowSkew"/> below best, <paramref name="aboveSkew"/> above — what slice B
        /// records on a rig with spherical aberration.</summary>
        private static FocusCalibrationDto SignedCalibration(
                int bestPosition = CalibratedBest, double belowSkew = -0.4, double aboveSkew = 0.4) {
            var samples = new List<FocusCalibrationSampleDto>();
            for (int i = -4; i <= 4; i++) {
                if (i == 0) continue; // the vertex sample carries no side label
                int position = bestPosition + i * 100;
                double skew = i < 0 ? belowSkew : aboveSkew;
                samples.Add(FocusCalibrationSampleDto.From(position,
                    Features(VCurveHfr(position, bestPosition), 42) with { MedianRadialSkew = skew }));
            }
            return new FocusCalibrationDto(samples, new DateTimeOffset(2026, 7, 9, 3, 0, 0, TimeSpan.Zero), 12.5, "L");
        }

        // A plain tuple (not a wrapper type) so CA2000 sees the service's ownership transfer to the
        // caller's `using var` — the same pattern as AutofocusSweepServiceTest.Build.

        /// <summary>The scripted sky: each capture measures HFR at the focuser's current position from
        /// <paramref name="skyHfr"/> (defaults to the V-curve about <paramref name="realBest"/>), with
        /// <paramref name="starCount"/> stars. Captures are counted so tests can assert the shot budget.</summary>
        private static (AutofocusSweepService Service, InMemoryProfileStore Store, List<int> Moves,
                List<(string Type, JsonElement Payload)> Events, Func<int> CaptureCount,
                List<NotificationDto> Notifications, AutofocusRunTracker Tracker, List<double> Exposures) Build(
                int realBest = CalibratedBest,
                FocusCalibrationDto? calibration = null,
                double focuserTemperature = 12.5,
                int starCount = 42,
                Func<int, int, double>? skyHfr = null,
                bool restoreOnFailure = true,
                Func<int, int>? skyStars = null,
                string telescopeType = "other",
                Func<int, double>? skySkew = null,
                Func<int, bool>? noiseFlooded = null,
                int upwardBacklash = 0,
                (int Min, int Max)? travel = null,
                int start = StartPosition,
                Func<CancellationToken, Task<(int Min, int Max)?>>? travelRange = null,
                Func<int, double>? skyAsymmetry = null,
                Action<string>? onEvent = null,
                Func<double, int, int>? skyStarsAt = null,
                double longestExposure = double.PositiveInfinity) {
            var store = new InMemoryProfileStore();
            store.PutAutofocusSettings(Settings(restoreOnFailure, telescopeType));
            if (calibration is not null) {
                store.PutFocusCalibration(calibration);
            }

            var moves = new List<int>();
            var position = start;
            // Where the optics really are: a gear train with `upwardBacklash` steps of play. The optics sit
            // anywhere in [counter − play, counter] and move only when the counter pushes them: an upward move
            // drags them to at least counter − play, a downward one pushes them to at most counter. A downward
            // move shorter than the slack an upward one left therefore does not move them at all (the sky
            // answers from here, the counter reports `position`).
            var physical = start;
            var focuser = new Mock<IFocuserMediator>();
            focuser.Setup(f => f.GetInfo()).Returns(() => new FocuserInfo {
                Connected = true, Position = position, Temperature = focuserTemperature,
            });
            focuser.Setup(f => f.MoveFocuser(It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns<int, CancellationToken>((p, _) => {
                    physical = p > position ? Math.Max(physical, p - upwardBacklash) : Math.Min(physical, p);
                    position = p;
                    moves.Add(p);
                    return Task.FromResult(p);
                });

            var exposures = new List<double>();
            var frames = new Mock<IAnalysisFrameSource>();
            frames.Setup(f => f.CaptureForAnalysisAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns<double, int, CancellationToken>((exposure, _, _) => {
                    exposures.Add(exposure);
                    return exposure > longestExposure
                        ? throw new ArgumentOutOfRangeException(nameof(exposure), "longer than the camera allows")
                        : Task.FromResult(new AnalysisFrame(new ushort[16], 4, 4, DateTimeOffset.UnixEpoch));
                });

            var events = new List<(string Type, JsonElement Payload)>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<OpenAstroAra.Server.Contracts.WsEvents.WsEvent, JsonElement, CancellationToken>((t, p, _) => { events.Add((t, p)); onEvent?.Invoke(t); })
                .Returns(Task.CompletedTask);

            var posted = new List<NotificationDto>();
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Returns<NotificationDto, CancellationToken>((d, _) => { posted.Add(d); return Task.CompletedTask; });

            int captures = 0;
            var tracker = new AutofocusRunTracker();
            var svc = new AutofocusSweepService(
                store, focuser.Object, frames.Object,
                ws: ws.Object,
                notifications: notifications.Object,
                tracker: tracker,
                travelRange: travelRange ?? (travel is null ? null : _ => Task.FromResult<(int Min, int Max)?>(travel)),
                metric: (_, _) => {
                    captures++;
                    var hfr = skyHfr is null ? VCurveHfr(physical, realBest) : skyHfr(captures, physical);
                    var stars = skyStarsAt?.Invoke(exposures[^1], physical) ?? skyStars?.Invoke(captures) ?? starCount;
                    // The physical §59.3 side signal: the sky's skew depends on which side of the REAL
                    // best focus the focuser currently sits (0 when the rig carries no aberration).
                    var skew = skySkew?.Invoke(physical) ?? 0.0;
                    var asymmetry = skyAsymmetry?.Invoke(physical) ?? 0.0;
                    return new StarDetectionResult {
                        AverageHFR = hfr, DetectedStars = stars, StarList = Stars(stars, hfr, skew, asymmetry),
                        NoiseFlooded = noiseFlooded?.Invoke(captures) ?? false,
                    };
                });
            return (svc, store, moves, events, () => captures, posted, tracker, exposures);
        }

        /// <summary>A Smart success must close the §59.12 run record and announce it: a record left
        /// `running` keeps the Smart Focus pane spinning and the OAG gate shut.</summary>
        private static void AssertSmartRunRecorded(AutofocusRunTracker tracker,
                List<(string Type, JsonElement Payload)> events, int finalPosition) {
            var record = tracker.Snapshot();
            Assert.That(record.State, Is.EqualTo("complete"));
            Assert.That(record.FinalPosition, Is.EqualTo(finalPosition));
            var completed = events.Where(e => e.Type == WsEventCatalog.AutofocusCompleted).ToList();
            Assert.That(completed, Has.Count.EqualTo(1));
            Assert.That(completed[0].Payload.GetProperty("mode").GetString(), Is.EqualTo("smart"));
            Assert.That(completed[0].Payload.GetProperty("final_position").GetInt32(), Is.EqualTo(finalPosition));
        }

        private static List<string> Types(List<(string Type, JsonElement Payload)> events) =>
            events.Select(e => e.Type).ToList();

        [Test]
        public async Task A_calibrated_rig_in_steady_conditions_focuses_in_two_shots() {
            // The sky agrees with the calibration (real best == calibrated best): shot 1 at 10150 reads
            // HFR 1.95 → predicted magnitude ≈ 150 toward 10000; shot 2 lands at ~1.5 ≤ target → done.
            var rig = Build(calibration: Calibration());
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(2), "the §59.2 payoff — 2 exposures, not 9 probes");
            Assert.That(rig.Exposures, Is.All.EqualTo(2.0), "enough stars: the profile's exposure");
            Assert.That(rig.Moves[^1], Is.EqualTo(CalibratedBest).Within(30));
            var started = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusStarted).ToList();
            Assert.That(started, Has.Count.EqualTo(1));
            Assert.That(started[0].Payload.GetProperty("mode").GetString(), Is.EqualTo("smart"));
            Assert.That(Types(rig.Events).Count(t => t == WsEventCatalog.AutofocusShotComplete), Is.EqualTo(2));
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, rig.Moves[^1]);
            var record = rig.Tracker.Snapshot();
            Assert.That((record.CompletedSteps, record.TotalSteps), Is.EqualTo((2, AutofocusSweepService.SmartMaxShots)),
                "a Smart run's progress is its shots, not the Classic probe count");
        }

        [Test]
        public async Task An_uncalibrated_profile_runs_classic_silently() {
            var rig = Build(calibration: null, realBest: StartPosition - 150);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(9 + 1 + 2), "no calibration → the full Classic sweep, plus its confirmation frame at best focus (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
            var started = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusStarted).ToList();
            Assert.That(started, Has.Count.EqualTo(1));
            Assert.That(started[0].Payload.GetProperty("mode").GetString(), Is.EqualTo("classic"));
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token),
                "never-calibrated is not a fallback — Classic IS the calibrator");
        }

        [Test]
        public async Task A_thermally_stale_calibration_runs_classic() {
            // Calibrated at 12.5 °C, focuser now at 25 °C — 12.5 °C drift > the 8 °C §59.13 gate.
            var rig = Build(calibration: Calibration(temperatureC: 12.5), focuserTemperature: 25.0,
                realBest: StartPosition - 150);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(9 + 1 + 2), "stale calibration must not be trusted for a one-frame move (Classic sweep + confirmation frame) (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
        }

        [Test]
        public async Task A_calibration_without_a_temperature_cannot_be_judged_stale_and_still_runs_smart() {
            var rig = Build(calibration: Calibration(temperatureC: null), focuserTemperature: 25.0);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(2), "no calibration temperature → the staleness gate can't fire (§59.13)");
        }

        [Test]
        public async Task A_noise_flooded_smart_shot_falls_back_to_classic_despite_its_blob_count() {
            // 21,000 "stars" at HFR 2 on a frame with one real star (camera at power-on gain,
            // 2026-10-03): the count passes the 30-star gate, the flag must not.
            var rig = Build(calibration: Calibration(), starCount: 21000, realBest: StartPosition - 150,
                noiseFlooded: capture => capture == 1);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True, "the sky cleared for the classic sweep");
            Assert.That(rig.CaptureCount(), Is.EqualTo(1 + 9 + 1 + 2), "one refused Smart shot, then the sweep and its confirmation (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("too_few_stars"));
            Assert.That(rig.Tracker.Snapshot().Probes.Any(p => p.Phase == "smart"), Is.False);
        }

        [Test]
        public async Task Too_few_stars_on_the_smart_shot_falls_back_to_classic() {
            var rig = Build(calibration: Calibration(), starCount: 12, realBest: StartPosition - 150);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True, "Classic tolerates 12 stars (its per-probe gate is 3)");
            Assert.That(rig.CaptureCount(), Is.EqualTo(1 + 1 + 9 + 1 + 2), "one Smart shot and one longer one that found no more stars, then the full sweep and its confirmation frame (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
            Assert.That(string.Join(" ", rig.Exposures.Where(e => e > 2)), Is.EqualTo("4"), "tried once, then back to the profile's exposure");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("too_few_stars"));
            Assert.That(Types(rig.Events).Count(t => t == WsEventCatalog.AutofocusStarted), Is.EqualTo(1),
                "fallback_classic IS the mode hand-off — never a second started");
            var record = rig.Tracker.Snapshot();
            Assert.That(record.Mode, Is.EqualTo("classic"));
            Assert.That(record.Probes.Any(p => p.Phase == "smart"), Is.False, "the refused Smart shot is not a V-curve point");
        }

        [Test]
        public async Task Too_few_stars_near_focus_are_shot_again_at_a_longer_exposure_that_the_run_keeps() {
            // 2026-12-21: 8 to 22 sharp stars in 2 s, and Smart Focus gave up nine times. Here 2 s finds 16
            // and 4 s finds 32.
            var rig = Build(calibration: Calibration(), skyStarsAt: (exposure, _) => (int)(8 * exposure));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(string.Join(" ", rig.Exposures), Is.EqualTo("2 4 4"), "shot 1, shot 1 again, shot 2");
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, rig.Moves[^1]);
        }

        [Test]
        public async Task The_longer_exposure_stops_at_the_cap_and_the_classic_sweep_keeps_it() {
            // 2 s: 6 stars, 4 s: 12, 8 s: 24. Still under 30, so the sweep runs, at the 8 s that found the most.
            var rig = Build(calibration: Calibration(), realBest: StartPosition, skyStarsAt: (exposure, _) => (int)(3 * exposure));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(string.Join(" ", rig.Exposures.Take(2)), Is.EqualTo("2 4"));
            Assert.That(rig.Exposures.Skip(2), Is.All.EqualTo(8.0), "the last Smart shot, the sweep, its confirmation and the backlash probe");
            Assert.That(rig.Tracker.Snapshot().Mode, Is.EqualTo("classic"));
        }

        [Test]
        public async Task A_profile_exposure_over_half_the_cap_is_never_lengthened() {
            var rig = Build(calibration: Calibration(), starCount: 12, realBest: StartPosition);
            using var _ = rig.Service;
            rig.Store.PutAutofocusSettings(Settings() with { ExposureSeconds = 6 });

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(rig.Exposures, Is.All.EqualTo(6.0));
        }

        [Test]
        public async Task Few_stars_on_big_discs_do_not_lengthen_the_exposure() {
            // HFR 3.5 against 1.5 in focus: the light is spread out, a longer frame is not the cure.
            var rig = Build(calibration: Calibration(), realBest: StartPosition, skyStarsAt: (exposure, _) => (int)(6 * exposure),
                skyHfr: (capture, position) => capture == 1 ? 3.5 : VCurveHfr(position, StartPosition));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(rig.Exposures, Is.All.EqualTo(2.0));
        }

        [Test]
        public async Task A_camera_that_refuses_the_longer_frame_goes_on_with_the_short_one() {
            var rig = Build(calibration: Calibration(), starCount: 12, realBest: StartPosition, longestExposure: 3);
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(rig.Exposures.Count(e => e > 2), Is.EqualTo(1), "asked once");
            Assert.That(rig.Events.First(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).Payload.GetProperty("reason").GetString(),
                Is.EqualTo("too_few_stars"), "not a device error");
        }

        [Test]
        public async Task A_bracket_side_with_too_few_stars_lengthens_all_three_shots() {
            // 2026-12-21, seven times: up to 86 stars in focus, a handful on the blurred sides, and a full sweep
            // instead of three shots. The − side goes to 4 s, so the centre is taken again at 4 s to compare.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition),
                skyStarsAt: (exposure, position) => (int)((position == StartPosition ? 40 : 9) * exposure));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(string.Join(" ", rig.Exposures), Is.EqualTo("2 2 4 4 4 4"),
                "centre, − side twice, + side, centre again, confirmation");
            Assert.That(rig.Moves, Is.EqualTo(new[] { StartPosition - 200, StartPosition + 200 + Overshoot, StartPosition + 200,
                StartPosition + Overshoot, StartPosition, StartPosition + Overshoot, StartPosition }));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, StartPosition);
        }

        [Test]
        public async Task A_thin_plus_side_also_repeats_the_minus_side_and_the_total_grows_with_the_repeats() {
            // Focus 20 steps up, so the vertex shot runs as well: six recorded shots and the confirmation.
            var rig = Build(realBest: StartPosition + 20, calibration: Calibration(bestPosition: StartPosition),
                skyStarsAt: (exposure, position) => (int)((position == StartPosition + 200 ? 9 : 40) * exposure));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(string.Join(" ", rig.Exposures), Is.EqualTo("2 2 2 4 4 4 4 4"),
                "centre, − side, + side twice, − side and centre again, vertex, confirmation");
            Assert.That(rig.Moves.Count(p => p == StartPosition - 200), Is.EqualTo(2));
            var record = rig.Tracker.Snapshot();
            Assert.That(record.Probes, Has.Count.EqualTo(6));
            Assert.That((record.CompletedSteps, record.TotalSteps), Is.EqualTo((6, 7)), "five shots, and the two taken again");
            Assert.That(record.Probes.Where(p => !p.Kept).Select(p => (p.Index, p.Position)),
                Is.EqualTo(new[] { (1, StartPosition), (2, StartPosition - 200) }), "the 2 s shots are not on the V");
        }

        [Test]
        public async Task A_centre_taken_again_under_a_cloud_is_the_one_the_record_drops() {
            // The sides need 4 s, and the 4 s centre finds only 10 stars: the 2 s centre stays in use.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition),
                skyStarsAt: (exposure, position) => position == StartPosition ? (exposure < 4 ? 40 : 10) : (int)(9 * exposure));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            var centres = rig.Tracker.Snapshot().Probes.Where(p => p.Position == StartPosition).Select(p => (p.Stars, p.Kept));
            Assert.That(centres, Is.EqualTo(new[] { (40, true), (10, false) }));
        }

        [Test]
        public async Task A_frame_beyond_the_calibrated_range_falls_back_to_classic() {
            // Shot 1 reads HFR 20 — far beyond the calibration's most-defocused sample (~4.7) →
            // PredictOffsetMagnitude refuses to extrapolate (§59.11) → Classic, which then sees a
            // normal V-curve about the start and completes the run.
            var rig = Build(calibration: Calibration(), skyHfr: (capture, position) =>
                capture == 1 ? 20.0 : VCurveHfr(position, StartPosition));
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(1 + 9 + 1 + 2), "one refused Smart shot, then the full sweep and its confirmation frame (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("outside_calibrated_range"));
        }

        [Test]
        public async Task An_already_focused_rig_is_confirmed_by_a_bracket_and_finishes_in_three_shots() {
            // One shot against the stored in-focus HFR is a claim, not a check (2026-10-03: "it only took
            // one shot and was 0.97"). The bracket shots either side must both read clearly worse.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition));
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(4), "the in-focus shot, one bracket shot each side (a symmetric V puts the vertex at the centre, so no vertex shot), one confirmation at the centre");
            // No half-width in this calibration → half the classic span: 100 × 4 / 2. The − side first
            // (moving down like every calibration sample), the + side entered from above through an
            // overshoot (moving down too, so backlash cannot shorten it), then the centre from above through
            // the same one.
            Assert.That(rig.Moves, Is.EqualTo(ThreeShotMoves));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, StartPosition);
            var record = rig.Tracker.Snapshot();
            Assert.That(record.Probes.Count(p => p.Phase == "smart"), Is.EqualTo(3));
            Assert.That(record.Fit, Is.Not.Null, "the V is fitted through this run's own shots");
            Assert.That(record.Fit!.Algorithm, Is.Not.EqualTo("calibration"), "a real fit, not the calibration's model curve");
            Assert.That(record.Fit.BestPosition, Is.EqualTo(StartPosition).Within(1));
            Assert.That(record.Fit.PredictedHfr, Is.EqualTo(1.5).Within(0.05), "the curve bottoms on the measured dots");
        }

        /// <summary>No verified backlash in these calibrations: every landing comes down through the half-width of the sweep, 4 × 100.</summary>
        private const int Overshoot = 400;
        private static readonly int[] LopsidedMoves = { StartPosition - 200, StartPosition + 200 + Overshoot, StartPosition + 200, StartPosition + 38 + Overshoot, StartPosition + 38 };
        private static readonly int[] ThreeShotMoves = { StartPosition - 200, StartPosition + 200 + Overshoot, StartPosition + 200, StartPosition + Overshoot, StartPosition };

        [Test]
        public async Task The_bracket_plus_side_is_entered_from_above_so_backlash_cannot_shorten_it() {
            // 2026-10-17, ZWO EAF: the + bracket was reached by an upward move and landed ≈ 40 steps short
            // (1.27 where the downward sweep read 1.8), the backlash probe at the flat bottom of the V had
            // measured 0 "verified", and the bracket saw "no clear rise". Entered from above, the + side
            // lands where commanded whatever the backlash, verified or not.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition), upwardBacklash: 80);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.Moves, Is.EqualTo(ThreeShotMoves));
            Assert.That(rig.CaptureCount(), Is.EqualTo(4), "a symmetric V: no vertex shot, no fallback");
        }

        [Test]
        public async Task The_bracket_overshoot_stays_inside_the_focuser_travel() {
            // Focus 250 steps below the top of the travel: a bare start + 2 × 200 overshoot would be refused or
            // clamped onto the + side itself. The overshoot stops at the top, the + side sits one step below it
            // (still entered from above), and the vertex is judged on the offsets actually reached.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition), upwardBacklash: 80,
                travel: (0, StartPosition + 250));
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.Moves, Is.EqualTo(new[] { StartPosition - 200, StartPosition + 250, StartPosition + 150, StartPosition + 250, StartPosition }));
            Assert.That(rig.Moves.Max(), Is.LessThanOrEqualTo(StartPosition + 250), "never past the travel");
        }

        [Test]
        public async Task A_bracket_with_no_room_inside_the_travel_falls_back_to_the_classic_sweep() {
            // Focus 50 steps below the top of the travel: the + side would have to sit at or below the centre.
            // Rather than judge a degenerate bracket, Smart hands over to the Classic sweep at once.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition),
                travel: (0, StartPosition + 50));
            using var _ = rig.Service;

            // Whether the Classic sweep then succeeds in 50 steps of headroom is its own business (a 4 × 100 sweep
            // there mostly cannot); this test is about the hand-over.
            await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("bracket_failed"));
            Assert.That(rig.Moves.Take(2), Does.Not.Contain(StartPosition - 200), "no bracket shot was taken");
            Assert.That(rig.Moves.Max(), Is.LessThanOrEqualTo(StartPosition + 50), "never past the travel");
        }

        [Test]
        public async Task An_upward_smart_move_lands_from_above_through_the_measured_backlash() {
            // §59.7 — shot 2 below best predicts an UPWARD move. Moved straight up, a focuser with 150 steps of
            // play stops 150 short (HFR 1.95 against a 1.65 target). Landed from above through 1.5× the
            // calibration's measured backlash (225 steps), the downward move takes the slack up and the optics
            // sit where the counter says.
            var rig = Build(calibration: Calibration() with { BacklashUpSteps = 150, BacklashVerified = true }, upwardBacklash: 150, start: CalibratedBest - 300);
            using var svc = rig.Service;

            Assert.That(await svc.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(rig.Moves.Take(2), Is.EqualTo(new[] { CalibratedBest + 225, CalibratedBest }), "over the top by 1.5× the backlash, then down");
            Assert.That(rig.CaptureCount(), Is.EqualTo(2), "in focus on shot 2: the optics really are at best");
        }

        [Test]
        public async Task An_upward_reversal_lands_from_above() {
            // The wrong-direction ladder: shot 2 goes DOWN (wrong side), the half-magnitude reversal goes UP
            // from there, so it comes down onto its target from the measured backlash's overshoot.
            var rig = Build(calibration: Calibration() with { BacklashUpSteps = 150, BacklashVerified = true }, realBest: StartPosition + 150, upwardBacklash: 150);
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            Assert.That(rig.Moves[0], Is.LessThan(StartPosition), "shot 2 went down, directly");
            Assert.That(rig.Moves[1] - rig.Moves[2], Is.EqualTo(225), "the reversal came down from 225 above");
            Assert.That(rig.Moves[2], Is.GreaterThan(StartPosition));
        }

        [Test]
        public async Task An_upward_trim_lands_from_above_and_the_return_to_shot_two_is_direct() {
            // Start below best: shot 2 and the +20% trim both go UP (each through the overshoot); the trim reads
            // worse, so the return to shot 2 goes DOWN, directly.
            var rig = Build(calibration: Calibration() with { BacklashUpSteps = 150, BacklashVerified = true }, upwardBacklash: 150, start: CalibratedBest - 300,
                skyHfr: (capture, _) => capture switch { 1 => 3.3, 2 => 1.7, _ => 1.9 });
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            var m = rig.Moves;
            Assert.That(m, Has.Count.EqualTo(5), "shot 2 (over, down), trim (over, down), back to shot 2");
            Assert.Multiple(() => {
                Assert.That(m[0] - m[1], Is.EqualTo(225), "shot 2 from above");
                Assert.That(m[2] - m[3], Is.EqualTo(225), "the trim from above");
                Assert.That(m[3], Is.GreaterThan(m[1]), "the trim went up");
                Assert.That(m[4], Is.EqualTo(m[1]), "back to shot 2, directly");
            });
        }

        [Test]
        public async Task A_landing_at_the_top_of_the_travel_never_overshoots_past_it() {
            var rig = Build(calibration: Calibration() with { BacklashUpSteps = 150, BacklashVerified = true }, upwardBacklash: 150, start: CalibratedBest - 300,
                travel: (0, CalibratedBest + 100));
            using var _ = rig.Service;

            await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(rig.Moves.Max(), Is.LessThanOrEqualTo(CalibratedBest + 100));
        }

        [Test]
        public async Task A_travel_read_fault_restores_and_falls_back_like_any_device_fault() {
            // The travel is read inside the Smart run's fault boundary: a fault there restores the start and
            // hands over to the Classic sweep (which fails on the same fault), never escaping the run.
            var rig = Build(calibration: Calibration(),
                travelRange: _ => Task.FromException<(int Min, int Max)?>(new InvalidOperationException("focuser went away")));
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.False);

            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("smart_focus_error"));
        }

        [Test]
        public async Task Each_smart_shot_reports_its_rim_core_asymmetry() {
            // #1139 — the shot_complete event and the run record carry the shot's asymmetry (this sky: −0.4
            // above best, +0.4 below; the start sits above best).
            var rig = Build(calibration: Calibration(), skyAsymmetry: p => p > CalibratedBest ? -0.4 : 0.4);
            using var _ = rig.Service;

            Assert.That(await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.True);

            var shots = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusShotComplete).ToList();
            Assert.That(shots, Is.Not.Empty);
            Assert.That(shots[0].Payload.GetProperty("asymmetry").GetDouble(), Is.EqualTo(-0.4), "shot 1, above best");
            var recorded = rig.Tracker.Snapshot().Probes.Where(p => p.Phase == "smart").ToList();
            Assert.That(recorded[0].Asymmetry, Is.EqualTo(-0.4));
        }

        [Test]
        public async Task A_starless_smart_shot_reports_no_asymmetry() {
            // The empty feature vector's 0 is not a measurement: the shot event leaves the key out, and the run
            // record (what the pane reads while the shot is current, before the Classic fallback replaces the
            // Smart probes) stores null.
            AutofocusProbeDto? recorded = null;
            AutofocusRunTracker? tracker = null;
            var rig = Build(calibration: Calibration(), starCount: 0, onEvent: type => {
                if (type == WsEventCatalog.AutofocusShotComplete) {
                    recorded = tracker!.Snapshot().Probes.First(p => p.Phase == "smart");
                }
            });
            tracker = rig.Tracker;
            using var _ = rig.Service;

            await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            var shot = rig.Events.First(e => e.Type == WsEventCatalog.AutofocusShotComplete);
            Assert.That(shot.Payload.TryGetProperty("asymmetry", out var _), Is.False, "no stars, no asymmetry");
            Assert.That(recorded, Is.Not.Null);
            Assert.That(recorded!.Asymmetry, Is.Null, "the run record stores none either");
        }

        [Test]
        public void ApproachOvershoot_clears_the_measured_backlash() {
            Assert.Multiple(() => {
                Assert.That(AutofocusSweepService.ApproachOvershoot(100, null), Is.EqualTo(100), "no measurement: one sweep step");
                Assert.That(AutofocusSweepService.ApproachOvershoot(100, 48), Is.EqualTo(100), "a step already clears 1.5× a small backlash");
                Assert.That(AutofocusSweepService.ApproachOvershoot(100, 150), Is.EqualTo(225), "1.5× the measured backlash");
                Assert.That(AutofocusSweepService.ApproachOvershoot(0, null), Is.EqualTo(1), "never zero");
            });
            Assert.That(AutofocusSweepService.BracketMoves(1000, 200, 100, (0, int.MaxValue), approach: 225), Is.EqualTo((800, 1200, 1425)),
                "the + side's overshoot clears the backlash too");
        }

        [Test]
        public void BracketMoves_clamp_to_the_travel() {
            Assert.That(AutofocusSweepService.BracketMoves(1000, 200, 100, (0, int.MaxValue)), Is.EqualTo((800, 1200, 1400)), "unbounded: ± bracket, overshoot one bracket further");
            Assert.That(AutofocusSweepService.BracketMoves(1000, 200, 100, (0, 1250)), Is.EqualTo((800, 1150, 1250)), "near the top: + side one step below the stop, overshoot at the stop");
            Assert.That(AutofocusSweepService.BracketMoves(1000, 200, 100, (0, 1300)), Is.EqualTo((800, 1200, 1300)), "room for the + side but not the full overshoot");
            Assert.That(AutofocusSweepService.BracketMoves(100, 200, 100, (0, 5000)), Is.EqualTo((0, 300, 500)), "the − side stops at the bottom");
        }

        [Test]
        public async Task A_bracket_shot_that_reads_better_than_the_centre_falls_back_to_the_classic_sweep() {
            // Shot 1 passes the stored target, but the + side reads sharper: the stored number lied, so
            // the sweep runs and finds the real focus 200 steps up.
            var rig = Build(realBest: StartPosition + 200, calibration: Calibration(bestPosition: StartPosition),
                skyHfr: (capture, position) => capture switch {
                    1 => 1.5,   // ≤ target at the start position
                    2 => 2.6,   // − bracket (taken first)
                    3 => 1.2,   // + bracket: better than the centre
                    _ => VCurveHfr(position, StartPosition + 200),
                });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("bracket_failed"));
            Assert.That(rig.CaptureCount(), Is.GreaterThan(3), "the classic sweep ran after the bracket");
            Assert.That(rig.Moves[^1], Is.EqualTo(StartPosition + 200).Within(30), "the sweep found the real focus");
        }

        [Test]
        public async Task A_lopsided_bracket_takes_a_vertex_shot_and_keeps_it_when_sharper() {
            // − side 2.6, centre 1.5, + side 2.0 at ±200: the parabola's vertex is +38 steps. Shot 4 there
            // reads 1.3 (< 1.5 × 0.97) so the run ends at 10,188 after a confirmation frame — five shots.
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition),
                skyHfr: (capture, position) => capture switch {
                    1 => 1.5,
                    2 => 2.6,
                    3 => 2.0,
                    4 => 1.3,
                    _ => 1.3,
                });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(5));
            Assert.That(rig.Moves, Is.EqualTo(LopsidedMoves),
                "the vertex is landed from above like every other position");
            var record = rig.Tracker.Snapshot();
            Assert.That(record.FinalPosition, Is.EqualTo(StartPosition + 38));
            Assert.That(record.FinalHfr, Is.EqualTo(1.3).Within(0.01), "the confirmation frame's reading");
            Assert.That(record.Probes.Count(p => p.Phase == "smart"), Is.EqualTo(4));
            Assert.That(record.Fit!.BestPosition, Is.EqualTo(StartPosition + 38).Within(60), "the drawn V is fitted through the shots and bottoms near where the run ended");
            Assert.That(rig.Store.GetFocusCalibration()!.InFocusHfr, Is.EqualTo(1.3).Within(0.001),
                "the confirmation frame beat the calibration's stored in-focus HFR, so the target follows it");
        }

        [Test]
        public async Task A_vertex_shot_that_is_not_sharper_returns_to_the_centre() {
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition),
                skyHfr: (capture, position) => capture switch {
                    1 => 1.5,
                    2 => 2.6,
                    3 => 2.0,
                    4 => 1.49,
                    _ => 1.5,
                });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(5));
            Assert.That(rig.Moves[^2..], Is.EqualTo(new[] { StartPosition + Overshoot, StartPosition }), "back to the centre from above");
            Assert.That(rig.Tracker.Snapshot().FinalPosition, Is.EqualTo(StartPosition));
        }

        /// <summary>The calibration of the 2026-12-15 night: HFR 0.97 at best focus, doubled ±79 steps away.</summary>
        private static FocusCalibrationDto DriftCalibration(int start) =>
            Calibration(bestPosition: start) with { InFocusHfr = 0.968, CurveHalfWidthSteps = 79, BacklashUpSteps = 55, BacklashVerified = true };

        /// <summary>That night's sky around <paramref name="best"/>, for the sweep a refused bracket runs.</summary>
        private static double DriftSky(int position, int best) =>
            0.954 * Math.Sqrt(1 + 3 * Math.Pow((position - best) / 79.0, 2));

        [TestCase(55156, 1.039, 1.264, 2.381, 55128)] // 02:34, the temperature trigger
        [TestCase(55133, 1.010, 1.227, 2.446, 55104)] // 03:48, on Resume
        public async Task A_bracket_made_lopsided_by_temperature_drift_moves_to_its_vertex_in_five_shots(
                int start, double centre, double minus, double plus, int vertex) {
            // 2026-12-15: the focuser stood 24-28 steps off focus, so the near side rose only 1.2x while the
            // far side rose 2.3x. Both brackets were refused and cost a 25-shot sweep each, which then chose a
            // position within 6 steps of the vertex these three shots already gave.
            var rig = Build(start: start, calibration: DriftCalibration(start),
                skyHfr: (capture, position) => capture switch {
                    1 => centre,
                    2 => minus,
                    3 => plus,
                    _ => DriftSky(position, vertex),
                });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
            Assert.That(rig.CaptureCount(), Is.EqualTo(5), "centre, both sides, the vertex, the confirmation");
            Assert.That(rig.Moves[^1], Is.EqualTo(vertex).Within(1));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, rig.Moves[^1]);
        }

        [TestCase(0.99, Description = "1 % sharper")]
        [TestCase(1.02, Description = "2 % worse: inside the shot-to-shot noise")]
        public async Task A_drift_lopsided_bracket_rests_on_its_vertex_when_the_shot_there_reads_about_as_sharp(double ratio) {
            // The weak side rose under 1.3x: the curve says the centre is off focus. One frame within the noise
            // must not send the focuser back there.
            var rig = Build(start: 55133, calibration: DriftCalibration(55133),
                skyHfr: (capture, _) => capture switch { 1 => 1.010, 2 => 1.227, 3 => 2.446, _ => 1.010 * ratio });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(5));
            Assert.That(rig.Tracker.Snapshot().FinalPosition, Is.EqualTo(55104).Within(1));
        }

        [TestCase(1.05, 600, Description = "clearly worse than the centre")]
        [TestCase(0.95, 12, Description = "too few stars to trust: a cloud")]
        public async Task A_drift_lopsided_bracket_whose_vertex_shot_does_not_hold_runs_the_full_sweep(double ratio, int vertexStars) {
            var rig = Build(start: 55133, calibration: DriftCalibration(55133),
                skyHfr: (capture, position) => capture switch {
                    1 => 1.010,
                    2 => 1.227,
                    3 => 2.446,
                    4 => 1.010 * ratio,
                    _ => DriftSky(position, 55133),
                },
                skyStars: capture => capture == 4 ? vertexStars : 600);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True, "the sweep finds focus");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("bracket_failed"));
            Assert.That(rig.Tracker.Snapshot().Mode, Is.EqualTo("classic"));
            Assert.That(rig.Moves[^1], Is.EqualTo(55133).Within(5));
        }

        [Test]
        public async Task The_in_focus_target_is_the_measured_hfr_not_the_refitted_minimum() {
            // The sample V bottoms at 1.5, but the sweep MEASURED 1.0 at best focus. A 1.3 px first shot
            // is within 10 % of 1.5 and would have passed as in focus; against the measured 1.0 it is
            // not, so Smart Focus goes on to predict a move (and, with nothing between 1.0 and the
            // 1.5 vertex sample to interpolate on, falls back to the classic sweep).
            var rig = Build(realBest: StartPosition, calibration: Calibration(bestPosition: StartPosition) with { InFocusHfr = 1.0 },
                skyHfr: (capture, position) => capture == 1 ? 1.3 : VCurveHfr(position, StartPosition));
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            var bracketConfirmed = rig.Tracker.Snapshot().Probes.Count(p => p.Phase == "smart") == 3
                && rig.Events.All(e => e.Type != WsEventCatalog.AutofocusFallbackClassic);
            Assert.That(bracketConfirmed, Is.False, "1.3 px must not read as in focus when the sweep measured 1.0");
        }

        [Test]
        public void ParabolaVertexOffset_is_pure() {
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(200, 2.6, 1.5, 2.0), Is.EqualTo(37.5).Within(0.1));
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(200, 2.0, 1.0, 2.0), Is.EqualTo(0));
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(277, 2.602, 1.218, 1.76), Is.EqualTo(60).Within(2), "the 2026-10-03 04:14 run");
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(200, 1.0, 1.5, 1.0), Is.Null, "curves downward: no minimum");
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(0, 2.0, 1.0, 2.0), Is.Null);
        }

        [Test]
        public void ParabolaVertexOffset_fits_the_offsets_reached_when_a_side_is_clamped() {
            // y = 1 + (x − 30)² / 10000, the − side clamped at a travel limit 100 steps out instead of 200.
            static double Y(double x) => 1 + (x - 30) * (x - 30) / 10000;
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(-100, Y(-100), Y(0), 200, Y(200)), Is.EqualTo(30).Within(1e-9));
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(200, Y(-100), Y(0), Y(200)), Is.LessThan(0),
                "treating the clamped side as −200 puts the vertex on the wrong side");
            Assert.That(AutofocusSweepService.ParabolaVertexOffset(0, Y(0), Y(0), 200, Y(200)), Is.Null, "no − side reached");
        }

        [Test]
        public void BracketVerdict_and_BracketOffset_are_pure() {
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 2.0, true, 2.1, true), Is.Null, "both sides clearly worse");
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 0.9, true, 2.1, true), Does.Contain("+ side"));
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 2.0, true, 0.95, true), Does.Contain("− side"));
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 1.1, true, 1.15, true), Does.Contain("no clear rise"));
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 2.0, false, 2.1, true), Does.Contain("too few stars"));
            // 2026-12-15, both brackets a drifted focuser took: one side far up the V, the near side 1.2x.
            Assert.That(AutofocusSweepService.BracketVerdict(1.0105, 2.4455, true, 1.2272, true), Is.Null);
            Assert.That(AutofocusSweepService.BracketVerdict(1.039, 2.381, true, 1.264, true), Is.Null);
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 1.2, true, 2.4, true), Is.Null, "lopsided the other way");
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 2.0, true, 1.05, true), Does.Contain("no clear rise"), "one side flat: not a minimum");
            Assert.That(AutofocusSweepService.BracketVerdict(1.0, 1.25, true, 1.25, true), Does.Contain("no clear rise"), "neither side clearly up");

            Assert.That(AutofocusSweepService.BracketOffset(277.1, Settings()), Is.EqualTo(277));
            Assert.That(AutofocusSweepService.BracketOffset(null, Settings()), Is.EqualTo(200), "100 × 4 / 2");
            Assert.That(AutofocusSweepService.BracketOffset(0.2, Settings()), Is.EqualTo(200), "a degenerate half-width falls back");
        }

        [Test]
        public async Task A_wrong_direction_guess_recovers_by_reversing_with_half_magnitude() {
            // The calibration says best focus is BELOW the start (10 000), but the rig has drifted so the
            // real best is ABOVE it (10 300). Shot 2 (toward 10 000) gets worse; the ladder reverses from
            // the start with half the magnitude (10 150 + 75 = 10 225) — closer to 10 300, improved → done.
            var rig = Build(calibration: Calibration(), realBest: StartPosition + 150);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(3), "shot 1 + wrong-direction shot 2 + reversed shot 3");
            Assert.That(rig.Moves[^1], Is.GreaterThan(StartPosition), "the final position is on the REAL best's side");
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, rig.Moves[^1]);
        }

        [Test]
        public async Task A_diverging_run_restores_the_start_and_falls_back_to_classic() {
            // A scripted sky where EVERY Smart shot after the first is worse (shots 2 and 3 read flat 9.0
            // while shot 1 reads 1.95) — the ladder exhausts, restores the start position, and hands the
            // run to Classic, whose probes then see a normal V-curve about the start.
            var rig = Build(calibration: Calibration(), skyHfr: (capture, position) => capture switch {
                1 => 1.95,           // shot 1 at the start — defocused but predictable
                2 or 3 => 9.0,       // both Smart attempts get dramatically worse
                _ => VCurveHfr(position, StartPosition), // the Classic probes
            });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True, "the Classic fallback completes the run");
            Assert.That(rig.CaptureCount(), Is.EqualTo(3 + 9 + 1 + 2), "3 Smart shots, then the full sweep and its confirmation frame (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("smart_focus_diverged"));
            Assert.That(Types(rig.Events).Count(t => t == WsEventCatalog.AutofocusStarted), Is.EqualTo(1),
                "one run, one started — the hand-off is fallback_classic");
            // The restore-then-sweep is visible in the move history: back at the start before probing.
            Assert.That(rig.Moves, Does.Contain(StartPosition), "the start position is restored before Classic runs");
        }

        [Test]
        public async Task A_diverging_run_with_restore_off_leaves_the_focuser_where_the_ladder_ended() {
            // RestorePositionOnFailure: false — the profile asked for no restores, so the diverged Smart
            // run must NOT move back to the start; Classic simply centers its sweep on where it stands.
            var rig = Build(calibration: Calibration(), restoreOnFailure: false,
                skyHfr: (capture, position) => capture switch {
                    1 => 1.95,
                    2 or 3 => 9.0,
                    _ => VCurveHfr(position, StartPosition),
                });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            // Moves: shot 2, the reversed shot 3, then straight into Classic's overshoot — the third
            // move must NOT be a restore to the start. (Classic may legitimately LAND at the start
            // later; that's it finding real focus, not a restore.)
            Assert.That(rig.Moves.Take(3), Does.Not.Contain(StartPosition),
                "with restore off, the ladder must hand over without moving back to the pre-Smart position");
            Assert.That(Types(rig.Events).Count(t => t == WsEventCatalog.AutofocusFallbackClassic), Is.EqualTo(1));
        }

        [Test]
        public async Task An_improved_but_missed_shot_two_takes_one_trim_shot_and_keeps_the_better_position() {
            // Scripted: shot 1 reads 1.95 (needs ~150), shot 2 improves to 1.7 but misses the ≤1.575
            // target, the +20% trim shot reads 1.9 (worse than shot 2) → the runner returns to shot 2's
            // position and succeeds in exactly 3 shots.
            int? position2 = null;
            var rig = Build(calibration: Calibration(), skyHfr: (capture, position) => {
                switch (capture) {
                    case 1: return 1.95;
                    case 2: position2 = position; return 1.7;
                    default: return 1.9;
                }
            });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(3), "three shots is the Smart budget — never a fourth");
            Assert.That(position2, Is.Not.Null);
            Assert.That(rig.Moves[^1], Is.EqualTo(position2), "the trim was worse — keep shot 2's position");
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, position2!.Value);
        }

        [Test]
        public async Task A_better_trim_shot_wins_and_closes_the_run_record_there() {
            // Shot 2 improves but misses the target; the trim shot improves further → its position wins.
            int? position3 = null;
            var rig = Build(calibration: Calibration(), skyHfr: (capture, position) => {
                switch (capture) {
                    case 1: return 1.95;
                    case 2: return 1.7;
                    default: position3 = position; return 1.6;
                }
            });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(3));
            Assert.That(position3, Is.Not.Null);
            AssertSmartRunRecorded(rig.Tracker, rig.Events, position3!.Value);
        }

        [Test]
        public async Task A_starless_shot_two_never_fakes_success_and_falls_back() {
            // Clouds roll in between shots: shot 2 detects nothing, so its MedianHFR is 0 — the smallest
            // possible value, which a raw comparison would call "in focus". The gate must fall back instead.
            var rig = Build(calibration: Calibration(), skyStars: capture => capture == 2 ? 0 : 42);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True, "Classic completes the run once the (scripted) sky clears");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("too_few_stars"));
            Assert.That(rig.CaptureCount(), Is.EqualTo(2 + 9 + 1 + 2), "two Smart shots, then the full sweep and its confirmation frame (+2: the §59.7 backlash probe's control and return shots on this zero-backlash focuser)");
        }

        [Test]
        public async Task A_thin_star_trim_shot_keeps_shot_twos_verified_position() {
            // Shot 2 is a real, verified improvement; the ±20% trim shot comes back starless. The runner
            // must treat the untrustworthy trim as "worse" and return to shot 2's known-good position.
            int? position2 = null;
            var rig = Build(calibration: Calibration(),
                skyHfr: (capture, position) => {
                    switch (capture) {
                        case 1: return 1.95;
                        case 2: position2 = position; return 1.7; // improved, missed the ≤1.575 target
                        default: return 0.0;                       // starless trim shot
                    }
                },
                skyStars: capture => capture == 3 ? 0 : 42);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(3));
            Assert.That(rig.Moves[^1], Is.EqualTo(position2), "the starless trim must not win the comparison");
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
            AssertSmartRunRecorded(rig.Tracker, rig.Events, position2!.Value);
        }

        [Test]
        public async Task A_device_fault_mid_smart_restores_and_falls_back_to_classic() {
            // The capture/metric path throws on shot 2 (device/comms fault). The Smart boundary must
            // restore the start position, publish the fallback, and let Classic complete the run —
            // never propagate out of RunAutofocusAsync (the meridian-flip executor relies on this).
            var rig = Build(calibration: Calibration(),
                skyHfr: (capture, position) => capture switch {
                    1 => 1.95, // defocused enough that a shot 2 is needed
                    2 => throw new InvalidOperationException("camera link dropped"),
                    _ => VCurveHfr(position, StartPosition),
                });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True, "Classic completes the run after the Smart fault");
            var fallback = rig.Events.Where(e => e.Type == WsEventCatalog.AutofocusFallbackClassic).ToList();
            Assert.That(fallback, Has.Count.EqualTo(1));
            Assert.That(fallback[0].Payload.GetProperty("reason").GetString(), Is.EqualTo("smart_focus_error"));
            Assert.That(rig.Moves, Does.Contain(StartPosition), "the start position is restored before Classic runs");
        }

        [Test]
        public async Task A_diverged_fallback_posts_a_warning_notification() {
            var rig = Build(calibration: Calibration(), skyHfr: (capture, position) => capture switch {
                1 => 1.95,
                2 or 3 => 9.0,
                _ => VCurveHfr(position, StartPosition),
            });
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.Notifications, Has.Count.EqualTo(1), "a diverged ladder is surprising — tell the user");
            Assert.That(rig.Notifications[0].Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(rig.Notifications[0].Message, Does.Contain("diverged"));
        }

        [Test]
        public async Task A_condition_driven_fallback_does_not_notify() {
            // Thin stars (a passing cloud) → Classic quietly completes; a notification per cloud is noise.
            var rig = Build(calibration: Calibration(), starCount: 12, realBest: StartPosition - 150);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.Notifications, Is.Empty, "condition-driven fallbacks stay log + WS-event only");
        }

        // ── §59.2 slice D — mode-aware job progress + the calibration endpoints' store contract ──

        [Test]
        public void Progress_scaling_is_identity_for_a_classic_run() {
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(5, 9, 9), Is.EqualTo(5));
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(9, 9, 9), Is.EqualTo(9));
        }

        [Test]
        public void Progress_scaling_maps_smart_shots_onto_the_job_total() {
            // A Smart run reports 3 shots; the job's denominator is the Classic probe count (9).
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(1, 3, 9), Is.EqualTo(3), "shot 1 ≈ a third done");
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(2, 3, 9), Is.EqualTo(6));
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(3, 3, 9), Is.EqualTo(9));
        }

        [Test]
        public void Progress_scaling_clamps_to_the_job_total() {
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(4, 3, 9), Is.EqualTo(9), "never overshoot the total");
            Assert.That(EquipmentEndpoints.ScaleAutofocusProgress(0.1, 3, 9), Is.EqualTo(1), "a started run is at least 1 tick in");
        }

        [Test]
        public void Recalibrate_clears_the_stored_calibration_so_the_next_run_routes_classic() {
            // The endpoint's whole mechanism (§59.15): Put(null) → §59.1 routing picks Classic →
            // the successful sweep records fresh samples. Prove the store contract end-to-end.
            var store = new InMemoryProfileStore();
            store.PutFocusCalibration(Calibration());
            Assert.That(store.GetFocusCalibration(), Is.Not.Null);

            store.PutFocusCalibration(null); // what POST /api/v1/autofocus/recalibrate does

            Assert.That(store.GetFocusCalibration(), Is.Null, "cleared — the next AF run recalibrates via Classic");
        }

        // ── §59.3/§59.4 slice 4 — the classifier drives the direction when the rig permits ──

        [Test]
        public async Task A_classified_direction_beats_the_heuristic_when_the_rig_drifted_past_calibrated_best() {
            // The rig drifted so the REAL best (10300) is on the far side of the start (10150) from the
            // CALIBRATED best (10000): the old heuristic guesses toward 10000 — wrong — and pays a
            // 3-shot reversal. The calibration arms carry a learned skew signature (−0.4 below best,
            // +0.4 above), the frame at 10150 reads skew −0.4 (below the real best), so the classifier
            // sends the run UP on shot 2 directly: the §59.3 payoff, 2 shots instead of 3.
            var rig = Build(realBest: StartPosition + 150, telescopeType: "sct",
                calibration: SignedCalibration(),
                skySkew: position => position < StartPosition + 150 ? -0.4 : 0.4);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(2), "the classifier read the correct side from one frame");
            Assert.That(rig.Moves[^1], Is.GreaterThan(StartPosition), "moved TOWARD the real best, away from calibrated best");
            var shot1 = rig.Events.First(e => e.Type == WsEventCatalog.AutofocusShotComplete);
            Assert.That(shot1.Payload.GetProperty("direction_source").GetString(), Is.EqualTo("classifier"));
            Assert.That(shot1.Payload.GetProperty("predicted_offset").GetInt32(), Is.GreaterThan(0),
                "the signed §59.15 predicted move rides the shot-1 event");
        }

        [Test]
        public async Task An_other_telescope_type_keeps_the_heuristic_direction() {
            // Identical drifted-rig physics, but the profile declares no optical design: side
            // classification is disabled, the heuristic guesses wrong, and the §59.11 reversal ladder
            // pays one extra shot — exactly the pre-§59.4 behavior.
            var rig = Build(realBest: StartPosition + 150, telescopeType: "other",
                calibration: SignedCalibration(),
                skySkew: position => position < StartPosition + 150 ? -0.4 : 0.4);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(3), "heuristic wrong → one reversal shot");
            var shot1 = rig.Events.First(e => e.Type == WsEventCatalog.AutofocusShotComplete);
            Assert.That(shot1.Payload.GetProperty("direction_source").GetString(), Is.EqualTo("heuristic"));
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
        }

        [Test]
        public async Task A_confidently_wrong_classifier_is_caught_by_the_reversal_ladder() {
            // The stored calibration's sign convention is INVERTED relative to tonight's physics (a
            // changed optical train since calibration): the classifier reads the frame to the wrong arm
            // with full confidence. The §59.11 ladder must absorb it — shot 2 worse → reverse → improved
            // → success in 3 shots, no fallback. A lying classifier costs exactly what a wrong heuristic
            // costs; never more.
            var rig = Build(realBest: StartPosition + 150, telescopeType: "sct",
                calibration: SignedCalibration(belowSkew: 0.4, aboveSkew: -0.4),
                skySkew: position => position < StartPosition + 150 ? -0.4 : 0.4);
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(3));
            Assert.That(rig.Moves[^1], Is.GreaterThan(StartPosition), "the reversal landed on the real best's side");
            Assert.That(Types(rig.Events), Does.Not.Contain(WsEventCatalog.AutofocusFallbackClassic.Token));
        }

        [Test]
        public async Task A_signatureless_calibration_on_an_obstructed_scope_stays_heuristic() {
            // An SCT whose calibration carries no side signature (pre-skew stored data, or a genuinely
            // symmetric sweep): nothing qualifies, the verdict is Unresolved, and the direction falls
            // back to the heuristic — never a guess dressed up as a classification.
            var rig = Build(realBest: CalibratedBest, telescopeType: "sct", calibration: Calibration());
            using var _ = rig.Service;

            var ok = await rig.Service.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(rig.CaptureCount(), Is.EqualTo(2), "heuristic direction is correct here — 2 shots");
            var shot1 = rig.Events.First(e => e.Type == WsEventCatalog.AutofocusShotComplete);
            Assert.That(shot1.Payload.GetProperty("direction_source").GetString(), Is.EqualTo("heuristic"));
        }

        [Test]
        public async Task Smart_success_records_the_autofocus_reference_point() {
            var history = new ImageHistoryService();
            var store = new InMemoryProfileStore();
            store.PutAutofocusSettings(Settings());
            store.PutFocusCalibration(Calibration());

            var position = StartPosition;
            var focuser = new Mock<IFocuserMediator>();
            focuser.Setup(f => f.GetInfo()).Returns(() => new FocuserInfo { Connected = true, Position = position, Temperature = 12.5 });
            focuser.Setup(f => f.MoveFocuser(It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns<int, CancellationToken>((p, _) => { position = p; return Task.FromResult(p); });
            var frames = new Mock<IAnalysisFrameSource>();
            frames.Setup(f => f.CaptureForAnalysisAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new AnalysisFrame(new ushort[16], 4, 4, DateTimeOffset.UnixEpoch));

            using var svc = new AutofocusSweepService(
                store, focuser.Object, frames.Object, history: history,
                metric: (_, _) => {
                    var hfr = VCurveHfr(position, CalibratedBest);
                    return new StarDetectionResult { AverageHFR = hfr, DetectedStars = 42, StarList = Stars(42, hfr) };
                });

            var ok = await svc.RunAutofocusAsync(NoProgress, CancellationToken.None);

            Assert.That(ok, Is.True);
            Assert.That(history.AutofocusPoints, Is.Not.Empty,
                "a Smart success must anchor the §59.5 triggers exactly like a Classic one");
        }
    }
}