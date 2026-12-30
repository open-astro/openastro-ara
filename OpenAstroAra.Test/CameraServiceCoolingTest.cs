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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Test {

    /// <summary>#1187 — the sequencer's <c>CoolCamera</c>/<c>WarmCamera</c> mediator calls on the real
    /// <see cref="CameraService"/>, against a loopback simulated camera whose sensor follows the
    /// set-point it was sent (or a scripted temperature). The ramp's waits go through the
    /// <see cref="CameraService.CoolingDelay"/> seam, so the minutes-long ramps run instantly and
    /// every wait they asked for is recorded.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    [Category("bench")]
    public class CameraServiceCoolingTest {

        /// <summary>A scripted Alpaca camera: cooler state and set-point are whatever was last PUT;
        /// the sensor follows the set-point instantly unless <see cref="FixedTemperature"/> pins it.</summary>
        private sealed class SimCamera : IAsyncDisposable {
            public ScriptedAlpacaDevice Box { get; }
            public double Ambient { get; init; } = 20;
            public double? FixedTemperature { get; init; }
            public double CoolerPower { get; init; } = 50;
            /// <summary>Per-read cooler power, when set (#1210 stall tests); wins over <see cref="CoolerPower"/>.</summary>
            public Func<double>? CoolerPowerScript { get; init; }
            public bool CoolerPowerUnreadable { get; init; }
            /// <summary>While true every CoolerOn GET answers an Alpaca driver error (#1210).</summary>
            public volatile bool CoolerOnReadFails;
            /// <summary>While true the camera reports its cooler OFF whatever was written (an operator
            /// or the driver switched it off under a running ramp, #1317 review).</summary>
            public volatile bool ReportsCoolerOff;
            /// <summary>While true the property answers an Alpaca driver error.</summary>
            public volatile bool TemperatureReadFails;
            public volatile bool SetpointReadFails;
            public volatile bool CanSetTemperatureReadFails;
            /// <summary>An uncooled camera: CoolerOn is not implemented.</summary>
            public bool NoCooler { get; init; }
            private int _canSetTemperatureReads;
            public int CanSetTemperatureReads => Volatile.Read(ref _canSetTemperatureReads);
            public bool CanSetTemperature { get; init; } = true;
            public bool InitialCoolerOn { get; init; }
            public double? InitialSetpoint { get; init; }

            public SimCamera() {
                Box = ScriptedAlpacaDevice.Start(Respond);
            }

            private string? Respond(string path) {
                if (path.EndsWith("/ccdtemperature", StringComparison.Ordinal)) {
                    return TemperatureReadFails ? ScriptedAlpacaDevice.Error("transient read failure") : Num(Temperature);
                }
                if (path.EndsWith("/setccdtemperature", StringComparison.Ordinal)) {
                    return SetpointReadFails ? ScriptedAlpacaDevice.Error("transient read failure") : Num(Setpoint ?? Ambient);
                }
                if (path.EndsWith("/cooleron", StringComparison.Ordinal)) {
                    return NoCooler ? ScriptedAlpacaDevice.NotImplemented("CoolerOn") : CoolerOnReadFails ? ScriptedAlpacaDevice.Error("transient read failure") : CoolerOn && !ReportsCoolerOff ? "true" : "false";
                }
                if (path.EndsWith("/coolerpower", StringComparison.Ordinal)) {
                    return CoolerPowerUnreadable ? "\"n/a\"" : Num(CoolerPowerScript?.Invoke() ?? CoolerPower);
                }
                if (path.EndsWith("/cansetccdtemperature", StringComparison.Ordinal)) {
                    Interlocked.Increment(ref _canSetTemperatureReads);
                    return CanSetTemperatureReadFails ? ScriptedAlpacaDevice.Error("transient read failure") : CanSetTemperature ? "true" : "false";
                }
                return null;
            }

            private static string Num(double v) => v.ToString("R", CultureInfo.InvariantCulture);

            public double Temperature => FixedTemperature ?? (CoolerOn && Setpoint is double sp ? sp : Ambient);

            public bool CoolerOn {
                get {
                    var last = Box.Puts.LastOrDefault(p => p.Path.EndsWith("/cooleron", StringComparison.Ordinal));
                    return last.Path is null ? InitialCoolerOn : bool.Parse(Field(last.Body, "CoolerOn"));
                }
            }

            public double? Setpoint => Setpoints.Count > 0 ? Setpoints[^1] : InitialSetpoint;

            /// <summary>Every set-point the camera was sent, in order.</summary>
            public List<double> Setpoints => Box.Puts
                .Where(p => p.Path.EndsWith("/setccdtemperature", StringComparison.Ordinal))
                .Select(p => double.Parse(Field(p.Body, "SetCCDTemperature"), CultureInfo.InvariantCulture))
                .ToList();

            /// <summary>Every cooler on/off write, in order.</summary>
            public List<bool> CoolerWrites => Box.Puts
                .Where(p => p.Path.EndsWith("/cooleron", StringComparison.Ordinal))
                .Select(p => bool.Parse(Field(p.Body, "CoolerOn")))
                .ToList();

            private static string Field(string body, string name) {
                foreach (var pair in body.Split('&')) {
                    var eq = pair.IndexOf('=', StringComparison.Ordinal);
                    if (eq > 0 && string.Equals(Uri.UnescapeDataString(pair[..eq]), name, StringComparison.OrdinalIgnoreCase)) {
                        return Uri.UnescapeDataString(pair[(eq + 1)..]);
                    }
                }
                throw new InvalidOperationException($"PUT body '{body}' has no {name}");
            }

            public ValueTask DisposeAsync() => Box.DisposeAsync();
        }

        /// <summary>Synchronous progress sink (<see cref="Progress{T}"/> posts asynchronously).</summary>
        private sealed class StatusLog : IProgress<ApplicationStatus> {
            public ConcurrentQueue<ApplicationStatus> Reports { get; } = new();
            public void Report(ApplicationStatus value) => Reports.Enqueue(value);
            public IEnumerable<string> Statuses => Reports.Select(r => r.Status ?? string.Empty);
        }

        private static DiscoveredDeviceDto Device(ScriptedAlpacaDevice box) => new(
            UniqueId: "Camera-under-test", Name: "Sim Camera", Type: DeviceType.Camera,
            HostName: box.BaseUri.Host, IpAddress: box.BaseUri.Host, IpPort: box.BaseUri.Port,
            AlpacaDeviceNumber: 0, UseHttps: false);

        private static async Task WaitForAsync(Func<Task<bool>> condition, string failure) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
            while (DateTime.UtcNow < deadline) {
                if (await condition()) {
                    return;
                }
                await Task.Delay(100);
            }
            Assert.Fail(failure);
        }

        /// <summary>A connected service (capabilities read) whose cooling waits are recorded and
        /// return at once.</summary>
        private static async Task<(CameraService Svc, ConcurrentQueue<TimeSpan> Delays)> ConnectedAsync(
                SimCamera cam, Func<ICoolingFanActuator?>? fan = null, Action<int>? onDelay = null,
                Func<int, Task>? delayGate = null, TimeSpan? refreshPeriod = null,
                IEquipmentFaultSink? faults = null, Func<DateTimeOffset>? clock = null,
                TimeSpan? rereadEvery = null, TimeSpan? rereadFor = null) {
            var store = new InMemoryProfileStore();
            store.PutCoolingFan(new CoolingFanDto("sw-5", 1));
            var now = clock ?? (() => DateTimeOffset.UtcNow);
            var svc = new CameraService(fan: fan, profileStore: store, faults: faults) {
                RefreshPeriod = refreshPeriod ?? TimeSpan.FromSeconds(2), Clock = now,
                CapabilityRereadInterval = rereadEvery ?? TimeSpan.FromSeconds(5), CapabilityRereadWindow = rereadFor ?? TimeSpan.FromSeconds(30),
            };
            var delays = new ConcurrentQueue<TimeSpan>();
            svc.CoolingDelay = (d, ct) => {
                delays.Enqueue(d);
                onDelay?.Invoke(delays.Count);
                if (ct.IsCancellationRequested) {
                    return Task.FromCanceled(ct);
                }
                return delayGate?.Invoke(delays.Count) ?? Task.CompletedTask;
            };
            await svc.ConnectAsync(new ConnectRequestDto(Device(cam.Box)), null, CancellationToken.None);
            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None)) is { State: EquipmentConnectionState.Connected, Capabilities: not null },
                "camera never connected with its capabilities read");
            return (svc, delays);
        }

        [Test]
        public async Task An_immediate_cool_sets_the_target_turns_the_cooler_on() {
            await using var cam = new SimCamera();
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Is.EqualTo(new[] { -10.0 }), "duration 0 writes the target once, no ramp");
            Assert.That(cam.CoolerWrites, Does.Contain(true));
            Assert.That(delays, Is.Empty, "already at target after the write: no waiting");
        }

        [Test]
        public async Task A_ramped_cool_steps_the_setpoint_every_15_seconds_over_the_duration() {
            await using var cam = new SimCamera();
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await svc.CoolAsync(-10, TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            // 20 °C → -10 °C over 60 s: the line at 15/30/45/60 s is 12.5/5/-2.5/-10, rounded to
            // whole degrees away from zero (NINA's integer steps); the exact target ends the ramp.
            Assert.That(cam.Setpoints, Is.EqualTo(new[] { 13.0, 5.0, -3.0, -10.0 }));
            Assert.That(delays.Take(4), Is.All.EqualTo(TimeSpan.FromSeconds(15)));
        }

        [Test]
        public async Task A_non_integer_target_is_written_exactly_at_the_end_of_the_ramp() {
            await using var cam = new SimCamera();
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;

            await svc.CoolAsync(-7.5, TimeSpan.FromSeconds(30), new StatusLog(), CancellationToken.None);
            Assert.That(cam.Setpoints[^1], Is.EqualTo(-7.5));
        }

        [Test]
        public async Task A_cool_that_stalls_short_of_the_target_at_full_power_fails() {
            // Sensor stuck at 5 °C with the TEC at 100 %: it will never get to -10.
            await using var cam = new SimCamera { FixedTemperature = 5, CoolerPower = 100 };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, log, CancellationToken.None));

            var waited = TimeSpan.FromTicks(delays.Sum(d => d.Ticks));
            Assert.That(waited, Is.GreaterThanOrEqualTo(TimeSpan.FromMinutes(2)).And.LessThan(TimeSpan.FromMinutes(3)),
                "gives up after 2 minutes without progress at saturated cooler power");
            Assert.That(log.Statuses, Has.Some.Contains("could not reach"));
        }

        [Test]
        public async Task A_cool_that_stalls_while_the_cooler_has_headroom_waits_the_longer_timeout() {
            // TEC at 50 %: still regulating, so the 10-minute bound applies, not the 2-minute one.
            await using var cam = new SimCamera { FixedTemperature = 5, CoolerPower = 50 };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None));

            var waited = TimeSpan.FromTicks(delays.Sum(d => d.Ticks));
            Assert.That(waited, Is.GreaterThanOrEqualTo(TimeSpan.FromMinutes(10)).And.LessThan(TimeSpan.FromMinutes(11)),
                "gives up after 10 minutes without progress while the cooler has headroom");
        }

        [Test]
        public async Task One_saturated_power_sample_no_longer_shortens_the_stall_timeout() {
            // #1210 — a driver that reports 100 % for a sample while it is still regulating: the
            // 2-minute bound needs the saturation to PERSIST for the whole stall, else it is 10 min.
            var reads = 0;
            await using var cam = new SimCamera { FixedTemperature = 5, CoolerPowerScript = () => Interlocked.Increment(ref reads) % 4 == 1 ? 100 : 50 };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None));
            var waited = TimeSpan.FromTicks(delays.Sum(d => d.Ticks));
            Assert.That(waited, Is.GreaterThanOrEqualTo(TimeSpan.FromMinutes(10)), "intermittent 100 % is regulating, not pinned");
        }

        [Test]
        public async Task An_idle_TEC_during_a_cool_is_headroom_not_saturation() {
            // #1210 — ≤1 % while COOLING means the TEC is not even trying yet: the regulating bound.
            await using var cam = new SimCamera { FixedTemperature = 5, CoolerPower = 0 };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None));
            Assert.That(TimeSpan.FromTicks(delays.Sum(d => d.Ticks)), Is.GreaterThanOrEqualTo(TimeSpan.FromMinutes(10)));
        }

        [Test]
        public void Saturation_is_split_by_direction() {
            Assert.Multiple(() => {
                Assert.That(CameraService.Saturated(100, cooling: true), Is.True);
                Assert.That(CameraService.Saturated(0, cooling: true), Is.False, "idle while cooling is headroom");
                Assert.That(CameraService.Saturated(0, cooling: false), Is.True, "idle while warming: nothing left to give");
                Assert.That(CameraService.Saturated(100, cooling: false), Is.False);
                Assert.That(CameraService.Saturated(50, cooling: true), Is.False);
                Assert.That(CameraService.Saturated(null, cooling: true), Is.True, "unreadable keeps the short bound");
            });
        }

        [Test]
        public async Task A_second_cooling_call_while_one_is_running_is_refused() {
            // #1210 — _coolingTargetC is one field; a concurrent call is refused, never raced.
            await using var cam = new SimCamera { FixedTemperature = 5, CoolerPower = 100 };
            var firstWaiting = new TaskCompletionSource();
            var release = new TaskCompletionSource();
            var (svc, _) = await ConnectedAsync(cam, delayGate: n => {
                if (n == 1) {
                    firstWaiting.TrySetResult();
                    return release.Task;
                }
                return Task.CompletedTask;
            });
            using var __ = svc;

            var first = svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None);
            await firstWaiting.Task.WaitAsync(TimeSpan.FromSeconds(15));
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-15, TimeSpan.Zero, log, CancellationToken.None));
            Assert.That(log.Statuses, Has.Some.Contains("still running"));
            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.WarmAsync(TimeSpan.Zero, log, CancellationToken.None));
            Assert.That(cam.Setpoints, Is.EqualTo(new[] { -10.0 }), "the second call wrote nothing");

            release.SetResult();
            await Assert.CatchAsync<SequenceEntityFailedException>(() => first, "the first stalls on the fixed sensor and gives up");
            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None),
                "the slot is free again (this one stalls too, but it got to run)");
            Assert.That(cam.Setpoints, Has.Count.EqualTo(2));
        }

        [Test]
        public async Task Starting_a_cool_writes_the_target_and_switches_the_cooler_on_without_waiting_or_holding_the_slot() {
            // Simple Mode's plan starts the cool and slews meanwhile. Nothing may keep running
            // after the step (#1480 review: a background cool outlived Stop and Emergency Stop).
            await using var cam = new SimCamera { FixedTemperature = 20 };
            var (svc, delays) = await ConnectedAsync(cam);
            using var __ = svc;

            await svc.StartCoolingAsync(-10, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(5));
            Assert.That(cam.Setpoints, Is.EqualTo(new[] { -10.0 }));
            Assert.That(cam.CoolerWrites, Does.Contain(true));
            Assert.That(delays, Is.Empty, "it does not wait for the sensor");
            // The slot is free: a cool to another target is not refused as "still running".
            var log = new StatusLog();
            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-15, TimeSpan.Zero, log, CancellationToken.None));
            Assert.That(log.Statuses, Has.None.Contains("still running"));
        }

        [Test]
        public async Task A_cool_whose_sensor_never_moves_with_unknown_cooler_power_still_gives_up() {
            // No readable CoolerPower (unparseable) — must not hang waiting for a power reading.
            await using var cam = new SimCamera { FixedTemperature = 5, CoolerPowerUnreadable = true };
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None));
        }

        [Test]
        public async Task Cancelling_mid_ramp_throws_and_holds_the_setpoint_at_the_current_temperature() {
            await using var cam = new SimCamera { FixedTemperature = 18 };
            using var cts = new CancellationTokenSource();
            var (svc, _) = await ConnectedAsync(cam, onDelay: n => { if (n == 2) { cts.Cancel(); } });
            using var __ = svc;

            await Assert.CatchAsync<OperationCanceledException>(
                () => svc.CoolAsync(-10, TimeSpan.FromMinutes(1), new StatusLog(), cts.Token));

            Assert.That(cam.Setpoints, Has.Count.EqualTo(3), "two ramp steps, then the hold");
            Assert.That(cam.Setpoints[^1], Is.EqualTo(18.0), "the TEC is left holding where the sensor is, like NINA");
        }

        [Test]
        public async Task A_cooler_switched_off_during_the_ramp_is_not_switched_back_on_by_the_cancel_hold() {
            // Emergency Stop cancels the run, then switches the cooler off; its write can land
            // before the cancelled ramp's hold. The hold must not turn the cooler back on.
            await using var cam = new SimCamera { FixedTemperature = 18 };
            using var cts = new CancellationTokenSource();
            CameraService? svcRef = null;
            var (svc, _) = await ConnectedAsync(cam, onDelay: n => {
                if (n == 2) {
                    svcRef!.SetCoolerAsync(false, null, CancellationToken.None).GetAwaiter().GetResult();
                    cts.Cancel();
                }
            });
            svcRef = svc;
            using var __ = svc;

            await Assert.CatchAsync<OperationCanceledException>(
                () => svc.CoolAsync(-10, TimeSpan.FromMinutes(1), new StatusLog(), cts.Token));

            Assert.That(cam.CoolerWrites[^1], Is.False, "the cooler stays off");
            Assert.That(cam.Setpoints, Has.Count.EqualTo(2), "two ramp steps, no hold after the cooler went off");
        }

        [Test]
        public async Task A_camera_without_a_settable_cooler_fails_at_once_with_a_clear_status() {
            await using var cam = new SimCamera { CanSetTemperature = false };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.FromMinutes(5), log, CancellationToken.None));
            Assert.That(log.Statuses, Has.Some.Contains("does not support"));
            Assert.That(cam.Setpoints, Is.Empty, "nothing written to the camera");
            Assert.That(delays, Is.Empty, "no waiting");
            Assert.That(svc.GetReading().CanSetTemperature, Is.False);
        }

        [Test]
        public async Task A_disconnected_camera_refuses_to_cool_and_to_warm_without_waiting() {
            using var svc = new CameraService();
            var log = new StatusLog();
            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, log, CancellationToken.None));
            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.WarmAsync(TimeSpan.Zero, log, CancellationToken.None));
            Assert.That(log.Statuses, Has.Some.Contains("not connected"));
        }

        [Test]
        public async Task A_warm_ramps_toward_ambient_then_turns_the_cooler_off() {
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10 };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Is.Ordered.Ascending);
            Assert.That(cam.Setpoints[^1], Is.EqualTo(20.0), "warms to NINA's 20 °C");
            Assert.That(cam.CoolerWrites[^1], Is.False, "the cooler is switched off last");
            Assert.That(delays, Does.Contain(TimeSpan.FromSeconds(20)), "settles before the cooler-off");
        }

        [Test]
        public async Task A_warm_whose_CoolerOn_read_fails_still_ramps_from_the_cached_state() {
            // #1210 — one transient Alpaca failure on CoolerOn must not cut the TEC straight from -10.
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10 };
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromHours(1));
            using var __ = svc;
            Assert.That((await svc.GetAsync(CancellationToken.None))!.Runtime.CoolerOn, Is.True, "the cache knows the cooler is on");
            cam.CoolerOnReadFails = true;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Is.Not.Empty.And.Ordered.Ascending, "ramped");
            Assert.That(cam.Setpoints[^1], Is.EqualTo(20.0));
            Assert.That(cam.CoolerWrites[^1], Is.False, "the cooler-off still comes last");
        }

        [Test]
        public async Task A_warm_with_no_readable_temperature_ramps_from_the_set_point() {
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10, TemperatureReadFails = true };
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Has.Count.GreaterThanOrEqualTo(4).And.Ordered.Ascending, "ramped, not cut off");
            Assert.That(cam.Setpoints[0], Is.LessThan(0), "the ramp starts at the cold set-point");
            Assert.That(cam.Setpoints[^1], Is.EqualTo(20.0));
            Assert.That(cam.CoolerWrites[^1], Is.False, "the cooler-off still comes last");
        }

        [Test]
        public async Task A_warm_waits_for_a_first_reading_when_the_set_point_is_unreadable_too() {
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10, TemperatureReadFails = true, SetpointReadFails = true };
            var (svc, _) = await ConnectedAsync(cam, onDelay: n => { if (n == 2) { cam.TemperatureReadFails = false; } });
            using var __ = svc;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Has.Count.GreaterThanOrEqualTo(4).And.Ordered.Ascending, "ramped once the sensor answered");
            Assert.That(cam.CoolerWrites[^1], Is.False);
        }

        [Test]
        public async Task A_warm_that_finds_nothing_to_start_from_still_ends_with_the_cooler_off() {
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10, TemperatureReadFails = true, SetpointReadFails = true };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Is.Empty, "no guessed set-point");
            Assert.That(delays.Sum(d => d.TotalSeconds), Is.EqualTo(CameraService.WarmStartTimeout.TotalSeconds + 20), "looked for a bounded time, then settled");
            Assert.That(cam.CoolerWrites[^1], Is.False);
        }

        [Test]
        public async Task A_cooler_the_person_switched_off_while_a_warm_looks_for_a_start_is_not_switched_on_again() {
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10, TemperatureReadFails = true, SetpointReadFails = true };
            var (svc, _) = await ConnectedAsync(cam, onDelay: n => {
                if (n == 2) {
                    cam.ReportsCoolerOff = true;
                    cam.TemperatureReadFails = false;
                }
            });
            using var __ = svc;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);

            Assert.That(cam.CoolerWrites, Has.None.True);
            Assert.That(cam.Setpoints, Is.Empty);
        }

        [Test]
        public async Task A_cooler_read_that_failed_at_the_connect_does_not_leave_the_camera_without_a_cooler() {
            await using var cam = new SimCamera { CoolerOnReadFails = true, CanSetTemperatureReadFails = true };
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromMilliseconds(100), rereadEvery: TimeSpan.FromMilliseconds(100));
            using var __ = svc;
            cam.CoolerOnReadFails = false;
            cam.CanSetTemperatureReadFails = false;

            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))!.Capabilities is { HasCooler: true, CanSetTemperature: true },
                "the camera stayed without its cooler until a reconnect");
        }

        [Test]
        public async Task A_cooler_that_answers_only_after_the_rereads_ended_still_counts() {
            await using var cam = new SimCamera { CoolerOnReadFails = true };
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromMilliseconds(100), rereadFor: TimeSpan.Zero);
            using var __ = svc;
            Assert.That((await svc.GetAsync(CancellationToken.None))!.Capabilities!.HasCooler, Is.False);
            cam.CoolerOnReadFails = false;

            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))!.Capabilities!.HasCooler,
                "a cooler that says whether it is on is a cooler");
        }

        [Test]
        public async Task A_cool_is_tried_while_the_cooler_abilities_are_still_unread() {
            await using var cam = new SimCamera { CoolerOnReadFails = true, CanSetTemperatureReadFails = true };
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromHours(1));
            using var __ = svc;
            Assert.That(svc.GetReading().CanSetTemperature, Is.Null, "not known is not no");

            await svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Is.EqualTo(new[] { -10.0 }));
        }

        [Test]
        public async Task An_uncooled_camera_still_refuses_its_cooler_at_once() {
            await using var cam = new SimCamera { NoCooler = true, CanSetTemperature = false };
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;

            Assert.That((await svc.GetAsync(CancellationToken.None))!.Capabilities!.HasCooler, Is.False);
            await Assert.CatchAsync<InvalidOperationException>(() => svc.SetCoolerAsync(true, null, CancellationToken.None));
            Assert.That(cam.CoolerWrites, Is.Empty, "\"not implemented\" is an answer: nothing is tried");
        }

        [Test]
        public async Task A_driver_that_never_answers_an_ability_is_asked_for_a_short_time_only() {
            await using var cam = new SimCamera { CanSetTemperatureReadFails = true };
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromMilliseconds(50), rereadEvery: TimeSpan.Zero, rereadFor: TimeSpan.FromMilliseconds(500));
            using var __ = svc;
            await WaitForAsync(() => Task.FromResult(svc.GetReading().CanSetTemperature == false), "the camera was asked for ever");
            var asked = cam.CanSetTemperatureReads;
            Assert.That(asked, Is.GreaterThan(1), "asked again at first");
            var polls = cam.Box.Gets.Count;
            await WaitForAsync(() => Task.FromResult(cam.Box.Gets.Count > polls + 30), "the refresh stopped");
            Assert.That(cam.CanSetTemperatureReads, Is.EqualTo(asked));
        }

        [Test]
        public async Task A_ramp_runs_the_fan_interlock_once_a_minute_not_every_step() {
            // #1210 — 2-minute cool = 8 set-point steps; the fan sync (switch-list read + fan write)
            // runs on the first write and once per minute after, not 8 times.
            await using var cam = new SimCamera();
            var actuator = new Mock<ICoolingFanActuator>();
            actuator.Setup(a => a.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new List<SwitchDto> {
                new("sw-5", 0, "ToupTek Thermal Switch", EquipmentConnectionState.Connected,
                    [new SwitchPortDto(1, "Fan", Value: 0, Min: 0, Max: 1, CanWrite: true)]),
            });
            actuator.Setup(a => a.SetFanValueAsync(It.IsAny<string>(), It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            var (svc, _) = await ConnectedAsync(cam, fan: () => actuator.Object);
            using var __ = svc;

            await svc.CoolAsync(-10, TimeSpan.FromMinutes(2), new StatusLog(), CancellationToken.None);

            Assert.That(cam.Setpoints, Has.Count.GreaterThanOrEqualTo(7), "the ramp did step every 15 s");
            actuator.Verify(a => a.GetAllAsync(It.IsAny<CancellationToken>()), Times.Exactly(2), "first write + the one-minute mark");
            actuator.Verify(a => a.SetFanValueAsync("sw-5", It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>()), Times.Exactly(2));
        }

        [Test]
        public async Task A_cooler_switched_off_mid_ramp_makes_the_next_step_run_the_fan_interlock_again() {
            // #1317 review — the once-a-minute fan sync only holds while the cooler is KNOWN on; a
            // cooler that went off under the ramp (REST control, driver) is an off→on edge again.
            await using var cam = new SimCamera { FixedTemperature = 20 };
            var actuator = new Mock<ICoolingFanActuator>();
            actuator.Setup(a => a.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new List<SwitchDto> {
                new("sw-5", 0, "ToupTek Thermal Switch", EquipmentConnectionState.Connected,
                    [new SwitchPortDto(1, "Fan", Value: 0, Min: 0, Max: 1, CanWrite: true)]),
            });
            actuator.Setup(a => a.SetFanValueAsync(It.IsAny<string>(), It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            CameraService? service = null;
            var (svc, _) = await ConnectedAsync(cam, fan: () => actuator.Object, delayGate: async n => {
                if (n == 2) {
                    // Between the second and third ramp steps the cooler reads OFF, and the cache sees it.
                    cam.ReportsCoolerOff = true;
                    await WaitForAsync(async () => !(await service!.GetAsync(CancellationToken.None))!.Runtime.CoolerOn, "the cache never saw the cooler go off");
                }
            });
            service = svc;
            using var __ = svc;

            // 1-minute ramp = 4 steps; the pinned sensor then stalls the wait, so the call fails.
            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None));
            Assert.That(cam.Setpoints, Has.Count.GreaterThanOrEqualTo(4), "the ramp wrote every step");

            // Step 1 syncs (first write); steps 3 and 4 sync because the cooler is no longer known on.
            actuator.Verify(a => a.GetAllAsync(It.IsAny<CancellationToken>()), Times.AtLeast(3), "the off→on edge must re-run the interlock");
        }

        [Test]
        public async Task A_warm_that_cannot_reach_ambient_still_turns_the_cooler_off() {
            // A cold night: the sensor sits at 3 °C with the TEC idle — 20 °C is out of reach.
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10, FixedTemperature = 3, CoolerPower = 0 };
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;

            await svc.WarmAsync(TimeSpan.Zero, new StatusLog(), CancellationToken.None);
            Assert.That(cam.CoolerWrites[^1], Is.False);
        }

        [Test]
        public async Task A_warm_with_the_cooler_already_off_never_turns_it_on() {
            await using var cam = new SimCamera { InitialCoolerOn = false };
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;

            await svc.WarmAsync(TimeSpan.FromMinutes(1), new StatusLog(), CancellationToken.None);
            Assert.That(cam.Setpoints, Is.Empty);
            Assert.That(cam.CoolerWrites, Has.None.True);
        }

        [Test]
        public async Task Cooling_goes_through_the_fan_interlock_fan_on_first_and_fan_off_after_the_warm() {
            await using var cam = new SimCamera();
            var fanValue = 0.0;
            var actuator = new Mock<ICoolingFanActuator>();
            actuator.Setup(a => a.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new List<SwitchDto> {
                new("sw-5", 0, "ToupTek Thermal Switch", EquipmentConnectionState.Connected,
                    [new SwitchPortDto(1, "Fan", Value: fanValue, Min: 0, Max: 1, CanWrite: true)]),
            });
            var setpointsWhenFanStarted = -1;
            actuator.Setup(a => a.SetFanValueAsync("sw-5", It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>()))
                .Callback<string, SwitchValueRequestDto, CancellationToken>((_, r, _) => {
                    if (r.Value == 1 && setpointsWhenFanStarted < 0) {
                        setpointsWhenFanStarted = cam.Setpoints.Count;
                    }
                    fanValue = r.Value;
                })
                .Returns(Task.CompletedTask);
            var (svc, _) = await ConnectedAsync(cam, fan: () => actuator.Object);
            using var __ = svc;

            await svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None);
            Assert.That(setpointsWhenFanStarted, Is.Zero, "the fan starts before the first set-point write");
            Assert.That(fanValue, Is.EqualTo(1));

            await svc.WarmAsync(TimeSpan.Zero, new StatusLog(), CancellationToken.None);
            Assert.That(fanValue, Is.Zero, "the warm's cooler-off stops the fan");
        }

        [Test]
        public async Task A_fan_that_cannot_start_refuses_the_cool_before_anything_reaches_the_camera() {
            await using var cam = new SimCamera();
            var actuator = new Mock<ICoolingFanActuator>();
            actuator.Setup(a => a.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new List<SwitchDto> {
                new("sw-5", 0, "ToupTek Thermal Switch", EquipmentConnectionState.Connected,
                    [new SwitchPortDto(1, "Fan", Value: 0, Min: 0, Max: 1, CanWrite: true)]),
            });
            actuator.Setup(a => a.SetFanValueAsync(It.IsAny<string>(), It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new TimeoutException("bridge did not answer the fan write"));
            var (svc, _) = await ConnectedAsync(cam, fan: () => actuator.Object);
            using var __ = svc;
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, log, CancellationToken.None));
            Assert.That(log.Statuses, Has.Some.Contains("cooling fan could not be started"));
            Assert.That(cam.Setpoints, Is.Empty);
            Assert.That(cam.CoolerWrites, Has.None.True);
        }

        private static readonly bool[] OneCoolerOn = [true];
        private static readonly double[] FirstMinuteOfTenMinuteRamp = [19.0, 18.0, 17.0];

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public void Publish(EquipmentFaultEvent fault) { lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        [Test]
        public async Task A_cool_whose_cooler_never_turns_on_fails_after_a_minute_with_the_12_V_hint() {
            // #2076 — the Uranus-C Pro with no 12 V: CoolerOn = true is accepted and reads back off.
            await using var cam = new SimCamera { FixedTemperature = 20, CoolerPower = 0, ReportsCoolerOff = true };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, log, CancellationToken.None));

            Assert.That(TimeSpan.FromTicks(delays.Sum(d => d.Ticks)), Is.EqualTo(TimeSpan.FromMinutes(1)),
                "12 polls of 5 s, not the 10-minute regulating bound");
            Assert.That(log.Statuses, Has.Some.Contains("12 V"));
            Assert.That(cam.CoolerWrites, Is.EqualTo(OneCoolerOn), "one cooler-on write, never retried");
        }

        [Test]
        public async Task A_cool_whose_cooler_never_turns_on_warns_before_it_fails_and_only_once() {
            // #2076 user decision: warn, then fail. The step's poll time reaches the minute before
            // the wall-clock refresh watch does, so the step publishes the warning itself; a
            // cooler-off straight after the failure (a plan's Warm Camera) must not swallow it.
            await using var cam = new SimCamera { FixedTemperature = 20, CoolerPower = 0, ReportsCoolerOff = true };
            var sink = new FaultSink();
            var nowTicks = DateTimeOffset.UtcNow.UtcTicks;
            DateTimeOffset Now() => new(Interlocked.Read(ref nowTicks), TimeSpan.Zero);
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromMilliseconds(50), faults: sink, clock: Now);
            using var __ = svc;
            List<EquipmentFaultEvent> Mismatches() => sink.Faults.Where(f => f.Kind == EquipmentFaultKind.ValueMismatch).ToList();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, new StatusLog(), CancellationToken.None));

            var fault = Mismatches().Single();
            Assert.That(fault.Details, Does.Contain("12 V"));
            Assert.That((await svc.GetAsync(CancellationToken.None))!.Runtime.CoolerNotResponding, Is.True);

            Interlocked.Add(ref nowTicks, TimeSpan.FromSeconds(61).Ticks);
            await Task.Delay(400); // refresh passes past the watch's own minute
            Assert.That(Mismatches(), Has.Count.EqualTo(1), "the refresh pass does not warn a second time");
            Assert.That((await svc.GetAsync(CancellationToken.None))!.Runtime.CoolerNotResponding, Is.True);
        }

        [Test]
        public async Task A_long_ramped_cool_whose_cooler_never_turns_on_stops_ramping_after_a_minute() {
            // #2076 review — an imported 10-minute ramp must not PUT the set-point every 15 s for
            // its whole duration while the cooler reads off.
            await using var cam = new SimCamera { FixedTemperature = 20, CoolerPower = 0, ReportsCoolerOff = true };
            var (svc, delays) = await ConnectedAsync(cam);
            using var _ = svc;
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.FromMinutes(10), log, CancellationToken.None));

            Assert.That(delays, Has.Count.EqualTo(4).And.All.EqualTo(TimeSpan.FromSeconds(15)), "four ramp steps = 1 min");
            // 20 → -10 °C over 10 min in whole degrees: 19, (19), 18, 17 — then it stops.
            Assert.That(cam.Setpoints, Is.EqualTo([.. FirstMinuteOfTenMinuteRamp, -10.0]), "not the full 40-step ramp, but the target for a Resume");
            Assert.That(log.Statuses, Has.Some.Contains("12 V"));
        }

        [Test]
        public async Task An_operator_cooler_off_during_a_cool_is_not_reported_as_not_responding() {
            // An Emergency Stop or the REST control switching the cooler off is not a missing 12 V.
            await using var cam = new SimCamera { FixedTemperature = 20, CoolerPower = 50 };
            CameraService? service = null;
            var (svc, delays) = await ConnectedAsync(cam, onDelay: n => {
                if (n == 2) {
                    service!.SetCoolerAsync(false, null, CancellationToken.None).GetAwaiter().GetResult();
                }
            });
            service = svc;
            using var _ = svc;
            var log = new StatusLog();

            await Assert.CatchAsync<SequenceEntityFailedException>(() => svc.CoolAsync(-10, TimeSpan.Zero, log, CancellationToken.None));

            Assert.That(log.Statuses, Has.None.Contains("12 V"));
            Assert.That(TimeSpan.FromTicks(delays.Sum(d => d.Ticks)), Is.GreaterThanOrEqualTo(TimeSpan.FromMinutes(10)),
                "only the ordinary regulating bound ends it");
        }

        [Test]
        public async Task A_warm_whose_cooler_reads_off_waits_its_own_bound_not_the_12_V_minute() {
            // The 12 V check is for a cool: a TEC that drops to off during a warm is not short of power.
            await using var cam = new SimCamera { InitialCoolerOn = true, InitialSetpoint = -10, FixedTemperature = 3, CoolerPower = 0 };
            var (svc, delays) = await ConnectedAsync(cam, onDelay: n => {
                if (n == 1) {
                    cam.ReportsCoolerOff = true;
                }
            });
            using var _ = svc;

            await svc.WarmAsync(TimeSpan.Zero, new StatusLog(), CancellationToken.None);

            Assert.That(delays.Count(d => d == TimeSpan.FromSeconds(5)), Is.GreaterThanOrEqualTo(24),
                "the 2-minute idle-TEC bound of a warm, not 1 minute");
            Assert.That(cam.CoolerWrites[^1], Is.False, "the warm still ends with the cooler off");
        }

        [Test]
        public async Task The_refresh_pass_warns_once_when_a_cooler_switched_on_reads_off_for_a_minute() {
            // #2076 — the Simple Mode cooler toggle path: one notify-only fault, the runtime flag
            // the client's pill reads, and both cleared by switching the cooler off.
            await using var cam = new SimCamera { FixedTemperature = 20, ReportsCoolerOff = true };
            var sink = new FaultSink();
            var nowTicks = DateTimeOffset.UtcNow.UtcTicks;
            DateTimeOffset Now() => new(Interlocked.Read(ref nowTicks), TimeSpan.Zero);
            var (svc, _) = await ConnectedAsync(cam, refreshPeriod: TimeSpan.FromMilliseconds(50), faults: sink, clock: Now);
            using var __ = svc;

            await svc.SetCoolerAsync(true, -10, CancellationToken.None);
            await Task.Delay(300); // several refresh passes see the cooler off: the window opens
            // The scripted camera has no CameraState, so the read-health watch may add a degraded
            // fault of its own; only the ValueMismatch faults are this watch's.
            List<EquipmentFaultEvent> Mismatches() => sink.Faults.Where(f => f.Kind == EquipmentFaultKind.ValueMismatch).ToList();
            Assert.That(Mismatches(), Is.Empty, "not before the minute");
            Interlocked.Add(ref nowTicks, TimeSpan.FromSeconds(61).Ticks);

            await WaitForAsync(() => Task.FromResult(Mismatches().Count > 0), "no cooler-not-responding fault");
            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))!.Runtime.CoolerNotResponding,
                "the runtime never carried cooler_not_responding");
            await Task.Delay(300);
            var fault = Mismatches().Single();
            Assert.That(fault.DeviceType, Is.EqualTo(DeviceType.Camera));
            Assert.That(fault.Kind, Is.EqualTo(EquipmentFaultKind.ValueMismatch));
            Assert.That(fault.Details, Does.Contain("12 V"));
            Assert.That(cam.CoolerWrites, Is.EqualTo(OneCoolerOn), "the daemon does not re-send the cooler write");

            await svc.SetCoolerAsync(false, null, CancellationToken.None);
            await WaitForAsync(async () => !(await svc.GetAsync(CancellationToken.None))!.Runtime.CoolerNotResponding,
                "switching the cooler off did not clear the flag");
        }

        [Test]
        public async Task The_sequencer_CoolCamera_instruction_validates_and_runs_past_its_step() {
            // The step every temperature-set dark library starts with (CalibrationSequenceBuilder).
            await using var cam = new SimCamera();
            var (svc, _) = await ConnectedAsync(cam);
            using var __ = svc;
            var item = new OpenAstroAra.Sequencer.SequenceItem.Camera.CoolCamera(svc) { Temperature = -10, Duration = 0 };

            Assert.That(item.Validate(), Is.True, string.Join(", ", item.Issues));
            await Assert.DoesNotThrowAsync(() => item.Execute(new StatusLog(), CancellationToken.None));
            Assert.That(cam.Setpoints[^1], Is.EqualTo(-10.0));
        }
    }
}
