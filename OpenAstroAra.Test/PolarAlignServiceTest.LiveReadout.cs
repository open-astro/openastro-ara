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
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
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
    /// The live readout through the routine: Single mode shows each frame's own reading, and a frame that does not solve ends "steady".
    /// </summary>
    public partial class PolarAlignServiceTest {

        private static (double Alt, double Az)[] ShownErrors(WsRecorder ws) =>
            ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignProgress)
                .Select(e => (e.Payload.GetProperty("altitude_error_arcmin").GetDouble(), e.Payload.GetProperty("azimuth_error_arcmin").GetDouble())).ToArray();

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
    }
}
