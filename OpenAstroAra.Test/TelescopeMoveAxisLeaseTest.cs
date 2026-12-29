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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1649 — a direction-pad press carries a lease; when the renewals stop (a sleeping iPad,
    /// dropped Wi-Fi) the daemon stops that axis by itself. A request without a lease behaves as before.</summary>
    [TestFixture]
    public class MoveAxisLeaseTest {

        private static readonly DateTimeOffset T0 = new(2026, 11, 11, 10, 0, 0, TimeSpan.Zero);
        private static readonly int[] Primary = [0];
        private static readonly int[] Secondary = [1];

        [Test]
        public void A_lease_is_clamped_to_250_to_5000_ms() {
            Assert.That(MoveAxisLease.Clamp(10), Is.EqualTo(250));
            Assert.That(MoveAxisLease.Clamp(1000), Is.EqualTo(1000));
            Assert.That(MoveAxisLease.Clamp(60_000), Is.EqualTo(5000));
        }

        [Test]
        public void An_unrenewed_axis_expires_after_its_lease_and_only_once() {
            var lease = new MoveAxisLease();
            lease.Renew(1, 1.0, 1000, T0);
            Assert.That(lease.TakeExpired(T0.AddMilliseconds(999)), Is.Empty);
            Assert.That(lease.TakeExpired(T0.AddMilliseconds(1000)).Select(c => c.Axis), Is.EqualTo(Secondary));
            Assert.That(lease.TakeExpired(T0.AddSeconds(5)), Is.Empty, "an expired axis is stopped once");
            Assert.That(lease.Any, Is.False);
        }

        [Test]
        public void Renewals_keep_an_axis_moving() {
            var lease = new MoveAxisLease();
            lease.Renew(0, 1.0, 1000, T0);
            lease.Renew(0, 1.0, 1000, T0.AddMilliseconds(300));
            lease.Renew(0, 1.0, 1000, T0.AddMilliseconds(600));
            Assert.That(lease.TakeExpired(T0.AddMilliseconds(1500)), Is.Empty);
            Assert.That(lease.TakeExpired(T0.AddMilliseconds(1600)).Select(c => c.Axis), Is.EqualTo(Primary));
        }

        [Test]
        public void Only_a_live_lease_at_the_same_rate_is_a_renewal() {
            var lease = new MoveAxisLease();
            Assert.That(lease.TryRenew(0, 1.0, 1000, T0), Is.False, "nothing to renew yet");
            lease.Renew(0, 1.0, 1000, T0);
            Assert.That(lease.TryRenew(0, 1.0, 1000, T0.AddMilliseconds(500)), Is.True);
            Assert.That(lease.TryRenew(0, 2.0, 1000, T0.AddMilliseconds(600)), Is.False, "another speed");
            Assert.That(lease.TryRenew(1, 1.0, 1000, T0.AddMilliseconds(600)), Is.False, "another axis");
            Assert.That(lease.TryRenew(0, 1.0, 1000, T0.AddMilliseconds(1600)), Is.False, "the lease ran out");
        }

        [Test]
        public void Each_axis_has_its_own_deadline_and_a_stop_clears_it() {
            var lease = new MoveAxisLease();
            lease.Renew(0, 1.0, 1000, T0);
            lease.Renew(1, 1.0, 1000, T0);
            lease.Begin(1, starts: false);
            Assert.That(lease.TakeExpired(T0.AddSeconds(2)).Select(c => c.Axis), Is.EqualTo(Primary));
            lease.Renew(0, 1.0, 1000, T0);
            lease.Renew(1, 1.0, 1000, T0);
            lease.BeginAll();
            Assert.That(lease.TakeExpired(T0.AddSeconds(2)), Is.Empty);
        }
    }

    /// <summary>#1649 — the lease end to end on the telescope service, against a scripted Alpaca mount
    /// and a hand-advanced clock (no sleeps for the lease itself).</summary>
    [TestFixture]
    [Category("IO")] // loopback scripted Alpaca device
    public class TelescopeMoveAxisLeaseTest {

        private sealed class ManualClock : TimeProvider {
            private readonly object _lock = new();
            private DateTimeOffset _now = new(2026, 11, 11, 10, 0, 0, TimeSpan.Zero);

            public DateTimeOffset Now {
                get {
                    lock (_lock) {
                        return _now;
                    }
                }
                set {
                    lock (_lock) {
                        _now = value;
                    }
                }
            }

            public void Advance(TimeSpan by) {
                lock (_lock) {
                    _now += by;
                }
            }

            public override DateTimeOffset GetUtcNow() => Now;
        }

        private static DiscoveredDeviceDto Device(ScriptedAlpacaDevice box) => new(
            UniqueId: "mount-under-test", Name: "Bench mount", Type: DeviceType.Telescope,
            HostName: box.BaseUri.Host, IpAddress: box.BaseUri.Host, IpPort: box.BaseUri.Port,
            AlpacaDeviceNumber: 0, UseHttps: false);

        private static Func<string, string?> Mount() => path =>
            path.EndsWith("/slewing", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/tracking", StringComparison.Ordinal) ? "true"
            : path.EndsWith("/atpark", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/athome", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/canmoveaxis", StringComparison.Ordinal) ? "true"
            : path.EndsWith("/rightascension", StringComparison.Ordinal) ? "6.0"
            : path.EndsWith("/declination", StringComparison.Ordinal) ? "45.0"
            : null;

        private static async Task<(ScriptedAlpacaDevice Box, TelescopeService Svc, ManualClock Clock)> ArmedAsync(
                Func<string, string?>? putResponder = null, Microsoft.Extensions.Logging.ILogger<TelescopeService>? logger = null,
                TimeProvider? poseClock = null, Func<string, string?>? gets = null, int atOnce = 1, Action<AlpacaTelescopeDevice>? adapter = null) {
            var mount = Mount();
            var box = ScriptedAlpacaDevice.Start(path => gets?.Invoke(path) ?? mount(path), putResponder, atOnce);
            box.RespondWithQuery((path, _) => path.EndsWith("/axisrates", StringComparison.Ordinal)
                ? "[{\"Minimum\":0.002,\"Maximum\":4.0}]" : null);
            var clock = new ManualClock();
            var svc = new TelescopeService(logger) {
                RefreshPeriod = TimeSpan.FromMilliseconds(100), LeaseClock = clock, LeaseCheckInterval = Timeout.InfiniteTimeSpan,
                PoseClock = poseClock ?? TimeProvider.System,
                DeviceFactory = device => {
                    var made = AlpacaTelescopeDevice.Create(device);
                    adapter?.Invoke((AlpacaTelescopeDevice)made);
                    return made;
                },
            };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            var sw = Stopwatch.StartNew();
            while ((await svc.GetAsync(CancellationToken.None))?.Capabilities?.MoveAxisRateBandsDegPerSec is not { Count: > 0 }) {
                if (sw.Elapsed > TimeSpan.FromSeconds(15)) {
                    Assert.Fail("capabilities never published");
                }
                await Task.Delay(50);
            }
            return (box, svc, clock);
        }

        private static string[] MoveAxisPuts(ScriptedAlpacaDevice box) =>
            [.. box.Puts.Where(p => p.Path.EndsWith("/moveaxis", StringComparison.Ordinal)).Select(p => p.Body)];

        private static bool IsStop(string body, int axis) =>
            body.Contains($"Axis={axis}", StringComparison.Ordinal) && body.Contains("Rate=0&", StringComparison.Ordinal)
            || body.Contains($"Axis={axis}", StringComparison.Ordinal) && body.EndsWith("Rate=0", StringComparison.Ordinal);

        private sealed class WarningCounter : Microsoft.Extensions.Logging.ILogger<TelescopeService> {
            private int _snapped;
            public int Snapped => Volatile.Read(ref _snapped);
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(Microsoft.Extensions.Logging.LogLevel logLevel) => true;
            public void Log<TState>(Microsoft.Extensions.Logging.LogLevel logLevel, Microsoft.Extensions.Logging.EventId eventId,
                    TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                if (formatter(state, exception).Contains("snapped to", StringComparison.Ordinal)) {
                    Interlocked.Increment(ref _snapped);
                }
            }
        }

        // Polar alignment stops its motor moves on this read: it must be the driver's answer now, not the 2 s refresh.
        [Test]
        public async Task ReadPointingNow_returns_the_drivers_position_at_once() {
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            box.Respond(path => path.EndsWith("/rightascension", StringComparison.Ordinal) ? "7.5" : mount(path));

            var now = await svc.ReadPointingNowAsync(CancellationToken.None);

            Assert.That(now, Is.EqualTo(((double, double)?)(7.5, 45.0)));
        }

        [Test]
        public async Task ReadPointingNow_is_null_without_a_mount() {
            using var svc = new TelescopeService();

            Assert.That(await svc.ReadPointingNowAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ReadPointingNow_is_null_when_the_driver_read_fails() {
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            box.Respond(path => path.EndsWith("/rightascension", StringComparison.Ordinal) ? ScriptedAlpacaDevice.Error("no reading") : mount(path));

            Assert.That(await svc.ReadPointingNowAsync(CancellationToken.None), Is.Null);
        }

        // #2066 (ARA-5) — Polar Align plans and moves only from this reading: the driver's raw answer now (a Dec past the pole
        // is not folded, so the routine can refuse it), stamped when the read began and with the mount session it came from.
        [Test]
        public async Task ReadNow_returns_the_drivers_raw_pose_stamped_with_its_time_and_session() {
            var stamp = new ManualClock { Now = new DateTimeOffset(2026, 11, 20, 4, 0, 0, TimeSpan.Zero) };
            var (box, svc, _) = await ArmedAsync(poseClock: stamp);
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            // Every Dec read takes 3 s on the stamp's clock (a stalled Wi-Fi link): a reading stamped when it ended would
            // look 3 s younger than it is. The refresh's own reads move the clock too, so only the gap is checked.
            box.Respond(path => path.EndsWith("/rightascension", StringComparison.Ordinal) ? "7.5"
                : path.EndsWith("/declination", StringComparison.Ordinal) ? Slow("90.9")
                : path.EndsWith("/slewing", StringComparison.Ordinal) ? "true"
                : path.EndsWith("/sideofpier", StringComparison.Ordinal) ? "1"
                : mount(path));
            string Slow(string answer) {
                stamp.Advance(TimeSpan.FromSeconds(3));
                return answer;
            }

            var now = await svc.ReadNowAsync(CancellationToken.None);

            Assert.That(now, Is.Not.Null);
            Assert.That((now!.RaHours, now.DecDegrees), Is.EqualTo((7.5, 90.9)), "the driver's answer, never folded");
            Assert.That(now.Slewing, Is.True, "Slewing read now, not the cached false");
            Assert.That(now.SideOfPier, Is.EqualTo(PierSide.pierWest), "pointing state 1 (through the pole)");
            Assert.That(stamp.Now - now.ReadAtUtc, Is.GreaterThanOrEqualTo(TimeSpan.FromSeconds(3)), "stamped when the read began, before its slow Dec");
            Assert.That(now.SessionEpoch, Is.EqualTo(svc.SessionEpoch).And.Not.Zero, "the session the read came from");
        }

        // #2067 — AlpacaBridge answers from its last poll of the mount, however old, and says in DeviceState when that was: the
        // position, Slewing and the stamp come from that one answer.
        [Test]
        public async Task ReadNow_takes_the_position_and_its_time_from_the_drivers_one_stamped_state() {
            var (box, svc, _) = await ArmedAsync(gets: path => path.EndsWith("/interfaceversion", StringComparison.Ordinal) ? "4" : null);
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            box.Respond(path => {
                if (path.EndsWith("/devicestate", StringComparison.Ordinal)) {
                    Thread.Sleep(50);
                    return """[{"Name":"Declination","Value":88.5},{"Name":"RightAscension","Value":7.5},{"Name":"SideOfPier","Value":1},{"Name":"Slewing","Value":true},{"Name":"TimeStamp","Value":"2026-12-16T01:39:07.250Z"}]""";
                }
                return mount(path);
            });

            var now = await svc.ReadNowAsync(CancellationToken.None);

            Assert.That(now, Is.Not.Null);
            Assert.That((now!.RaHours, now.DecDegrees, now.Slewing, now.SideOfPier), Is.EqualTo((7.5, 88.5, (bool?)true, PierSide.pierWest)));
            Assert.That(now.SampledAtUtc, Is.EqualTo(new DateTimeOffset(2026, 12, 16, 1, 39, 7, 250, TimeSpan.Zero)));
            Assert.That(now.SampledWithin, Is.GreaterThanOrEqualTo(TimeSpan.FromMilliseconds(50)), "the driver may stamp its answer at the end of it");
        }

        // #2067 — a driver that asks the mount ten times for one state takes longer for it, on a slow mount, than Polar Align gives a
        // reading. The single values have no stamp, so only a driver whose stamp is the time of its answer is asked for them: from
        // any other one the stamp is worth the wait, as it tells an old answer from a new one. What the driver calls itself plays no part.
        [TestCase("the time of the answer", true)]
        [TestCase("a poll each 1 s", false)]
        [TestCase("a poll each 4 s", false)]
        [TestCase("a poll each 0.25 s", false)]
        [TestCase("the age of one sample, a millisecond off", false)]
        [TestCase("none", false)]
        public async Task Once_a_state_was_slow_only_a_driver_that_stamps_its_answers_is_asked_for_the_single_values(string stamps, bool alone) {
            var slow = false;
            var since = Stopwatch.StartNew();
            var asked = 0;
            await using var box = StatefulBox(() => {
                Thread.Sleep(slow ? 1500 : 0);
                return stamps switch {
                    "the time of the answer" => Stamp(since.Elapsed),
                    "a poll each 1 s" => Stamp(TimeSpan.FromSeconds(Math.Floor(since.Elapsed.TotalSeconds))),
                    "a poll each 4 s" => Stamp(TimeSpan.FromSeconds(4 * Math.Floor(since.Elapsed.TotalSeconds / 4))),
                    "a poll each 0.25 s" => Stamp(TimeSpan.FromSeconds(Math.Floor(since.Elapsed.TotalSeconds * 4) / 4)),
                    "none" => "",
                    _ => Stamp(TimeSpan.FromMilliseconds(Interlocked.Increment(ref asked))),
                };
            });
            using var mount = Connected(box);
            await LearnStampAsync(mount);
            Asked(box);

            mount.ReadState(out var quickAlone);
            var quick = Asked(box);
            slow = true;
            mount.ReadState(out var _);
            // The slow state may be in before the four values that were asked for beside it have even reached the box.
            Assert.That(SpinWait.SpinUntil(() => box.Gets.Count >= (alone ? 5 : 1), TimeSpan.FromSeconds(10)), "the slow reading's own questions");
            Asked(box);
            var last = mount.ReadState(out var lastAlone);

            Assert.That((quick, quickAlone), Is.EqualTo(("devicestate", false)), "a quick state is taken whole");
            Assert.That(Asked(box), Is.EqualTo(alone ? "declination rightascension sideofpier slewing" : "devicestate"));
            Assert.That((last!.RightAscension, last.Declination, last.Slewing), Is.EqualTo(((double?)6.0, (double?)45.0, (bool?)false)));
            Assert.That(lastAlone, Is.EqualTo(alone));
            Assert.That(last.TimeStamp is null, Is.EqualTo(alone || stamps == "none"), "nobody knows when the driver sampled the mount: Ara gives no stamp of its own");
        }

        // A driver that polls, on a link so slow that a new poll falls into each request: every stamp is a new one, and lies inside
        // its request. Such states say nothing about the driver, however many there are.
        [Test]
        public async Task A_driver_that_polls_is_not_taken_for_one_that_stamps_its_answers_because_the_link_is_slow() {
            var since = Stopwatch.StartNew();
            await using var box = StatefulBox(() => {
                Thread.Sleep(120);
                return Stamp(TimeSpan.FromSeconds(Math.Floor(since.Elapsed.TotalSeconds * 10) / 10));
            });
            using var mount = Connected(box);
            ((AlpacaTelescopeDevice)mount).States.SlowStateAfter = TimeSpan.FromMilliseconds(50);
            for (var i = 0; i < 12; i++) {
                await ((AlpacaTelescopeDevice)mount).States.LearnStampAsync();
            }
            Asked(box);

            mount.ReadState(out var alone);

            Assert.That((alone, Asked(box)), Is.EqualTo((false, "devicestate")));
        }

        // What looked like a stamp of the answer is seen twice later on: the driver polls after all.
        [Test]
        public async Task A_stamp_seen_twice_ends_the_single_values_before_they_begin() {
            var since = Stopwatch.StartNew();
            TimeSpan? held = null;
            var slow = false;
            await using var box = StatefulBox(() => {
                Thread.Sleep(slow ? 1500 : 0);
                return Stamp(held ?? since.Elapsed);
            });
            using var mount = Connected(box);
            await LearnStampAsync(mount);
            held = since.Elapsed;
            mount.ReadState(out _);
            await Task.Delay(50);
            mount.ReadState(out _);
            slow = true;
            Asked(box);

            mount.ReadState(out var alone);

            Assert.That((alone, Asked(box)), Is.EqualTo((false, "devicestate")));
        }

        // The daemon's refresh of the mount asks about as much as a state does. A slow one tells that a state is slow, before the
        // first check of a run spends all its time on one.
        [TestCase(true, 5.0, true)]
        [TestCase(true, 2.0, false)]
        [TestCase(false, 5.0, false)]
        public async Task After_a_slow_refresh_no_whole_state_is_asked_for(bool learnt, double seconds, bool alone) {
            var since = Stopwatch.StartNew();
            await using var box = StatefulBox(() => Stamp(since.Elapsed));
            using var mount = Connected(box);
            ((AlpacaTelescopeDevice)mount).States.SlowStateAfter = TimeSpan.FromSeconds(3);
            if (learnt) {
                await LearnStampAsync(mount);
            }
            Asked(box);

            mount.RefreshTook(TimeSpan.FromSeconds(seconds));
            mount.ReadState(out var valuesAlone);

            Assert.That((valuesAlone, Asked(box)), Is.EqualTo((alone, alone ? "declination rightascension sideofpier slewing" : "devicestate")));
        }

        /// <summary>Longer than a busy test machine takes for anything here: a test that passes never waits for it.</summary>
        private static readonly TimeSpan HoweverBusy = TimeSpan.FromSeconds(20);

        // The reading that finds the state slow takes whatever comes in first: the state on its way, or the values asked for since.
        [TestCase(true)]
        [TestCase(false)]
        public async Task The_reading_that_finds_the_state_slow_does_not_wait_for_it(bool valuesAnswer) {
            using var answer = new ManualResetEventSlim(true);
            var since = Stopwatch.StartNew();
            await using var box = StatefulBox(() => {
                answer.Wait(HoweverBusy * 2);
                return Stamp(since.Elapsed);
            }, () => valuesAnswer ? null : ScriptedAlpacaDevice.Error("no reply"));
            using var mount = Connected(box);
            await LearnStampAsync(mount);
            answer.Reset();

            var alone = false;
            var reading = Task.Run(() => mount.ReadState(out alone));
            // The state comes in only after this: the values must end the reading, or fail and leave it to the state.
            var ended = await Task.WhenAny(reading, Task.Delay(valuesAnswer ? HoweverBusy : TimeSpan.FromSeconds(3))) == reading;
            answer.Set();
            var state = await reading;

            Assert.That(ended, Is.EqualTo(valuesAnswer), "values that fail do not cost the state that is still on its way");
            Assert.That((state!.RightAscension, state.Declination, state.Slewing), Is.EqualTo(((double?)6.0, (double?)45.0, (bool?)false)));
            Assert.That((alone, state.TimeStamp is null), Is.EqualTo((valuesAnswer, valuesAnswer)), "the state keeps the driver's stamp");
        }

        // On a slow network each answer takes seconds. The values are one round trip, as a state is, and the pier side is among
        // them, or the telescope service would ask for it after them.
        [Test]
        public async Task The_values_asked_for_instead_of_a_slow_state_are_asked_for_at_the_same_time() {
            using var all = new CountdownEvent(4);
            using var answer = new ManualResetEventSlim(true);
            var alone = 0; // counted, as the four are answered on their own threads
            var since = Stopwatch.StartNew();
            await using var box = StatefulBox(() => {
                answer.Wait(HoweverBusy * 2);
                return Stamp(since.Elapsed);
            }, onValue: () => {
                all.Signal();
                if (!all.Wait(TimeSpan.FromSeconds(9))) { // a test that passes never waits this long
                    Interlocked.Increment(ref alone);
                }
            });
            using var mount = Connected(box);
            await LearnStampAsync(mount);
            answer.Reset(); // the state, which names no pier side here, is in only after the reading: it cannot be the one that is taken

            var state = mount.ReadState(out var valuesAlone);
            answer.Set();

            Assert.That((valuesAlone, Volatile.Read(ref alone)), Is.EqualTo((true, 0)), "one waited for another's answer");
            Assert.That(state!.SideOfPier, Is.EqualTo(ASCOM.Common.DeviceInterfaces.PointingState.Normal));
        }

        // The states that show what the stamp is are asked for by the daemon's own refresh of the mount, soon after the connect: an
        // AlpacaBridge 5 or 6 answers them at once then, however slow the mount is. The reading says that its values came alone.
        [Test]
        public async Task The_refresh_after_a_connect_learns_what_the_drivers_stamp_is() {
            var slow = false;
            var since = Stopwatch.StartNew();
            var state = StateAnswer(() => {
                Thread.Sleep(slow ? 1500 : 0);
                return Stamp(since.Elapsed);
            });
            var (box, svc, _) = await ArmedAsync(gets: path => path.EndsWith("/interfaceversion", StringComparison.Ordinal) ? "4"
                : path.EndsWith("/sideofpier", StringComparison.Ordinal) ? "0"
                : path.EndsWith("/devicestate", StringComparison.Ordinal) ? state() : null, atOnce: 6, adapter: mount => {
                    mount.States.SlowStateAfter = TimeSpan.FromMilliseconds(300);
                    mount.States.StampStatesWithin = TimeSpan.FromSeconds(10);
                });
            await using var _ = box;
            using var __ = svc;
            Assert.That(SpinWait.SpinUntil(() => box.Gets.Count(g => g.EndsWith("/devicestate", StringComparison.Ordinal)) >= 10, TimeSpan.FromSeconds(10)), "two looks of five states");
            await Task.Delay(300);
            slow = true;

            await svc.ReadNowAsync(CancellationToken.None);
            var now = await svc.ReadNowAsync(CancellationToken.None);

            Assert.That((now!.ValuesAlone, now.SampledAtUtc), Is.EqualTo((true, (DateTimeOffset?)null)));
            Assert.That(box.Gets.Count(g => g.EndsWith("/devicestate", StringComparison.Ordinal)), Is.LessThanOrEqualTo(11), "learnt once, and no whole state after the slow one");
        }

        /// <summary>The state's time stamp, <paramref name="at"/> after the start of the test.</summary>
        private static string Stamp(TimeSpan at) => string.Create(System.Globalization.CultureInfo.InvariantCulture,
            $$""",{"Name":"TimeStamp","Value":"{{new DateTime(2026, 12, 16, 1, 39, 7, DateTimeKind.Utc) + at:yyyy-MM-ddTHH:mm:ss.fffZ}}"}""");

        private static Func<string> StateAnswer(Func<string> stamp) => () =>
            """[{"Name":"Declination","Value":45.0},{"Name":"RightAscension","Value":6.0},{"Name":"Slewing","Value":false}""" + stamp() + "]";

        /// <summary>A mount whose state bears the time <paramref name="onState"/> gives.</summary>
        private static ScriptedAlpacaDevice StatefulBox(Func<string> onState, Func<string?>? onPosition = null, Action? onValue = null) {
            var mount = Mount();
            var state = StateAnswer(onState);
            return ScriptedAlpacaDevice.Start(path => {
                if (path.Split('/')[^1] is "rightascension" or "declination" or "slewing" or "sideofpier") {
                    onValue?.Invoke();
                }
                switch (path.Split('/')[^1]) {
                    case "interfaceversion": return "4";
                    case "sideofpier": return "0";
                    case "rightascension" when onPosition?.Invoke() is { } answer: return answer;
                    case "devicestate": return state();
                    default: return mount(path);
                }
            }, atOnce: 6);
        }

        private static ITelescopeDevice Connected(ScriptedAlpacaDevice box) {
            var mount = AlpacaTelescopeDevice.Create(Device(box));
            ((AlpacaTelescopeDevice)mount).States.SlowStateAfter = TimeSpan.FromSeconds(1);
            mount.Connect();
            Asked(box);
            return mount;
        }

        /// <summary>As the daemon's refresh does it, twice. A busy test machine makes no quick state a slow one; the polls are
        /// told from the time each state is asked for all the same.</summary>
        private static async Task LearnStampAsync(ITelescopeDevice mount) {
            var states = ((AlpacaTelescopeDevice)mount).States;
            var within = states.StampStatesWithin;
            states.StampStatesWithin = TimeSpan.FromSeconds(10);
            for (var i = 0; i < 2; i++) {
                await states.LearnStampAsync();
            }
            states.StampStatesWithin = within;
        }

        /// <summary>The properties asked for since the last call, in the order of their names.</summary>
        private static string Asked(ScriptedAlpacaDevice box) {
            var asked = string.Join(" ", box.Gets.Select(g => g.Split('/')[^1]).Order(StringComparer.Ordinal));
            box.Gets.Clear();
            return asked;
        }

        // A driver may leave the stamp out. Asking for each property after that would take twice as long: on a slow link longer
        // than Polar Align gives a reading.
        [TestCase("")]
        [TestCase(""",{"Name":"TimeStamp","Value":"0001-01-01T00:00:00Z"}""")]
        [TestCase(""",{"Name":"TimeStamp","Value":"no time"}""")]
        public async Task ReadNow_takes_a_state_with_no_stamp_as_it_is_and_asks_for_nothing_again(string stamp) {
            var (box, svc, _) = await ArmedAsync(gets: path => path.EndsWith("/interfaceversion", StringComparison.Ordinal) ? "4"
                : path.EndsWith("/devicestate", StringComparison.Ordinal)
                    ? """[{"Name":"Declination","Value":88.5},{"Name":"RightAscension","Value":7.5},{"Name":"SideOfPier","Value":1},{"Name":"Slewing","Value":true}""" + stamp + "]"
                    : null);
            await using var _ = box;
            using var __ = svc;

            var now = await svc.ReadNowAsync(CancellationToken.None);

            Assert.That(now, Is.Not.Null);
            Assert.That((now!.RaHours, now.DecDegrees, now.Slewing, now.SideOfPier), Is.EqualTo((7.5, 88.5, (bool?)true, PierSide.pierWest)), "the state's, not the properties'");
            Assert.That(now.SampledAtUtc, Is.Null, "nobody knows when the mount was sampled");
        }

        [TestCase("4", "[]")]
        [TestCase("4", "!error:busy")]
        [TestCase("4", "null")]
        [TestCase("4", "[null]")]
        [TestCase("4", "\"none\"")]
        [TestCase("4", "[{\"Name\":\"RightAscension\",\"Value\":{}},{\"Name\":\"Declination\",\"Value\":\"x\"}]")]
        [TestCase("3", "[]")]
        public async Task ReadNow_reads_each_property_when_the_driver_gives_no_stamped_state(string version, string state) {
            var (box, svc, _) = await ArmedAsync(gets: path => path.EndsWith("/interfaceversion", StringComparison.Ordinal) ? version
                : path.EndsWith("/devicestate", StringComparison.Ordinal) ? state : null);
            await using var _ = box;
            using var __ = svc;

            var now = await svc.ReadNowAsync(CancellationToken.None);

            Assert.That(now, Is.Not.Null);
            Assert.That((now!.RaHours, now.DecDegrees, now.Slewing), Is.EqualTo((6.0, 45.0, (bool?)false)));
            Assert.That(now.SampledAtUtc, Is.Null);
            Assert.That(box.Gets.Any(g => g.EndsWith("/devicestate", StringComparison.Ordinal)), Is.EqualTo(version == "4"), "an older driver is not asked for it");
        }

        // #2067 — the Alpaca client waits 100 s for a stop and then sends it again: the caller would learn too late that the
        // mount did not take it. Each gets one short try.
        [TestCase("stop")]
        [TestCase("abort")]
        public async Task A_motor_command_with_no_answer_ends_in_seconds_and_is_never_sent_again(string command) {
            Assert.That(AlpacaTelescopeDevice.MotionTimeoutSeconds, Is.InRange(5, 10), "past the 4 s stalls seen on the rig");
            using var release = new ManualResetEventSlim();
            await using var box = ScriptedAlpacaDevice.Start(Mount(), path => {
                release.Wait(TimeSpan.FromSeconds(20));
                return null;
            });
            using var mount = AlpacaTelescopeDevice.Create(Device(box), motionTimeoutSeconds: 1);
            var watch = Stopwatch.StartNew();

            Assert.Throws<TimeoutException>(() => {
                switch (command) {
                    case "stop": mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0); break;
                    default: mount.AbortSlew(); break;
                }
            });

            Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(6)));
            release.Set();
            await Task.Delay(TimeSpan.FromMilliseconds(500));
            Assert.That(box.Puts, Has.Count.EqualTo(1), "sent once");
        }

        // #2067 — a start cut short still reaches the mount: the motor then starts with nobody left to see it. Its own answer is
        // waited for past the stops' time limit.
        [Test]
        public async Task A_motor_start_is_waited_for_past_the_time_a_stop_gets() {
            await using var box = ScriptedAlpacaDevice.Start(Mount(), path => {
                Thread.Sleep(TimeSpan.FromSeconds(3));
                return null;
            });
            using var mount = AlpacaTelescopeDevice.Create(Device(box), motionTimeoutSeconds: 1);

            Assert.DoesNotThrow(() => mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 3.0));

            Assert.That(box.Puts, Has.Count.EqualTo(1), "sent once");
        }

        // #2067 — a disconnect does not cut a start short: its answer says that the motor runs, and the stop still goes out then.
        [Test]
        public async Task A_motor_start_on_its_way_outlives_the_disconnect_and_so_does_its_stop() {
            using var reached = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim();
            await using var box = ScriptedAlpacaDevice.Start(Mount(), path => {
                if (path.EndsWith("/moveaxis", StringComparison.Ordinal)) {
                    reached.Set();
                    answer.Wait(TimeSpan.FromSeconds(20));
                }
                return null;
            });
            var mount = AlpacaTelescopeDevice.Create(Device(box));
            var start = Task.Run(() => mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 3.0));
            Assert.That(reached.Wait(TimeSpan.FromSeconds(10)), Is.True);

            mount.Dispose();
            await Task.Delay(200);
            var cutShort = start.IsCompleted;
            answer.Set();

            Assert.That(cutShort, Is.False);
            await start;
            Assert.DoesNotThrow(() => mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0));
        }

        // #2067 — AlpacaBridge 5.0.2 carries out a start that was on its way after Connected = false, and then refuses the stop as
        // not connected. Only a mount Ara itself disconnected is connected again for it, and left as the user wanted it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_stop_the_driver_refuses_after_the_disconnect_goes_out_on_a_short_connection(bool disconnectedByAra) {
            var connected = true;
            await using var box = ScriptedAlpacaDevice.StartWithPutBodies(Mount(), (path, body) => {
                if (path.EndsWith("/connected", StringComparison.Ordinal)) {
                    connected = body.Contains("Connected=True", StringComparison.OrdinalIgnoreCase);
                    return null;
                }
                return connected ? null : ScriptedAlpacaDevice.Error(0x407, "not connected");
            });
            var mount = AlpacaTelescopeDevice.Create(Device(box));
            if (disconnectedByAra) {
                mount.Disconnect();
            }
            mount.Dispose();
            connected = false;
            void Stop() => mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0);
            string Sent() => string.Join(" ", box.Puts.Select(p => p.Path.Split('/')[^1] + (p.Body.Contains("Connected=True", StringComparison.OrdinalIgnoreCase) ? ":on" : "")));

            if (disconnectedByAra) {
                Assert.DoesNotThrow(Stop);
                Assert.That(Sent(), Is.EqualTo("connected moveaxis connected:on moveaxis connected"));
            } else {
                Assert.Throws<ASCOM.NotConnectedException>(Stop);
                Assert.That(Sent(), Is.EqualTo("moveaxis"));
            }
        }

        // The user connects again while the stop goes out on that short connection: the mount is connected for them, and stays so.
        [Test]
        public async Task A_short_connection_leaves_a_session_the_user_opened_meanwhile_connected() {
            using var newer = new ManualResetEventSlim();
            using var stopReached = new ManualResetEventSlim();
            var (box, connected) = RefusesWhenNotConnected(onStop: () => {
                stopReached.Set();
                newer.Wait(TimeSpan.FromSeconds(8));
            });
            await using var _ = box;
            var old = DisconnectedByAra(box);

            var stop = Task.Run(() => old.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0));
            Assert.That(stopReached.Wait(TimeSpan.FromSeconds(8)), Is.True);
            using var session = AlpacaTelescopeDevice.Create(Device(box));
            session.Connect();
            newer.Set();
            await stop;
            Assert.That(connected(), Is.True, "Ara's disconnect landed on the user's new session");

            session.Disconnect();
            Assert.That(connected(), Is.False);
        }

        // The same when the user connects again while a disconnect still waits for its AbortSlew.
        [Test]
        public async Task A_disconnect_that_comes_after_the_next_connect_leaves_the_mount_connected() {
            var (box, connected) = RefusesWhenNotConnected(onStop: () => { });
            await using var _ = box;
            using var old = AlpacaTelescopeDevice.Create(Device(box));
            old.Connect();
            using var session = AlpacaTelescopeDevice.Create(Device(box));
            session.Connect();

            old.Disconnect();
            Assert.That(connected(), Is.True);

            session.Disconnect();
            Assert.That(connected(), Is.False);
        }

        // Both motors' starts land together after the disconnect, and each stop has a short connection: the first to be done does
        // not disconnect the mount under the other.
        [Test]
        public async Task Two_stops_at_once_on_short_connections_both_reach_the_mount() {
            using var bothRefused = new CountdownEvent(2);
            var ons = 0;
            var taken = 0;
            var (box, connected) = RefusesWhenNotConnected(onStop: () => Interlocked.Increment(ref taken),
                onRefused: () => {
                    if (!bothRefused.IsSet) {
                        bothRefused.Signal();
                        bothRefused.Wait(TimeSpan.FromSeconds(8));
                    }
                }, onConnected: () => {
                    if (Interlocked.Increment(ref ons) == 3) { // the first is the session's
                        Thread.Sleep(1500);
                    }
                });
            await using var _ = box;
            var mount = DisconnectedByAra(box);

            await Task.WhenAll(
                Task.Run(() => mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0)),
                Task.Run(() => mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Secondary, 0.0)));

            Assert.That(taken, Is.EqualTo(2));
            Assert.That(connected(), Is.False, "left as the user wanted it");
        }

        /// <summary>AlpacaBridge 5.0.2: a stop is refused while the mount is not connected.</summary>
        private static (ScriptedAlpacaDevice Box, Func<bool> Connected) RefusesWhenNotConnected(Action onStop, Action? onRefused = null, Action? onConnected = null) {
            var connected = false;
            return (ScriptedAlpacaDevice.StartWithPutBodies(Mount(), (path, body) => {
                if (path.EndsWith("/connected", StringComparison.Ordinal)) {
                    if (connected = body.Contains("Connected=True", StringComparison.OrdinalIgnoreCase)) {
                        onConnected?.Invoke();
                    }
                } else if (!connected) {
                    onRefused?.Invoke();
                    return ScriptedAlpacaDevice.Error(0x407, "not connected");
                } else {
                    onStop();
                }
                return null;
            }, atOnce: 6), () => connected);
        }

        private static ITelescopeDevice DisconnectedByAra(ScriptedAlpacaDevice box) {
            var mount = AlpacaTelescopeDevice.Create(Device(box));
            mount.Connect();
            mount.Disconnect();
            mount.Dispose();
            return mount;
        }

        // #2067 — nothing was sent on a connection the box refused (a driver that restarts), so that command is tried once more;
        // one that may have reached the mount never is.
        [TestCase(true, 1, 2)]
        [TestCase(true, 2, 2)]
        [TestCase(false, 1, 1)]
        public void A_motor_command_is_sent_again_once_only_when_its_connection_was_refused(bool refused, int failures, int sends) {
            var sent = 0;
            void Send() {
                if (++sent <= failures) {
                    throw new System.Net.Sockets.SocketException((int)(refused ? System.Net.Sockets.SocketError.ConnectionRefused : System.Net.Sockets.SocketError.ConnectionReset));
                }
            }

            if (failures < sends) {
                Assert.DoesNotThrow(() => AlpacaTelescopeDevice.SendMotion(Send));
            } else {
                Assert.Throws<System.Net.Sockets.SocketException>(() => AlpacaTelescopeDevice.SendMotion(Send));
            }

            Assert.That(sent, Is.EqualTo(sends));
        }

        [TestCase("move")]
        [TestCase("abort")]
        public async Task A_motor_command_to_a_box_that_refuses_the_connection_waits_for_its_second_try(string command) {
            var box = ScriptedAlpacaDevice.Start(Mount());
            var device = Device(box);
            await box.DisposeAsync(); // nothing listens on its port any more
            using var mount = AlpacaTelescopeDevice.Create(device);
            var watch = Stopwatch.StartNew();

            var refused = Assert.Throws<System.Net.Sockets.SocketException>(() => {
                if (command == "abort") {
                    mount.AbortSlew();
                } else {
                    mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0);
                }
            });

            Assert.That(refused!.SocketErrorCode, Is.EqualTo(System.Net.Sockets.SocketError.ConnectionRefused));
            Assert.That(watch.Elapsed, Is.GreaterThanOrEqualTo(AlpacaTelescopeDevice.RefusedRetryAfter));
        }

        // #2067 — the library tests the connection on a client's first use (up to 1 s): not on the first stop.
        [Test]
        public async Task The_clients_the_motor_commands_go_out_on_are_used_once_as_the_mount_connects() {
            await using var box = ScriptedAlpacaDevice.Start(Mount());
            using var mount = AlpacaTelescopeDevice.Create(Device(box));

            mount.Connect();

            Assert.That(box.Gets.Count(g => g.EndsWith("/interfaceversion", StringComparison.Ordinal)), Is.EqualTo(3), "one by each client");
        }

        // AlpacaBridge ties a running motor to the client that started it, and a connection to its client.
        [Test]
        public async Task The_mount_sees_one_client_for_its_connection_and_its_motor_commands() {
            await using var box = ScriptedAlpacaDevice.Start(Mount());
            using var mount = AlpacaTelescopeDevice.Create(Device(box));

            mount.Connect();
            mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 1.0);
            mount.MoveAxis(ASCOM.Common.DeviceInterfaces.TelescopeAxis.Primary, 0.0);
            mount.Tracking = true;

            var clients = box.Puts.Select(p => p.Body.Split('&').Single(field => field.StartsWith("ClientID=", StringComparison.OrdinalIgnoreCase))).ToArray();
            Assert.That(clients, Has.Length.GreaterThanOrEqualTo(3));
            Assert.That(clients.Distinct().ToArray(), Has.Length.EqualTo(1), string.Join(", ", clients));
        }

        // #2067 — a start whose answer never came may have started the motor, and whoever asked for it is told it failed: the axis
        // is stopped at once, with a lease or without. So is one that ended with a driver error which says nothing (a bridge
        // reports a lost answer of the mount that way). A start the driver refused needs no stop.
        [TestCase("no answer", 3000)]
        [TestCase("no answer", null)]
        [TestCase("driver error", 3000)]
        [TestCase("invalid value", 3000)]
        [TestCase("not implemented", 3000)]
        [TestCase("parked", 3000)]
        [TestCase("invalid operation", 3000)]
        [TestCase("not connected", 3000)]
        public async Task A_start_with_no_answer_is_stopped_at_once(string fault, int? leaseMs) {
            var mayRun = fault is "no answer" or "driver error";
            using var device = new FakeTelescopeDevice {
                MoveAxisThrows = fault switch {
                    "no answer" => new TimeoutException(fault),
                    "driver error" => new ASCOM.DriverException(fault),
                    "invalid value" => new ASCOM.InvalidValueException(fault),
                    "not implemented" => new ASCOM.MethodNotImplementedException(fault),
                    "parked" => new ASCOM.ParkedException(fault),
                    "invalid operation" => new ASCOM.InvalidOperationException(fault),
                    _ => new ASCOM.NotConnectedException(fault),
                },
            };
            var clock = new ManualClock();
            using var svc = new TelescopeService { DeviceFactory = _ => device, LeaseClock = clock, LeaseCheckInterval = Timeout.InfiniteTimeSpan };
            await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("fake", "Fake mount", DeviceType.Telescope, "fake", "127.0.0.1", 1, 0, false)),
                null, CancellationToken.None);
            var sw = Stopwatch.StartNew();
            while ((await svc.GetAsync(CancellationToken.None))?.Capabilities?.MoveAxisRateBandsDegPerSec is not { Count: > 0 }) {
                Assert.That(sw.Elapsed, Is.LessThan(TimeSpan.FromSeconds(15)), "capabilities never published");
                await Task.Delay(20);
            }

            await Assert.ThatAsync(() => svc.MoveAxisAsync(0, 1.0, leaseMs, CancellationToken.None), Throws.Exception);

            Assert.That(device.MoveAxisStops, Is.EqualTo(mayRun ? 1 : 0));
            clock.Advance(TimeSpan.FromSeconds(60));
            svc.CheckLeases();
            Assert.That(device.MoveAxisStops, Is.EqualTo(mayRun ? 1 : 0), "once");
        }

        // #2083 — the rate a routine's turn runs at comes from the mount's AxisRates, at or below the request: a request
        // under every band has none (the pad's own snap would raise it to the band).
        [Test]
        public async Task MatchMoveAxisRate_takes_the_mounts_bands_at_or_below_the_request() {
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            IMountMotionControl seam = svc;

            Assert.That(seam.MatchMoveAxisRate(0, 3.0), Is.EqualTo(3.0), "inside the mount's 0.002–4 °/s band");
            Assert.That(seam.MatchMoveAxisRate(0, -9.0), Is.EqualTo(-4.0), "over it: its top, sign kept");
            Assert.That(seam.MatchMoveAxisRate(0, 0.001), Is.Null, "under it: none, never raised to 0.002");
            Assert.That(TelescopeService.SnapMoveAxisRate(0.001, [(0.002, 4.0)]), Is.EqualTo(0.002), "where the pad's snap raises it");
        }

        [Test]
        public async Task ReadNow_is_null_when_the_position_read_fails_and_unknown_when_only_slewing_fails() {
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            box.Respond(path => path.EndsWith("/slewing", StringComparison.Ordinal) ? ScriptedAlpacaDevice.Error("busy") : mount(path));
            var slewingUnknown = await svc.ReadNowAsync(CancellationToken.None);
            box.Respond(path => path.EndsWith("/declination", StringComparison.Ordinal) ? ScriptedAlpacaDevice.Error("no reading") : mount(path));

            Assert.That(await svc.ReadNowAsync(CancellationToken.None), Is.Null, "no position, no reading");
            Assert.That(slewingUnknown, Is.Not.Null);
            Assert.That(slewingUnknown!.Slewing, Is.Null, "a failed Slewing read is unknown, never 'not slewing'");
        }

        // #2048 — Polar Align confirms its stop on this read: the driver's Slewing now, not the 2 s refresh.
        [TestCase("true", true)]
        [TestCase("false", false)]
        public async Task ReadSlewingNow_returns_the_drivers_slewing_at_once(string answer, bool expected) {
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            // The cache was filled with "false": a true answer can only come from a read of the driver now.
            box.Respond(path => path.EndsWith("/slewing", StringComparison.Ordinal) ? answer : mount(path));

            Assert.That(await svc.ReadSlewingNowAsync(CancellationToken.None), Is.EqualTo(expected));
        }

        // #2089 — Polar Align forgets its sweep origin when the mount session changes: a connect and a disconnect each count.
        [Test]
        public async Task SessionEpoch_changes_on_connect_and_on_disconnect() {
            using var idle = new TelescopeService();
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var connected = svc.SessionEpoch;

            await svc.DisconnectAsync(null, CancellationToken.None);
            var sw = Stopwatch.StartNew();
            while (svc.SessionEpoch == connected && sw.Elapsed < TimeSpan.FromSeconds(15)) {
                await Task.Delay(20);
            }

            Assert.That(connected, Is.GreaterThan(idle.SessionEpoch), "the connect began a new session");
            Assert.That(svc.SessionEpoch, Is.GreaterThan(connected), "the disconnect ended it");
        }

        [Test]
        public async Task ReadSlewingNow_is_null_without_a_mount() {
            using var svc = new TelescopeService();

            Assert.That(await svc.ReadSlewingNowAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task ReadSlewingNow_is_null_when_the_driver_read_fails() {
            var (box, svc, _) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var mount = Mount();
            box.Respond(path => path.EndsWith("/slewing", StringComparison.Ordinal) ? ScriptedAlpacaDevice.Error("no reading") : mount(path));

            Assert.That(await svc.ReadSlewingNowAsync(CancellationToken.None), Is.Null);
        }

        // A polar-align move renews its lease four times a second: the snap warning belongs to the driver call only.
        [Test]
        public async Task A_snapped_rate_is_logged_once_per_driver_call_not_per_renewal() {
            var log = new WarningCounter();
            var (box, svc, clock) = await ArmedAsync(logger: log);
            await using var _ = box;
            using var __ = svc;

            await svc.MoveAxisAsync(0, 9.0, 1000, CancellationToken.None); // the bands top out at 4°/s
            for (var i = 0; i < 3; i++) {
                clock.Now = clock.Now.AddMilliseconds(250);
                await svc.MoveAxisAsync(0, 9.0, 1000, CancellationToken.None);
            }

            Assert.That(log.Snapped, Is.EqualTo(1));
        }

        // #2067 — a motor command that hung for 4 s on the rig left no trace of which half hung: the driver taking the
        // command, or the read-back of the mount's state after it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_motor_command_that_hangs_logs_how_long_the_driver_and_the_read_back_took(bool driverHangs) {
            var log = new CapturingWarnings();
            var slow = false;
            string? Wait(string path, string at) {
                if (Volatile.Read(ref slow) && path.EndsWith(at, StringComparison.Ordinal)) {
                    Thread.Sleep(600);
                }
                return null;
            }
            var (box, svc, _) = await ArmedAsync(path => Wait(path, driverHangs ? "/moveaxis" : "/none"), log);
            await using var __ = box;
            using var ___ = svc;
            svc.MoveAxisSlowAfter = TimeSpan.FromMilliseconds(400);
            await svc.MoveAxisAsync(0, 0, null, CancellationToken.None);
            box.Respond(path => Wait(path, driverHangs ? "/none" : "/declination") ?? Mount()(path));
            Volatile.Write(ref slow, true);

            await svc.MoveAxisAsync(0, 0, null, CancellationToken.None);
            // The read-back runs on after the command's answer.
            string? line = null;
            var sentAgain = TimeSpan.Zero;
            for (var watch = Stopwatch.StartNew(); line is null && watch.Elapsed < TimeSpan.FromSeconds(10); await Task.Delay(20)) {
                if (watch.Elapsed - sentAgain > TimeSpan.FromSeconds(2)) {
                    // A status poll was running: it took this command's read-back along, so the command had none of its own to time.
                    sentAgain = watch.Elapsed;
                    await svc.MoveAxisAsync(0, 0, null, CancellationToken.None);
                }
                // Not a line where the other half was the slow one: a poll or the first command's read-back held it up.
                line = log.Messages.LastOrDefault(m => m.Contains("MoveAxis on axis 0 at 0°/s was slow", StringComparison.Ordinal)
                    && Seconds(m, driverHangs ? 1 : 2) > Seconds(m, driverHangs ? 2 : 1));
            }
            Volatile.Write(ref slow, false);

            Assert.That(line, Is.Not.Null, "no line says that the half that hung was the slow one: " + string.Join(" | ", log.Messages));
            Assert.That(Seconds(line!, driverHangs ? 1 : 2), Is.GreaterThanOrEqualTo(0.55), line);

            static double Seconds(string message, int half) {
                var took = System.Text.RegularExpressions.Regex.Match(message, @"driver took it in (\d+\.\d+) s, the read-back took (\d+\.\d+) s");
                return took.Success ? double.Parse(took.Groups[half].Value, System.Globalization.CultureInfo.InvariantCulture) : 0;
            }
        }

        private sealed class CapturingWarnings : Microsoft.Extensions.Logging.ILogger<TelescopeService> {
            public System.Collections.Concurrent.ConcurrentQueue<string> Messages { get; } = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(Microsoft.Extensions.Logging.LogLevel logLevel) => true;
            public void Log<TState>(Microsoft.Extensions.Logging.LogLevel logLevel, Microsoft.Extensions.Logging.EventId eventId,
                    TState state, Exception? exception, Func<TState, Exception?, string> formatter) => Messages.Enqueue(formatter(state, exception));
        }

        // Stop Mount cancels a routine's lease; the routine's next renewal would reach the driver as a new move and
        // start the motor again. A renewal tagged with the abort count it began under is refused instead.
        [Test]
        public async Task A_renewal_from_before_Stop_Mount_does_not_restart_the_motor() {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var since = svc.AbortEpoch;
            await svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None);

            await svc.AbortSlewAsync(CancellationToken.None);
            clock.Now = clock.Now.AddMilliseconds(250);

            Assert.That(svc.AbortEpoch, Is.Not.EqualTo(since));
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None));
            Assert.That(MoveAxisPuts(box).Count(b => !IsStop(b, 0)), Is.EqualTo(1), "only the first start reached the driver");
            await svc.MoveAxisAsync(0, 0, null, since, CancellationToken.None); // a stop is always allowed
            await svc.MoveAxisAsync(0, 1.0, 1000, svc.AbortEpoch, CancellationToken.None); // a new move after the abort is fine
            Assert.That(MoveAxisPuts(box).Count(b => !IsStop(b, 0)), Is.EqualTo(2));
        }

        // The direction pad tags nothing: it sends its press again every 300 ms while the arrow is held. After a stop from
        // anywhere (Emergency Stop, Stop Mount, another device) those renewals must not start the motor again.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_held_pad_arrow_does_not_restart_the_motor_after_a_stop(bool emergencyStop) {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            clock.Now = clock.Now.AddMilliseconds(300);
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);

            if (emergencyStop) {
                svc.FenceMotion("emergency_stop");
            }
            await svc.AbortSlewAsync(CancellationToken.None);
            for (var i = 0; i < 5; i++) {
                clock.Now = clock.Now.AddMilliseconds(300);
                await Assert.ThrowsAsync<InvalidOperationException>(() => svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None));
            }

            Assert.That(MoveAxisPuts(box).Count(b => !IsStop(b, 0)), Is.EqualTo(1), "only the press itself reached the driver");
            Assert.That(svc.Lease.Any, Is.False, "no lease is left to renew");
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_new_press_after_a_stop_moves_the_mount(bool letGo) {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            await svc.AbortSlewAsync(CancellationToken.None);

            if (letGo) {
                await svc.MoveAxisAsync(0, 0, null, CancellationToken.None); // the arrow is let go
            } else {
                clock.Now = clock.Now.AddMilliseconds(1001); // no renewal for a whole lease: the old press is over
            }
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);

            Assert.That(MoveAxisPuts(box).Count(b => !IsStop(b, 0)), Is.EqualTo(2));
        }

        // #2066 — Emergency Stop's first step counts the stop before any rung, with no command to the mount and no lease
        // cancelled. A routine's renewal at the same speed would only extend its lease: it is refused all the same, so the
        // lease runs out and stops the axis.
        [Test]
        public async Task A_renewal_after_Emergency_Stops_latch_is_refused_though_its_lease_still_runs() {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var since = svc.AbortEpoch;
            await svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None);

            svc.FenceMotion("emergency_stop");
            clock.Now = clock.Now.AddMilliseconds(250);

            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None));
            Assert.That(svc.AbortReasonSince(since, except: "polar_align"), Is.EqualTo("emergency_stop"));
            Assert.That(box.Puts.Any(p => p.Path.EndsWith("/abortslew", StringComparison.Ordinal)), Is.False, "the latch sends nothing");
        }

        // #2107 — the refused renewal says what stopped the mount (only Polar Align reads it, in its failure): a park, Emergency
        // Stop's latch or the direction pad is no longer called "Stop Mount".
        [TestCase(MountStopReasons.Park, "(a park)")]
        [TestCase(MountStopReasons.EmergencyStop, "(Emergency Stop)")]
        [TestCase(MountStopReasons.PadStop, "(the direction pad)")]
        [TestCase(MountStopReasons.FaultReaction, "(the equipment-fault reaction)")]
        [TestCase(MountStopReasons.UserRequest, "(Stop Mount)")]
        public async Task A_refused_renewal_names_the_stop_that_came_since_it_began(string by, string named) {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var since = svc.AbortEpoch;
            await svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None);

            svc.FenceMotion(by);
            clock.Now = clock.Now.AddMilliseconds(250);

            var refused = await Assert.ThrowsAsync<InvalidOperationException>(() => svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None));
            Assert.That(refused!.Message, Does.Contain(named));
        }

        // #2066 — a REST Park or Find Home ends a routine that drives the motors: it counts as a stop, named for what raised it.
        [TestCase("park")]
        [TestCase("findhome")]
        public async Task A_park_or_find_home_counts_as_a_stop_for_a_routines_renewal(string what) {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            var since = svc.AbortEpoch;
            await svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None);

            await (what == "park"
                ? svc.ParkAsync(new ParkRequestDto(), null, CancellationToken.None)
                : svc.FindHomeAsync(null, CancellationToken.None));
            clock.Now = clock.Now.AddMilliseconds(250);

            Assert.That(svc.AbortEpoch, Is.Not.EqualTo(since));
            Assert.That(svc.AbortReasonSince(since, except: "polar_align"), Is.EqualTo(what));
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None));
        }

        // #2066 — a Park or Find Home counts as a stop only when no stop came since its request read the count: a Stop Mount or
        // Emergency Stop's latch that landed while the request checked the pose keeps the request's reading, so the park or
        // homing is still dropped before it goes out. Counting over it would hide that stop and send the move after it.
        [TestCase("park")]
        [TestCase("findhome")]
        public void A_stop_since_the_request_keeps_its_reading_and_is_not_counted_over(string what) {
            using var svc = new TelescopeService();
            var request = svc.AbortEpoch;
            svc.FenceMotion("emergency_stop");

            Assert.That(svc.BumpAbortEpochUnlessAbortedSince(request, what), Is.EqualTo(request), "the request keeps its own reading");
            Assert.That(svc.AbortEpoch, Is.EqualTo(request + 1), "no count of its own over the stop");
            Assert.That(svc.AbortReasonSince(request, except: null), Is.EqualTo("emergency_stop"));

            var quiet = svc.AbortEpoch;
            Assert.That(svc.BumpAbortEpochUnlessAbortedSince(quiet, what), Is.EqualTo(quiet + 1), "no stop since: it counts as one");
            Assert.That(svc.AbortReasonSince(quiet, except: null), Is.EqualTo(what));
        }

        // #1589 — every reason since a reading, oldest first, while the service still keeps them all; null once the oldest
        // of them has been let go (only the last 32 are kept), so a caller cannot take a lost park for "nothing since".
        [Test]
        public void AbortReasonsSince_lists_every_stop_since_and_is_null_once_one_of_them_is_no_longer_kept() {
            using var svc = new TelescopeService();
            var since = svc.AbortEpoch;
            Assert.That(svc.AbortReasonsSince(since), Is.Empty, "nothing since");

            svc.FenceMotion("park");
            svc.FenceMotion("user_request");
            Assert.That(string.Join(",", svc.AbortReasonsSince(since)!), Is.EqualTo("park,user_request"), "oldest first");

            for (var i = 0; i < 31; i++) {
                svc.FenceMotion("user_request");
            }
            Assert.That(svc.AbortReasonsSince(since), Is.Null, "the park was let go: what came since is no longer known");
            Assert.That(svc.AbortReasonsSince(since + 1), Has.Count.EqualTo(32), "the last 32 are all kept");
        }

        // #2066 — a Find Home ends the leases, as a Park does: a lease left to run out would send MoveAxis 0 in the middle
        // of the homing.
        [Test]
        public async Task A_find_home_ends_the_leases_so_no_lease_stop_lands_on_the_homing() {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None); // a pad press, leased

            await svc.FindHomeAsync(null, CancellationToken.None);
            for (var watch = Stopwatch.StartNew(); !box.Puts.Any(p => p.Path.EndsWith("/findhome", StringComparison.Ordinal)); await Task.Delay(5)) {
                Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(10)), "no Find Home");
            }
            var stopsBefore = MoveAxisPuts(box).Count(b => IsStop(b, 0));
            clock.Now = clock.Now.AddSeconds(5);
            svc.CheckLeases();

            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 0)), Is.EqualTo(stopsBefore), "no lease-expiry stop after the Find Home");
        }

        // The race the check before the driver call cannot see: Stop Mount lands while the move's own PUT is in flight,
        // so the move may reach the mount after the AbortSlew. The service stops the axis again and refuses the move.
        [Test]
        public async Task A_move_that_races_Stop_Mount_is_stopped_again_after_the_driver_call() {
            TelescopeService? service = null;
            Task? abort = null;
            var raced = 0;
            var (box, svc, _) = await ArmedAsync(path => {
                if (path.EndsWith("/moveaxis", StringComparison.Ordinal) && Interlocked.Exchange(ref raced, 1) == 0 && service is { } s) {
                    var before = s.AbortEpoch;
                    abort = Task.Run(() => s.AbortSlewAsync(CancellationToken.None)); // the user taps Stop Mount now
                    var sw = Stopwatch.StartNew();
                    while (s.AbortEpoch == before && sw.Elapsed < TimeSpan.FromSeconds(5)) {
                        Thread.Sleep(5);
                    }
                }
                return null;
            });
            await using var _ = box;
            using var __ = svc;
            service = svc;
            var since = svc.AbortEpoch;

            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.MoveAxisAsync(0, 1.0, 1000, since, CancellationToken.None));
            if (abort is not null) {
                await abort;
            }

            Assert.That(raced, Is.EqualTo(1), "the abort raced the move's PUT");
            Assert.That(MoveAxisPuts(box).Last(), Does.Contain("Axis=0").And.Contain("Rate=0"), "the axis is stopped after the racing move");
            Assert.That(svc.Lease.Any, Is.False, "no lease is left to renew");
        }

        [Test]
        public async Task A_leased_move_with_no_renewal_is_stopped_after_the_lease() {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;

            await svc.MoveAxisAsync(1, 1.0, 1000, CancellationToken.None);
            clock.Now = clock.Now.AddMilliseconds(999);
            svc.CheckLeases();
            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 1)), Is.Zero, "still inside the lease");

            clock.Now = clock.Now.AddMilliseconds(2);
            svc.CheckLeases();
            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 1)), Is.EqualTo(1), "the daemon stops the axis itself");
        }

        [Test]
        public async Task A_renewal_at_the_same_rate_only_extends_the_lease_and_never_reaches_the_driver() {
            // On the rig (EQMOD through AlpacaBridge, 2026-11-11) a MoveAxis repeated every 300 ms
            // came back "Motion superseded before dispatch" (500): the pad stopped after a second.
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;

            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            clock.Now = clock.Now.AddMilliseconds(300);
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            clock.Now = clock.Now.AddMilliseconds(300);
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            Assert.That(MoveAxisPuts(box), Has.Length.EqualTo(1), "one move reaches the driver; renewals stay in the daemon");

            clock.Now = clock.Now.AddMilliseconds(900);
            svc.CheckLeases();
            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 0)), Is.Zero, "the last renewal extended the lease");

            await svc.MoveAxisAsync(0, 2.0, 1000, CancellationToken.None);
            Assert.That(MoveAxisPuts(box), Has.Length.EqualTo(2), "a new speed is a new move");
        }

        [Test]
        public async Task A_move_the_driver_superseded_with_a_newer_one_is_not_a_failure() {
            // AlpacaBridge queues motion: a press let go at once has its start replaced by the stop
            // before it reaches the mount, and answers the start with this DriverException (rig,
            // 2026-11-11: every short press showed "Couldn't move the mount").
            var superseded = 1;
            var (box, svc, _) = await ArmedAsync(path => path.EndsWith("/moveaxis", StringComparison.Ordinal)
                && Interlocked.Exchange(ref superseded, 0) == 1
                ? ScriptedAlpacaDevice.Error("Motion superseded before dispatch") : null);
            await using var _ = box;
            using var __ = svc;

            await Assert.DoesNotThrowAsync(() => svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None));
            Assert.That(svc.Lease.Any, Is.False, "the newer command decides; no lease for the replaced start");
            await svc.MoveAxisAsync(0, 1.0, 1000, CancellationToken.None);
            Assert.That(MoveAxisPuts(box), Has.Length.EqualTo(2), "the next press still reaches the driver");
        }

        [Test]
        public async Task A_request_without_a_lease_never_auto_stops_and_a_stop_cancels_the_lease() {
            var (box, svc, clock) = await ArmedAsync();
            await using var _ = box;
            using var __ = svc;

            await svc.MoveAxisAsync(0, 1.0, null, CancellationToken.None);
            clock.Now = clock.Now.AddMinutes(1);
            svc.CheckLeases();
            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 0)), Is.Zero, "the Full UI's pad is unchanged");

            await svc.MoveAxisAsync(1, 1.0, 1000, CancellationToken.None);
            await svc.MoveAxisAsync(1, 0, null, CancellationToken.None);
            var stops = MoveAxisPuts(box).Count(b => IsStop(b, 1));
            clock.Now = clock.Now.AddSeconds(5);
            svc.CheckLeases();
            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 1)), Is.EqualTo(stops), "a rate-0 release cancels the deadline");

            await svc.MoveAxisAsync(1, 1.0, 1000, CancellationToken.None);
            await svc.AbortSlewAsync(CancellationToken.None);
            stops = MoveAxisPuts(box).Count(b => IsStop(b, 1));
            clock.Now = clock.Now.AddSeconds(5);
            svc.CheckLeases();
            Assert.That(MoveAxisPuts(box).Count(b => IsStop(b, 1)), Is.EqualTo(stops), "AbortSlew cancels the deadline");
        }
    }
}
