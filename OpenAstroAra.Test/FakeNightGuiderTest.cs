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
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — <see cref="FakeNightGuider"/> on its own, driven with a raw line client the way the real
    /// guider client talks (a new connection per message): the whole-flip tests lean on the state it
    /// keeps, the record it makes and the replies a test scripts.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback TCP: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class FakeNightGuiderTest {

        private const string GuideOnTheCalibrationItHas = """{"settle":{"pixels":1.5,"time":10,"timeout":40},"recalibrate":false}""";
        private const string GuideWithANewCalibration = """{"settle":{"pixels":1.5,"time":10,"timeout":40},"recalibrate":true}""";

        [Test]
        public async Task FakeNightGuider_goes_from_stopped_through_looping_and_a_selected_star_to_guiding_and_back() {
            await using var guider = new FakeNightGuider();
            Assert.That((string?)(await CallAsync(guider, "get_app_state"))["result"], Is.EqualTo(FakeNightGuider.Stopped));
            Assert.That((await CallAsync(guider, "get_lock_position"))["result"], Is.Null, "no star is chosen");

            await CallAsync(guider, "loop");
            Assert.That(guider.State, Is.EqualTo(FakeNightGuider.Looping));

            var star = await CallAsync(guider, "find_star");
            Assert.That(star["result"]!.AsArray(), Has.Count.EqualTo(2), "the star's position");
            Assert.That(guider.State, Is.EqualTo(FakeNightGuider.Selected));
            Assert.That((await CallAsync(guider, "get_lock_position"))["result"], Is.Not.Null);

            await CallAsync(guider, "guide", GuideOnTheCalibrationItHas);
            Assert.That((string?)(await CallAsync(guider, "get_app_state"))["result"], Is.EqualTo(FakeNightGuider.GuidingState));
            Assert.That(guider.IsGuiding, Is.True);

            await CallAsync(guider, "stop_capture");
            Assert.That((string?)(await CallAsync(guider, "get_app_state"))["result"], Is.EqualTo(FakeNightGuider.Stopped));
            Assert.That(guider.StarLocked, Is.False, "a stop drops the star");
            Assert.That(await GreetingStateAsync(guider), Is.EqualTo(FakeNightGuider.Stopped), "a new connection is told the state it is in now");
        }

        [Test]
        public async Task FakeNightGuider_records_every_message_that_is_not_a_read_with_the_recalibrate_flag_of_a_guide() {
            await using var guider = new FakeNightGuider();
            var heard = new System.Collections.Concurrent.ConcurrentQueue<string>();
            guider.CommandReceived += heard.Enqueue;

            await CallAsync(guider, "get_app_state");
            await CallAsync(guider, "loop");
            await CallAsync(guider, "get_exposure");
            await CallAsync(guider, "find_star");
            await CallAsync(guider, "guide", GuideWithANewCalibration);
            await CallAsync(guider, "flip_calibration"); // no scripted reply: recorded all the same
            await CallAsync(guider, "stop_capture");
            await CallAsync(guider, "guide", GuideOnTheCalibrationItHas);

            var expected = new[] {
                "loop", "find_star", FakeNightGuider.Guide(recalibrate: true), "flip_calibration", "stop_capture",
                FakeNightGuider.Guide(recalibrate: false),
            };
            Assert.That(guider.Commands, Is.EqualTo(expected));
            Assert.That(heard, Is.EqualTo(expected));

            guider.ClearCommands();
            Assert.That(guider.Commands, Is.Empty);
        }

        [Test]
        public async Task FakeNightGuider_refuses_a_guide_as_scripted_and_a_refused_recalibration_erases_the_calibration() {
            await using var guider = new FakeNightGuider(calibrated: true, savedCalibration: true);
            guider.RefuseGuide("the star did not move enough");

            var refused = await CallAsync(guider, "guide", GuideWithANewCalibration);
            Assert.That((string?)refused["error"]?["message"], Is.EqualTo("the star did not move enough"));
            Assert.That(guider.IsGuiding, Is.False);
            Assert.That((bool?)(await CallAsync(guider, "get_calibrated"))["result"], Is.False, "the recalibration erased it before it failed");

            Assert.That((bool?)(await CallAsync(guider, "restore_calibration"))["result"], Is.True, "the saved one is put back");
            Assert.That(guider.Calibrated, Is.True);

            var accepted = await CallAsync(guider, "guide", GuideOnTheCalibrationItHas);
            Assert.That(accepted["error"], Is.Null, "only the scripted number of guides is refused");
            Assert.That(guider.IsGuiding, Is.True);
            Assert.That(guider.Commands, Is.EqualTo(new[] {
                FakeNightGuider.Guide(recalibrate: true, refused: true), "restore_calibration", FakeNightGuider.Guide(recalibrate: false),
            }));
        }

        [Test]
        public async Task FakeNightGuider_with_no_saved_calibration_has_nothing_to_put_back() {
            await using var guider = new FakeNightGuider(calibrated: true, savedCalibration: false);
            guider.RefuseGuide("the star did not move enough");
            await CallAsync(guider, "guide", GuideWithANewCalibration);

            Assert.That((bool?)(await CallAsync(guider, "restore_calibration"))["result"], Is.False);
            Assert.That(guider.Calibrated, Is.False);
        }

        [Test]
        public async Task FakeNightGuider_repeats_settled_after_a_guide_until_it_is_told_the_settle_is_over() {
            await using var guider = new FakeNightGuider();
            using var listener = new TcpClient();
            await listener.ConnectAsync(IPAddress.Loopback, guider.Port);
            using var events = new StreamReader(listener.GetStream(), Encoding.ASCII);

            await CallAsync(guider, "guide", GuideOnTheCalibrationItHas);
            Assert.That(await CountAsync(events, "SettleDone", atLeast: 3, within: TimeSpan.FromSeconds(5)), Is.GreaterThanOrEqualTo(3),
                "a client that starts listening late still hears it");

            guider.Settled();
            await Task.Delay(400); // longer than two repeats: whatever was on its way has arrived
            await CountAsync(events, "SettleDone", atLeast: int.MaxValue, within: TimeSpan.FromMilliseconds(50)); // read what arrived
            Assert.That(await CountAsync(events, "SettleDone", atLeast: 1, within: TimeSpan.FromMilliseconds(600)), Is.Zero,
                "nothing more after the settle is over");
        }

        [Test]
        public async Task FakeNightGuider_with_its_calibration_held_stays_calibrating_and_uncalibrated_until_it_is_let_go() {
            await using var guider = new FakeNightGuider(calibrated: true) { HoldCalibration = true };

            var accepted = await CallAsync(guider, "guide", GuideWithANewCalibration);
            Assert.That(accepted["error"], Is.Null);
            Assert.That((string?)(await CallAsync(guider, "get_app_state"))["result"], Is.EqualTo(FakeNightGuider.Calibrating));
            Assert.That(await GreetingStateAsync(guider), Is.EqualTo(FakeNightGuider.Calibrating));
            Assert.That((bool?)(await CallAsync(guider, "get_calibrated"))["result"], Is.False, "the old calibration is gone, the new one not there yet");
            Assert.That(guider.IsGuiding, Is.False);
            Assert.That(guider.SettleOwed, Is.False, "no settle before guiding began");

            guider.CompleteCalibration();

            Assert.That((string?)(await CallAsync(guider, "get_app_state"))["result"], Is.EqualTo(FakeNightGuider.GuidingState));
            Assert.That(guider.Calibrated, Is.True);

            // A guide on the calibration it has is not held: there is nothing to calibrate.
            await CallAsync(guider, "stop_capture");
            await CallAsync(guider, "guide", GuideOnTheCalibrationItHas);
            Assert.That(guider.State, Is.EqualTo(FakeNightGuider.GuidingState));
        }

        [Test]
        public async Task FakeNightGuider_with_its_settle_held_says_settled_only_once_it_is_let_go() {
            await using var guider = new FakeNightGuider { HoldSettle = true };
            using var listener = new TcpClient();
            await listener.ConnectAsync(IPAddress.Loopback, guider.Port);
            using var events = new StreamReader(listener.GetStream(), Encoding.ASCII);

            await CallAsync(guider, "guide", GuideOnTheCalibrationItHas);
            Assert.That(guider.IsGuiding, Is.True);
            Assert.That(guider.SettleOwed, Is.True);
            Assert.That(await CountAsync(events, "SettleDone", atLeast: 1, within: TimeSpan.FromMilliseconds(600)), Is.Zero,
                "held: longer than three repeats and not a word");

            guider.ReleaseSettle();

            Assert.That(guider.SettleOwed, Is.False);
            Assert.That(await CountAsync(events, "SettleDone", atLeast: 2, within: TimeSpan.FromSeconds(5)), Is.GreaterThanOrEqualTo(2),
                "let go: said, and repeated");
        }

        // One message on its own connection; returns the reply with the matching id.
        private static async Task<JsonObject> CallAsync(FakeNightGuider guider, string method, string? parameters = null) {
            using var tcp = new TcpClient();
            await tcp.ConnectAsync(IPAddress.Loopback, guider.Port);
            var stream = tcp.GetStream();
            var request = parameters is null
                ? $$"""{"method":"{{method}}","id":"1"}"""
                : $$"""{"method":"{{method}}","params":{{parameters}},"id":"1"}""";
            await stream.WriteAsync(Encoding.ASCII.GetBytes(request + Environment.NewLine));
            using var reader = new StreamReader(stream, Encoding.ASCII);
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            string? line;
            while ((line = await reader.ReadLineAsync(cts.Token)) is not null) {
                var message = (JsonObject)JsonNode.Parse(line)!;
                if ((string?)message["id"] == "1") {
                    return message;
                }
            }
            throw new InvalidOperationException($"no reply to {method}");
        }

        // The AppState a new connection is greeted with.
        private static async Task<string?> GreetingStateAsync(FakeNightGuider guider) {
            using var tcp = new TcpClient();
            await tcp.ConnectAsync(IPAddress.Loopback, guider.Port);
            using var reader = new StreamReader(tcp.GetStream(), Encoding.ASCII);
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            string? line;
            while ((line = await reader.ReadLineAsync(cts.Token)) is not null) {
                var message = (JsonObject)JsonNode.Parse(line)!;
                if ((string?)message["Event"] == "AppState") {
                    return (string?)message["State"];
                }
            }
            return null;
        }

        // Reads events until atLeast of the named kind arrived or the time is up; returns how many arrived.
        private static async Task<int> CountAsync(StreamReader events, string kind, int atLeast, TimeSpan within) {
            var count = 0;
            using var cts = new CancellationTokenSource(within);
            try {
                while (count < atLeast) {
                    var line = await events.ReadLineAsync(cts.Token);
                    if (line is null) {
                        break;
                    }
                    if ((string?)((JsonObject)JsonNode.Parse(line)!)["Event"] == kind) {
                        count++;
                    }
                }
            } catch (OperationCanceledException) {
                // the time is up
            }
            return count;
        }
    }
}
