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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Test {

    /// <summary>
    /// 2026-12-21: aborting an exposure took a ToupTek camera's cooler to 0 % while it still read on, and a
    /// 300 s light was taken with the sensor warming. Ara gives the camera its cooler setting again after an
    /// abort, switches a cooler that stopped on again, and holds a plan's lights and darks until the sensor
    /// is cold. The clock and the cooling waits are the test's own.
    /// </summary>
    [TestFixture]
    [Category("IO")] // saves its frames to a temp folder
    public class CoolerRecoveryTest {

        private FakeCameraDevice camera = null!;
        private CameraService svc = null!;
        private Mock<ICoolingFanActuator> fan = null!;
        private readonly List<EquipmentFaultEvent> faults = new();
        private readonly List<string> statuses = new();
        private readonly System.Collections.Concurrent.ConcurrentQueue<FrameDto> stored = new();
        private string dir = null!;
        private long nowTicks;
        private Action? onDelay;
        private TimeSpan waited;

        private sealed class Sink(List<EquipmentFaultEvent> into) : IEquipmentFaultSink {
            public void Publish(EquipmentFaultEvent fault) { lock (into) { into.Add(fault); } }
        }

        private sealed class Statuses(List<string> into) : IProgress<ApplicationStatus> {
            public void Report(ApplicationStatus value) => into.Add(value.Status);
        }

        [SetUp]
        public async Task SetUp() {
            faults.Clear();
            statuses.Clear();
            stored.Clear();
            var frames = new Mock<IFrameRepository>();
            frames.Setup(f => f.InsertAsync(It.IsAny<FrameDto>(), It.IsAny<CancellationToken>())).Callback<FrameDto, CancellationToken>((f, _) => stored.Enqueue(f)).Returns(Task.CompletedTask);
            waited = TimeSpan.Zero;
            onDelay = null;
            nowTicks = new DateTimeOffset(2026, 12, 21, 22, 0, 0, TimeSpan.Zero).UtcTicks;
            dir = Directory.CreateTempSubdirectory("ara-cooler-").FullName;
            camera = new FakeCameraDevice { HoldsImage = true };
            fan = new Mock<ICoolingFanActuator>();
            fan.Setup(a => a.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new List<SwitchDto> {
                new("sw-5", 0, "ToupTek Thermal Switch", EquipmentConnectionState.Connected,
                    [new SwitchPortDto(1, "Fan", Value: 1, Min: 0, Max: 1, CanWrite: true)]),
            });
            fan.Setup(a => a.SetFanValueAsync(It.IsAny<string>(), It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
            var store = new InMemoryProfileStore();
            store.PutCoolingFan(new CoolingFanDto("sw-5", 1));
            // The temp folder is the store: on Linux the default one refuses every frame when no disk is mounted there.
            store.PutStorageSettings(store.GetStorageSettings() with { SaveDirectory = dir });
            svc = new CameraService(frames: frames.Object, fallbackFramesDir: dir, profileStore: store,
                    faults: new Sink(faults), fan: () => fan.Object) {
                DeviceFactory = _ => camera,
                RefreshPeriod = TimeSpan.FromMilliseconds(10),
                Clock = () => new DateTimeOffset(Interlocked.Read(ref nowTicks), TimeSpan.Zero),
            };
            svc.CoolingDelay = async (d, ct) => {
                ct.ThrowIfCancellationRequested();
                waited += d;
                onDelay?.Invoke();
                await PassAsync(d);
            };
            await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("cam", "ATR2600M", DeviceType.Camera, "sim", "127.0.0.1", 1, 0, false)),
                null, CancellationToken.None);
            await UntilAsync(async () => (await svc.GetAsync(CancellationToken.None)) is { State: EquipmentConnectionState.Connected, Capabilities: not null });
            Assert.That(await svc.CoolCamera(-10, TimeSpan.Zero, new Statuses([]), CancellationToken.None), Is.True, "cold before the drop");
            await PassAsync(TimeSpan.Zero);
            camera.CoolerWrites.Clear();
        }

        [TearDown]
        public void TearDown() {
            svc.Dispose();
            camera.Dispose();
            Directory.Delete(dir, recursive: true);
        }

        private static async Task UntilAsync(Func<Task<bool>> condition) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
            while (!await condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out");
                await Task.Delay(5);
            }
        }

        /// <summary>Move the test's clock and let the service read the camera at the new time.</summary>
        private async Task PassAsync(TimeSpan time) {
            Interlocked.Add(ref nowTicks, time.Ticks);
            var reads = camera.RuntimeReads;
            await UntilAsync(() => Task.FromResult(camera.RuntimeReads >= reads + 3));
        }

        private async Task PassSecondsAsync(int seconds) {
            for (var s = 0; s < seconds; s += 2) {
                await PassAsync(TimeSpan.FromSeconds(2));
            }
        }

        // The TEC goes to 0 % and the sensor warms; the cooler still reads on.
        private void Drop(double sensorC = -2) {
            camera.PowerPct = 0;
            camera.SensorC = sensorC;
        }

        /// <summary>A drop that a status read has seen: they come every few seconds, and a frame relies on them.</summary>
        private Task SeenDropAsync(double sensorC = -2) {
            Drop(sensorC);
            return PassAsync(TimeSpan.Zero);
        }

        private void RevivesOnTheNextWrite() => camera.OnCoolerWrite = on => camera.PowerPct = on ? 90 : 0;

        private Task<IExposureData> Capture(string type = "LIGHT", double seconds = 0.01, CancellationToken ct = default) =>
            svc.CaptureImage(new CaptureSequence { ExposureTime = seconds, ImageType = type }, ct, new Statuses(statuses), "M42");

        private string Writes => string.Join(",", camera.CoolerWrites.Select(on => on ? "on" : "off"));

        private List<EquipmentFaultEvent> Warnings() {
            lock (faults) { return faults.Where(f => f.Kind == EquipmentFaultKind.ValueMismatch).ToList(); }
        }

        private async Task<bool> NotRespondingAsync() => (await svc.GetAsync(CancellationToken.None))!.Runtime.CoolerNotResponding;

        [Test]
        public async Task A_cancelled_exposure_gives_the_camera_its_cooler_setting_again() {
            camera.HoldsImage = false;
            camera.OnAbort = () => camera.PowerPct = 0;
            RevivesOnTheNextWrite();
            using var cts = new CancellationTokenSource();
            var frame = Capture(seconds: 300, ct: cts.Token);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));

            camera.SetCCDTemperature = 0;
            await cts.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => frame);

            Assert.That(Writes, Is.EqualTo("on"), "sent before the abort returned, with no time passed");
            Assert.That(camera.SetCCDTemperature, Is.EqualTo(-10), "the commanded set-point, not the sensor's temperature");
            Assert.That(camera.PowerPct, Is.EqualTo(90));
        }

        [Test]
        public async Task An_exposure_the_user_aborts_gives_the_camera_its_cooler_setting_again() {
            camera.HoldsImage = false;
            await svc.StartExposureAsync(new ExposureRequestDto(300, null, 1, 1, null), null, CancellationToken.None);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));

            await svc.AbortExposureAsync(CancellationToken.None);

            await UntilAsync(() => Task.FromResult(!camera.CoolerWrites.IsEmpty));
            Assert.That(Writes, Is.EqualTo("on"));
        }

        [Test]
        public async Task A_cooler_the_user_switched_off_stays_off_after_an_abort() {
            camera.HoldsImage = false;
            using var cts = new CancellationTokenSource();
            var frame = Capture(seconds: 300, ct: cts.Token);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));
            await svc.SetCoolerAsync(false, null, CancellationToken.None);

            await cts.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => frame);

            Assert.That(Writes, Is.EqualTo("off"));
        }

        [Test]
        public async Task A_cooler_that_stops_is_switched_on_again_with_no_warning() {
            RevivesOnTheNextWrite();
            await SeenDropAsync();

            await PassSecondsAsync(12);
            await UntilAsync(() => Task.FromResult(camera.PowerPct == 90));
            await PassSecondsAsync(70);

            Assert.That(Writes, Is.EqualTo("on"));
            Assert.That(Warnings(), Is.Empty);
        }

        [Test]
        public async Task A_cooler_is_not_switched_on_again_during_an_exposure() {
            // Thermal USB traffic in an exposure can cost the frame.
            camera.HoldsImage = false;
            using var cts = new CancellationTokenSource();
            var frame = Capture(seconds: 300, ct: cts.Token);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));
            for (var i = 0; i < 10; i++) {
                Drop(-2 + i); // a driver that reads on through the exposure
                await PassAsync(TimeSpan.FromSeconds(2));
            }

            Assert.That(camera.CoolerWrites, Is.Empty);
            await cts.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => frame);
        }

        [Test]
        public async Task A_cooler_that_stops_in_a_long_exposure_is_switched_on_again_when_the_frame_ends() {
            camera.HoldsImage = false;
            var frame = Capture(seconds: 300);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));
            RevivesOnTheNextWrite();
            camera.Cooling = false;
            for (var i = 0; i < 40; i++) {
                Drop(-6 + (i * 0.1)); // a driver that reads on through the exposure
                await PassAsync(TimeSpan.FromSeconds(2));
            }
            Assert.That(Warnings(), Is.Empty, "Ara has not tried yet");
            Assert.That(camera.CoolerWrites, Is.Empty);

            camera.HoldsImage = true;
            await frame;
            await UntilAsync(() => Task.FromResult(!camera.CoolerWrites.IsEmpty));
            await PassSecondsAsync(80);

            Assert.That(Writes, Is.EqualTo("on"), "at once, with no time passed");
            Assert.That(Warnings(), Is.Empty);
        }

        [Test]
        public async Task A_cooler_that_stops_is_switched_on_again_between_two_frames_with_no_gap() {
            // Live View and an autofocus sweep: no status read falls between two of their frames.
            camera.HoldsImage = false;
            var first = Capture("FLAT", seconds: 300);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));
            for (var i = 0; i < 6; i++) {
                Drop(-6 + (i * 0.1));
                await PassAsync(TimeSpan.FromSeconds(2));
            }
            using var gate = new ManualResetEventSlim();
            var held = false;
            camera.OnStatusRead = () => { Volatile.Write(ref held, true); gate.Wait(TimeSpan.FromSeconds(15)); };
            await UntilAsync(() => Task.FromResult(Volatile.Read(ref held)));
            var exposuresAtTheWrite = 0;
            camera.OnCoolerWrite = _ => exposuresAtTheWrite = camera.Exposures;
            try {
                camera.HoldsImage = true;
                await first;
                await Capture("FLAT");
                Assert.That(Writes, Is.EqualTo("on"));
                Assert.That(exposuresAtTheWrite, Is.EqualTo(1), "after the first frame and before the second");
                await Capture("FLAT");
                Assert.That(Writes, Is.EqualTo("on"), "once for each retry that is due");
            } finally {
                camera.OnStatusRead = null;
                gate.Set();
            }
        }

        [Test]
        public async Task A_cooler_switched_off_at_the_same_moment_is_not_switched_on_again() {
            // The off lands while the retry starts the fan.
            var off = Task.CompletedTask;
            fan.Setup(a => a.SetFanValueAsync(It.IsAny<string>(), It.Is<SwitchValueRequestDto>(r => r.Value == 1), It.IsAny<CancellationToken>()))
                .Returns(() => off = svc.SetCoolerAsync(false, null, CancellationToken.None));
            await SeenDropAsync();

            await PassSecondsAsync(20);
            await UntilAsync(() => Task.FromResult(!camera.CoolerWrites.IsEmpty));
            await off;
            await PassSecondsAsync(20);

            Assert.That(Writes, Is.EqualTo("off"), "the off is the last word");
        }

        [Test]
        public async Task An_off_the_camera_refuses_still_ends_the_retries() {
            camera.OnCoolerWrite = _ => throw new InvalidOperationException("USB error");
            await Assert.ThrowsAsync<InvalidOperationException>(() => svc.SetCoolerAsync(false, null, CancellationToken.None));
            camera.OnCoolerWrite = null;
            await SeenDropAsync();

            await PassSecondsAsync(70);

            Assert.That(Writes, Is.EqualTo("off"));
            Assert.That(svc.CoolerCommandedOn, Is.False);
        }

        [Test]
        public async Task A_cooler_whose_fan_does_not_start_is_not_switched_on_again() {
            fan.Setup(a => a.SetFanValueAsync(It.IsAny<string>(), It.IsAny<SwitchValueRequestDto>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new TimeoutException("no answer"));
            await SeenDropAsync();

            await PassSecondsAsync(70);

            Assert.That(camera.CoolerWrites, Is.Empty);
            Assert.That(faults.Count(f => f.DeviceType == DeviceType.Switch), Is.EqualTo(CoolerResponseWatch.MaxRetries), "a dead fan is not tried on every read");
            Assert.That(Warnings(), Has.Count.EqualTo(1), "the user is still told");
        }

        [TestCase("LIGHT")]
        [TestCase("DARK")]
        public async Task A_light_or_dark_waits_until_the_sensor_is_cold_again(string type) {
            RevivesOnTheNextWrite();
            await SeenDropAsync(sensorC: 0);
            var startedAt = double.NaN;
            onDelay = () => {
                Assert.That(camera.Exposures, Is.Zero, $"no exposure at {camera.SensorC} °C");
                camera.SensorC -= 2;
                startedAt = camera.SensorC;
            };

            await Capture(type);

            Assert.That(startedAt, Is.EqualTo(-10), "-8 °C is not within 1 °C yet");
            Assert.That(camera.Exposures, Is.EqualTo(1));
            Assert.That(statuses, Has.Some.EqualTo("Waiting for the camera to cool to -10 °C again"));
        }

        // Holds the status reads back, so that only what a capture itself reads is counted.
        private async Task<IDisposable> NoStatusReadsAsync() {
            var gate = new TaskCompletionSource();
            var held = false;
            camera.OnStatusRead = () => { Volatile.Write(ref held, true); gate.Task.Wait(TimeSpan.FromSeconds(15)); };
            await UntilAsync(() => Task.FromResult(Volatile.Read(ref held)));
            return new Release(() => { camera.OnStatusRead = null; gate.SetResult(); });
        }

        private sealed class Release(Action action) : IDisposable {
            public void Dispose() => action();
        }

        [Test]
        public async Task A_light_with_a_healthy_cooler_reads_nothing_more_from_the_camera() {
            using var held = await NoStatusReadsAsync();
            var reads = camera.RuntimeReads;

            Assert.That(await svc.WaitForColdSensor("LIGHT", CancellationToken.None, new Statuses(statuses)), Is.False);
            Assert.That(camera.RuntimeReads, Is.EqualTo(reads));
        }

        [Test]
        public async Task A_light_right_after_an_aborted_exposure_waits_with_no_status_read_in_between() {
            camera.HoldsImage = false;
            camera.OnAbort = () => Drop(); // and it stays stopped
            using var cts = new CancellationTokenSource();
            var frame = Capture(seconds: 300, ct: cts.Token);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));
            using var held = await NoStatusReadsAsync();
            await cts.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => frame);
            camera.HoldsImage = true;

            await Assert.ThrowsAsync<SequenceItemNotReadyException>(() => svc.CaptureImage(
                new CaptureSequence { ExposureTime = 0.01, WaitsInPlan = true }, CancellationToken.None, new Statuses(statuses), "M42"));
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [TestCase("FLAT")]
        [TestCase("BIAS")]
        public async Task A_flat_or_bias_does_not_wait(string type) {
            await SeenDropAsync();
            await Capture(type);
            Assert.That(waited, Is.EqualTo(TimeSpan.Zero));
        }

        [Test]
        public async Task A_light_is_not_held_after_the_cooler_was_switched_off() {
            await SeenDropAsync();
            await PassSecondsAsync(8);
            await svc.SetCoolerAsync(false, null, CancellationToken.None);
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.Zero));
        }

        [Test]
        public async Task A_light_is_not_held_by_a_set_point_that_was_never_reached() {
            // The user asked for -20 °C and starts imaging while it cools, or on a night too warm for it.
            camera.PowerPct = 100;
            await svc.SetCoolerAsync(true, -20, CancellationToken.None);
            camera.SensorC = -5;
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.Zero));
        }

        [Test]
        public async Task A_cooler_that_stops_on_its_way_to_the_set_point_holds_a_light_only_until_it_runs_again() {
            camera.PowerPct = 100;
            await svc.SetCoolerAsync(true, -20, CancellationToken.None);
            await PassAsync(TimeSpan.Zero);
            camera.CoolerWrites.Clear();
            await SeenDropAsync(sensorC: -5);
            camera.OnCoolerWrite = _ => camera.PowerPct = camera.CoolerWrites.Count == 3 ? 100 : 0;

            await Capture();

            Assert.That(Writes, Is.EqualTo("on,on,on"), "no light while the cooler is stopped");
            Assert.That(waited, Is.LessThan(TimeSpan.FromMinutes(1)), "and none held until -20 °C");
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [TestCase("LIGHT", -5, "warm sensor")]
        [TestCase("DARK", -5, "warm sensor")]
        [TestCase("LIGHT", -9, "")]
        [TestCase("FLAT", -5, "")]
        public async Task A_light_or_dark_whose_sensor_warmed_up_is_tagged(string type, double endsAtC, string tags) {
            camera.HoldsImage = false;
            var frame = Capture(type, seconds: 300);
            await UntilAsync(() => Task.FromResult(camera.Exposures == 1));
            await SeenDropAsync(endsAtC);
            camera.HoldsImage = true;
            await frame;

            await UntilAsync(() => Task.FromResult(!stored.IsEmpty));
            Assert.That(string.Join(",", stored.Single().Tags), Is.EqualTo(tags));
        }

        [Test]
        public async Task A_light_goes_on_when_the_cooler_runs_at_full_power_and_gets_no_colder() {
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            await SeenDropAsync(sensorC: -5);
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.FromMinutes(2)));
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [Test]
        public async Task A_light_goes_on_when_the_power_dips_below_full_once() {
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            await SeenDropAsync(sensorC: -5);
            var polls = 0;
            onDelay = () => camera.PowerPct = ++polls == 3 ? 98 : 100;
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.FromSeconds(135)), "2 min from the dip");
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [Test]
        public async Task A_light_goes_on_after_two_minutes_when_the_power_cannot_be_read() {
            camera.PowerUnreadable = true;
            camera.Cooling = false; // the write switches it on again
            await SeenDropAsync(sensorC: -5);
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.FromMinutes(2)));
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [Test]
        public async Task A_light_waits_as_long_as_the_sensor_gets_colder() {
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            await SeenDropAsync(sensorC: 20);
            onDelay = () => camera.SensorC -= 0.2; // 2.4 °C a minute

            await Capture();

            Assert.That(camera.SensorC, Is.EqualTo(-9).Within(0.21));
            Assert.That(waited, Is.GreaterThan(TimeSpan.FromMinutes(11)));
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        /// <summary>Two retries do nothing and the sensor warms at 2 °C a poll; the third works at full power, and
        /// then it cools at 2.4 °C a minute.</summary>
        private void WarmsUntilTheThirdRetry(double warmestC) {
            camera.OnCoolerWrite = _ => camera.PowerPct = camera.CoolerWrites.Count >= 3 ? 100 : 0;
            onDelay = () => camera.SensorC = camera.PowerPct > 0 ? camera.SensorC - 0.2 : Math.Min(camera.SensorC + 2, warmestC);
        }

        [Test]
        public async Task A_light_waits_for_a_sensor_that_warmed_up_before_the_retry_worked() {
            await SeenDropAsync(sensorC: -7);
            WarmsUntilTheThirdRetry(warmestC: -1);

            await Capture();

            Assert.That(Writes, Is.EqualTo("on,on,on"));
            Assert.That(camera.SensorC, Is.EqualTo(-9).Within(0.21), "it got colder all the time the cooler ran");
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [Test]
        public async Task A_cool_down_goes_on_after_its_cooler_stopped_and_the_sensor_warmed_up() {
            camera.PowerPct = 100;
            camera.SensorC = 5;
            await PassAsync(TimeSpan.Zero);
            onDelay = () => {
                camera.SensorC -= 2;
                if (camera.SensorC <= -5) {
                    Drop(sensorC: -5);
                    WarmsUntilTheThirdRetry(warmestC: 2);
                }
            };
            camera.CoolerWrites.Clear();

            Assert.That(await svc.CoolCamera(-10, TimeSpan.Zero, new Statuses(statuses), CancellationToken.None), Is.True, string.Join("; ", statuses.TakeLast(1)));

            Assert.That(camera.SensorC, Is.EqualTo(-9).Within(0.21));
        }

        [Test]
        public async Task A_light_goes_on_two_minutes_after_the_cooler_runs_again_on_a_night_too_warm() {
            await SeenDropAsync(sensorC: -7);
            WarmsUntilTheThirdRetry(warmestC: -1);
            var warms = onDelay;
            var fullPower = 0;
            onDelay = () => {
                fullPower += camera.PowerPct > 0 ? 1 : 0;
                warms!();
                camera.SensorC = Math.Max(camera.SensorC, -1);
            };

            await Capture();
            Assert.That(fullPower * 5, Is.EqualTo(115), "2 min with the 5 s in which it came back");

            waited = TimeSpan.Zero;
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.Zero), "and only once");
            Assert.That(camera.Exposures, Is.EqualTo(2));
        }

        [Test]
        public async Task A_light_that_stays_warm_with_power_to_spare_is_refused_after_ten_minutes_and_Resume_waits_again() {
            camera.OnCoolerWrite = _ => camera.PowerPct = 40;
            await SeenDropAsync(sensorC: 5);

            var ex = await Assert.ThrowsAsync<CoolerStoppedException>(() => Capture());

            Assert.That(ex!.Message, Does.Contain("still at 5 °C").And.Contain("press Resume").And.Contain("switch the cooler off first"));
            Assert.That(waited, Is.EqualTo(TimeSpan.FromMinutes(10)));
            Assert.That(camera.Exposures, Is.Zero);

            onDelay = () => {
                Assert.That(camera.Exposures, Is.Zero, "Resume does not take the light warm");
                camera.SensorC -= 5;
            };
            await Capture();
            Assert.That(camera.SensorC, Is.EqualTo(-10));
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [Test]
        public async Task A_dead_cooler_is_retried_then_refuses_the_light_and_resume_tries_again() {
            await SeenDropAsync();

            var ex = await Assert.ThrowsAsync<CoolerStoppedException>(() => Capture());

            Assert.That(ex!.Message, Is.EqualTo(CameraService.CoolerStoppedText));
            Assert.That(waited, Is.LessThanOrEqualTo(TimeSpan.FromSeconds(70)), "the one-minute warning ends the wait");
            Assert.That(camera.CoolerWrites, Has.Count.EqualTo(CoolerResponseWatch.MaxRetries));
            Assert.That(Warnings(), Has.Count.EqualTo(1));
            Assert.That(camera.Exposures, Is.Zero);

            // Plugged back in: the sequencer runs the same capture again on Resume.
            RevivesOnTheNextWrite();
            onDelay = () => camera.SensorC = -10;
            await Capture();

            Assert.That(camera.Exposures, Is.EqualTo(1));
            Assert.That(Warnings(), Has.Count.EqualTo(1));
            Assert.That(await NotRespondingAsync(), Is.False, "it cools again");
        }

        [Test]
        public async Task Resume_with_a_cooler_that_is_still_dead_tries_it_again_before_it_refuses() {
            await SeenDropAsync();
            await Assert.ThrowsAsync<CoolerStoppedException>(() => Capture());

            await Assert.ThrowsAsync<CoolerStoppedException>(() => Capture());

            Assert.That(camera.CoolerWrites, Has.Count.EqualTo(2 * CoolerResponseWatch.MaxRetries));
            Assert.That(Warnings(), Has.Count.EqualTo(2), "one for the first try, one for the Resume that did not help");
            Assert.That(camera.Exposures, Is.Zero);
        }

        // A plan's Cool Camera on a camera with no 12 V: it fails after a minute and the warning pauses the run.
        private async Task CoolWithNo12VAsync(TimeSpan ramp) {
            await svc.SetCoolerAsync(false, null, CancellationToken.None);
            camera.PowerPct = 0;
            camera.SensorC = 20;
            camera.No12V = true;
            Assert.That(await svc.CoolCamera(-10, ramp, new Statuses([]), CancellationToken.None), Is.False);
            Assert.That(Warnings(), Has.Count.EqualTo(1));
            camera.CoolerWrites.Clear();
            waited = TimeSpan.Zero;
            camera.No12V = false; // plugged in: the cooler stays off until it is switched on again
            camera.Cooling = false;
        }

        [TestCase(0)]
        [TestCase(10)]
        public async Task Resume_after_the_12_V_is_plugged_in_waits_for_a_sensor_that_was_never_cold(int rampMinutes) {
            await CoolWithNo12VAsync(TimeSpan.FromMinutes(rampMinutes));
            RevivesOnTheNextWrite();
            onDelay = () => {
                Assert.That(camera.Exposures, Is.Zero, $"no exposure at {camera.SensorC} °C");
                camera.SensorC = Math.Max(camera.SensorC - 2, camera.SetCCDTemperature);
            };

            await Capture();

            Assert.That(Writes, Is.EqualTo("on"));
            Assert.That(camera.SetCCDTemperature, Is.EqualTo(-10), "the plan's set-point, not a step of its ramp");
            Assert.That(camera.SensorC, Is.EqualTo(-10));
            Assert.That(camera.Exposures, Is.EqualTo(1));
        }

        [Test]
        public async Task Resume_waits_for_the_sensor_when_the_cooler_came_back_by_itself() {
            await CoolWithNo12VAsync(TimeSpan.Zero);
            camera.Cooling = true;
            camera.PowerPct = 90;
            await PassAsync(TimeSpan.FromSeconds(2));
            onDelay = () => camera.SensorC -= 2;

            await Capture();

            Assert.That(camera.SensorC, Is.EqualTo(-10));
        }

        [Test]
        public async Task Resume_does_not_hold_up_a_night_too_warm_for_the_set_point() {
            await CoolWithNo12VAsync(TimeSpan.Zero);
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            onDelay = () => camera.SensorC = Math.Max(camera.SensorC - 2, 0); // it gets no colder than 0 °C

            await Capture();
            Assert.That(camera.Exposures, Is.EqualTo(1));
            Assert.That(waited, Is.LessThan(TimeSpan.FromMinutes(4)));

            waited = TimeSpan.Zero;
            await Capture();
            Assert.That(waited, Is.EqualTo(TimeSpan.Zero), "and only once");
            Assert.That(Warnings(), Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_dead_cooler_can_be_switched_off_while_Resume_tries_it_again_and_the_plan_goes_on() {
            // The clients offer Off for a cooler that reads off only while the rig says it does not respond.
            camera.No12V = true;
            await SeenDropAsync();
            var ex = await Assert.ThrowsAsync<CoolerStoppedException>(() => Capture());
            Assert.That(ex!.Message, Does.Contain("switch the cooler off first"));
            Assert.That(await NotRespondingAsync(), Is.True, "paused");

            var offered = false;
            onDelay = () => {
                offered = NotRespondingAsync().GetAwaiter().GetResult();
                svc.SetCoolerAsync(false, null, CancellationToken.None).GetAwaiter().GetResult();
            };
            await Capture();

            Assert.That(offered, Is.True, "Off is still offered while Ara tries again");
            Assert.That(camera.Exposures, Is.EqualTo(1));
            Assert.That(await NotRespondingAsync(), Is.False);
        }

        // ── in a plan, with the real strategy and the real flip trigger ──

        private readonly List<string> record = new();
        private bool flipped;
        private double minutesToFlip;
        private DateTimeOffset planStart;

        private DateTimeOffset Now => new(Interlocked.Read(ref nowTicks), TimeSpan.Zero);

        /// <summary>The flip works at once and notes the sensor's temperature.</summary>
        private sealed class NotedFlip(Action flip) : IMeridianFlipExecutor {
            public Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip, IProgress<ApplicationStatus> progress, CancellationToken token) {
                flip();
                return Task.FromResult(true);
            }
        }

        /// <summary>One 300 s light under the flip trigger, on a mount that tracks toward the meridian on the test's
        /// clock. "Stop before meridian" is 5 min.</summary>
        private (SequentialContainer Block, PauseGate Gate, TakeExposure Light) Plan(double latestFlipInMinutes) {
            record.Clear();
            flipped = false;
            minutesToFlip = latestFlipInMinutes;
            planStart = Now;
            var profile = new HeadlessProfileService();
            var flip = profile.ActiveProfile.MeridianFlipSettings;
            flip.AutoFlip = true;
            flip.UseSideOfPier = false;
            flip.MinutesAfterMeridian = 5;
            flip.MaxMinutesAfterMeridian = 5;
            flip.PauseTimeBeforeMeridian = 5;
            var target = new Coordinates(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(t => t.GetInfo()).Returns(() => new TelescopeInfo {
                Connected = true, TrackingEnabled = true, Coordinates = target,
                TimeToMeridianFlip = flipped ? 11 : (minutesToFlip - (Now - planStart).TotalMinutes) / 60,
            });
            mount.Setup(t => t.GetCurrentPosition()).Returns(target);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var block = new SequentialContainer();
            block.AttachNewParent(root);
            var light = new TakeExposure(svc, svc) { ExposureTime = 300 };
            block.Add(light);
            block.Add(new MeridianFlipTrigger(profile, mount.Object, new NotedFlip(() => {
                flipped = true;
                record.Add($"flip with {camera.Exposures} lights taken");
            })));
            return (block, gate, light);
        }

        private static readonly string[] FlipFirst = { "flip with 0 lights taken" };

        [Test]
        public async Task A_flip_that_becomes_due_while_a_light_waits_for_the_sensor_runs_before_the_light() {
            // The light fits before the flip when it is due, but not any more once the sensor is cold, 12 min later.
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            await SeenDropAsync(sensorC: 20);
            onDelay = () => camera.SensorC -= 0.2;
            var (block, _, light) = Plan(latestFlipInMinutes: 25);

            await block.Execute(new Statuses(statuses), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(15));

            Assert.That(record, Is.EqualTo(FlipFirst));
            Assert.That(camera.SensorC, Is.EqualTo(-9).Within(0.21), "and the light still waited for the cold sensor");
            Assert.That((camera.Exposures, light.ExposureCount), Is.EqualTo((1, 1)));
        }

        [Test]
        public async Task A_flip_that_becomes_due_while_the_run_waits_for_a_dead_cooler_runs_before_the_light() {
            await SeenDropAsync();
            var (block, gate, light) = Plan(latestFlipInMinutes: 60);
            var paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            gate.PauseEntered += (_, _) => paused.TrySetResult();

            var run = block.Execute(new Statuses(statuses), CancellationToken.None);
            await paused.Task.WaitAsync(TimeSpan.FromSeconds(15));
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(statuses[^1], Is.EqualTo(CameraService.CoolerStoppedText));
            Assert.That(record, Is.Empty);

            await PassAsync(TimeSpan.FromMinutes(50));
            camera.PowerPct = 90;
            camera.SensorC = -10; // plugged in, and cold by the time the user comes back
            gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(15));

            Assert.That(record, Is.EqualTo(FlipFirst));
            Assert.That((camera.Exposures, light.ExposureCount), Is.EqualTo((1, 1)));
        }

        [Test]
        public async Task A_light_in_a_plan_goes_on_after_two_minutes_at_full_power_on_a_night_too_warm() {
            // The wait is cut in slices of 30 s: the two minutes are counted across them.
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            await SeenDropAsync(sensorC: -5);
            var (block, _, light) = Plan(latestFlipInMinutes: 300);
            using var stop = new CancellationTokenSource();
            onDelay = () => {
                if (waited > TimeSpan.FromMinutes(5)) {
                    stop.Cancel(); // or a wait that forgets itself never ends
                }
            };

            await block.Execute(new Statuses(statuses), stop.Token).WaitAsync(TimeSpan.FromSeconds(15));

            Assert.That(waited, Is.EqualTo(TimeSpan.FromMinutes(2)));
            Assert.That((camera.Exposures, light.ExposureCount), Is.EqualTo((1, 1)));
        }

        private Task<bool> SliceAsync() => svc.WaitForColdSensor("LIGHT", CancellationToken.None, new Statuses(statuses));

        // 90 s of the 2 min at full power are used up.
        private async Task WaitThreeSlicesOnAWarmNightAsync() {
            camera.OnCoolerWrite = _ => camera.PowerPct = 100;
            await SeenDropAsync(sensorC: -5);
            for (var i = 0; i < 3; i++) {
                Assert.That(await SliceAsync(), Is.True);
            }
            Assert.That(waited, Is.EqualTo(TimeSpan.FromSeconds(90)));
            waited = TimeSpan.Zero;
        }

        [Test]
        public async Task A_new_drop_between_two_slices_starts_the_wait_from_the_beginning() {
            await WaitThreeSlicesOnAWarmNightAsync();
            camera.SensorC = -10;
            await PassAsync(TimeSpan.FromSeconds(2)); // cold: the first drop is over
            camera.OnCoolerWrite = null;
            await SeenDropAsync(sensorC: -5);
            await PassSecondsAsync(8);
            camera.PowerPct = 100;

            while (await SliceAsync()) { }

            Assert.That(waited, Is.EqualTo(TimeSpan.FromMinutes(2)));
        }

        [Test]
        public async Task A_wait_that_was_left_for_a_long_flip_starts_from_the_beginning() {
            await WaitThreeSlicesOnAWarmNightAsync();
            camera.SensorC = 0; // it warmed up meanwhile and cools now
            await PassAsync(TimeSpan.FromMinutes(5));
            onDelay = () => camera.SensorC -= 0.2;

            while (await SliceAsync()) { }

            Assert.That(camera.SensorC, Is.EqualTo(-9).Within(0.21));
        }

        [Test]
        public async Task A_capture_of_a_light_that_waits_in_its_plan_goes_back_to_the_plan_when_the_cooler_stopped() {
            await SeenDropAsync(sensorC: -5);

            await Assert.ThrowsAsync<SequenceItemNotReadyException>(() => svc.CaptureImage(
                new CaptureSequence { ExposureTime = 300, WaitsInPlan = true }, CancellationToken.None, new Statuses(statuses), "M42"));

            Assert.That(waited, Is.EqualTo(TimeSpan.Zero), "no second wait inside the light's own step");
            Assert.That(Writes, Is.EqualTo("on"), "the cooler is switched on again already");
            Assert.That(camera.Exposures, Is.Zero);
        }

        [Test]
        public async Task A_cooler_that_stops_during_a_warm_up_is_left_alone() {
            onDelay = () => { camera.Cooling = false; camera.PowerPct = 0; }; // the camera drops it by itself
            Assert.That(await svc.WarmCamera(TimeSpan.Zero, new Statuses([]), CancellationToken.None), Is.True);

            Assert.That(Writes, Is.EqualTo("on,off"), "the warm-up's set-point, then its cooler-off");
            Assert.That(Warnings(), Is.Empty, "nothing pauses the end of the night");
        }
    }
}
