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
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// 2026-12-25 rig run: a focuser with 32 steps of play, 120 to 210 steps out of focus. Smart Focus called two blurred
    /// positions focused (13:46, 14:01) and four full searches failed (14:03 to 14:17). The sky here is the V that rig
    /// recorded at 14:22, read from where the optics are, not from what the counter says.
    /// </summary>
    public partial class AutofocusSweepServiceTest {

        // Position, binned HFR, full-resolution HFR and stars of the 14:22 sweep and its re-sweep. Focus is at 1967; before
        // 14:13 the same V sat 92 steps higher.
        private static readonly (int Position, double Binned, double Hfr, int Stars)[] RigV20261225 = [
            (1673, 22.53, 6.72, 32), (1723, 24.46, 7.98, 27), (1773, 17.21, 7.45, 28), (1823, 13.0, 5.05, 70), (1873, 9.04, 4.39, 118),
            (1923, 5.21, 2.68, 177), (1941, 4.77, 1.74, 261), (1957, 4.28, 1.26, 362), (1965, 4.25, 1.19, 363), (1973, 4.25, 1.25, 326),
            (1989, 4.58, 1.63, 206), (2005, 5.35, 2.39, 115), (2021, 6.18, 2.73, 93), (2073, 9.72, 3.25, 55), (2123, 15.45, 5.86, 26),
            (2173, 20.25, 3.96, 44), (2223, 22.35, 6.95, 22), (2273, 28.04, 6.91, 31), (2323, 26.75, 4.22, 65), (2373, 27.29, 4.02, 74)];
        private const int RigFocus = 1967;
        private const int RigPlay = 32;

        private readonly record struct SkyRead(double Hfr, int Stars, double Binned);

        private static SkyRead RigSky(double optics, int focus) {
            var at = Math.Clamp(optics - focus + RigFocus, RigV20261225[0].Position, RigV20261225[^1].Position);
            var i = 1;
            while (RigV20261225[i].Position < at) {
                i++;
            }
            var (a, b) = (RigV20261225[i - 1], RigV20261225[i]);
            var t = (at - a.Position) / (b.Position - a.Position);
            return new SkyRead(a.Hfr + t * (b.Hfr - a.Hfr), (int)(a.Stars + t * (b.Stars - a.Stars)), a.Binned + t * (b.Binned - a.Binned));
        }

        /// <summary>What the rig had stored: 46.7 steps of half-width around 2196, with the HFR to move pairs its Smart shots
        /// showed (2.453 px moved 35 steps, 2.663 px 40 steps).</summary>
        private static FocusCalibrationDto StoredCalibration(int best = 2196) {
            var samples = new List<FocusCalibrationSampleDto> { Sample(best, 1.2) };
            foreach (var (offset, hfr) in StoredArm) {
                samples.Add(Sample(best + offset, hfr));
                samples.Add(Sample(best - offset, hfr));
            }
            return new FocusCalibrationDto(samples, DateTimeOffset.UnixEpoch, null, "L", CurveHalfWidthSteps: 46.7, InFocusHfr: 1.2);
            static FocusCalibrationSampleDto Sample(int position, double hfr) =>
                FocusCalibrationSampleDto.From(position, new FocusFeatureVector(42, hfr, hfr * 2, 0.9, 8, hfr * 2, 0, hfr * 2, 0, 0));
        }

        private static readonly (int Offset, double Hfr)[] StoredArm =
            [(26, 1.961), (27, 2.065), (33, 2.193), (35, 2.453), (40, 2.663), (55, 3.4), (70, 4.2)];

        private sealed record Shot(string Phase, int Counter, double Optics, double Exposure);

        private sealed record RigRun(bool Ok, List<Shot> Shots, List<int> Moves, double Optics, string? Why, List<string> Fallbacks, FocusCalibrationDto? Stored, bool AtLimit) {
            public List<Shot> Of(string phase) => Shots.Where(s => s.Phase == phase).ToList();
        }

        /// <summary>One autofocus run on that rig. <paramref name="sky"/> answers from the optics and the shot; by default
        /// it is the recorded V around <paramref name="focus"/>, except where <paramref name="smart"/> holds what the
        /// rig's own Smart shot read at that counter. The frames are <paramref name="side"/> pixels square.</summary>
        private static async Task<RigRun> RunRig(int start, int focus = RigFocus, FocusCalibrationDto? calibration = null, int stepSize = 10, bool auto = false,
                int play = RigPlay, Dictionary<int, (double Hfr, int Stars)>? smart = null, Func<Shot, int, SkyRead>? sky = null, (int Min, int Max)? travel = null,
                CancellationTokenSource? cancel = null, int side = 4) {
            var store = new InMemoryProfileStore();
            store.PutAutofocusSettings(Settings(steps: 7, stepSize: stepSize, stepSizeAuto: auto));
            if (calibration is not null) {
                store.PutFocusCalibration(calibration);
            }
            var counter = start;
            double optics = start;
            var moves = new List<int>();
            var focuser = new Mock<IFocuserMediator>();
            focuser.Setup(f => f.GetInfo()).Returns(() => new FocuserInfo { Connected = true, Position = counter, Temperature = double.NaN });
            focuser.Setup(f => f.MoveFocuser(It.IsAny<int>(), It.IsAny<CancellationToken>())).Returns<int, CancellationToken>((p, token) => {
                token.ThrowIfCancellationRequested();
                // The optics sit anywhere in [counter − play, counter] and move only when the counter pushes them.
                optics = p > counter ? Math.Max(optics, p - play) : Math.Min(optics, p);
                counter = p;
                moves.Add(p);
                return Task.FromResult(p);
            });
            var tracker = new AutofocusRunTracker();
            var shots = new List<Shot>();
            var frames = new Mock<IAnalysisFrameSource>();
            frames.Setup(f => f.CaptureForAnalysisAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Callback<double, int, CancellationToken>((exposure, _, _) => shots.Add(new Shot(tracker.Snapshot().Phase ?? "", counter, optics, exposure)))
                .ReturnsAsync(new AnalysisFrame(new ushort[side * side], side, side, DateTimeOffset.UnixEpoch));
            SkyRead Now() {
                var shot = shots[^1];
                var read = sky?.Invoke(shot, shots.Count - 1) ?? RigSky(shot.Optics, focus);
                if (smart is not null && shot.Phase == "smart" && smart.TryGetValue(shot.Counter, out var recorded)) {
                    read = read with { Hfr = recorded.Hfr, Stars = recorded.Stars };
                }
                // Frame to frame the rig's binned readings differed by about 1 %. A longer frame finds half as many stars again.
                return read with { Binned = read.Binned * (1 + 0.004 * ((shots.Count * 7 % 5) - 2)), Stars = shot.Exposure > 2 ? read.Stars * 3 / 2 : read.Stars };
            }
            var fallbacks = new List<string>();
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Callback<WsEvent, JsonElement, CancellationToken>((type, payload, _) => {
                    if (type == WsEventCatalog.AutofocusFallbackClassic) {
                        fallbacks.Add(payload.GetProperty("reason").GetString()!);
                    }
                })
                .Returns(Task.CompletedTask);
            using var svc = new AutofocusSweepService(store, focuser.Object, frames.Object, ws: ws.Object, tracker: tracker,
                metric: (_, _) => {
                    var read = Now();
                    return Result(read.Hfr, read.Stars, Enumerable.Range(0, read.Stars).Select(_ => new DetectedStar {
                        HFR = read.Hfr, FWHM = read.Hfr * 2, Roundness = 0.9, PeakToBackground = 8, DonutOuterDiameter = read.Hfr * 2,
                    }).ToList());
                },
                coarseMetric: (_, _) => Now().Binned,
                travelRange: travel is null ? null : _ => Task.FromResult(travel));
            var ok = false;
            try {
                ok = await svc.RunAutofocusAsync(NoProgress, cancel?.Token ?? CancellationToken.None);
            } catch (OperationCanceledException) when (cancel is not null) {
            }
            return new RigRun(ok, shots, moves, optics, svc.LastFailure?.Reason, fallbacks, store.GetFocusCalibration(), svc.LastFailure?.AtFocuserLimit ?? false);
        }

        private static Dictionary<int, (double Hfr, int Stars)> SmartReads(string recorded) => recorded.Split(' ').Select(r => r.Split(':')).ToDictionary(
            r => int.Parse(r[0], System.Globalization.CultureInfo.InvariantCulture),
            r => (double.Parse(r[1], System.Globalization.CultureInfo.InvariantCulture), int.Parse(r[2], System.Globalization.CultureInfo.InvariantCulture)));

        [TestCase(2212, 2059, "2212:2.453:144 2177:2.876:131 2229:2.211:185", Description = "13:46, reported focused at 2229")]
        [TestCase(2229, 2059, "2229:2.663:34 2189:2.092:33 2181:1.388:30", Description = "14:01, reported focused at 2181")]
        [TestCase(2173, 1967, "2173:1.961:44 2199:1.244:28", Description = "14:17, the longer frame then makes it 42 stars")]
        public async Task Smart_focus_does_not_trust_small_stars_on_a_frame_far_out_of_focus(int start, int focus, string recorded) {
            var run = await RunRig(start, focus, StoredCalibration(), stepSize: 50, auto: true, smart: SmartReads(recorded));

            Assert.Multiple(() => {
                Assert.That(run.Of("smart"), Has.Count.EqualTo(1), "the first shot already says so");
                Assert.That(run.Fallbacks.Single(), Is.EqualTo("outside_calibrated_range"));
                Assert.That(run.Ok, Is.True);
                Assert.That(run.Optics, Is.EqualTo(focus).Within(12), "the full search finds focus");
            });
        }

        [Test]
        public async Task A_few_sharp_looking_blobs_far_out_of_focus_get_no_longer_exposure() {
            // 14:17: 28 "stars" at 1.24 px, 230 steps out. A longer frame finds enough of them to pass the star count.
            var run = await RunRig(2199, calibration: StoredCalibration(), stepSize: 50, auto: true, smart: SmartReads("2199:1.244:28"));

            Assert.That(run.Shots.Select(s => s.Exposure), Is.All.EqualTo(2.0));
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }

        [Test]
        public async Task A_longer_frame_that_shows_big_blurred_stars_is_not_kept() {
            // The short frame has too few stars to bin, so nothing says it is far out; the longer one does.
            var run = await RunRig(2199, calibration: StoredCalibration(), stepSize: 50, auto: true, sky: (shot, index) => index switch {
                0 => new SkyRead(1.244, 28, double.PositiveInfinity),
                1 => new SkyRead(1.244, 28, 20.0),
                _ => RigSky(shot.Optics, RigFocus),
            });

            Assert.That(string.Join(" ", run.Shots.Take(3).Select(s => s.Exposure)), Is.EqualTo("2 4 2"));
            Assert.That(run.Fallbacks.Single(), Is.EqualTo("too_few_stars"));
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }

        [TestCase(1.133, 4, 5, Description = "15:02")]
        [TestCase(1.108, 5, 7, Description = "15:03, whose uneven bracket asks for a shot at its vertex")]
        public async Task The_healthy_smart_runs_of_2026_12_25_take_no_more_frames_and_moves(double centre, int frames, int moves) {
            var recorded = centre < 1.12 ? "1970:1.108:216 1931:2.253:133 2009:1.838:72 1974:1.171:208" : "1970:1.133:277 1931:2.166:158 2009:2.165:84";
            var run = await RunRig(1970, calibration: StoredCalibration(1970) with { CurveHalfWidthSteps = 38.8, InFocusBinnedHfr = 4.25 },
                stepSize: 50, auto: true, smart: SmartReads(recorded));

            Assert.That(run.Ok, Is.True);
            Assert.That((run.Shots.Count, run.Moves.Count, run.Fallbacks.Count), Is.EqualTo((frames, moves, 0)), string.Join(" ", run.Moves));
        }

        [TestCase(9.0, 6.5, true, Description = "a long focal length: 9 px is near where focus reads 6.5")]
        [TestCase(8.7, null, false, Description = "no stored binned value: twice what a 1.2 px star reads binned")]
        [TestCase(double.PositiveInfinity, null, true, Description = "sharp faint stars vanish in the binned frame")]
        public async Task Smart_focus_judges_the_blur_by_what_this_rig_reads_in_focus(double binned, double? inFocusBinned, bool trusted) {
            var run = await RunRig(2196, focus: 2196, calibration: StoredCalibration() with { InFocusBinnedHfr = inFocusBinned }, stepSize: 50, auto: true,
                sky: (shot, _) => RigSky(shot.Optics, 2196) with { Binned = binned });

            Assert.That(run.Fallbacks, Has.Count.EqualTo(trusted ? 0 : 1));
        }

        // Steps from focus, HFR, stars on a 500 pixel square and binned HFR of two rendered Milky Way fields: one whose
        // stars all have about the same brightness, and one with many more faint ones. In the bins the stars run together,
        // so the binned reading is as high in focus as far out of it.
        private const int CrowdedSide = 500;
        private static readonly (int Offset, double Hfr, int Stars, double Binned)[] EvenField =
            [(0, 1.73, 138, 9.3), (10, 1.91, 136, 9.7), (30, 2.55, 131, 9.5), (50, 3.39, 93, 9.9), (70, 4.30, 61, 10.7), (200, 7.0, 6, 13.5)];
        private static readonly (int Offset, double Hfr, int Stars, double Binned)[] FaintField =
            [(0, 1.35, 392, 8.8), (10, 1.48, 330, 8.5), (30, 2.13, 158, 8.3), (50, 3.15, 79, 7.6), (70, 4.05, 47, 7.1), (200, 7.0, 9, 13.5)];

        private static SkyRead CrowdedSky((int Offset, double Hfr, int Stars, double Binned)[] field, double offset) {
            var at = Math.Min(Math.Abs(offset), field[^1].Offset);
            var i = 1;
            while (field[i].Offset < at) {
                i++;
            }
            var (a, b) = (field[i - 1], field[i]);
            var t = (at - a.Offset) / (b.Offset - a.Offset);
            return new SkyRead(a.Hfr + t * (b.Hfr - a.Hfr), (int)(a.Stars + t * (b.Stars - a.Stars)), a.Binned + t * (b.Binned - a.Binned));
        }

        private static FocusCalibrationDto CrowdedCalibration((int Offset, double Hfr, int Stars, double Binned)[] field, double? inFocusBinned) =>
            new(Enumerable.Range(-7, 15).Select(i => CrowdedSky(field, i * 10).Hfr is var hfr
                ? FocusCalibrationSampleDto.From(RigFocus + i * 10, new FocusFeatureVector(60, hfr, hfr * 2, 0.9, 8, hfr * 2, 0, hfr * 2, 0, 0)) : null!).ToList(),
                DateTimeOffset.UnixEpoch, null, "L", CurveHalfWidthSteps: 45, InFocusHfr: field[0].Hfr, InFocusBinnedHfr: inFocusBinned);

        [TestCase(0)]
        [TestCase(5)]
        [TestCase(-30)]
        public async Task The_full_search_finds_focus_in_a_crowded_star_field(int start) {
            // Never measured before. The outer probes find under one star per 4000 px, the sharpest one many more.
            var run = await RunRig(RigFocus + start, play: 0, side: CrowdedSide, sky: (shot, _) => CrowdedSky(EvenField, shot.Optics - RigFocus));

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }

        [TestCase(false, null, 0, Description = "measured before the binned value was stored")]
        [TestCase(false, 4.3, 10, Description = "measured in a sparse field")]
        [TestCase(true, null, 0)]
        [TestCase(true, 4.3, -5)]
        public async Task Smart_focus_trusts_its_shots_in_a_crowded_star_field(bool faint, double? inFocusBinned, int start) {
            var field = faint ? FaintField : EvenField;
            var run = await RunRig(RigFocus + start, calibration: CrowdedCalibration(field, inFocusBinned), stepSize: 50, auto: true, play: 0, side: CrowdedSide,
                sky: (shot, _) => CrowdedSky(field, shot.Optics - RigFocus));

            Assert.That((run.Ok, run.Fallbacks.Count), Is.EqualTo((true, 0)), run.Why);
            Assert.That(run.Shots, Has.Count.LessThanOrEqualTo(5));
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }

        [Test]
        public async Task A_crowded_field_far_out_of_focus_is_still_refused() {
            // Small blobs on the blurred stars of a dense field, twice as many as rendered fields break up into.
            var run = await RunRig(2181, calibration: StoredCalibration(), play: 0, side: CrowdedSide,
                sky: (shot, _) => new SkyRead(1.5 + 0.0004 * Math.Pow(shot.Optics - 2181, 2), 40, 20.0 + Math.Min(2.0, 0.15 * Math.Abs(shot.Optics - 2181))));

            Assert.That(run.Fallbacks.Single(), Is.EqualTo("outside_calibrated_range"));
            Assert.That(run.Ok, Is.False);
            Assert.That(run.Why, Does.StartWith("the stars are still big and blurred at the best position found (2181)"));
        }

        [TestCase(3187, 2400, true, Description = "a dense field in focus")]
        [TestCase(2151, 2400, true, Description = "the same field half a sweep out, where Smart Focus takes its check shots")]
        [TestCase(185, 1200, false, Description = "the most blobs on a blurred frame of 2026-12-25, even on a small sensor")]
        [TestCase(25000, 2900, false, Description = "that many are noise")]
        [TestCase(60, 200, false, Description = "a frame too small to bin has no bins to crowd")]
        public void A_field_is_crowded_by_the_stars_full_resolution_finds_in_it(int stars, int side, bool expected) =>
            Assert.That(AutofocusSweepService.Crowded(stars, side, side), Is.EqualTo(expected));

        // Steps from focus, HFR and binned HFR of a rendered field at a long focal length: 4.75 px in focus.
        private static readonly (int Offset, double Hfr, double Binned)[] BigStars =
            [(0, 4.75, 6.27), (32, 5.08, 6.91), (64, 6.01, 8.24), (96, 7.22, 10.27), (128, 9.98, 12.70), (160, 12.9, 15.18), (320, 25.0, 27.0)];

        private static SkyRead BigStarSky(double offset) {
            var at = Math.Min(Math.Abs(offset), BigStars[^1].Offset);
            var i = 1;
            while (BigStars[i].Offset < at) {
                i++;
            }
            var (a, b) = (BigStars[i - 1], BigStars[i]);
            var t = (at - a.Offset) / (b.Offset - a.Offset);
            return new SkyRead(a.Hfr + t * (b.Hfr - a.Hfr), 60, a.Binned + t * (b.Binned - a.Binned));
        }

        [TestCase(6)]
        [TestCase(18)]
        [TestCase(-30)]
        public async Task Smart_focus_confirms_focus_on_a_telescope_with_big_stars(int start) {
            // The limit is 12.5 px. The check shots, a half-width of 123 steps out, read about as much.
            var samples = Enumerable.Range(-7, 15).Select(i => BigStarSky(i * 26).Hfr is var hfr
                ? FocusCalibrationSampleDto.From(RigFocus + i * 26, new FocusFeatureVector(60, hfr, hfr * 2, 0.9, 8, hfr * 2, 0, hfr * 2, 0, 0)) : null!).ToList();
            var run = await RunRig(RigFocus + start, stepSize: 50, auto: true, sky: (shot, _) => BigStarSky(shot.Optics - RigFocus),
                calibration: new FocusCalibrationDto(samples, DateTimeOffset.UnixEpoch, null, "L", CurveHalfWidthSteps: 123, InFocusHfr: 4.75, InFocusBinnedHfr: 6.27));

            Assert.That((run.Ok, run.Fallbacks.Count), Is.EqualTo((true, 0)), run.Why);
            Assert.That(run.Shots, Has.Count.LessThanOrEqualTo(5));
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(15), "an eighth of the half-width");
        }

        [TestCase(4.25, 1.7, Description = "the check shots read small stars on a blurred frame")]
        [TestCase(double.PositiveInfinity, 2.6, Description = "the binned frame shows nothing at the centre, so that may be far out too")]
        public async Task A_check_shot_far_out_of_focus_does_not_confirm_focus(double centreBinned, double sideHfr) {
            var run = await RunRig(RigFocus, calibration: StoredCalibration(RigFocus), stepSize: 50, auto: true, sky: (shot, index) => index switch {
                0 => new SkyRead(1.2, 60, centreBinned),
                1 or 2 => new SkyRead(sideHfr, 60, 20.0),
                _ => RigSky(shot.Optics, RigFocus),
            });

            Assert.That(run.Fallbacks.Single(), Is.EqualTo("bracket_failed"));
        }

        [TestCase(null, null, null, 8.54, Description = "nothing known")]
        [TestCase(null, null, 5.0, 12.81, Description = "a rig never measured, by the sharpest reading of this run")]
        [TestCase(null, 1.2, 5.0, 8.35, Description = "an older calibration, by its in-focus HFR")]
        [TestCase(6.5, 5.0, null, 13.0, Description = "the measured value")]
        [TestCase(10.0, 1.2, null, 10.86, Description = "measured in a crowded field: no more than 1.3 times what 1.2 px stars read")]
        [TestCase(0.0, 0.0, null, 8.54, Description = "junk counts as unknown")]
        public void The_far_out_limit_is_twice_what_the_rig_reads_in_focus(double? binned, double? inFocus, double? sharpest, double expected) =>
            Assert.That(AutofocusSweepService.FarOutLimit(new FocusCalibrationDto([], DateTimeOffset.UnixEpoch, null, null,
                InFocusHfr: inFocus, InFocusBinnedHfr: binned), sharpest), Is.EqualTo(expected).Within(0.01));

        [TestCase(Sweep1425, 4.25, Description = "across focus")]
        [TestCase("1951:4.4 1959:4.3 1967:inf 1975:4.3 1983:4.5", null, Description = "binning lost the sharpest stars")]
        [TestCase("1927:inf 1951:4.4 1959:4.3 1967:4.25 1975:4.3", 4.25, Description = "a probe further out lost its stars")]
        [TestCase("1951:NaN 1959:NaN 1967:NaN", null, Description = "not measured")]
        public void What_the_rig_reads_in_focus_comes_from_a_sweep_that_saw_stars_there(string readings, double? expected) =>
            Assert.That(AutofocusSweepService.InFocusBinned(Readings(readings), focus: 1966.4, stepSize: 8), Is.EqualTo(expected));

        [Test]
        public async Task A_sweep_whose_stars_vanish_in_the_bins_near_focus_does_not_loosen_the_next_limit() {
            // A narrowband filter: the binned frames show no stars within 45 steps of focus, so the lowest reading left is 5.3 px.
            var first = await RunRig(RigFocus, stepSize: 50, auto: true,
                sky: (shot, _) => RigSky(shot.Optics, RigFocus) is var read && Math.Abs(shot.Optics - RigFocus) < 45 ? read with { Binned = double.PositiveInfinity } : read);
            Assert.That((first.Ok, first.Stored!.InFocusBinnedHfr), Is.EqualTo((true, (double?)null)), first.Why);

            // The next Smart run starts 95 steps out, on the small blobs of the night.
            var run = await RunRig(RigFocus + 95, calibration: StoredCalibration(RigFocus + 40) with { InFocusBinnedHfr = first.Stored.InFocusBinnedHfr }, stepSize: 50, auto: true,
                smart: SmartReads("2062:2.453:144 2027:1.388:30 2020:1.5:30"));

            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }

        [Test]
        public async Task A_narrowband_sweep_that_reads_only_its_blurred_end_in_the_bins_is_on_focus() {
            // The binned frames show no stars within 90 steps of focus: of the second sweep only the three lowest probes have a
            // binned reading, just over the limit. Full resolution measures all fifteen.
            var run = await RunRig(RigFocus + 30, stepSize: 50, auto: true,
                sky: (shot, _) => RigSky(shot.Optics, RigFocus) is var read && Math.Abs(shot.Optics - RigFocus) < 90 ? read with { Binned = double.PositiveInfinity } : read);

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
            Assert.That(run.Of("sweep"), Has.Count.EqualTo(30), "the wide first sweep and the one sized from it");
        }

        [TestCase(2181, 2059, Description = "14:03, 14:06 and 14:09")]
        [TestCase(2173, 1967, Description = "14:17")]
        [TestCase(2323, 1967, Description = "the flat top of the V: both neighbours read 2 to 5 % worse")]
        [TestCase(2380, 1967, Description = "beyond it: the neighbours differ by noise only, which is no direction")]
        [TestCase(1710, 1967, Description = "the lower side")]
        public async Task The_full_search_finds_focus_where_the_searches_of_2026_12_25_failed(int start, int focus) {
            var run = await RunRig(start, focus);

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Optics, Is.EqualTo(focus).Within(12));
        }

        [TestCase(2181, null, 70, Description = "never measured: the half-width of the sweep")]
        [TestCase(2181, 32.0, 48, Description = "measured and verified: 1.5 times the play")]
        public async Task Every_probe_of_the_search_is_photographed_where_the_counter_says(int start, double? measured, int approach) {
            var calibration = measured is null ? null
                : new FocusCalibrationDto([], DateTimeOffset.UnixEpoch, null, null, BacklashUpSteps: measured, BacklashVerified: true);
            var run = await RunRig(start, 2059, calibration);

            Assert.That(run.Moves[0], Is.EqualTo(start + approach));
            var search = run.Shots.Where(s => s.Phase is "coarse" or "sweep").ToList();
            Assert.That(search.Select(s => s.Optics), Is.EqualTo(search.Select(s => (double)s.Counter)));
        }

        [Test]
        public async Task The_final_position_takes_up_play_that_was_never_measured() {
            // A 10-step overshoot, one step of this sweep, leaves the optics 22 steps short of the focus it reports.
            var run = await RunRig(RigFocus);

            Assert.That(run.Of("confirming").Single(), Is.EqualTo(new Shot("confirming", run.Moves[^1], run.Moves[^1], 2.0)));
        }

        [Test]
        public async Task A_failed_run_puts_the_optics_back_on_the_start_not_only_the_counter() {
            // Clouds arrive with the sweep: no star is measurable any more.
            var run = await RunRig(2000, sky: (shot, _) => shot.Phase == "coarse" && shot.Counter >= 1990 ? RigSky(shot.Optics, 2000) : new SkyRead(0, 0, double.PositiveInfinity));

            Assert.That(run.Ok, Is.False);
            Assert.That((run.Moves[^1], run.Optics), Is.EqualTo((2000, 2000.0)));
        }

        [TestCase(50)]
        [TestCase(10, Description = "a step shorter than the play: one step of overshoot leaves the optics 22 steps short")]
        public async Task A_cancelled_smart_run_puts_the_optics_back_on_the_start_too(int stepSize) {
            using var cancel = new CancellationTokenSource();
            var run = await RunRig(2000, focus: 2000, calibration: StoredCalibration(2000), stepSize: stepSize, auto: true, cancel: cancel, sky: (shot, index) => {
                if (index == 1) {
                    cancel.Cancel(); // while the shot below the start is measured
                }
                return RigSky(shot.Optics, 2000);
            });

            Assert.That(run.Shots.Select(s => s.Phase), Is.EqualTo(Enumerable.Repeat("smart", 2)));
            Assert.That((run.Moves[^1], run.Optics), Is.EqualTo((2000, 2000.0)));
        }

        [TestCase(35)]
        [TestCase(60)]
        public async Task A_smart_run_from_below_focus_is_photographed_where_the_counter_says(int below) {
            var run = await RunRig(2059 - below, focus: 2059, calibration: StoredCalibration(2059), stepSize: 10, auto: true);

            Assert.That((run.Ok, run.Fallbacks.Count), Is.EqualTo((true, 0)), run.Why);
            Assert.That(run.Shots[^1].Optics, Is.EqualTo(run.Shots[^1].Counter));
            Assert.That(run.Optics, Is.EqualTo(2059).Within(12));
        }

        // The binned readings of two failed sweeps and of the good re-sweep, top probe first.
        private const string Sweep1403 = "2261:18.16 2251:18.74 2241:17.62 2231:16.31 2221:15.82 2211:14.6 2201:13.53 2191:12.52 2181:11.08 2171:10.51 2161:9.62 2151:8.73 2141:8.25 2131:7.47 2121:6.91";
        private const string Sweep1417 = "2273:25.03 2263:20.57 2253:23.8 2243:22.75 2233:21.32 2223:20.14 2213:20.01 2203:19.51 2193:19.86 2183:18.59 2173:19.17 2163:18.58 2153:18.35 2143:17.11 2133:16.15";
        private const string Sweep1425 = "2029:6.48 2021:6.18 2013:5.93 2005:5.35 1997:5.06 1989:4.58 1981:4.29 1973:4.25 1965:4.25 1957:4.28 1949:4.4 1941:4.77 1933:5.11 1925:5.3 1917:5.58";

        [TestCase(Sweep1417, 2133, true, Description = "every reading far out")]
        [TestCase(Sweep1403, 2121, false, Description = "still falling at the lower edge")]
        [TestCase(Sweep1425, null, null, Description = "across focus")]
        [TestCase("100:14 200:12 300:10 400:12 500:14", null, null, Description = "a V of big stars: focus on a rig not measured yet")]
        [TestCase("100:11 200:10.4 300:10 400:10.3 500:11", 300, true, Description = "far out, a dip as small as the noise is no V")]
        [TestCase("100:4 200:5 300:6 400:8 500:inf", null, null, Description = "binning lost the stars of one probe: they may be the sharp ones")]
        [TestCase("100:4 200:9", null, null, Description = "too few readings to say")]
        [TestCase("70:9.9 80:9.4 90:8.9 100:inf 110:inf 120:inf 130:inf", null, null, Description = "the V falls into the probes a narrowband filter hides")]
        [TestCase("70:inf 80:inf 90:inf 100:inf 110:8.9 120:9.4 130:9.9", null, null, Description = "the same from the other side")]
        [TestCase("70:9.2 80:9.4 90:9.6 100:inf 110:inf 120:inf 130:inf", 70, true, Description = "lost beyond the highest reading: discs too big for the bins")]
        [TestCase("70:20 80:19 90:18 100:inf 110:inf 120:inf 130:inf", 90, true, Description = "far over the limit, where the small stars are false")]
        [TestCase("70:9.9 80:9.4 90:8.9 100:8.8 110:inf 120:inf 130:inf", 100, true, Description = "most probes kept their stars")]
        public void A_sweep_reached_focus_only_when_its_binned_readings_say_so(string readings, int? position, bool? far) {
            var missed = AutofocusSweepService.StillOutOfFocus(Readings(readings), farLimit: 8.35);

            Assert.That(missed is { } m ? ((int?)m.Position, (bool?)m.Far) : (null, null), Is.EqualTo((position, far)));
        }

        private static List<(int Position, double Binned)> Readings(string readings) => readings.Split(' ').Select(r => r.Split(':')).Select(r => (
            int.Parse(r[0], System.Globalization.CultureInfo.InvariantCulture),
            r[1] == "inf" ? double.PositiveInfinity : double.Parse(r[1], System.Globalization.CultureInfo.InvariantCulture))).ToList();

        [Test]
        public async Task A_good_looking_curve_on_big_blurred_stars_is_not_a_success() {
            // Full resolution shows a V (as it can on blobs), the binned frames read 20 px everywhere, a little less at the start.
            var run = await RunRig(2181, sky: (shot, _) => new SkyRead(1.5 + 0.0004 * Math.Pow(shot.Optics - 2181, 2), 60,
                20.0 + Math.Min(2.0, 0.15 * Math.Abs(shot.Optics - 2181))));

            Assert.That(run.Ok, Is.False);
            Assert.That(run.Why, Is.EqualTo("the stars are still big and blurred at the best position found (2181) — move the focuser until the stars look like small dots, then run autofocus again"));
            Assert.That(run.Of("sweep"), Has.Count.EqualTo(15), "nowhere better to look, so no second sweep");
        }

        [Test]
        public async Task A_sweep_that_never_left_the_blur_sends_the_search_on_from_its_best_position() {
            // The first search is fooled into keeping its start, 214 steps out: both neighbours read worse.
            var run = await RunRig(2181, sky: (shot, index) => index < 3 ? RigSky(shot.Optics, RigFocus) with { Binned = shot.Counter == 2181 ? 18 : 21 } : RigSky(shot.Optics, RigFocus));

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
            Assert.That(run.Of("sweep"), Has.Count.EqualTo(30), "the second sweep is on focus already");
            Assert.That(run.Of("coarse")[3].Counter, Is.EqualTo(2111), "from the bottom of the first sweep");
        }

        [Test]
        public async Task Clouds_during_the_second_search_are_named_and_not_the_focuser() {
            // As above, but the sky closes after the first sweep: moving the focuser by hand would spoil a good rig.
            var run = await RunRig(2181, sky: (shot, index) => index < 3 ? RigSky(shot.Optics, RigFocus) with { Binned = shot.Counter == 2181 ? 18 : 21 }
                : index < 3 + 15 ? RigSky(shot.Optics, RigFocus) : new SkyRead(0, 0, double.PositiveInfinity));

            Assert.That(run.Ok, Is.False);
            Assert.That(run.Why, Is.EqualTo("no measurable stars at 2111 or ±70 in frames of up to 4 s — check for clouds or a cover, or rough-focus by hand"));
        }

        [Test]
        public async Task A_sweep_whose_stars_still_shrink_at_the_edge_is_followed_there() {
            // Focus moves 60 steps down after the search (it moved about 90 that night), and full resolution shows a false V in the window.
            var run = await RunRig(RigFocus, sky: (shot, index) => shot.Phase == "coarse" ? RigSky(shot.Optics, RigFocus)
                : index < 3 + 15 ? RigSky(shot.Optics, RigFocus - 70) with { Hfr = 1.5 + 0.0004 * Math.Pow(shot.Optics - RigFocus, 2), Stars = 60 }
                : RigSky(shot.Optics, RigFocus - 70));

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Of("sweep"), Has.Count.EqualTo(30), "one sweep more");
            Assert.That(run.Optics, Is.EqualTo(RigFocus - 70).Within(12));
        }

        [Test]
        public async Task At_the_end_of_the_travel_a_sweep_that_still_falls_leaves_it_to_the_fit() {
            // Focus 8 steps above the focuser's zero: the binned V only falls inside the window, and no sweep can go lower.
            static double Blur(double optics) => Math.Sqrt(1 + 3 * Math.Pow((optics - 8) / 38.8, 2));
            var run = await RunRig(150, stepSize: 20, travel: (0, 5000), sky: (shot, _) => new SkyRead(1.2 * Blur(shot.Optics), 60, 4.25 * Blur(shot.Optics)));

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Optics, Is.EqualTo(8).Within(5));
        }

        [TestCase(100)]
        [TestCase(0, Description = "the start is the end: it has a neighbour on one side only")]
        public async Task Focus_beyond_the_end_of_the_travel_is_blamed_on_the_travel(int start) {
            // Focus 120 steps below the focuser's zero: every reading is far out and the best one sits at 0.
            var run = await RunRig(start, focus: -120, travel: (0, 5000), calibration: new FocusCalibrationDto([], DateTimeOffset.UnixEpoch, null, null, InFocusHfr: 1.2));

            Assert.That((run.Ok, run.AtLimit), Is.EqualTo((false, true)));
            Assert.That(run.Why, Is.EqualTo("the sharpest position is at the end of the focuser's travel (0) and focus is beyond it — re-zero the focuser or move the camera in or out by hand"));
        }

        [TestCase(false, "lower the step size, or re-zero")]
        [TestCase(true, "re-zero", Description = "Ara chose the step size")]
        public async Task Focus_too_close_to_the_end_of_the_travel_says_so_and_not_clouds(bool auto, string fix) {
            // Focus 40 steps below the top: the sweep cannot reach far enough past it.
            var run = await RunRig(RigFocus - 20, auto: auto, travel: (0, RigFocus + 40));

            Assert.That((run.Ok, run.AtLimit), Is.EqualTo((false, true)));
            Assert.That(run.Why, Is.EqualTo($"focus (near 1967) is too close to the end of the focuser's travel (2007) to measure both sides of it — {fix} the focuser or move the camera in or out by hand"));
        }

        [TestCase(30, 9, Description = "the flat wings put a good-looking fit 38 steps beside the V")]
        [TestCase(50, 8, Description = "the wide first step, with automatic sizing off")]
        public async Task A_step_too_wide_for_the_telescope_is_named_and_not_the_sky(int stepSize, int fits) {
            var run = await RunRig(RigFocus, stepSize: stepSize);

            Assert.That((run.Ok, run.AtLimit), Is.EqualTo((false, false)));
            Assert.That(run.Why, Is.EqualTo($"the step size of {stepSize} is too wide for this telescope (about {fits} fits) — turn on Settings → Imaging → Autofocus → Automatic step size, then run autofocus again"));
        }

        [Test]
        public async Task The_same_blur_everywhere_fails_with_what_to_do_and_no_sweep() {
            var run = await RunRig(2181, sky: (_, _) => new SkyRead(2.2, 60, 20.0));

            Assert.That(run.Ok, Is.False);
            Assert.That(run.Why, Is.EqualTo("the stars are big and blurred everywhere from 1621 to 2741 — move the focuser until the stars look like small dots, then run autofocus again"));
            Assert.That(run.Of("sweep"), Is.Empty);
        }

        [TestCase(10, 0.4)]
        [TestCase(50, 2.0, Description = "readings that double from one probe to the next do not make the step too wide")]
        public async Task A_curve_without_a_minimum_says_what_to_check(int stepSize, double swing) {
            // Every probe near focus and measurable, in no order.
            var run = await RunRig(RigFocus, stepSize: stepSize, sky: (shot, _) => new SkyRead(1.5 + swing * (Math.Abs(shot.Counter) / stepSize % 2), 60, 4.3));

            Assert.That(run.Ok, Is.False);
            Assert.That(run.Why, Is.EqualTo("the star sizes do not show where focus is — check for clouds, wind or a cover, then run autofocus again"));
        }

        [TestCase(0.08, Description = "the binned readings show the V")]
        [TestCase(0.02, Description = "too shallow a V in this narrow sweep: the sharpest full-resolution reading sets the limit")]
        public async Task A_rig_with_big_stars_in_focus_still_focuses_before_it_was_ever_measured(double binnedPerStep) {
            // Long focal length: 5 px in focus at full resolution, 10 px binned, above the limit for a rig nothing is known of.
            var run = await RunRig(RigFocus, sky: (shot, _) => new SkyRead(5.0 + 0.0025 * Math.Pow(shot.Optics - RigFocus, 2), 60, 10.0 + binnedPerStep * Math.Abs(shot.Optics - RigFocus)));

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
            Assert.That(run.Stored!.InFocusBinnedHfr, Is.EqualTo(10.0).Within(0.2), "measured now, for the limit of the next runs");
        }

        [TestCase(2020, "2020:2.6:6.1 2030:2.8:6.7 2040:2.8:7.1 1960:1.2:4.3 1970:1.3:4.4", 1960, Description = "both sharpest on the lower side")]
        [TestCase(2020, "2020:2.6:6.1 2030:2.8:6.7 2070:2.8:4.1 1960:1.2:4.3 1970:1.3:4.4", null, Description = "they disagree")]
        [TestCase(1980, "2020:2.6:6.1 2030:2.8:6.7 2040:2.8:7.1 1960:1.2:4.3 1970:1.3:4.4", null, Description = "near the centre already")]
        public void The_next_sweep_moves_to_an_off_centre_minimum_both_measurements_agree_on(int centre, string probes, int? expected) {
            var parsed = probes.Split(' ').Select(p => p.Split(':').Select(v => double.Parse(v, System.Globalization.CultureInfo.InvariantCulture)).ToArray()).ToList();

            Assert.That(AutofocusSweepService.OffCentreMinimum(parsed.Select(p => new FocusPoint(p[0], p[1], 60)).ToList(),
                parsed.Select(p => ((int)p[0], p[2])).ToList(), centre, halfWidth: 70), Is.EqualTo(expected));
        }

        // HFR and binned HFR per probe of a sweep that a noisy search centred 54 steps too high: too little of the far
        // side of the V to fit. Simulated on the recorded V with 5 % scatter.
        private static readonly Dictionary<int, (double Hfr, double Binned)> OffCentreSweep = new() {
            [2090] = (3.20, 11.79), [2080] = (3.33, 10.48), [2070] = (3.67, 9.73), [2060] = (3.11, 8.86), [2050] = (3.06, 8.36),
            [2040] = (2.75, 7.09), [2030] = (2.77, 6.71), [2020] = (2.56, 6.07), [2010] = (2.55, 5.55), [2000] = (2.08, 4.87),
            [1990] = (1.57, 4.66), [1980] = (1.39, 4.63), [1970] = (1.25, 4.35), [1960] = (1.24, 4.29), [1950] = (1.53, 4.59),
        };

        [Test]
        public async Task A_sweep_with_focus_in_its_outer_half_is_centred_again_instead_of_given_up() {
            var run = await RunRig(2010, sky: (shot, index) => {
                var read = RigSky(shot.Optics, RigFocus);
                return shot.Phase == "coarse" ? read with { Binned = shot.Counter switch { 2010 => 5.8, 2020 => 5.4, _ => 7.25 } }
                    : index < 3 + 15 ? read with { Hfr = OffCentreSweep[shot.Counter].Hfr, Binned = OffCentreSweep[shot.Counter].Binned }
                    : read;
            });

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Of("sweep"), Has.Count.EqualTo(30), "one sweep more");
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }

        // Full-resolution HFR per probe of a first, 50-step sweep whose uneven wings pull the fit to 2026 (R² 0.77), next to
        // the probe that read twice the sharpest one. Simulated on the recorded V with 15 % scatter on the blurred probes.
        private static readonly Dictionary<int, double> UnevenWings = new() {
            [2328] = 6.12, [2278] = 6.65, [2228] = 5.66, [2178] = 3.48, [2128] = 4.28, [2078] = 4.37, [2028] = 2.69, [1978] = 1.34,
            [1928] = 2.47, [1878] = 4.12, [1828] = 3.20, [1778] = 7.88, [1728] = 7.36, [1678] = 8.52, [1628] = 7.52,
        };

        [Test]
        public async Task A_fit_that_lands_on_a_blurred_probe_is_not_taken_for_focus() {
            var first = true;
            var run = await RunRig(1978, stepSize: 50, auto: true, sky: (shot, _) => {
                first &= shot.Phase != "sweep" || UnevenWings.ContainsKey(shot.Counter);
                var read = RigSky(shot.Optics, RigFocus);
                return first && shot.Phase == "sweep" ? read with { Hfr = UnevenWings[shot.Counter], Stars = Math.Max(30, read.Stars) } : read;
            });

            Assert.That(run.Ok, Is.True, run.Why);
            Assert.That(run.Of("sweep"), Has.Count.EqualTo(30), "a second sweep, at the step the first one measured");
            Assert.That(run.Optics, Is.EqualTo(RigFocus).Within(12));
        }
    }
}
