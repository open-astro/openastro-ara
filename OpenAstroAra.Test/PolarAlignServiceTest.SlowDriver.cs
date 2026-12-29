#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceStateClasses;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2067 — the check of a stop over the daemon's own <see cref="MountStateReader"/>, with drivers that take long for a
    /// state. In real time, ten times as fast as the daemon; every time below is in seconds of the daemon's.</summary>
    public partial class PolarAlignServiceTest {

        /// <summary>A driver between the check and the simulated mount.</summary>
        [SuppressMessage("Usage", "CA2213:Disposable fields should be disposed", Justification = "A question or a stop may still wait for them when a test ends.")]
        private sealed class SlowDriver : IDisposable {
            /// <summary>The questions to the mount for one state of the iOptron driver of an AlpacaBridge 5 or 6, one after the other.</summary>
            private const int StateQuestions = 13;
            private const int RefreshQuestions = 8;

            private readonly SemaphoreSlim _line = new(1, 1); // one question or stop at a time gets to the mount
            private readonly FakeGemMount _mount;
            private readonly TimeSpan _reply;
            private readonly bool _polls;
            private readonly FakeTelescopeDevice _device;
            private readonly CancellationTokenSource _gone = new();
            private readonly TaskCompletionSource _refreshed = new(TaskCreationOptions.RunContinuationsAsynchronously);
            private int _states;

            /// <summary>How many whole states were asked for.</summary>
            public int WholeStates => Volatile.Read(ref _states);

            /// <param name="mount">The simulated mount; its fresh readings go through this driver from now on.</param>
            /// <param name="seconds">How long the mount takes for each reply; for a driver that polls, each answer of the driver.</param>
            /// <param name="polls">0: a driver that asks the mount for each state and stamps it with the time of its answer. Else it
            /// answers from its last poll, up to this many seconds old, with that poll's stamp.</param>
            public SlowDriver(FakeGemMount mount, double seconds, double polls) {
                (_mount, _reply, _polls) = (mount, TimeSpan.FromSeconds(seconds / 10), polls > 0);
                States = new MountStateReader(State, Values) { SlowStateAfter = TimeSpan.FromSeconds(0.3), QuickRefresh = TimeSpan.FromSeconds(0.1) };
                _device = new FakeTelescopeDevice { States = States };
                mount.StampsReadings = true;
                mount.DriverCache = TimeSpan.FromSeconds(polls / 10);
                mount.ReadsOver = () => Task.Run(() => {
                    var asked = DateTimeOffset.UtcNow;
                    var like = _mount.ReadDriver();
                    return TelescopeService.ReadOneState(_device, readPierSide: true) is { } r && like is not null
                        ? r with { ReadAtUtc = asked, SessionEpoch = like.SessionEpoch, Frame = like.Frame } : null;
                });
                if (!_polls) {
                    mount.StopWaitsFor = async () => {
                        await _line.WaitAsync().ConfigureAwait(false);
                        try {
                            await Task.Delay(Quick ? TimeSpan.Zero : _reply).ConfigureAwait(false);
                        } finally {
                            _line.Release();
                        }
                    };
                }
            }

            public MountStateReader States { get; }

            /// <summary>Answers at once: for half a minute after its connect an AlpacaBridge 5 or 6 does so on any mount.</summary>
            public bool Quick { get; set; }

            /// <summary>Told how many whole states were asked for, as each one begins.</summary>
            public Action<int>? OnState { get; set; }

            /// <summary>What the daemon's refreshes of the mount do while the driver is as quick, or as slow, as it is now.</summary>
            public async Task LearnAsync(TimeSpan? within = null) {
                States.StampStatesWithin = within ?? States.StampStatesWithin;
                for (var i = 0; i < 2; i++) {
                    await States.LearnStampAsync().ConfigureAwait(false);
                }
            }

            public void Dispose() {
                _gone.Cancel(); // what is still on its way ends by itself: the line and the token stay usable for it
                _device.Dispose();
            }

            /// <summary>The daemon's own refresh of the mount goes on beside the run: every 2 s eight questions in the same line. Each is
            /// a request of its own, so whoever waits gets a turn between two of them; between the questions of one state not always.
            /// Returns once the first refresh is in: a user takes longer than that to start a run.</summary>
            public Task StartRefreshesAsync() {
                _ = Task.Run(RefreshAsync);
                return _refreshed.Task;
            }

            private async Task RefreshAsync() {
                while (!_gone.IsCancellationRequested) {
                    var watch = Stopwatch.StartNew();
                    for (var i = 0; i < RefreshQuestions; i++) {
                        Ask(1);
                        await Task.Delay(2).ConfigureAwait(false);
                    }
                    States.RefreshTook(watch.Elapsed);
                    _refreshed.TrySetResult();
                    await Task.Delay(TimeSpan.FromSeconds(0.2)).ConfigureAwait(false);
                }
            }

            private void Ask(int questions) {
                for (var i = 0; i < questions && !Quick && !_gone.IsCancellationRequested; i++) {
                    if (_polls) {
                        Thread.Sleep(_reply);
                        return;
                    }
                    _line.Wait();
                    try {
                        Thread.Sleep(_reply);
                    } finally {
                        _line.Release();
                    }
                }
            }

            private TelescopeState? State() {
                var number = Interlocked.Increment(ref _states);
                OnState?.Invoke(number);
                Ask(2); // the position and Slewing, then the rest
                var r = _mount.ReadDriver();
                if (!_polls) {
                    Ask(StateQuestions - 2);
                }
                return r is null ? null : new TelescopeState {
                    RightAscension = r.RaHours, Declination = r.DecDegrees, Slewing = r.Slewing,
                    TimeStamp = _polls ? r.SampledAtUtc!.Value.UtcDateTime : DateTime.UtcNow,
                };
            }

            private TelescopeState Values() {
                Ask(2);
                return _mount.ReadDriver() is { } r
                    ? new TelescopeState { RightAscension = r.RaHours, Declination = r.DecDegrees, Slewing = r.Slewing }
                    : throw new InvalidOperationException("no position");
            }
        }

        /// <summary>A test machine that is busy makes no driver a slow one while the stamps are looked at.</summary>
        private static readonly TimeSpan HoweverBusy = TimeSpan.FromSeconds(20);

        /// <param name="stops">The mount stops and the run is to go on: a test machine that hangs must not end it at one of the daemon's
        /// limits. What a check asks the mount for is counted instead.</param>
        private static (PolarAlignService Svc, FrameWatchSolver Frames) NewSlowDriverService(FakeGemMount mount, WsRecorder ws, bool stops = false) {
            mount.EventCount = () => ws.Events.Count;
            var frames = new FrameWatchSolver(mount);
            var svc = NewServiceOn(NewFake(), frames, mount, ws, TenDegreeStore());
            svc.AxisRateDegPerSec = 30.0;
            UseTheDaemonsLimits(svc, faster: 10);
            if (stops) {
                svc.TurnStopWindow = svc.TurnReadTimeout = svc.StopVerifyWindow = svc.StopReachWindow = HoweverBusy;
                svc.MotorCommandTimeout = svc.StopCommandTimeout = HoweverBusy;
            }
            return (svc, frames);
        }

        // The iOptron driver of an AlpacaBridge 5 or 6: thirteen questions to the mount for one state, 4 s or 13 s of them, and the
        // stops wait in the same line. Its stamp is the time of its answer, so once a state was slow the single values are asked for.
        [RetryAfterAStall]
        [TestCase(0.3)]
        [TestCase(1.0)]
        public async Task A_driver_that_asks_a_slow_mount_for_every_value_confirms_both_turns_and_the_Stop(double reply) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            using var driver = new SlowDriver(mount, reply, polls: 0) { Quick = true };
            await driver.LearnAsync(HoweverBusy).ConfigureAwait(false);
            driver.Quick = false;
            await driver.StartRefreshesAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            var before = driver.WholeStates;
            var ws = new WsRecorder();
            var (svc, frames) = NewSlowDriverService(mount, ws, stops: true);
            using var _ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            // A reading has 12 s: one whole state fits where a reply takes 0.3 s, and none where it takes 1 s.
            Assert.That(driver.WholeStates - before, Is.LessThanOrEqualTo(reply < 1.0 ? 1 : 0));

            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(ws.Count(WsEventCatalog.PolarAlignStopped), Is.EqualTo(1));
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False);
        }

        // The same driver on a mount that lets the first stop of the turn go by, or every one, and that says it does not slew.
        [RetryAfterAStall]
        [TestCase(0.3, 1)]
        [TestCase(1.0, 1)]
        [TestCase(0.3, int.MaxValue)]
        [TestCase(1.0, int.MaxValue)]
        public async Task The_single_values_of_a_slow_driver_never_call_a_mount_that_turns_still(double reply, int ignored) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            using var driver = new SlowDriver(mount, reply, polls: 0) { Quick = true };
            await driver.LearnAsync(HoweverBusy).ConfigureAwait(false);
            driver.Quick = false;
            await driver.StartRefreshesAsync().WaitAsync(SignalTimeout).ConfigureAwait(false);
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.MoveAxisStopIgnored = ignored;
            mount.AbortIgnored = ignored == 1 ? 0 : ignored;
            var ws = new WsRecorder();
            var (svc, frames) = NewSlowDriverService(mount, ws, stops: ignored == 1);
            using var _ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenAsync(e => e.Any(x => x.Type == WsEventCatalog.PolarAlignProgress || x.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);
            if (ignored == 1) {
                await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);
            }

            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "a frame was taken while the mount turned. " + mount.Describe());
            var errors = ws.Events.Where(e => e.Type == WsEventCatalog.PolarAlignError).Select(e => e.Payload.GetProperty("reason").GetString());
            if (ignored == 1) {
                Assert.That(errors, Has.None.EqualTo(PolarAlignService.MountDidNotStop), "the second stop stopped it");
                Assert.That(frames.Frames, Has.Count.GreaterThanOrEqualTo(2), "the run went on");
            } else {
                Assert.That(errors, Is.EqualTo(new[] { PolarAlignService.MountDidNotStop }));
                Assert.That(frames.Frames, Has.Count.EqualTo(1), "no frame after the turn");
            }
        }

        // A driver that polls, on a link so slow that each answer brings a newer poll. The mount lets the stop of the turn go by, and
        // the driver loses the mount for 20 s just then: it serves one old place again and again, not slewing. Only its stamp tells,
        // so its state is waited for however slow it is, whether or not the link was ever quick enough to learn what the stamp is.
        [RetryAfterAStall]
        [TestCase(1.0, true)]
        [TestCase(1.0, false)]
        [TestCase(4.0, true)]
        [TestCase(4.0, false)]
        public async Task An_old_place_served_again_by_a_driver_that_polls_over_a_slow_link_is_never_taken_for_still(double polls, bool wasQuick) {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            using var driver = new SlowDriver(mount, 4.0, polls) { Quick = wasQuick };
            await driver.LearnAsync(wasQuick ? HoweverBusy : null).ConfigureAwait(false);
            driver.Quick = false;
            mount.SlewingFalseAfter = TimeSpan.Zero;
            mount.MoveAxisStopIgnored = 1;
            mount.StallReadingsAtNextStop = TimeSpan.FromSeconds(2.0);
            var ws = new WsRecorder();
            var (svc, frames) = NewSlowDriverService(mount, ws);
            using var _ = svc;

            await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            await ws.WhenAsync(e => e.Any(x => x.Type == WsEventCatalog.PolarAlignProgress || x.Type == WsEventCatalog.PolarAlignError)).WaitAsync(SignalTimeout).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(frames.Frames.Select(f => f.Moving), Has.All.False, "a frame was taken while the mount turned. " + mount.Describe());
            Assert.That(RaStops(mount), Has.Length.GreaterThanOrEqualTo(2), "the stop was sent again while nobody saw the mount");
        }

        // The mount gets slow in the middle of a check: the first sample has a stamp, the ones after it have none any more. They
        // are no older than the first one was, so they go on from it.
        [RetryAfterAStall]
        [Test]
        public async Task The_single_values_that_follow_a_state_in_one_check_still_confirm_the_turn() {
            var mount = GemAt(-4.0, 85.0, lstHours: 20.0);
            using var driver = new SlowDriver(mount, 0.3, polls: 0) { Quick = true };
            await driver.LearnAsync(HoweverBusy).ConfigureAwait(false);
            driver.States.SlowStateAfter = TimeSpan.FromSeconds(0.2);
            var afterTurn = 0;
            driver.OnState = _ => {
                if (RaTurns(mount).FirstOrDefault()?.EndedAt is not null && Interlocked.Increment(ref afterTurn) == 2) {
                    driver.Quick = false;
                }
            };
            var ws = new WsRecorder();
            var (svc, _) = NewSlowDriverService(mount, ws, stops: true);
            using var __ = svc;

            await FineRunToAdjustingAsync(svc).ConfigureAwait(false);
            await svc.StopAsync(null, CancellationToken.None).ConfigureAwait(false);

            Assert.That(driver.Quick, Is.False, "it got slow within the check");
            Assert.That(ws.Count(WsEventCatalog.PolarAlignError), Is.Zero);
            Assert.That(RaTurns(mount), Has.Length.EqualTo(2));
        }
    }
}
