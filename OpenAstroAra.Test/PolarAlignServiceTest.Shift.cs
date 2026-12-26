#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"
using ASCOM.Common.DeviceInterfaces;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Test {

    /// <summary>
    /// A readout that something besides the knobs has spoiled, through the routine: it is said once, it is no result, a Polar
    /// Aligner's motors wait, and nothing moves the mount until the user taps Measure again or Done. Measure again brings the
    /// mount back to where the run began and measures as a start does. The live photos come from a camera on
    /// <see cref="MountOfParts"/>, held where the fake mount points; the watch itself is in
    /// <see cref="PolarAlignShiftWatchTest"/>.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>A camera on the fake mount that a test can shake: <see cref="Live"/> is what happened to the mount and
        /// the camera since the measurement, seen by the live photos only (a new measurement starts from a mount at rest).</summary>
        private sealed class ShakenCamera(FakeGemMount mount) : IPolarAlignFrameSolver {
            public Func<MountOfParts, MountOfParts>? Live { get; set; }
            /// <summary>Whether the solver tells the camera's roll.</summary>
            public bool TellsRoll { get; set; } = true;

            private MountOfParts Now(DateTimeOffset at) {
                var (ra, dec) = mount.TrueSky;
                return MountOfParts.With(SiteLatDeg, SiteLonDeg, (0.0, 0.0), SiteAstrometry.LocalSiderealTimeDeg(at, SiteLonDeg) - ra, dec);
            }

            private PolarAlignSolveOutcome Photo(Func<MountOfParts, MountOfParts>? moved) {
                var at = DateTimeOffset.UtcNow;
                var photo = (moved is null ? Now(at) : moved(Now(at))).Photo(at);
                return TellsRoll ? photo : photo with { PositionAngleJnowDeg = null };
            }

            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) =>
                Task.FromResult(Photo(null));

            public Task<PolarAlignSolveOutcome> SolveLiveAsync(string fitsPath, int binning, double? hintRaDegJnow, double? hintDecDegJnow, CancellationToken ct) =>
                Task.FromResult(Photo(Live));
        }

        /// <summary>The RA axis gives way by 6′ under a turn of both knobs.</summary>
        private static MountOfParts SlippedUnderTheKnobs(MountOfParts mount) => mount.SlipInRa(6.0).TurnKnobs(-20.0, -30.0);

        private static bool SaysShifted(JsonElement progress) =>
            progress.GetProperty("readout_caution").GetString() == PolarAlignReadoutCautions.MountShifted;

        private static JsonElement[] Progress(WsRecorder ws) =>
            ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignProgress).Select(e => e.Payload).ToArray();

        /// <summary>A run from here whose mount slips under the knobs once it adjusts, up to the message and
        /// <paramref name="photosAfter"/> photos more. <paramref name="before"/> runs on the service first.</summary>
        private static async Task<(PolarAlignService Svc, FakeGemMount Mount, WsRecorder Ws, ShakenCamera Camera, InMemoryProfileStore Store)> ShiftedRunAsync(
                IPolarAlignmentLog? log = null, int photosAfter = 6, CapturingLogger? logger = null, Func<PolarAlignService, Task>? before = null) {
            var mount = GemHere(-1.0, 10.0, new ManualMountClock { AutoAdvance = true }); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            var store = TenDegreeStore();
            var camera = new ShakenCamera(mount);
            mount.EventCount = () => ws.Events.Count;
            var svc = NewServiceOn(NewFake(), camera, mount, ws, store, log: log, logger: logger);
            svc.AxisRateDegPerSec = 30.0;
            if (before is not null) {
                await before(svc).ConfigureAwait(false);
            }
            var (mark, photos) = (ws.Events.Count, Progress(ws).Length);
            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, mark, "adjusting", "failed").ConfigureAwait(false)).State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, photos + 7).WaitAsync(SignalTimeout).ConfigureAwait(false);
            camera.Live = SlippedUnderTheKnobs;
            await ws.WhenAsync(events => events.Count(e => e.Type == WsEventCatalog.PolarAlignProgress && SaysShifted(e.Payload)) > photosAfter)
                .WaitAsync(SignalTimeout).ConfigureAwait(false);
            return (svc, mount, ws, camera, store);
        }

        // ── the message ──────────────────────────────────────────────────────────────────────

        [Test]
        public async Task A_mount_that_shifted_under_the_knobs_is_said_from_that_photo_on_and_nothing_moves_by_itself() {
            var (svc, mount, ws, camera, _) = await ShiftedRunAsync().ConfigureAwait(false);
            using var _svc = svc;

            var said = Progress(ws).Select(SaysShifted).ToArray();
            var first = Array.IndexOf(said, true);
            Assert.That(first, Is.GreaterThanOrEqualTo(7), "untouched knobs raise nothing");
            Assert.That(said.Skip(first), Has.All.True, "it does not come and go");
            Assert.That(Progress(ws).Skip(first).Select(p => p.GetProperty("steady").GetBoolean()), Has.All.False, "a number that does not count is never steady");
            // More knob turns, and the mount back where it was: still the same one message.
            camera.Live = null;
            var mark = Progress(ws).Length;
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, mark + 6).WaitAsync(SignalTimeout).ConfigureAwait(false);
            var status = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((status.State, status.ReadoutCaution, status.Steady), Is.EqualTo(("adjusting", PolarAlignReadoutCautions.MountShifted, false)));
            Assert.That(mount.Motions, Has.Count.EqualTo(2), "only the measurement's two turns: hands are on the knobs. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Knob_turns_alone_and_a_solver_that_gives_no_roll_raise_no_message() {
            foreach (var tellsRoll in new[] { true, false }) {
                var mount = GemHere(-1.0, 10.0, new ManualMountClock { AutoAdvance = true }); // no real time: a busy machine stops a motor late
                var ws = new WsRecorder();
                var camera = new ShakenCamera(mount) { TellsRoll = tellsRoll };
                using var svc = NewHereService(mount, ws, TenDegreeStore(), solver: camera);
                await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
                await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);
                camera.Live = tellsRoll ? m => m.TurnKnobs(-20.0, -30.0) : SlippedUnderTheKnobs;

                await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, 14).WaitAsync(SignalTimeout).ConfigureAwait(false);
                await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

                Assert.That(Progress(ws).Select(SaysShifted), Has.All.False, tellsRoll ? "the knobs alone" : "no roll to tell by");
            }
        }

        [Test]
        public async Task A_shifted_readout_is_no_result_and_the_check_after_Done_is_the_final_word() {
            var log = new RecordingLog();
            var (svc, mount, _, _, _) = await ShiftedRunAsync(log).ConfigureAwait(false);
            using var _svc = svc;
            var mark = Mark(svc);

            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, mark, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), "Done still works. " + mount.Describe());
            var done = log.Rows.First();
            Assert.That((done.Outcome, done.FinalErrorArcmin, done.FinalAltErrorArcmin, done.FinalAzErrorArcmin),
                Is.EqualTo(("complete", (double?)null, (double?)null, (double?)null)), "the spoiled number is not kept");
            Assert.That(status.CheckResult!.FineErrorArcmin, Is.Null, "nor compared with the check");
            Assert.That(status.LastResult!.ErrorArcmin, Is.EqualTo(status.CheckResult.TotalErrorArcmin).Within(0.011), "the check's own number");
            Assert.That(status.ReadoutCaution, Is.Null);
        }

        [Test]
        public async Task A_run_stopped_on_a_shifted_readout_leaves_no_result() {
            var log = new RecordingLog();
            var (svc, _, _, _, _) = await ShiftedRunAsync(log).ConfigureAwait(false);
            using var _svc = svc;

            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).LastResult, Is.Null);
            Assert.That(log.Rows.Single().FinalErrorArcmin, Is.Null);
        }

        [Test]
        public async Task A_number_that_counts_no_more_counts_nowhere_during_the_run_and_after_its_Stop() {
            double? earlier = null;
            var (svc, _, ws, _, _) = await ShiftedRunAsync(before: async s => {
                // Tonight's first run ends on a good number.
                await s.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
                await PollStateAsync(s, 0, "adjusting", "failed").ConfigureAwait(false);
                await s.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
                earlier = (await s.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).LastResult?.ErrorArcmin;
            }).ConfigureAwait(false);
            using var _svc = svc;
            Assert.That(earlier, Is.Not.Null.And.LessThan(10.0));

            Assert.That(Progress(ws).Select(p => p.GetProperty("zone").ValueKind == JsonValueKind.Null), Is.EqualTo(Progress(ws).Select(SaysShifted)),
                "it is in no zone, and every number before it is in one");
            var during = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((during.CurrentErrorArcmin is null, during.LastResult), Is.EqualTo((false, (PolarAlignLastResultDto?)null)),
                "the number stays in view, and the first run's no longer says where the mount is");

            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            var after = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((after.State, after.ReadoutCaution, after.LastResult), Is.EqualTo(("stopped", PolarAlignReadoutCautions.MountShifted, (PolarAlignLastResultDto?)null)),
                "an app that connects now learns why there is no number");
            Assert.That((after.CurrentErrorArcmin, after.AltitudeAdjustmentArcmin, after.AzimuthAdjustmentArcmin, after.CurrentSigmaArcmin),
                Is.EqualTo(((double?)null, (double?)null, (double?)null, (double?)null)));
        }

        // ── Measure again ────────────────────────────────────────────────────────────────────

        private static readonly double[] MeasuredBackAndMeasured = { -10.0, -10.0, 10.0, 10.0, -10.0, -10.0 };

        /// <summary>Taps Measure again and waits until the run adjusts on the new measurement (its own
        /// <paramref name="photos"/> progress events; the old loop's last one can still come after the tap). Where the new
        /// measurement's events begin.</summary>
        private static async Task<(OperationAcceptedDto Accepted, int Mark)> MeasureAgainToAdjustingAsync(PolarAlignService svc, WsRecorder ws,
                FakeGemMount? mount = null, int photos = 1, bool secondTap = false) {
            static bool Begins((string Type, JsonElement Payload) e) => IsStage(e, "homing") || IsStage(e, "seeding");
            var before = ws.Events.Count;
            var accepted = await svc.MeasureAgainAsync("k", CancellationToken.None).ConfigureAwait(false);
            await ws.WhenAsync(events => events.Skip(before).Any(Begins)).WaitAsync(SignalTimeout).ConfigureAwait(false);
            var mark = before + ws.Events.Skip(before).TakeWhile(e => !Begins(e)).Count();
            if (secondTap) {
                await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            }
            await ws.WhenAsync(events => events.Skip(mark).Count(e => e.Type == WsEventCatalog.PolarAlignProgress) >= photos
                || events.Any(e => e.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount?.Describe());
            return (accepted, mark);
        }

        [Test]
        public async Task Measure_again_from_here_turns_back_to_the_runs_start_and_measures_the_same_sweep() {
            var (svc, mount, ws, camera, _) = await ShiftedRunAsync().ConfigureAwait(false);
            using var _svc = svc;
            var ended = mount.TruePose;
            camera.Live = null; // the new measurement starts from the mount as it stands

            var (accepted, mark) = await MeasureAgainToAdjustingAsync(svc, ws, mount, photos: 8, secondTap: true).ConfigureAwait(false);

            Assert.That((accepted.OperationType, accepted.IdempotencyKey), Is.EqualTo(("polar-align.remeasure", "k")));
            var status = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((status.State, status.ReadoutCaution), Is.EqualTo(("adjusting", (string?)null)), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(MeasuredBackAndMeasured).Within(TrueTurnToleranceDeg), mount.Describe());
            Assert.That(mount.Motions.Select(m => m.Kind), Has.All.EqualTo(MotionKind.RaMotor), "no Find Home, no GoTo");
            Assert.That(mount.TruePose.DecAxisDeg, Is.EqualTo(ended.DecAxisDeg).Within(1e-6));
            Assert.That(ws.Events.Skip(mark).Where(e => e.Type == WsEventCatalog.PolarAlignProgress).Select(e => SaysShifted(e.Payload)), Has.All.False);
            Assert.That(mount.Tracking, Is.False, "the knobs are turned with tracking off again");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task A_second_tap_or_a_Done_as_the_run_takes_the_first_tap_asks_for_nothing_more() {
            var logger = new CapturingLogger();
            var (svc, mount, ws, camera, _) = await ShiftedRunAsync(logger: logger).ConfigureAwait(false);
            using var _svc = svc;
            camera.Live = null;
            var second = new List<Task<OperationAcceptedDto>>();
            logger.OnEntry = id => {
                if (id == MeasureAgainTaken) {
                    second.Add(svc.MeasureAgainAsync("second", CancellationToken.None));
                    _ = svc.CompleteAsync(null, CancellationToken.None);
                }
            };

            await MeasureAgainToAdjustingAsync(svc, ws, mount, photos: 8).ConfigureAwait(false);

            Assert.That(second, Has.Count.EqualTo(1), "one measurement");
            Assert.That((await second[0].ConfigureAwait(false)).IdempotencyKey, Is.EqualTo("second"), "a repeated tap is no error");
            Assert.That(RaTurns(mount), Has.Length.EqualTo(6), "measured, back, and measured again. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        /// <summary>The log entry of a run that has taken the user's Measure again.</summary>
        private const int MeasureAgainTaken = 4601;

        [Test]
        public async Task Measure_again_from_here_leaves_room_for_turns_back_that_end_a_little_short() {
            // The start that leaves the full turn east half a degree over the horizon's margin.
            var store = TenDegreeStore();
            var (site, settings) = (store.GetSiteSettings(), store.GetPolarAlignSettings());
            bool FullTurnEastFits(double haHours) => PolarAlignService.PlanFromHere(haHours, 10.0, PierSide.pierWest, AlignmentMode.GermanPolar, site,
                az => HorizonGuard.HorizonLimitDeg(store, site, az), clearanceLimitDeg: null, settings, measurements: 2).Plan is { East: true, Note: null };
            var edge = -1.0;
            while (FullTurnEastFits(edge - 0.01)) {
                edge -= 0.01;
            }
            var mount = GemHere(edge + (0.5 / 15.0), 10.0, new ManualMountClock { AutoAdvance = true });
            var ws = new WsRecorder();
            using var svc = NewHereService(mount, ws, store);
            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false)).State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(HalvesOfTheSweep).Within(TrueTurnToleranceDeg), "the full turn east. " + mount.Describe());

            mount.RaMotorSign = 0.96; // each turn 0.4° short: the way back ends 0.8° east of where the run began
            await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenAsync(events => events.Count(e => e.Type == WsEventCatalog.PolarAlignProgress && e.Payload.GetProperty("iteration").GetInt32() == 0) == 2
                || events.Any(e => e.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("adjusting"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount), Has.Length.EqualTo(6), "back, and measured again. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Measure_again_on_a_run_from_Home_goes_Home_first_and_the_check_after_it_is_the_usual_one() {
            var mount = GemAtHome();
            var ws = new WsRecorder();
            using var svc = NewHomeService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);

            var (_, mark) = await MeasureAgainToAdjustingAsync(svc, ws, mount).ConfigureAwait(false);
            var stages = ws.Events.Skip(mark).Where(e => e.Type == WsEventCatalog.PolarAlignStage)
                .Select(e => (e.Payload.GetProperty("stage").GetString(), e.Payload.GetProperty("state").GetString())).ToArray();
            Assert.That(stages, Is.EqualTo(HomeThenMeasure));
            var done = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, done, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(mount.Motions.Select(m => m.Kind), Is.EqualTo(MeasureHomeMeasureHomeCheckHome), mount.Describe());
            Assert.That(mount.TruePose, Is.EqualTo(GemGeometry.Home(south: false)));
            mount.AssertCommon(LastEventIndex(ws, WsEventCatalog.PolarAlignChecked), CounterweightLimitDeg);
        }

        private static readonly (string?, string?)[] HomeThenMeasure = { ("align", "homing"), ("align", "seeding") };
        private static readonly MotionKind[] MeasureHomeMeasureHomeCheckHome = {
            MotionKind.RaMotor, MotionKind.RaMotor, MotionKind.FindHome, MotionKind.RaMotor, MotionKind.RaMotor,
            MotionKind.FindHome, MotionKind.RaMotor, MotionKind.RaMotor, MotionKind.RaMotor, MotionKind.FindHome,
        };

        [Test]
        public async Task Measure_again_on_a_mount_that_cannot_find_Home_turns_back_and_the_check_still_ends_where_the_run_began() {
            var mount = PolledGemAt(-4.0);
            var began = mount.TruePose;
            var ws = new WsRecorder();
            using var svc = NewGemService(mount, ws);
            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);

            await MeasureAgainToAdjustingAsync(svc, ws, mount).ConfigureAwait(false);
            var done = ws.Events.Count;
            await svc.CompleteAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, done, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws) + " " + mount.Describe());
            Assert.That(RaTurns(mount).Take(6).Select(t => t.TrueDeltaHaDeg), Is.EqualTo(MeasuredBackAndMeasured).Within(TrueTurnToleranceDeg), mount.Describe());
            Assert.That(GemGeometry.Wrap180(mount.TruePose.MechHaDeg - began.MechHaDeg), Is.EqualTo(0.0).Within(1.0), "where the run began. " + mount.Describe());
            mount.AssertEndedStopped(tracking: false);
        }

        [Test]
        public async Task Measure_again_is_refused_when_no_run_adjusts() {
            using var idle = NewService(NewFake(), new ScriptedSolver());

            var refused = await Assert.ThrowsAsync<InvalidOperationException>(() => idle.MeasureAgainAsync(null, CancellationToken.None));

            Assert.That(refused!.Message, Does.Contain("not in the adjust phase"));
        }

        [Test]
        public async Task Measure_again_during_a_runs_first_measurement_is_refused_and_measures_nothing_more() {
            var logger = new CapturingLogger();
            var mount = GemHere(-1.0, 10.0, new ManualMountClock { AutoAdvance = true }); // no real time: a busy machine stops a motor late
            var ws = new WsRecorder();
            using var svc = NewServiceOn(NewFake(), new ShakenCamera(mount), mount, ws, TenDegreeStore(), logger: logger);
            svc.AxisRateDegPerSec = 30.0;
            Task<OperationAcceptedDto>? early = null;
            logger.OnEntry = id => {
                if (id == StageBegun) {
                    early ??= svc.MeasureAgainAsync(null, CancellationToken.None);
                }
            };

            await svc.StartFromAsync(PolarAlignStartModes.Here, null, CancellationToken.None).ConfigureAwait(false);
            await PollStateAsync(svc, 0, "adjusting", "failed").ConfigureAwait(false);

            Assert.That(early, Is.Not.Null, "tapped as the first measurement began");
            var refused = await Assert.ThrowsAsync<InvalidOperationException>(() => early!);
            Assert.That(refused!.Message, Does.Contain("not in the adjust phase"));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2), "one measurement. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        /// <summary>The log entry of a stage that begins.</summary>
        private const int StageBegun = 4534;

        [Test]
        public async Task Measure_again_with_no_safe_turn_left_is_refused_and_the_run_goes_on_adjusting() {
            var (svc, mount, ws, _, store) = await ShiftedRunAsync().ConfigureAwait(false);
            using var _svc = svc;
            store.PutSafetyPolicies(store.GetSafetyPolicies() with { ClearanceLimitEnabled = true, ClearanceMaxAltitudeDeg = 30.0 });

            var refused = await Assert.ThrowsAsync<RefusalException>(() => svc.MeasureAgainAsync(null, CancellationToken.None));

            Assert.That(refused!.Cause, Is.EqualTo(RefusalCatalog.PolarAlignNotSafeHere));
            Assert.That(refused.Parameters["risks"], Does.Contain("clearance"));
            var photos = Progress(ws).Length;
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, photos + 2).WaitAsync(SignalTimeout).ConfigureAwait(false);
            Assert.That((await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).State, Is.EqualTo("adjusting"));
            Assert.That(mount.Motions, Has.Count.EqualTo(2), "nothing moved. " + mount.Describe());
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        // ── the Polar Aligner ────────────────────────────────────────────────────────────────

        /// <summary>The bench's three seed points near the pole, and live photos of the same camera after the Polar Aligner's
        /// moves; <see cref="CameraTurnDeg"/> is a camera that turned in its holder.</summary>
        private sealed class AlignerRigCamera(FakeAligner aligner) : IPolarAlignFrameSolver {
            private readonly double _lst = SiteLstHoursNow() * 15.0;
            public double CameraTurnDeg { get; set; }

            private MountOfParts Point(int step, DateTimeOffset at) => MountOfParts.With(SiteLatDeg, SiteLonDeg, (0.0, 0.0),
                SiteAstrometry.LocalSiderealTimeDeg(at, SiteLonDeg) - (_lst + ((step - 1) * 30.0)), 85.0);

            public Task<PolarAlignSolveOutcome> SolveAsync(string fitsPath, int binning, double? hintRa, double? hintDec, CancellationToken ct) {
                var name = Path.GetFileNameWithoutExtension(fitsPath);
                var step = name.StartsWith("seed-a", StringComparison.Ordinal) ? 0 : name.StartsWith("seed-b", StringComparison.Ordinal) ? 1 : 2;
                _stands = null;
                var at = DateTimeOffset.UtcNow;
                return Task.FromResult(Point(step, at).Photo(at));
            }

            // Tracking is off: the camera stands where the last point left it.
            private MountOfParts? _stands;

            public Task<PolarAlignSolveOutcome> SolveLiveAsync(string fitsPath, int binning, double? hintRa, double? hintDec, CancellationToken ct) {
                var at = DateTimeOffset.UtcNow;
                _stands ??= Point(2, at);
                var (az, alt) = aligner.Offset;
                return Task.FromResult(_stands.Copy().TurnCamera(CameraTurnDeg).TurnKnobs(alt, az).Photo(at));
            }
        }

        [Test]
        public async Task The_motors_stop_following_a_shifted_readout_and_start_again_only_after_Measure_again() {
            var aligner = new FakeAligner(azOffset: 1, altOffset: 1);
            var camera = new AlignerRigCamera(aligner);
            var ws = new WsRecorder();
            using var svc = NewService(NewFake(), camera, null, ws, aligner: aligner);
            svc.AlignerPoll = TimeSpan.FromMilliseconds(5);
            svc.AlignerStopWindow = TimeSpan.FromMilliseconds(60);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await AlignerEventAsync(ws, PolarAlignCorrectionStates.Converged).ConfigureAwait(false);

            camera.CameraTurnDeg = 4.0; // 5° from the axis: 21′ of readout
            var stopped = await AlignerEventAsync(ws, PolarAlignCorrectionStates.Stopped).ConfigureAwait(false);
            var moves = aligner.Moves.Length;
            var photos = Progress(ws).Length;
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, photos + 6).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That(stopped.GetProperty("cause").GetString(), Is.EqualTo(PolarAlignCorrectionCauses.MountShifted));
            Assert.That(aligner.Moves, Has.Length.EqualTo(moves), "no move on a number that does not count");
            Assert.That(ws.Events.Count(e => e.Type == WsEventCatalog.PolarAlignCorrection && IsStoppedWith(e.Payload, PolarAlignCorrectionCauses.MountShifted)),
                Is.EqualTo(1), "said once");
            var refused = await Assert.ThrowsAsync<InvalidOperationException>(() => svc.ResumeAlignerAsync(null, CancellationToken.None));
            Assert.That(refused!.Message, Does.Contain("Measure again first"));

            camera.CameraTurnDeg = 0.0;
            var (_, mark) = await MeasureAgainToAdjustingAsync(svc, ws).ConfigureAwait(false);
            await AlignerEventAsync(ws, PolarAlignCorrectionStates.Converged, mark).ConfigureAwait(false);

            Assert.That((await AlignerStatusAsync(svc).ConfigureAwait(false))!.State, Is.Not.EqualTo(PolarAlignCorrectionStates.Stopped));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Motors_the_person_stopped_stay_stopped_through_Measure_again() {
            var aligner = new FakeAligner(azOffset: 20, altOffset: 10);
            var camera = new AlignerRigCamera(aligner);
            var ws = new WsRecorder();
            using var svc = NewService(NewFake(), camera, null, ws, aligner: aligner);
            svc.AlignerPoll = TimeSpan.FromMilliseconds(5);
            svc.AlignerStopWindow = TimeSpan.FromMilliseconds(60);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await AlignerEventAsync(ws, PolarAlignCorrectionStates.Probing).ConfigureAwait(false);
            await svc.StopAlignerAsync(null, CancellationToken.None).ConfigureAwait(false);
            await AlignerEventAsync(ws, PolarAlignCorrectionStates.Stopped).ConfigureAwait(false);
            var moves = aligner.Moves.Length;
            var mark = ws.Events.Count;

            await MeasureAgainToAdjustingAsync(svc, ws, photos: 4).ConfigureAwait(false);

            var status = await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That((status.State, status.Correction!.State), Is.EqualTo(("adjusting", PolarAlignCorrectionStates.Stopped)));
            Assert.That(aligner.Moves, Has.Length.EqualTo(moves));
            Assert.That(ws.Events.Skip(mark).Where(e => e.Type == WsEventCatalog.PolarAlignCorrection)
                    .Select(e => e.Payload.GetProperty("state").GetString()), Is.All.EqualTo(PolarAlignCorrectionStates.Stopped),
                "nor did Ara say in between that they work");
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Motors_the_person_stops_after_a_shift_stay_stopped_through_Measure_again() {
            var aligner = new FakeAligner(azOffset: 1, altOffset: 1);
            var (svc, ws, camera, _) = await ShiftedWithAlignerAsync(aligner, PolarAlignCorrectionCauses.MountShifted).ConfigureAwait(false);
            using var _svc = svc;
            var moves = aligner.Moves.Length;

            await svc.StopAlignerAsync(null, CancellationToken.None).ConfigureAwait(false);
            Assert.That((await AlignerStatusAsync(svc).ConfigureAwait(false))!.Cause, Is.EqualTo(PolarAlignCorrectionCauses.StoppedByUser));
            camera.CameraTurnDeg = 0.0;
            await MeasureAgainToAdjustingAsync(svc, ws, photos: 4).ConfigureAwait(false);

            Assert.That((await AlignerStatusAsync(svc).ConfigureAwait(false))!.Cause, Is.EqualTo(PolarAlignCorrectionCauses.StoppedByUser));
            Assert.That(aligner.Moves, Has.Length.EqualTo(moves), "until Resume");
            await svc.ResumeAlignerAsync(null, CancellationToken.None).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        /// <summary>A run whose motors were done, and then a camera that turned in its holder: up to the stop of the motors with
        /// <paramref name="cause"/>.</summary>
        private static async Task<(PolarAlignService Svc, WsRecorder Ws, AlignerRigCamera Camera, InMemoryProfileStore Store)> ShiftedWithAlignerAsync(
                FakeAligner aligner, string cause, bool stopFails = false) {
            var camera = new AlignerRigCamera(aligner);
            var ws = new WsRecorder();
            var store = NewStore();
            var svc = NewService(NewFake(), camera, null, ws, store, aligner: aligner);
            svc.AlignerPoll = TimeSpan.FromMilliseconds(5);
            svc.AlignerStopWindow = TimeSpan.FromMilliseconds(60);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await AlignerEventAsync(ws, PolarAlignCorrectionStates.Converged).ConfigureAwait(false);
            aligner.StopFails = stopFails;
            camera.CameraTurnDeg = 4.0;
            await AlignerEventAsync(ws, e => IsStoppedWith(e, cause)).ConfigureAwait(false);
            return (svc, ws, camera, store);
        }

        [Test]
        public async Task A_Stop_the_motors_did_not_confirm_goes_out_again_while_the_readout_is_shifted_and_they_then_wait_for_Resume() {
            var aligner = new FakeAligner(azOffset: 1, altOffset: 1);
            var (svc, ws, camera, _) = await ShiftedWithAlignerAsync(aligner, PolarAlignCorrectionCauses.StopNotConfirmed, stopFails: true).ConfigureAwait(false);
            using var _svc = svc;
            var (stops, moves) = (aligner.Stops, aligner.Moves.Length);

            // The link comes back: the app says that Ara sends Stop again at each measurement.
            var mark = ws.Events.Count;
            aligner.StopFails = false;
            var photos = Progress(ws).Length;
            await ws.WhenCountAsync(WsEventCatalog.PolarAlignProgress, photos + 4).WaitAsync(SignalTimeout).ConfigureAwait(false);

            Assert.That(aligner.Stops, Is.EqualTo(stops + 1), "sent once, and confirmed");
            Assert.That(aligner.SourceStopOwed, Is.False);
            var told = ws.Events.Skip(mark).Where(e => e.Type == WsEventCatalog.PolarAlignCorrection).Select(e => e.Payload).ToArray();
            Assert.That(told, Has.Length.EqualTo(1));
            Assert.That(IsStoppedWith(told[0], PolarAlignCorrectionCauses.StopConfirmed), Is.True);

            // Motors that would not stop do not start again by themselves, a new measurement or not.
            camera.CameraTurnDeg = 0.0;
            await MeasureAgainToAdjustingAsync(svc, ws, photos: 4).ConfigureAwait(false);
            Assert.That((await AlignerStatusAsync(svc).ConfigureAwait(false))!.Cause, Is.EqualTo(PolarAlignCorrectionCauses.StopConfirmed));
            Assert.That(aligner.Moves, Has.Length.EqualTo(moves));
            await svc.ResumeAlignerAsync(null, CancellationToken.None).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Measure_again_that_confirms_an_owed_Stop_says_so() {
            var aligner = new FakeAligner(azOffset: 1, altOffset: 1);
            var (svc, ws, camera, store) = await ShiftedWithAlignerAsync(aligner, PolarAlignCorrectionCauses.StopNotConfirmed, stopFails: true).ConfigureAwait(false);
            using var _svc = svc;
            // Photo by photo, so no measurement sends the Stop before Measure again does.
            store.PutPolarAlignSettings(store.GetPolarAlignSettings() with { LoopMode = PolarAlignLoopModes.SingleFrame });
            while (!(await svc.GetStatusAsync(CancellationToken.None).ConfigureAwait(false)).WaitingForCapture) {
                await Task.Delay(5).ConfigureAwait(false);
            }
            aligner.StopFails = false;
            camera.CameraTurnDeg = 0.0;

            await MeasureAgainToAdjustingAsync(svc, ws).ConfigureAwait(false);

            Assert.That((await AlignerStatusAsync(svc).ConfigureAwait(false))!.Cause, Is.EqualTo(PolarAlignCorrectionCauses.StopConfirmed));
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
        }

        [Test]
        public async Task Measure_again_fails_the_run_before_the_mount_moves_when_the_motors_do_not_confirm_their_stop() {
            var aligner = new FakeAligner(azOffset: 20, altOffset: 10);
            var camera = new AlignerRigCamera(aligner);
            var ws = new WsRecorder();
            var mount = NewMount();
            using var svc = NewService(NewFake(), camera, mount, ws, aligner: aligner);
            svc.AlignerPoll = TimeSpan.FromMilliseconds(5);
            svc.AlignerStopWindow = TimeSpan.FromMilliseconds(60);
            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await AlignerEventAsync(ws, PolarAlignCorrectionStates.Converged).ConfigureAwait(false);
            aligner.StopFails = true;
            int Turns() => mount.Invocations.Count(i => i.Method.Name == "MoveAxis" && i.Arguments[1] is not 0.0);
            var turns = Turns();
            var mark = ws.Events.Count;

            await svc.MeasureAgainAsync(null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, mark, "failed").ConfigureAwait(false);

            Assert.That((status.State, ErrorReason(ws)), Is.EqualTo(("failed", PolarAlignService.AlignerDidNotStop)));
            Assert.That(Turns(), Is.EqualTo(turns), "the mount was not turned");
        }
    }
}
