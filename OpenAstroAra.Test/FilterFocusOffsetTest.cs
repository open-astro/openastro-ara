#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1667 — a filter change moves the focuser by offset(new) − offset(old), once, on every path.</summary>
    [TestFixture]
    [Category("IO")]
    public class FilterFocusOffsetTest {
        private static readonly int[] PlusSixty = [60];
        private static readonly int[] MinusOneTwenty = [-120];
        private InMemoryProfileStore _store = null!;
        private Mock<IFocuserRole> _focuser = null!;
        private ConcurrentQueue<int> _moves = null!;
        private CapturingLog _log = null!;
        private string _dir = null!;

        private sealed class CapturingLog : ILogger<FilterFocusOffset> {
            public readonly ConcurrentQueue<string> Warnings = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                if (logLevel == LogLevel.Warning) {
                    Warnings.Enqueue(formatter(state, exception));
                }
            }
        }

        [SetUp]
        public void SetUp() {
            _store = new InMemoryProfileStore();
            _store.PutFilterWheelPolicy(new FilterWheelPolicyDto(UseFilterWheelOffsets: true));
            _store.PutFilterWheelLabels(new FilterWheelLabelsDto(["L", "R", "Ha", "", "", "", ""]));
            _moves = new ConcurrentQueue<int>();
            _focuser = new Mock<IFocuserRole>();
            _focuser.Setup(f => f.GetReading()).Returns(new FocuserReading(true, null));
            _focuser.Setup(f => f.MoveByAsync(It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Callback<int, CancellationToken>((d, _) => _moves.Enqueue(d))
                .Returns(Task.CompletedTask);
            _log = new CapturingLog();
            _dir = Directory.CreateTempSubdirectory("focus-offset-").FullName;
        }

        [TearDown]
        public void TearDown() {
            try { Directory.Delete(_dir, recursive: true); } catch (IOException) { }
        }

        private FilterFocusOffset Offsets(Func<IFocuserRole?>? focuser = null) =>
            new(focuser ?? (() => _focuser.Object), _store, _log);

        private void OffsetsOff() => _store.PutFilterWheelPolicy(new FilterWheelPolicyDto(UseFilterWheelOffsets: false));

        private static async Task WaitForAsync(Func<bool> condition, string failure) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (DateTime.UtcNow < deadline) {
                if (condition()) {
                    return;
                }
                await Task.Delay(20);
            }
            Assert.Fail(failure);
        }

        // ── Alpaca wheel ─────────────────────────────────────────────────────────────────

        private sealed class Wheel : IAsyncDisposable {
            public readonly ScriptedAlpacaDevice Box;
            public volatile string Position;
            public readonly FilterWheelService Service;

            public Wheel(string position, string offsets, FilterFocusOffset? focus) {
                Position = position;
                Box = ScriptedAlpacaDevice.Start(path =>
                    path.EndsWith("/connected", StringComparison.Ordinal) ? "true"
                    : path.EndsWith("/position", StringComparison.Ordinal) ? Position
                    : path.EndsWith("/names", StringComparison.Ordinal) ? "[\"L\",\"R\",\"Ha\"]"
                    : path.EndsWith("/focusoffsets", StringComparison.Ordinal) ? offsets
                    : null);
                Service = new FilterWheelService(focusOffset: focus) { RefreshPeriod = TimeSpan.FromMilliseconds(50) };
            }

            public DiscoveredDeviceDto Device => new(UniqueId: "efw", Name: "EFW", Type: DeviceType.FilterWheel,
                HostName: Box.BaseUri.Host, IpAddress: Box.BaseUri.Host, IpPort: Box.BaseUri.Port, AlpacaDeviceNumber: 0, UseHttps: false);

            public async ValueTask DisposeAsync() {
                Service.Dispose();
                await Box.DisposeAsync();
            }
        }

        private static async Task ConnectedAsync(Wheel wheel) {
            await wheel.Service.ConnectAsync(new ConnectRequestDto(wheel.Device), null, CancellationToken.None);
            await WaitForAsync(() => wheel.Service.GetAsync(CancellationToken.None).Result?.Runtime.CurrentSlot == int.Parse(wheel.Position, System.Globalization.CultureInfo.InvariantCulture)
                && wheel.Service.GetAsync(CancellationToken.None).Result?.Slots.Count > 0, "the wheel never reported");
        }

        [Test]
        public async Task A_REST_change_on_an_Alpaca_wheel_moves_the_focuser_once_after_it_lands() {
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets());
            await ConnectedAsync(wheel);

            await wheel.Service.ChangeFilterAsync(new FilterChangeRequestDto(2), null, CancellationToken.None);
            wheel.Position = "-1";
            await Task.Delay(300);
            Assert.That(_moves, Is.Empty, "the wheel has not landed");
            wheel.Position = "2";
            await WaitForAsync(() => !_moves.IsEmpty, "no focuser move");
            await Task.Delay(300);

            Assert.That(_moves, Is.EqualTo(MinusOneTwenty));
        }

        // #2500 — the next change moves by the offset that this one left out.
        [Test]
        public async Task A_wheel_that_lands_after_an_Emergency_Stop_moves_no_focuser() {
            var stops = 0L;
            await using var wheel = new Wheel("0", "[100,40,-20]", new FilterFocusOffset(() => _focuser.Object, _store, _log, () => Volatile.Read(ref stops)));
            await ConnectedAsync(wheel);
            await wheel.Service.ChangeFilterAsync(new FilterChangeRequestDto(1), null, CancellationToken.None);
            wheel.Position = "-1";
            await Task.Delay(300);

            Volatile.Write(ref stops, 1);
            wheel.Position = "1";
            await Task.Delay(600);
            Assert.That(_moves, Is.Empty);

            await wheel.Service.ChangeFilterAsync(new FilterChangeRequestDto(2), null, CancellationToken.None);
            wheel.Position = "2";
            await WaitForAsync(() => !_moves.IsEmpty, "no focuser move");
            Assert.That(_moves, Is.EqualTo(MinusOneTwenty));
        }

        [Test]
        public async Task A_sequencer_change_on_an_Alpaca_wheel_moves_the_focuser_once_before_returning() {
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets());
            await ConnectedAsync(wheel);

            var change = wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);
            wheel.Position = "2";
            await change;

            Assert.That(_moves, Is.EqualTo(MinusOneTwenty));
            Assert.That(wheel.Service.GetReading().Filter?.Position, Is.EqualTo(2), "what autofocus records its result against");
        }

        [Test]
        public async Task With_offsets_off_an_Alpaca_wheel_never_moves_the_focuser() {
            OffsetsOff();
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets());
            await ConnectedAsync(wheel);

            await wheel.Service.ChangeFilterAsync(new FilterChangeRequestDto(2), null, CancellationToken.None);
            wheel.Position = "2";
            await Task.Delay(300);

            var change = wheel.Service.ChangeFilter(new FilterInfo("R", 0, 1), token: CancellationToken.None);
            wheel.Position = "1";
            await change.WaitAsync(TimeSpan.FromSeconds(5));
            await Task.Delay(300);

            Assert.That(_moves, Is.Empty);
        }

        [Test]
        public async Task A_change_made_with_offsets_off_is_the_baseline_when_offsets_are_turned_on() {
            OffsetsOff();
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets());
            await ConnectedAsync(wheel);
            await wheel.Service.ChangeFilterAsync(new FilterChangeRequestDto(2), null, CancellationToken.None);
            wheel.Position = "2";
            await Task.Delay(300);
            Assert.That(_moves, Is.Empty);

            _store.PutFilterWheelPolicy(new FilterWheelPolicyDto(UseFilterWheelOffsets: true));
            await wheel.Service.ChangeFilterAsync(new FilterChangeRequestDto(1), null, CancellationToken.None);
            wheel.Position = "1";
            await WaitForAsync(() => !_moves.IsEmpty, "no focuser move");

            Assert.That(_moves, Is.EqualTo(PlusSixty), "R minus Ha, not R minus the L it left before offsets were on");
        }

        /// <summary>#2450 — a plan tries the change again after the wheel was lost during it. The wheel can stand on the new filter by
        /// then, but the focuser still stands for the old one.</summary>
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_change_that_is_tried_again_after_a_loss_moves_the_focuser_and_a_disconnect_by_the_person_forgets_the_old_filter(bool lost) {
            var names = new[] { "L", "R" };
            short slot = 0;
            FakeFilterWheelDevice Plugged() => new() { PositionScript = () => slot, FocusOffsets = [100, 40] };
            using var first = Plugged();
            using var second = Plugged();
            var next = first;
            using var wheel = new FilterWheelService(focusOffset: Offsets()) { DeviceFactory = _ => next };
            var device = new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false));
            await wheel.ConnectAsync(device, null, CancellationToken.None);
            await WaitForAsync(() => wheel.GetInstalledFilter() == names[0], "no filter");
            first.OnSetPosition = to => {
                slot = to; // it still turns, and then its cable is out
                first.Answers = false;
                first.ReadFails = true;
                throw new InvalidOperationException("gone");
            };
            await Assert.ThatAsync(() => wheel.ChangeFilter(new FilterInfo(names[1], 0, 1)), Throws.InstanceOf<OpenAstroAra.Core.Model.SequenceEntityFailedException>());
            Assert.That(wheel.GetReading().MayComeBack, Is.True, "precondition: lost");

            if (!lost) {
                await wheel.DisconnectAsync(null, CancellationToken.None);
            }
            next = second;
            await wheel.ConnectAsync(device, null, CancellationToken.None);
            await WaitForAsync(() => wheel.GetInstalledFilter() == names[1], "no filter after the loss");
            await wheel.ChangeFilter(new FilterInfo(names[1], 0, 1));

            Assert.That(_moves, Is.EqualTo(lost ? [-60] : Array.Empty<int>()));
        }

        /// <summary>#2450 — the wheel had confirmed R. It lost its power, came back on L, and an autofocus ran through L.</summary>
        [Test]
        public async Task A_wheel_that_came_back_on_another_filter_after_a_confirmed_change_starts_from_that_filter() {
            var names = new[] { "L", "R" };
            short slot = 0;
            FakeFilterWheelDevice Plugged() => new() { PositionScript = () => slot, OnSetPosition = p => slot = p, FocusOffsets = [100, 40] };
            using var first = Plugged();
            using var second = Plugged();
            var next = first;
            using var wheel = new FilterWheelService(focusOffset: Offsets()) { DeviceFactory = _ => next, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            var device = new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false);
            await wheel.ConnectAsync(new ConnectRequestDto(device), null, CancellationToken.None);
            await WaitForAsync(() => wheel.GetInstalledFilter() == names[0], "no filter");
            await wheel.ChangeFilter(new FilterInfo(names[1], 0, 1));
            first.Answers = false;
            await WaitForAsync(() => !wheel.GetReading().Connected, "not lost");
            slot = 0;
            next = second;
            wheel.TryRecover(device);
            await WaitForAsync(() => wheel.GetInstalledFilter() == names[0], "not back");
            _moves.Clear();

            await wheel.ChangeFilter(new FilterInfo(names[0], 0, 0));

            Assert.That(_moves, Is.Empty);
        }

        [Test]
        public async Task A_wheel_whose_previous_position_is_unknown_makes_no_move() {
            await using var wheel = new Wheel("-1", "[100,40,-20]", Offsets());
            await wheel.Service.ConnectAsync(new ConnectRequestDto(wheel.Device), null, CancellationToken.None);
            await WaitForAsync(() => wheel.Service.GetAsync(CancellationToken.None).Result?.Slots.Count > 0, "no slots");

            var change = wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);
            wheel.Position = "2";
            await change;

            Assert.That(_moves, Is.Empty);
        }

        /// <summary>#2450 — the wheel turns when the change begins, and then rests on L: that is the filter before. After a loss during a
        /// change to R (<paramref name="owed"/>) the focuser still stands for L, wherever the wheel rests.</summary>
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_wheel_that_turns_at_the_start_of_a_change_moves_the_focuser_from_the_filter_that_it_left(bool owed) {
            short slot = owed ? (short)0 : (short)-1;
            FakeFilterWheelDevice Plugged() => new() { PositionScript = () => slot, OnSetPosition = p => slot = p, FocusOffsets = [100, 40] };
            using var first = Plugged();
            using var second = Plugged();
            var next = first;
            using var wheel = new FilterWheelService(focusOffset: Offsets()) { DeviceFactory = _ => next, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            var device = new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false));
            async Task Connected() {
                await wheel.ConnectAsync(device, null, CancellationToken.None);
                await WaitForAsync(() => wheel.GetReading().Connected && wheel.GetAsync(CancellationToken.None).Result?.Slots.Count > 0, "no slots");
            }
            await Connected();
            if (owed) {
                await WaitForAsync(() => wheel.GetInstalledFilter() == "L", "no filter");
                first.OnSetPosition = _ => {
                    (slot, first.Answers, first.ReadFails) = (-1, false, true);
                    throw new InvalidOperationException("gone");
                };
                await Assert.ThatAsync(() => wheel.ChangeFilter(new FilterInfo("R", 0, 1)), Throws.InstanceOf<OpenAstroAra.Core.Model.SequenceEntityFailedException>());
                next = second;
                await Connected();
            }

            var change = wheel.ChangeFilter(new FilterInfo("R", 0, 1));
            slot = owed ? (short)1 : (short)0;
            await change.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(_moves, Is.EqualTo(new[] { -60 }));
            Assert.That(_log.Warnings, Is.Empty);
        }

        [Test]
        public async Task A_position_that_comes_while_a_change_waits_for_the_list_of_filters_is_the_filter_before() {
            short slot = -1;
            using var device = new FakeFilterWheelDevice { PositionScript = () => slot, OnSetPosition = p => slot = p, FocusOffsets = [100, 40], NamesFail = true };
            using var wheel = new FilterWheelService(focusOffset: Offsets()) { DeviceFactory = _ => device, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            await wheel.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            await WaitForAsync(() => wheel.GetReading().Connected, "no wheel");

            var change = wheel.ChangeFilter(new FilterInfo("R", 0, 1));
            slot = 0;
            await WaitForAsync(() => wheel.GetAsync(CancellationToken.None).Result?.Runtime.CurrentSlot == 0, "no position");
            device.NamesFail = false;
            await change.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(_moves, Is.EqualTo(new[] { -60 }));
        }

        [TestCase(true, 1)]
        [TestCase(false, 0)]
        public async Task An_offset_that_is_not_applied_because_the_filter_before_is_not_known_is_a_warning(bool on, int warnings) {
            if (!on) {
                OffsetsOff();
            }

            await Offsets().MoveAsync(null, new FilterInfo("Ha", -20, 2), CancellationToken.None);

            Assert.That(_log.Warnings.Count, Is.EqualTo(warnings));
        }

        [Test]
        public async Task Two_filters_with_the_same_offset_make_no_move() {
            await using var wheel = new Wheel("0", "[100,100,100]", Offsets());
            await ConnectedAsync(wheel);

            var change = wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);
            wheel.Position = "2";
            await change;

            Assert.That(_moves, Is.Empty);
        }

        [Test]
        public async Task A_retry_after_an_unconfirmed_change_still_moves_from_the_filter_the_focuser_was_on() {
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets());
            await ConnectedAsync(wheel);
            wheel.Service.FilterChangeSettleMaxPolls = 1; // the first change ends unconfirmed

            await wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None)
                .ContinueWith(t => Assert.That(t.IsFaulted, Is.True), TaskScheduler.Default);
            wheel.Position = "2"; // it did land after all
            wheel.Service.FilterChangeSettleMaxPolls = 150;
            await wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);

            Assert.That(_moves, Is.EqualTo(MinusOneTwenty));
        }

        [Test]
        public async Task A_missing_focuser_leaves_the_change_successful_and_warns() {
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets(() => null));
            await ConnectedAsync(wheel);

            var change = wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);
            wheel.Position = "2";
            await change;

            Assert.That(wheel.Service.GetReading().Filter?.Position, Is.EqualTo(2));
            Assert.That(_log.Warnings, Has.Exactly(1).Items);
        }

        [Test]
        public async Task A_failed_focuser_move_leaves_the_change_successful_and_warns() {
            _focuser.Setup(f => f.MoveByAsync(It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("focuser stalled"));
            await using var wheel = new Wheel("0", "[100,40,-20]", Offsets());
            await ConnectedAsync(wheel);

            var change = wheel.Service.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);
            wheel.Position = "2";
            await change;

            Assert.That(_log.Warnings.Single(), Does.Contain("focuser").IgnoreCase);
        }

        // ── Manual wheel ─────────────────────────────────────────────────────────────────

        private static async Task<ManualFilterWheelService> OnFilterAsync(ManualFilterWheelService wheel, int position) {
            await wheel.ConnectAsync(new ConnectRequestDto(ManualFilterWheelService.Descriptor), null, CancellationToken.None);
            await wheel.ReportInstalledAsync(position, CancellationToken.None);
            return wheel;
        }

        private static void ProfileOffsets(HeadlessProfileService profile) {
            var filters = profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters;
            filters.Clear();
            filters.Add(new FilterInfo("L", 100, 0));
            filters.Add(new FilterInfo("R", 40, 1));
            filters.Add(new FilterInfo("Ha", -20, 2));
        }

        private ManualFilterWheelService ManualWithOffsets() {
            var profile = new HeadlessProfileService();
            ProfileOffsets(profile);
            return new ManualFilterWheelService(profileStore: _store, profileService: profile, focusOffset: Offsets(), profileDir: _dir);
        }

        [Test]
        public async Task A_REST_change_on_a_manual_wheel_moves_the_focuser_once_when_the_swap_is_confirmed() {
            using var wheel = ManualWithOffsets();
            await OnFilterAsync(wheel, 0);
            _moves.Clear();

            await wheel.ChangeFilterAsync(new FilterChangeRequestDto(2), null, CancellationToken.None);
            Assert.That(_moves, Is.Empty, "not until the user confirms");
            await wheel.ReportInstalledAsync(2, CancellationToken.None);

            Assert.That(_moves, Is.EqualTo(MinusOneTwenty));
        }

        [Test]
        public async Task A_sequencer_change_on_a_manual_wheel_moves_the_focuser_once_before_the_run_continues() {
            using var wheel = ManualWithOffsets();
            await OnFilterAsync(wheel, 0);
            _moves.Clear();
            var moveGate = new TaskCompletionSource();
            _focuser.Setup(f => f.MoveByAsync(It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns<int, CancellationToken>(async (d, _) => {
                    _moves.Enqueue(d);
                    await moveGate.Task;
                });

            var change = wheel.ChangeFilter(new FilterInfo("Ha", 0, 2), token: CancellationToken.None);
            var report = wheel.ReportInstalledAsync(2, CancellationToken.None);
            await WaitForAsync(() => !_moves.IsEmpty, "no focuser move");
            await Task.Delay(100);
            Assert.That(change.IsCompleted, Is.False, "the sequence must wait for the focuser");
            moveGate.SetResult();
            await report;
            await change;

            Assert.That(_moves, Is.EqualTo(MinusOneTwenty));
        }

        [Test]
        public async Task With_offsets_off_a_manual_wheel_never_moves_the_focuser() {
            OffsetsOff();
            using var wheel = ManualWithOffsets();
            await OnFilterAsync(wheel, 0);
            await wheel.ReportInstalledAsync(2, CancellationToken.None);

            Assert.That(_moves, Is.Empty);
        }

        [Test]
        public async Task A_manual_wheel_with_no_known_filter_makes_no_move_on_its_first_confirm() {
            using var wheel = ManualWithOffsets();
            await OnFilterAsync(wheel, 2);

            Assert.That(_moves, Is.Empty);
        }
    }
}
