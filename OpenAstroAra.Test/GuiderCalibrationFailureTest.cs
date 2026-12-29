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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility.Notification;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// How a start of guiding ends when its calibration does not work. The numbers are from the rig night of 2026-12-15: 61
    /// West steps moved the star 23.6 of the 25 px, the guider said "RA Calibration Failed", went back to "Selected" with its
    /// guide request still open, and Ara waited another 301 s.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback sockets against the fake guider
    [NonParallelizable] // Notifier.Use is process-global
    public class GuiderCalibrationFailureTest {

        private const string NightsReason = "RA Calibration Failed: star did not move enough";
        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(15);
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();

        private sealed class RecordingSink : INotifierSink {
            public readonly List<string> Seen = new();
            public void Notify(bool isError, string? header, string message) {
                lock (Seen) {
                    Seen.Add(message);
                }
            }
        }

        /// <summary>A guider that keeps its guide request open as the real ones do (2.2.0 and 3.0.0): a failed calibration
        /// leaves it open in state "Selected", a new guide is refused until a stop_capture ends it, and the end of every
        /// request is one SettleDone.</summary>
        private sealed class CalibratingGuider : IAsyncDisposable {
            private readonly object _gate = new();
            private readonly List<string> _commands = new();
            private string _state = "Stopped";
            private bool _requestOpen;

            public FakeGuider Server { get; } = FakeGuider.Start();

            /// <summary>What an accepted guide does: true = calibrate until the test says how it ends, false = guide at once.</summary>
            public bool Calibrates { get; set; } = true;

            public bool RefusesToClear { get; set; }

            public bool RefusesToStop { get; set; }

            public CalibratingGuider() {
                Server.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
                Server.OnRpc("get_pixel_scale", JsonValue.Create(6.45));
                Server.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
                Server.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
                Server.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
                Server.OnRpc("get_connected", JsonValue.Create(true));
                Server.OnRpc("get_app_state", _ => {
                    var state = State;
                    if (state == "Calibrating") { Interlocked.Increment(ref _saidCalibrating); }
                    return JsonValue.Create(state);
                });
                Server.OnRpc("get_lock_position", new JsonArray(320.0, 240.0));
                Server.OnRpc("guide", Guide);
                Server.OnRpc("stop_capture", _ => Stop());
                Server.OnRpc("clear_calibration", _ => {
                    Note("clear_calibration");
                    if (RefusesToClear) { throw new InvalidOperationException("cannot clear calibration while calibrating"); }
                    return JsonValue.Create(0);
                });
                Server.OnRpc("restore_calibration", _ => {
                    Note("restore_calibration");
                    if (State != "Stopped") { throw new InvalidOperationException("cannot restore calibration while calibrating or guiding"); }
                    return JsonValue.Create(true);
                });
            }

            public string State { get { lock (_gate) { return _state; } } }

            private int _saidCalibrating;
            private volatile bool _saidSettled;

            /// <summary>A start that found the calibration running waits for its end: it asked for the state, heard
            /// "Calibrating" and asked again.</summary>
            public bool IsWaitedOn => Volatile.Read(ref _saidCalibrating) >= 2;

            /// <summary>The SettleDone is on its way. True before the first byte of it is sent, so whoever acted on it finds
            /// this true; the end of the call that sends it may come later than that.</summary>
            public bool SaidSettled { get => _saidSettled; private set => _saidSettled = value; }

            /// <summary>The commands in order; a guide that was refused is "guide refused".</summary>
            public string[] Commands { get { lock (_gate) { return _commands.ToArray(); } } }

            public void ClearCommands() { lock (_gate) { _commands.Clear(); } }

            public int Count(string command) => Commands.Count(c => c == command);

            private void Note(string command) { lock (_gate) { _commands.Add(command); } }

            /// <summary>The state a daemon that starts in the middle of the night finds.</summary>
            public void Put(string state) { lock (_gate) { _state = state; _requestOpen = true; } }

            private JsonValue Guide(JsonObject request) {
                lock (_gate) {
                    if (_requestOpen) {
                        _commands.Add("guide refused");
                        throw new InvalidOperationException("Cannot initiate guide while guide is in progress");
                    }
                    _commands.Add("guide");
                    _requestOpen = true;
                    _state = Calibrates ? "Calibrating" : "Guiding";
                }
                if (Calibrates) {
                    _ = Server.BroadcastAsync(PhdEvents.StartCalibration());
                } else {
                    _ = SettleSoonAsync();
                }
                return JsonValue.Create(0);
            }

            private JsonValue Stop() {
                bool calibrating, open;
                lock (_gate) {
                    _commands.Add("stop_capture");
                    if (RefusesToStop) { throw new InvalidOperationException("busy"); }
                    calibrating = _state == "Calibrating";
                    open = _requestOpen;
                    _state = "Stopped";
                    _requestOpen = false;
                }
                _ = EndAsync();
                return JsonValue.Create(0);

                async Task EndAsync() {
                    if (calibrating) {
                        await Server.BroadcastAsync(PhdEvents.CalibrationFailed("Calibration manually stopped")).ConfigureAwait(false);
                        await Server.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
                    }
                    await Server.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false);
                    if (open) {
                        await Server.BroadcastAsync(PhdEvents.SettleDone(1, "Image capture stopped")).ConfigureAwait(false);
                    }
                }
            }

            /// <summary>The night's West leg: 61 steps that end 1.4 px short.</summary>
            public async Task StepWestAsync(int steps = 61) {
                for (var i = 1; i <= steps; i++) {
                    await Server.BroadcastAsync(PhdEvents.Calibrating("West", i, i * 23.624 / 61)).ConfigureAwait(false);
                }
            }

            public Task FailCalibrationAsync(string reason) {
                lock (_gate) { _state = "Selected"; }
                return Server.BroadcastAsync(PhdEvents.CalibrationFailed(reason));
            }

            /// <summary>Guider 3.0.0 gives the camera's own reason in the same event and ends the request itself.</summary>
            public async Task FailCameraAsync(string reason) {
                lock (_gate) { _state = "Stopped"; _requestOpen = false; }
                await Server.BroadcastAsync(PhdEvents.CalibrationFailed(reason)).ConfigureAwait(false);
                await Server.BroadcastAsync(PhdEvents.GuidingStopped()).ConfigureAwait(false);
                await Server.BroadcastAsync(PhdEvents.LoopingExposuresStopped()).ConfigureAwait(false);
                await Server.BroadcastAsync(PhdEvents.SettleDone(1, reason)).ConfigureAwait(false);
            }

            public async Task CompleteCalibrationAsync() {
                lock (_gate) { _state = "Guiding"; }
                await Server.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
                await SettleSoonAsync().ConfigureAwait(false);
            }

            // Later than the client's next look at the state, as on a rig.
            private async Task SettleSoonAsync() {
                await Server.BroadcastAsync(PhdEvents.StartGuiding()).ConfigureAwait(false);
                await Server.BroadcastAsync(PhdEvents.SettleBegin()).ConfigureAwait(false);
                await Task.Delay(2500).ConfigureAwait(false);
                lock (_gate) { _requestOpen = false; }
                SaidSettled = true;
                await Server.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
            }

            public ValueTask DisposeAsync() => Server.DisposeAsync();
        }

        private CalibratingGuider _fake = null!;
        private HeadlessProfileService _profile = null!;

        [SetUp]
        public void StartGuider() {
            _fake = new CalibratingGuider();
            _profile = new HeadlessProfileService();
            _profile.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            _profile.ActiveProfile.GuiderSettings.PHD2ServerPort = _fake.Server.Port;
        }

        [TearDown]
        public async Task StopGuider() {
            Notifier.Use(null);
            await _fake.DisposeAsync().ConfigureAwait(false);
        }

        private async Task<PHD2Guider> ConnectAsync() {
            var guider = new PHD2Guider(_profile);
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(60));
            Assert.That(await guider.Connect(cts.Token).ConfigureAwait(false), Is.True);
            _fake.ClearCommands(); // the connect's settings push stops the guider
            return guider;
        }

        private async Task CalibratingAsync(int guides = 1) =>
            Assert.That(await Until(() => _fake.State == "Calibrating" && _fake.Count("guide") == guides).ConfigureAwait(false), Is.True, "the guider calibrates");

        private static async Task<bool> Until(Func<bool> condition) {
            var clock = Stopwatch.StartNew();
            while (clock.Elapsed < Soon) {
                if (condition()) {
                    return true;
                }
                await Task.Delay(20).ConfigureAwait(false);
            }
            return condition();
        }

        [Test]
        public async Task A_failed_calibration_ends_the_start_at_once_with_the_guiders_reason() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            var start = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.StepWestAsync().ConfigureAwait(false);
            await _fake.FailCalibrationAsync(NightsReason).ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartError, Is.EqualTo(NightsReason));
            Assert.That(guider.LastStartFailure, Is.EqualTo(GuiderStartFailure.CalibrationFailed));
            Assert.That(guider.CalibrationRun.State, Is.EqualTo("failed"));
            Assert.That(guider.CalibrationRun.Steps, Has.Count.EqualTo(61));
            Assert.That(_fake.Count("stop_capture"), Is.EqualTo(1), "the open request is ended");

            var next = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync(guides: 2).ConfigureAwait(false);
            await _fake.CompleteCalibrationAsync().ConfigureAwait(false);
            Assert.That(await next.WaitAsync(Soon).ConfigureAwait(false), Is.True, "nothing of the failed start reaches the next one");
            Assert.That(_fake.Count("guide refused"), Is.Zero);
        }

        [Test]
        public async Task A_camera_fault_during_a_calibration_may_be_tried_once_more() {
            const string cameraReason = "camera error: the server closed the connection";
            using var guider = await ConnectAsync().ConfigureAwait(false);
            var start = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.StepWestAsync(5).ConfigureAwait(false);
            await _fake.FailCameraAsync(cameraReason).ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartError, Is.EqualTo(cameraReason));
            Assert.That(guider.LastStartFailure, Is.EqualTo(GuiderStartFailure.Other), "only a calibration's own answer is final");
            Assert.That(guider.CalibrationRun.State, Is.EqualTo("failed"));
        }

        // Every failure of the calibration itself in guider 2.2.0 and 3.0.0 (scope.cpp, stepguider.cpp).
        [TestCase("DEC Calibration Failed: star did not move enough")]
        [TestCase("Backlash Clearing Failed: star did not move enough")]
        [TestCase("Calibration failed: the Dec guide mode was changed from Off during calibration")]
        public async Task The_calibrations_own_answer_is_final(string reason) {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            var start = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.FailCalibrationAsync(reason).ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartFailure, Is.EqualTo(GuiderStartFailure.CalibrationFailed));
        }

        [Test]
        public async Task A_calibration_stopped_by_Ara_is_no_failure_and_warns_nobody() {
            var sink = new RecordingSink();
            Notifier.Use(sink);
            using var guider = await ConnectAsync().ConfigureAwait(false);
            var start = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.StepWestAsync(5).ConfigureAwait(false);

            Assert.That(await guider.StopGuiding(CancellationToken.None).ConfigureAwait(false), Is.True);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartFailure, Is.EqualTo(GuiderStartFailure.Stopped));
            Assert.That(guider.LastStartError, Is.EqualTo("guiding was stopped"));
            Assert.That(guider.CalibrationRun.Error, Is.EqualTo("stopped before calibration finished"));
            Assert.That(sink.Seen, Is.Empty);
            Assert.That(_fake.Count("stop_capture"), Is.EqualTo(1), "the request is closed already");
        }

        [TestCase(true, "the guide star was lost during the calibration")]
        [TestCase(false, "the calibration made no progress for")]
        public async Task A_calibration_that_makes_no_progress_ends_the_start(bool starLost, string reason) {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            guider.CalibrationStallLimit = TimeSpan.FromSeconds(1);
            var start = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.StepWestAsync(5).ConfigureAwait(false);
            // Both guiders calibrate on without a star: an event per frame, no step, no failure.
            for (var i = 0; starLost && !start.IsCompleted && i < 100; i++) {
                await _fake.Server.BroadcastAsync(PhdEvents.StarLost(i + 1)).ConfigureAwait(false);
                await Task.Delay(100).ConfigureAwait(false);
            }

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartError, Does.StartWith(reason));
            Assert.That(guider.LastStartFailure, Is.EqualTo(GuiderStartFailure.CalibrationStalled));
            Assert.That(_fake.Count("stop_capture"), Is.EqualTo(1));
        }

        [Test]
        public async Task A_calibration_that_steps_on_is_never_cut_short() {
            // A good calibration took 332 s that night, longer than the 300 s a start waits for guiding to begin.
            _profile.ActiveProfile.GuiderSettings.AutoRetryStartGuidingTimeoutSeconds = 1;
            using var guider = await ConnectAsync().ConfigureAwait(false);
            guider.CalibrationStallLimit = TimeSpan.FromSeconds(2);
            _fake.Server.OnRpc("get_calibrated", JsonValue.Create(true)); // it can still decide to calibrate
            var start = guider.StartGuiding(false, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            for (var i = 1; i <= 20; i++) {
                await _fake.Server.BroadcastAsync(PhdEvents.Calibrating("West", i, i)).ConfigureAwait(false);
                await Task.Delay(250).ConfigureAwait(false);
            }
            await _fake.CompleteCalibrationAsync().ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.True, guider.LastStartError);
            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("guide"));
        }

        [Test]
        public async Task A_start_does_not_wait_for_ever_behind_one_that_hangs() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            guider.StuckStartLimit = TimeSpan.FromMilliseconds(500);
            using var answer = new ManualResetEventSlim();
            _fake.Server.OnRpc("get_lock_position", _ => { answer.Wait(TimeSpan.FromSeconds(30)); return new JsonArray(320.0, 240.0); });
            var first = guider.StartGuiding(false, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);

            var second = await guider.StartGuiding(false, NoProgress, CancellationToken.None).WaitAsync(Soon).ConfigureAwait(false);

            Assert.That(second, Is.False);
            Assert.That(guider.LastStartError, Is.EqualTo("an earlier start of guiding is still running"));
            answer.Set();
            await _fake.FailCalibrationAsync(NightsReason).ConfigureAwait(false);
            await first.WaitAsync(Soon).ConfigureAwait(false);
        }

        [Test]
        public async Task A_request_left_open_by_a_calibration_nobody_waited_for_is_ended_first() {
            // The daemon started again after the calibration failed.
            using var guider = await ConnectAsync().ConfigureAwait(false);
            _fake.Put("Selected");
            _fake.Calibrates = false;

            Assert.That(await guider.StartGuiding(false, NoProgress, CancellationToken.None).WaitAsync(Soon).ConfigureAwait(false), Is.True, guider.LastStartError);

            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("guide refused, stop_capture, guide"));
        }

        [Test]
        public async Task A_calibration_found_running_that_works_is_waited_on_until_the_guider_has_settled() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            _fake.Put("Calibrating");
            var start = guider.StartGuiding(false, NoProgress, CancellationToken.None);
            Assert.That(await Until(() => _fake.IsWaitedOn).ConfigureAwait(false), Is.True, "the start waits for the calibration it found");
            var settling = _fake.CompleteCalibrationAsync(); // its SettleDone comes 2.5 s later

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.True, guider.LastStartError);
            Assert.That(_fake.SaidSettled, Is.True, "the first light would start while the star is still pulled in");
            Assert.That(_fake.Commands, Is.Empty);
            await settling.ConfigureAwait(false);
        }

        [Test]
        public async Task A_calibration_found_running_that_fails_ends_the_start_too() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            _fake.Put("Calibrating");
            var start = guider.StartGuiding(false, NoProgress, CancellationToken.None);
            Assert.That(await Until(() => _fake.IsWaitedOn).ConfigureAwait(false), Is.True, "the start waits for the calibration it found");
            await _fake.FailCalibrationAsync("DEC Calibration Failed: star did not move enough").ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartError, Is.EqualTo("DEC Calibration Failed: star did not move enough"));
            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("stop_capture"));
        }

        [Test]
        public async Task A_new_calibration_on_a_guider_that_guides_stops_it_first() {
            // #2361 — it answered "guiding" with nothing done, and Ara took that for a new calibration.
            using var guider = await ConnectAsync().ConfigureAwait(false);
            _fake.Put("Guiding");
            var start = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.CompleteCalibrationAsync().ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.True, guider.LastStartError);
            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("stop_capture, guide"));
        }

        [Test]
        public async Task A_start_that_wants_no_new_calibration_leaves_a_guider_that_guides_alone() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            _fake.Put("Guiding");

            Assert.That(await guider.StartGuiding(false, NoProgress, CancellationToken.None).WaitAsync(Soon).ConfigureAwait(false), Is.True);
            Assert.That(_fake.Commands, Is.Empty);
        }

        [Test]
        public async Task A_second_start_that_waited_for_a_new_calibration_does_not_ask_for_another() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            var first = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            var second = guider.StartGuiding(true, NoProgress, CancellationToken.None);
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.CompleteCalibrationAsync().ConfigureAwait(false);

            Assert.That(await first.WaitAsync(Soon).ConfigureAwait(false), Is.True, guider.LastStartError);
            Assert.That(await second.WaitAsync(Soon).ConfigureAwait(false), Is.True, guider.LastStartError);
            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("guide"));
        }

        [Test]
        public async Task Guiding_that_does_not_stop_for_a_new_calibration_fails_the_start() {
            using var guider = await ConnectAsync().ConfigureAwait(false);
            _fake.Put("Guiding");
            _fake.RefusesToStop = true;

            Assert.That(await guider.StartGuiding(true, NoProgress, CancellationToken.None).WaitAsync(Soon).ConfigureAwait(false), Is.False);
            Assert.That(guider.LastStartError, Is.EqualTo("guiding did not stop for the new calibration"));
            Assert.That(_fake.Count("guide"), Is.Zero);
        }

        private async Task<GuiderService> ConnectedServiceAsync(IProfileStore? store = null) {
            var svc = new GuiderService(_profile,
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), profileStore: store);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _fake.Server.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await Until(() => svc.GetReading().Connected).ConfigureAwait(false), Is.True);
            _fake.ClearCommands();
            return svc;
        }

        [Test]
        public async Task The_earlier_calibration_is_put_back_only_once_the_failed_request_is_ended() {
            // The guider refuses the restore while anything runs.
            using var svc = await ConnectedServiceAsync().ConfigureAwait(false);
            var start = svc.RecalibrateAndGuideAsync(NoProgress, CancellationToken.None).Guides();
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.StepWestAsync().ConfigureAwait(false);
            _fake.Calibrates = false;
            await _fake.FailCalibrationAsync(NightsReason).ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.True);
            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("guide, stop_capture, restore_calibration, guide"));
        }

        /// <summary>#2360 — after a flip, on an off-axis guider whose camera was turned: the new calibration runs and fails.</summary>
        private async Task<(GuiderService Svc, GuidingNotStartedException Why)> ANewCalibrationFailsAfterATurnAsync() {
            var store = new InMemoryProfileStore();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderSetupType = "oag" });
            var svc = await ConnectedServiceAsync(store).ConfigureAwait(false);
            svc.CameraTurnAsked(2);
            svc.CameraAngleSeen(35, 41, false);
            Assert.That(svc.CalibrationTonightStale(), Is.EqualTo("camera"));
            var start = svc.RecalibrateAndGuideAsync(NoProgress, CancellationToken.None).Refusal();
            await CalibratingAsync().ConfigureAwait(false);
            await _fake.StepWestAsync().ConfigureAwait(false);
            await _fake.FailCalibrationAsync(NightsReason).ConfigureAwait(false);
            var why = await start.WaitAsync(Soon).ConfigureAwait(false) as GuidingNotStartedException;
            Assert.That(why, Is.Not.Null);
            return (svc, why!);
        }

        [Test]
        public async Task After_a_flip_a_calibration_that_ran_and_failed_is_not_run_again_when_the_earlier_one_no_longer_fits() {
            // The same pulses give the same answer, so the run pauses at once.
            var (svc, why) = await ANewCalibrationFailsAfterATurnAsync().ConfigureAwait(false);
            using var _svc = svc;

            Assert.That(string.Join(", ", _fake.Commands), Is.EqualTo("guide, stop_capture, clear_calibration"));
            Assert.That(why.EndedForGood, Is.True);
        }

        [Test]
        public async Task A_guider_that_will_not_clear_its_calibration_raises_no_second_message() {
            _fake.RefusesToClear = true;
            var sink = new RecordingSink();
            Notifier.Use(sink);
            var (svc, why) = await ANewCalibrationFailsAfterATurnAsync().ConfigureAwait(false);
            using var _svc = svc;

            Assert.That(_fake.Count("clear_calibration"), Is.EqualTo(1));
            Assert.That(why.Reason, Is.EqualTo(NightsReason), "the reason for the pause is the start's own");
            lock (sink.Seen) {
                Assert.That(sink.Seen, Has.None.Contain("cannot clear calibration"));
            }
        }

        [Test]
        public async Task A_stop_during_a_new_calibration_does_not_start_guiding_again() {
            using var svc = await ConnectedServiceAsync().ConfigureAwait(false);
            var start = svc.RecalibrateAndGuideAsync(NoProgress, CancellationToken.None).Refusal();
            await CalibratingAsync().ConfigureAwait(false);
            await svc.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);

            Assert.That(await start.WaitAsync(Soon).ConfigureAwait(false), Is.InstanceOf<GuidingNotStartedException>().With.Property(nameof(GuidingNotStartedException.EndedForGood)).True);
            Assert.That(_fake.Commands, Does.Not.Contain("restore_calibration"));
            Assert.That(_fake.Count("guide"), Is.EqualTo(1));
        }
    }
}
