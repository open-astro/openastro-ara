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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// A guide scope that bends while the mount turns, through the routine (#2519): no rating, the number of the photos' own
    /// turn, and the reason on the readout, on the verdict and on a repeat test. The comparison itself is in
    /// <see cref="PolarAlignCameraBendsTest"/>.
    /// </summary>
    public partial class PolarAlignServiceTest {

        /// <summary>A mount whose axis is about 16′ off the pole, its camera 0.8° off the axis.
        /// <paramref name="bends"/>: <paramref name="bendArcmin"/> off its place halfway through the sweep, and back at its end.</summary>
        private static GemCamera SixteenArcminOff(FakeGemMount mount, bool bends, double spreadDeg = 60.0, double bendArcmin = 2.0) => new(mount) {
            ConeDeg = 0.8, AxisOffArcmin = (-13.0, 14.0),
            BendArcmin = bends ? fromHomeDeg => bendArcmin * (1.0 - Math.Pow((2.0 * fromHomeDeg / spreadDeg) - 1.0, 2.0)) : null,
        };

        [Test]
        public async Task A_guide_scope_that_bends_while_the_mount_turns_gets_no_rating_and_the_true_error() {
            var ws = new WsRecorder();
            var mount = GemAtHome();
            var log = new RecordingLog();
            mount.EventCount = () => ws.Events.Count;
            using var svc = NewServiceOn(NewFake(), SixteenArcminOff(mount, bends: true), mount, ws, NewStore(), log: log);
            var tight = await CheckedTightAsync().ConfigureAwait(false);

            var status = await RunThroughDoneAsync(svc).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws));
            var result = status.CheckResult!;
            Assert.That((result.CameraMoves, result.Verdict), Is.EqualTo((true, PolarAlignService.NotRated)));
            Assert.That(result.AltitudeErrorArcmin, Is.EqualTo(tight.AltitudeErrorArcmin).Within(0.5));
            Assert.That(result.AzimuthErrorArcmin, Is.EqualTo(tight.AzimuthErrorArcmin).Within(0.5));
            Assert.That(result.TotalSigmaArcmin, Is.GreaterThan(2.0).And.GreaterThan(10.0 * tight.TotalSigmaArcmin!.Value));
            // The number the bolts were turned by came from the same photos.
            var readout = ws.Events.First(e => e.Type == WsEventCatalog.PolarAlignProgress).Payload;
            Assert.That(readout.GetProperty("measurement_camera_moves").GetBoolean(), Is.True);
            Assert.That(readout.GetProperty("total_error_arcmin").GetDouble(), Is.EqualTo(tight.TotalErrorArcmin).Within(0.5));
            Assert.That(readout.GetProperty("total_sigma_arcmin").GetDouble(), Is.GreaterThan(2.0));
            Assert.That(status.MeasurementCameraMoves, Is.True);
            Assert.That(status.LastResult!.CameraMoves, Is.True, "no checklist may count it");
            var told = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignChecked).ConfigureAwait(false);
            Assert.That((told.GetProperty("camera_moves").GetBoolean(), told.GetProperty("verdict").GetString()), Is.EqualTo((true, "not_rated")));
            var row = log.Rows.Single(r => r.Outcome == "checked");
            Assert.That(row.FinalErrorArcmin, Is.EqualTo(result.TotalErrorArcmin).Within(0.01));
            Assert.That(row.FinalSigmaArcmin, Is.EqualTo(result.TotalSigmaArcmin).Within(0.01));
        }

        /// <summary>The check of the same mount with nothing loose.</summary>
        private static async Task<PolarAlignCheckResultDto> CheckedTightAsync() {
            var ws = new WsRecorder();
            var mount = GemAtHome();
            using var svc = NewJudgedService(mount, ws, SixteenArcminOff(mount, bends: false), NewStore());
            var status = await RunThroughDoneAsync(svc).ConfigureAwait(false);
            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws));
            Assert.That((status.CheckResult!.CameraMoves, status.CheckResult.Verdict, status.MeasurementCameraMoves, status.LastResult!.CameraMoves), Is.EqualTo((false, "rough", false, false)));
            Assert.That(ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignProgress).Select(e => e.Payload.GetProperty("measurement_camera_moves").GetBoolean()), Has.None.True);
            return status.CheckResult;
        }

        [Test]
        public async Task A_check_of_four_points_sees_the_guide_scope_bend_too() {
            var (status, _, _) = await CheckedFromHomeAsync(m => SixteenArcminOff(m, bends: true, spreadDeg: 20.0, bendArcmin: 0.3)).ConfigureAwait(false);

            Assert.That(status.CheckSolvesTotal, Is.EqualTo(4));
            Assert.That((status.CheckResult!.CameraMoves, status.CheckResult.Verdict), Is.EqualTo((true, PolarAlignService.NotRated)));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_repeat_test_says_when_the_guide_scope_bent_however_well_its_measurements_agree(bool bends) {
            var ws = new WsRecorder();
            var mount = GemAtHome();
            using var svc = NewJudgedService(mount, ws, SixteenArcminOff(mount, bends), NewStore());

            await svc.StartPrecisionAsync(2, null, CancellationToken.None).ConfigureAwait(false);
            var status = await PollStateAsync(svc, "checked", "failed").ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws));
            Assert.That(status.Precision!.SpreadTotalArcmin, Is.LessThan(0.2), "the bend repeats");
            Assert.That((status.Precision.CameraMoves, status.LastResult!.CameraMoves), Is.EqualTo((bends, bends)));
            var told = await WaitForEventAsync(ws, WsEventCatalog.PolarAlignChecked).ConfigureAwait(false);
            Assert.That(told.GetProperty("precision").GetProperty("camera_moves").GetBoolean(), Is.EqualTo(bends));
        }

        [Test]
        public async Task A_solver_that_tells_no_roll_leaves_the_result_as_it_was() {
            var ws = new WsRecorder();
            var mount = GemAtHome();
            var camera = SixteenArcminOff(mount, bends: true);
            camera.TellsRoll = false;
            using var svc = NewJudgedService(mount, ws, camera, NewStore());

            var status = await RunThroughDoneAsync(svc).ConfigureAwait(false);

            Assert.That(status.State, Is.EqualTo("checked"), ErrorReason(ws));
            Assert.That(status.CheckResult!.CameraMoves, Is.False);
            Assert.That(status.CheckResult.Verdict, Is.Not.EqualTo(PolarAlignService.NotRated));
        }
    }
}
