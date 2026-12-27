#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The live readout through the routine: untouched knobs keep the measured error however slow the solver or the mount
    /// is, Single mode shows each frame's own reading, a frame that does not solve ends "steady", and a frame of any allowed
    /// exposure is waited for.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>The sky in the middle of the last exposure: the mount as it stood when the shutter opened, half the exposure
        /// later (worked out, so a slow test machine does not move it).</summary>
        private sealed class Shutter(FakeGemMount mount, double exposureSeconds) {
            private (double RaDeg, double DecDeg) _shot;

            public DateTimeOffset OpenedAt { get; private set; }

            /// <summary>When the routine said it asks for the photo.</summary>
            public DateTimeOffset AskedAt { get; set; }

            /// <summary>How far the routine's idea of when the shutter opened can be off because the test machine stood still:
            /// the time from its asking to its having the photo (this shutter takes none of its own), or, for a camera that
            /// tells when it started, the time the opening took.</summary>
            public TimeSpan Slack { get; private set; }

            public void Open() {
                OpenedAt = DateTimeOffset.UtcNow;
                var (ra, dec) = mount.TrueSky;
                _shot = (ra + (mount.Tracking ? 0.0 : exposureSeconds / 2.0 * PolarAlignService.SiderealDegPerSecond), dec);
                Slack = DateTimeOffset.UtcNow - OpenedAt;
            }

            public void Arrived() => Slack = DateTimeOffset.UtcNow - AskedAt;

            public PolarAlignSolveOutcome Solve() => new(true, _shot.RaDeg, _shot.DecDeg);
        }

        /// <summary>Solves each frame where the scope pointed while it was exposed, <paramref name="takes"/> later.</summary>
        private sealed class SlowSolver(Shutter shutter, TimeSpan takes) : IPolarAlignFrameSolver {
            public async Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                shutter.Arrived();
                await Task.Delay(takes, ct).ConfigureAwait(false);
                return shutter.Solve();
            }
        }

        /// <summary>A main camera that sends its settings before it exposes and solves slowly after it.</summary>
        private sealed class SlowMainCamera(Shutter shutter, TimeSpan settings, TimeSpan solve) : IPolarAlignMainCameraSolver {
            public Task<string?> UnavailableReasonAsync(CancellationToken ct) => Task.FromResult<string?>(null);
            public async Task<PolarAlignSolveOutcome> CaptureAndSolveAsync(double exposureSeconds, (double RaDeg, double DecDeg)? hintJnow, bool blindFailover, CancellationToken ct) {
                await Task.Delay(settings, ct).ConfigureAwait(false);
                shutter.Open();
                await Task.Delay(solve, ct).ConfigureAwait(false);
                return shutter.Solve() with { ExposureStart = shutter.OpenedAt };
            }
        }

        private static (double Alt, double Az)[] ShownErrors(WsRecorder ws) =>
            ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignProgress)
                .Select(e => (e.Payload.GetProperty("altitude_error_arcmin").GetDouble(), e.Payload.GetProperty("azimuth_error_arcmin").GetDouble())).ToArray();

        // 2026-12-21: far from the pole the first live number was 7′ from the measured one with nobody at the knobs. The
        // solve's time, the wait for tracking to read off and the mount's own answer were each read as a knob turn.
        [TestCase("slow solver", 1.0, 0.0, 0.0, 0.0, false)]
        [TestCase("mount tracks on for a while", 0.0, 1.0, 0.0, 0.0, false)]
        [TestCase("tracking off confirmed late", 0.0, 0.0, 1.0, 0.0, false)]
        [TestCase("tracking-off command returns late", 0.0, 0.0, 0.0, 1.0, false)]
        [TestCase("long exposure", 0.0, 0.0, 0.0, 0.0, false, 2.0)]
        [TestCase("slow main camera", 1.0, 0.0, 0.0, 0.0, true)]
        public async Task Far_from_the_pole_with_the_knobs_untouched_the_first_live_number_is_the_measured_error(
                string what, double solveSeconds, double stopSeconds, double confirmSeconds, double commandSeconds, bool main, double exposureSeconds = 0.2) {
            var mount = GemHere(-1.0, 10.0);
            mount.TrackingWriteReturnsAfter = TimeSpan.FromSeconds(commandSeconds);
            mount.OnTrackingWrite = on => {
                if (!on) {
                    Thread.Sleep(TimeSpan.FromSeconds(stopSeconds)); // the mount still follows the sky
                }
                if (!on && confirmSeconds > 0) {
                    mount.SlewingStuck = true;
                    _ = Task.Delay(TimeSpan.FromSeconds(confirmSeconds)).ContinueWith(_ => mount.SlewingStuck = false, TaskScheduler.Default);
                }
            };
            var shutter = new Shutter(mount, exposureSeconds);
            var fake = NewFake();
            fake.Script = _ => {
                shutter.Open();
                return FakeCaptureOutcome.Saved;
            };
            var store = NewStore();
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with {
                ExposureSeconds = exposureSeconds, CoarseExposureSeconds = exposureSeconds,
                Camera = main ? PolarAlignCameras.Main : PolarAlignCameras.Guide,
            });
            var ws = new WsRecorder();
            mount.EventCount = () => ws.Events.Count;
            var slack = new List<TimeSpan>(); // of the photo behind each number shown
            ws.OnPublish = type => {
                if (type == WsEventCatalog.PolarAlignFrameStarted) {
                    shutter.AskedAt = DateTimeOffset.UtcNow;
                } else if (type == WsEventCatalog.PolarAlignProgress) {
                    lock (slack) {
                        slack.Add(shutter.Slack);
                    }
                }
            };
            var solve = TimeSpan.FromSeconds(solveSeconds);
            using var svc = NewServiceOn(fake, new SlowSolver(shutter, solve), mount, ws, store,
                mainCamera: main ? new SlowMainCamera(shutter, TimeSpan.FromSeconds(0.5), solve) : null);
            svc.AxisRateDegPerSec = 30.0;
            svc.TrackingConfirmTimeout = TimeSpan.FromSeconds(10);

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false)).State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 2).WaitAsync(SignalTimeout).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            var shown = ShownErrors(ws);
            double machine;
            lock (slack) {
                machine = slack[1].TotalSeconds;
            }
            // The sky turns on while a busy test machine stands still between two lines: a second is worth 0.9′ here.
            var within = 0.15 + (1.0 * machine);
            await TestContext.Out.WriteLineAsync($"{what}: measured {shown[0]}, first live {shown[1]}, the machine took {machine:F3} s: within {within:F2}′").ConfigureAwait(false);
            Assert.That(shown[1].Alt, Is.EqualTo(shown[0].Alt).Within(within), $"altitude (the machine took {machine:F3} s)");
            Assert.That(shown[1].Az, Is.EqualTo(shown[0].Az).Within(within), $"azimuth (the machine took {machine:F3} s)");
        }

        // ── the caution near square to the mount axis ─────────────────────────────────────────

        /// <summary>Solves for a mount set down turned about the vertical by <paramref name="turnedDeg"/> (east positive): the
        /// tube the fake reports, with its bearing that much larger.</summary>
        private sealed class TurnedMountSolver(FakeGemMount mount, double turnedDeg) : IPolarAlignFrameSolver {
            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                var (ra, dec) = mount.TrueSky;
                var lst = SiteAstrometry.LocalSiderealTimeDeg(mount.Clock.GetUtcNow(), SiteLonDeg);
                var (az, alt) = SkyAndHorizon(lst - ra, dec);
                var (ha, turnedDec) = SkyAndHorizon(az + turnedDeg, alt);
                return Task.FromResult(new PolarAlignSolveOutcome(true, GemGeometry.Wrap360(lst - ha), turnedDec));
            }
        }

        /// <summary>Hour angle and Dec to azimuth and altitude at the test site, and azimuth and altitude to hour angle and
        /// Dec: the same formula both ways.</summary>
        private static (double AroundDeg, double UpDeg) SkyAndHorizon(double aroundDeg, double upDeg) {
            const double R = Math.PI / 180.0;
            var (sinLat, cosLat) = Math.SinCos(SiteLatDeg * R);
            var (sinUp, cosUp) = Math.SinCos(upDeg * R);
            var (sinAround, cosAround) = Math.SinCos(aroundDeg * R);
            var up = Math.Asin((sinUp * sinLat) + (cosUp * cosLat * cosAround)) / R;
            var around = Math.Atan2(-cosUp * sinAround, (sinUp * cosLat) - (cosUp * sinLat * cosAround)) / R;
            return (around, up);
        }

        // The camera ends 81° or 77° of bearing from the mount axis, and the axis 4° to the other side of the pole: |cos ψ| is
        // 0.16 from the one and 0.22 from the other, and the caution's limit is 0.2.
        [TestCase(81.0, -4.0, PolarAlignReadoutCautions.AltitudeWeak)]
        [TestCase(77.0, 4.0, null)]
        public async Task The_altitude_weak_caution_of_a_run_counts_from_the_mount_axis_not_from_the_pole(double fromAxisDeg, double axisAzDeg, string? caution) {
            var (ha, dec) = SkyAndHorizon(fromAxisDeg, 40.0);
            // The measurement's two turns of 10° east end there. No real time: a busy machine stops a motor late, and 2.5° too
            // far is over the limit.
            var mount = GemHere((ha + 20.0) / 15.0, dec, ClockFromNow());
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, TenDegreeStore(), solver: new TurnedMountSolver(mount, axisAzDeg));

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);
            var measured = ShownErrors(ws).FirstOrDefault();
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(measured.Az, Is.EqualTo(axisAzDeg * 60.0 * Math.Cos(SiteLatDeg * Math.PI / 180.0)).Within(6.0), "the axis is where the test put it");
            Assert.That(status.ReadoutCaution, Is.EqualTo(caution));
        }

        // The guider starts the exposure before it answers; a late answer (a slow link) is bounded by when the frame came.
        [TestCase(0.1, 1.4, 0.6)]
        [TestCase(0.9, 1.2, 0.7)]
        [TestCase(0.1, 0.2, 0.5)]
        public void The_middle_of_a_guide_exposure_is_worked_out_from_the_guiders_answer_and_the_frames_arrival(
                double answered, double arrived, double middle) {
            var asked = new DateTimeOffset(2026, 12, 21, 13, 17, 35, TimeSpan.Zero);

            var mid = PolarAlignService.MidExposure(asked, asked.AddSeconds(answered), asked.AddSeconds(arrived), 1.0);

            Assert.That((mid - asked).TotalSeconds, Is.EqualTo(middle).Within(1e-6));
        }

        // ── Single mode ──────────────────────────────────────────────────────────────────────

        [Test]
        public async Task In_Single_mode_each_frame_shows_its_own_reading() {
            var solver = new ScriptedSolver();
            solver.Enqueue(SolveA, SolveB, SolveC);
            // A small turn before each tap (0.3′), under anything that reads as a knob turn.
            solver.Enqueue(Enumerable.Range(1, 6).Select(i => SolveC with { DecDegJnow = 85.0 + (i * 0.005) }).ToArray());
            var store = NewStore();
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { LoopMode = PolarAlignLoopModes.SingleFrame });
            var (ws, logger) = (new WsRecorder(), new CapturingLogger());
            using var svc = NewService(NewFake(), solver, ws: ws, store: store, logger: logger);
            svc.CaptureRequestPoll = TimeSpan.FromMilliseconds(10);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 1).WaitAsync(SignalTimeout).ConfigureAwait(false);
            for (var tap = 1; tap <= 6; tap++) {
                await svc.RequestCaptureAsync(null, CancellationToken.None).ConfigureAwait(false);
                await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, tap + 1).WaitAsync(SignalTimeout).ConfigureAwait(false);
            }
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            var readings = logger.Entries.Where(e => e.EventId == 4529)
                .Select(e => Regex.Match(e.Message, "alt (-?[0-9.]+)′ az (-?[0-9.]+)′"))
                .Select(m => (double.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture), double.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture))).ToArray();
            Assert.That(readings, Has.Length.EqualTo(6));
            Assert.That(ShownErrors(ws).Skip(1), Is.EqualTo(readings), "the number after a tap is that tap's frame");
            var taps = ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignProgress).Skip(1).Select(e => e.Payload).ToArray();
            Assert.That(taps.Select(p => p.GetProperty("live_samples").GetInt32()), Has.All.EqualTo(1));
            Assert.That(taps.Select(p => p.GetProperty("live_sigma_arcmin").ValueKind), Has.All.EqualTo(JsonValueKind.Number), "one reading has its ± too");
            Assert.That(taps.Select(p => p.GetProperty("reading_confirmed").GetBoolean()), Has.All.True);
        }

        // ── what the events and the status say ───────────────────────────────────────────────

        [Test]
        public async Task A_reading_out_of_line_is_sent_unconfirmed_until_the_next_photo() {
            var solver = new ScriptedSolver();
            solver.Enqueue(SolveA, SolveB, SolveC);
            solver.Enqueue(Enumerable.Repeat(SolveC, 6).ToArray());
            solver.Enqueue(SolveC with { DecDegJnow = 85.1 }); // live-7: one bad solve, 6′ off
            solver.Fallback = SolveC;
            var ws = new WsRecorder();
            using var svc = NewService(NewFake(), solver, ws: ws);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 9).WaitAsync(SignalTimeout).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            var sent = ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignProgress).Select(e => e.Payload).Take(9).ToArray();
            Assert.That(sent.Select(p => p.GetProperty("reading_confirmed").GetBoolean()),
                Is.EqualTo(Enumerable.Range(0, 9).Select(i => i != 7)), "the measured error and every reading in line are confirmed");
            Assert.That((sent[7].GetProperty("live_samples").GetInt32(), sent[7].GetProperty("steady").GetBoolean()), Is.EqualTo((1, false)));
            Assert.That((sent[8].GetProperty("live_samples").GetInt32(), sent[8].GetProperty("steady").GetBoolean()), Is.EqualTo((7, true)));
        }

        [Test]
        public async Task A_live_frame_that_does_not_solve_ends_steady_and_keeps_the_readings() {
            var solver = new FailingFramesSolver();
            solver.Fail.Add("live-8");
            var ws = new WsRecorder();
            using var svc = NewService(NewFake(), solver, NewPoleMount(), ws, store: NewStore());
            var seen = new Dictionary<string, (bool Steady, int Samples)>();
            ws.OnPublish = type => {
                if (type == WsEventCatalog.PolarAlignFrameComplete) {
                    var at = svc.GetStatusAsync(CancellationToken.None).GetAwaiter().GetResult();
                    lock (seen) {
                        seen[at.LastFrame!.FrameId] = (at.Steady, at.LiveSamples);
                    }
                }
            };

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 9).WaitAsync(SignalTimeout).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            lock (seen) {
                Assert.That(seen["live-7"], Is.EqualTo((true, 7)));
                Assert.That(seen["live-8"], Is.EqualTo((false, 7)), "the number on the screen is old now");
                Assert.That(seen["live-9"], Is.EqualTo((true, 8)), "the readings before it still count");
            }
        }

        /// <summary>Passes each photo on, noting which ones the run asked for as live.</summary>
        private sealed class LiveNotingSolver(IPolarAlignFrameSolver inner) : IPolarAlignFrameSolver {
            public System.Collections.Concurrent.ConcurrentQueue<(string Photo, bool Live)> Asked { get; } = new();

            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                Asked.Enqueue((System.IO.Path.GetFileNameWithoutExtension(fitsPath), false));
                return inner.SolveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, ct);
            }

            public Task<PolarAlignSolveOutcome> SolveLiveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) {
                Asked.Enqueue((System.IO.Path.GetFileNameWithoutExtension(fitsPath), true));
                return inner.SolveLiveAsync(fitsPath, binning, hintRaDegJnow, hintDecDegJnow, ct);
            }
        }

        [Test]
        public async Task Only_the_photos_taken_while_the_knobs_turn_are_asked_for_as_live_ones() {
            // A live photo that does not solve posts no message. The measurement and the check after Done keep theirs: nobody
            // turns a knob then, and it is what reaches a user who has left the page.
            var mount = GemAtHome();
            var solver = new LiveNotingSolver(new OffAxisCameraSolver(mount));
            var ws = new WsRecorder();
            using var svc = NewGemServiceWith(mount, ws, solver);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 3).WaitAsync(SignalTimeout).ConfigureAwait(false); // the measurement and two live photos
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws) + " " + mount.Describe());
            var asked = solver.Asked.ToArray();
            Assert.That(asked.Count(a => a.Live), Is.GreaterThanOrEqualTo(2), "the live loop ran");
            Assert.That(asked.Count(a => !a.Live), Is.GreaterThanOrEqualTo(6), "three points, and three again after Done");
            Assert.That(asked.Where(a => a.Live != a.Photo.StartsWith("live-", StringComparison.Ordinal)), Is.Empty);
        }

        // ── long exposures ───────────────────────────────────────────────────────────────────

        [Test]
        public void The_wait_for_a_guide_frame_grows_with_its_exposure() {
            using var svc = NewService(NewFake(), new ScriptedSolver());

            Assert.That(svc.CaptureWait(1.0), Is.GreaterThanOrEqualTo(TimeSpan.FromSeconds(31)), "never shorter than it was");
            Assert.That(svc.CaptureWait(60.0), Is.GreaterThanOrEqualTo(TimeSpan.FromSeconds(90)), "the longest exposure Polar Align takes, and its download");
        }

        [Test]
        public async Task A_guide_frame_that_takes_longer_than_the_margin_alone_still_arrives() {
            var fake = NewFake(answerCaptures: false);
            fake.Script = n => {
                var frame = $"frame_{n}.fits";
                _ = Task.Delay(TimeSpan.FromSeconds(1.0)).ContinueWith(
                    _ => fake.RaiseFrameComplete(new SingleFrameCompleteEventArgs(true, null, "/fake/guider/" + frame, frame)), TaskScheduler.Default);
                return FakeCaptureOutcome.NeverCompletes;
            };
            var solver = new ScriptedSolver();
            solver.Enqueue(SolveA, SolveB, SolveC);
            var ws = new WsRecorder();
            using var svc = NewService(fake, solver, ws: ws, store: StoreWith(s => s with { ExposureSeconds = 5.0, CoarseExposureSeconds = 5.0 }));
            svc.CaptureCompleteTimeout = TimeSpan.FromSeconds(0.4);

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("adjusting"));
            var frames = ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignFrameComplete).Select(e => e.Payload).Take(3).ToArray();
            Assert.That(frames.Select(p => p.GetProperty("solved").GetBoolean()), Has.Exactly(3).True.And.All.True, "no frame was given up on");
        }

        [Test]
        public async Task A_late_frame_of_a_long_exposure_is_still_known_as_the_abandoned_ones() {
            // The guider can deliver an abandoned frame as late as its exposure's end: how long it stays owed counts from there.
            var fake = NewFake();
            var stale = new SingleFrameCompleteEventArgs(true, null, "/fake/guider/frame_stale.fits", "frame_stale.fits");
            fake.Script = n => {
                if (n == 2) {
                    fake.RaiseFrameComplete(stale);
                }
                return n == 1 ? FakeCaptureOutcome.NeverCompletes : FakeCaptureOutcome.Saved;
            };
            var fetcher = new FakeFrameFetcher();
            var solver = new ScriptedSolver();
            solver.Enqueue(SolveA, SolveB, SolveC);
            using var svc = NewService(fake, solver, fetcher: fetcher, store: StoreWith(s => s with { ExposureSeconds = 1.0 }));
            svc.CaptureCompleteTimeout = TimeSpan.FromMilliseconds(50);
            svc.StaleDebtTtl = TimeSpan.Zero;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, "adjusting", "failed").ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(fetcher.Fetched.Select(f => f.Filename), Is.Not.Empty.And.None.EqualTo("frame_stale.fits"));
        }
    }
}
