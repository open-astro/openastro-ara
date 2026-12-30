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
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Focuser;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1545, ADR 0023: the live <see cref="FocuserService"/> over a fake device, as the Sequencer's steps and autofocus use
    /// it. What the focuser does not say (where it is, how warm it is) is never taken for a number.
    /// </summary>
    [TestFixture]
    public class FocuserRoleTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private static readonly int[] PositionsRead = [580, 560, 540];

        private static async Task<FocuserService> ConnectAsync(FakeFocuserDevice focuser) {
            var svc = new FocuserService { DeviceFactory = _ => focuser };
            await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto(
                "foc-1", "Bench focuser", DeviceType.Focuser, "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            await WaitForAsync(svc, dto => dto is { State: EquipmentConnectionState.Connected, Capabilities: not null });
            return svc;
        }

        private static async Task WaitForAsync(FocuserService svc, Func<FocuserDto?, bool> condition) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition(await svc.GetAsync(CancellationToken.None))) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out waiting for the focuser");
                await Task.Delay(5);
            }
        }

        /// <summary>An autofocus on the focuser: 9 pictures, 20 steps apart, with the best focus at 500.</summary>
        private static AutofocusSweepService Autofocus(FocuserService focuser, FakeFocuserDevice device, AutofocusRunTracker tracker, Func<int, Task>? onPicture = null) {
            var store = new InMemoryProfileStore();
            store.PutAutofocusSettings(store.GetAutofocusSettings() with { Steps = 4, StepSize = 20, StepSizeAuto = false, RestorePositionOnFailure = true });
            var pictures = 0;
            var frames = new Mock<IAnalysisFrameSource>();
            frames.Setup(f => f.CaptureForAnalysisAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns(async () => {
                    await (onPicture?.Invoke(++pictures) ?? Task.CompletedTask);
                    return new AnalysisFrame(new ushort[64 * 64], 64, 64, DateTimeOffset.UnixEpoch);
                });
            return new AutofocusSweepService(store, focuser, frames.Object, tracker: tracker,
                travelRange: _ => Task.FromResult<(int, int)?>((0, 1000)),
                metric: (_, _) => {
                    var off = (device.LastTarget - 500) / 20.0;
                    return new StarDetectionResult { AverageHFR = 1.5 + 0.3 * off * off, DetectedStars = 40 };
                });
        }

        [Test]
        public void A_focuser_that_is_not_connected_has_no_reading_even_after_the_daemon_stopped() {
            var svc = new FocuserService();
            Assert.That(svc.GetReading(), Is.EqualTo(default(FocuserReading)));
            svc.Dispose();
            Assert.That(svc.GetReading(), Is.EqualTo(default(FocuserReading)), "a plan may still ask while the daemon stops");
            Assert.That(svc.GetPosition(), Is.Null);
        }

        [Test]
        public async Task A_focuser_may_come_back_unless_nobody_connected_it_or_the_person_let_it_go() {
            using var never = new FocuserService();
            Assert.That(never.MayComeBack, Is.False);

            using var device = new FakeFocuserDevice();
            using var focuser = await ConnectAsync(device);
            Assert.That(focuser.MayComeBack, Is.True);
            await focuser.DisconnectAsync(null, CancellationToken.None);
            await WaitForAsync(focuser, dto => dto is null or { State: EquipmentConnectionState.Disconnected });
            Assert.That(focuser.MayComeBack, Is.False);

            using var lost = new FocuserService { DeviceFactory = _ => throw new InvalidOperationException("not there") };
            await lost.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto(
                "foc-1", "Bench focuser", DeviceType.Focuser, "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            await WaitForAsync(lost, dto => dto is { State: EquipmentConnectionState.Error });
            Assert.That(lost.MayComeBack, Is.True);
        }

        [Test]
        public async Task A_move_of_a_focuser_that_is_not_connected_is_refused() {
            using var svc = new FocuserService();
            foreach (var move in new Func<Task>[] {
                () => svc.MoveToAsync(1234, CancellationToken.None),
                () => svc.MoveByAsync(50, CancellationToken.None),
                () => svc.MoveAndReadAsync(1234, CancellationToken.None),
                () => new MoveFocuserByTemperature(svc) { Slope = 3 }.Execute(NoProgress, CancellationToken.None),
            }) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => move());
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected));
            }
        }

        [Test]
        public async Task The_reading_is_what_the_device_says_and_nothing_made_up() {
            using var device = new FakeFocuserDevice();
            using var focuser = await ConnectAsync(device);
            Assert.That(focuser.GetReading(), Is.EqualTo(new FocuserReading(true, 8)));
            Assert.That(focuser.GetPosition(), Is.EqualTo(device.Position));

            using var silent = new FakeFocuserDevice { ReadFails = true, SensorC = null };
            using var unread = await ConnectAsync(silent);
            Assert.That(unread.GetReading(), Is.EqualTo(new FocuserReading(true, null)));
            Assert.That(unread.GetPosition(), Is.Null);
        }

        [Test]
        public async Task A_sequencer_built_without_a_focuser_refuses_its_steps() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            Assert.That(factory.GetItem<MoveFocuserAbsolute>(), Is.Not.Null);
            Assert.That(factory.GetItem<MoveFocuserRelative>(), Is.Not.Null);
            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(
                () => factory.GetItem<MoveFocuserAbsolute>()!.Execute(NoProgress, CancellationToken.None));
            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported));
        }

        // Taken for 0, the sweep ran from the end of the travel and put the focuser "back" there.
        [Test]
        public async Task An_autofocus_that_cannot_tell_where_the_focuser_is_does_not_start() {
            var moves = new ConcurrentQueue<int>();
            using var device = new FakeFocuserDevice { ReadFails = true, OnMove = moves.Enqueue };
            using var focuser = await ConnectAsync(device);
            var tracker = new AutofocusRunTracker();
            using var autofocus = Autofocus(focuser, device, tracker);

            Assert.That(await autofocus.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.False);

            Assert.That(moves, Is.Empty);
            Assert.That(tracker.Snapshot().Reason, Is.EqualTo("the focuser does not say where it is"));
            Assert.That(tracker.Snapshot().StartPosition, Is.Null, "the record shows no start position that nobody read");
            Assert.That(autofocus.CurrentFocus, Is.Null);
        }

        [Test]
        public async Task An_autofocus_whose_focuser_stops_saying_where_it_is_fails_and_puts_it_back() {
            var moves = new ConcurrentQueue<int>();
            using var device = new FakeFocuserDevice { MoveLands = true, OnMove = moves.Enqueue };
            using var focuser = await ConnectAsync(device);
            var tracker = new AutofocusRunTracker();
            using var autofocus = Autofocus(focuser, device, tracker, onPicture: async n => {
                if (n == 3) {
                    device.ReadFails = true;
                    await focuser.HaltAsync(null, CancellationToken.None); // asks for a refresh, which finds out too
                    await WaitForAsync(focuser, dto => dto?.Runtime.Position is null);
                }
            });

            Assert.That(await autofocus.RunAutofocusAsync(NoProgress, CancellationToken.None), Is.False);

            var record = tracker.Snapshot();
            Assert.That(record.Probes.Select(p => p.Position), Is.EqualTo(PositionsRead), "no picture is filed under a made-up position");
            Assert.That(record.Reason, Is.EqualTo("The focuser moved, but it does not say where it is."));
            Assert.That(moves.Last(), Is.EqualTo(500), "back at the start, with both moves of the landing made");
        }

        // Taken for a number, "no temperature" sent the focuser to 0.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_move_by_temperature_without_a_temperature_is_refused(bool absolute) {
            var moves = new ConcurrentQueue<int>();
            using var device = new FakeFocuserDevice { SensorC = null, OnMove = moves.Enqueue };
            using var focuser = await ConnectAsync(device);
            var step = new MoveFocuserByTemperature(focuser) { Slope = 3, Intercept = 400, Absolute = absolute };

            var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => step.Execute(NoProgress, CancellationToken.None));

            Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotKnown));
            Assert.That(ex.Message, Is.EqualTo("The focuser was not moved: it reports no temperature."));
            Assert.That(moves, Is.Empty);
        }

        [TestCase(true, 424)]
        [TestCase(false, 524)]
        public async Task A_move_by_temperature_goes_where_the_slope_says(bool absolute, int target) {
            using var device = new FakeFocuserDevice { MoveLands = true };
            using var focuser = await ConnectAsync(device);
            var step = new MoveFocuserByTemperature(focuser) { Slope = 3, Intercept = 400, Absolute = absolute };

            await step.Execute(NoProgress, CancellationToken.None);

            Assert.That(device.LastTarget, Is.EqualTo(target));
        }

        // The move itself was confirmed; only autofocus needs to know where it ended.
        [Test]
        public async Task A_plan_goes_on_when_the_focuser_moved_but_does_not_say_where_it_is() {
            using var device = new FakeFocuserDevice { ReadFails = true };
            using var focuser = await ConnectAsync(device);

            await new MoveFocuserAbsolute(focuser) { Position = 700 }.Execute(NoProgress, CancellationToken.None);

            Assert.That(device.LastTarget, Is.EqualTo(700));
        }
    }
}