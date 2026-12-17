#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using OpenAstroAra.Test.PolarAlign;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1901 — after a boot the daemon waits for a remembered device that does not answer yet: the real mount and
    /// rotator services over fake devices, and the real reconnector, on a clock the test moves. Rig, 2026-12-17: the
    /// mount joins the rig's Wi-Fi up to two minutes after a restart, when the one try had failed long ago.</summary>
    [TestFixture]
    public class EquipmentBootWaitTest {

        private static readonly DiscoveredDeviceDto Mount = Device(DeviceType.Telescope, "mount-1");
        private static readonly DiscoveredDeviceDto OtherMount = Device(DeviceType.Telescope, "mount-2");
        private static readonly DiscoveredDeviceDto Rotator = Device(DeviceType.Rotator, "rotator-1");

        private static DiscoveredDeviceDto Device(DeviceType type, string id) => new(id, $"Bench {id}", type,
            HostName: "localhost", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        // Served by another computer: where it is now is looked up before each try.
        private static DiscoveredDeviceDto Elsewhere(DiscoveredDeviceDto device, string address = "192.0.2.10") =>
            device with { HostName = "", IpAddress = address };

        private static async Task UntilAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(2);
            }
        }

        private sealed class FailureLog : ILogger<TelescopeService> {
            private readonly List<(LogLevel Level, Exception? Exception, string Text)> _lines = new();
            public List<(LogLevel Level, Exception? Exception, string Text)> Lines { get { lock (_lines) { return _lines.ToList(); } } }
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                lock (_lines) { _lines.Add((logLevel, exception, formatter(state, exception))); }
            }
        }

        private sealed class Rig : IDisposable {
            private readonly ServiceProvider _services;
            private int _mountTries;
            private FakeTelescopeDevice? _device;

            public readonly ManualMountClock Clock = new();
            public readonly List<DiscoveredDeviceDto> Remembered = [Mount, Rotator];
            public readonly HostGoingDown Host = new();
            public readonly FailureLog Log = new();
            public readonly List<string> Moves = new();
            public readonly TelescopeService Telescope;
            public readonly RotatorService RotatorService;
            public readonly EquipmentAutoConnectService Auto;
            public EquipmentConnectionDto Toggles = new(Camera: true, Mount: true, Focuser: true, FilterWheel: true, Rotator: true,
                Guider: false, FlatPanel: true, Dome: true, Weather: true, SafetyMonitor: true);
            public volatile bool MountAnswers;
            public volatile int MountAnswersFromTry = int.MaxValue;
            public ManualResetEventSlim? HoldMount; // a bridge's search: the try stays under way
            public Task Lookup = Task.CompletedTask; // of a device that another computer serves
            private readonly List<string> _told = new();
            public List<string> MountStatesTold { get { lock (_told) { return _told.ToList(); } } }

            public int MountTries => Volatile.Read(ref _mountTries);
            public IEquipmentReconnector Reconnector => _services.GetRequiredService<IEquipmentReconnector>();
            public FakeTelescopeDevice MountDevice => _device!;
            public EquipmentConnectionState RotatorState => RotatorService.GetAsync(CancellationToken.None).Result!.State;
            public TelescopeDto MountCard => Telescope.GetAsync(CancellationToken.None).Result!;

            public Rig(EndNightService? endNight = null) {
                var ws = new Mock<IWsBroadcaster>();
                ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                    .Callback<WsEvent, JsonElement, CancellationToken>((e, told, _) => {
                        if (e.Token == WsEventCatalog.EquipmentStateChanged.Token && !told.TryGetProperty("details_ready", out var _)) {
                            lock (_told) { _told.Add(told.GetProperty("state").GetString()!); }
                        }
                    }).Returns(Task.CompletedTask);
                Telescope = new TelescopeService(Log, events: new EquipmentEventPublisher(ws.Object)) {
                    DeviceFactory = _ => _device = new FakeTelescopeDevice {
                        TrackingOn = false,
                        OnTrackingWrite = _ => Moves.Add("tracking"),
                        OnCommand = () => Moves.Add("command"),
                        Trace = step => {
                            if (step != "connect") {
                                return;
                            }
                            var thisTry = Interlocked.Increment(ref _mountTries);
                            HoldMount?.Wait(TimeSpan.FromSeconds(30));
                            if (!MountAnswers && thisTry < MountAnswersFromTry) {
                                throw new InvalidOperationException("No mount found on the local network");
                            }
                        },
                    },
                };
                RotatorService = new RotatorService { DeviceFactory = _ => new FakeRotatorDevice() };
                var profile = new Mock<IProfileStore>();
                profile.Setup(p => p.GetEquipmentConnection()).Returns(() => Toggles);
                var store = new Mock<IEquipmentSelectionStore>();
                store.Setup(s => s.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => Remembered.ToList());
                var alpaca = new Mock<IAlpacaManagementClient>();
                alpaca.Setup(a => a.GetConfiguredDevicesAsync(It.IsAny<string>(), It.IsAny<int>(), It.IsAny<CancellationToken>())).Returns(async () => {
                    await Lookup;
                    return new Dictionary<string, AlpacaConfiguredDevice>();
                });
                var services = new ServiceCollection()
                    .AddSingleton(profile.Object).AddSingleton(store.Object).AddSingleton(Host)
                    .AddSingleton<ITelescopeService>(Telescope).AddSingleton<IRotatorService>(RotatorService)
                    .AddSingleton<IEquipmentReconnector>(sp => new EquipmentReconnector(sp, store.Object, NullLogger<EquipmentReconnector>.Instance,
                        alpaca.Object, host => host is "localhost" or "127.0.0.1"));
                if (endNight is not null) {
                    services.AddSingleton(new RigOccupancy().RegisterEndNight(() => endNight));
                }
                _services = services.BuildServiceProvider();
                Auto = new EquipmentAutoConnectService(_services, NullLogger<EquipmentAutoConnectService>.Instance, Clock);
            }

            /// <summary>The daemon is up and the first tries are over (but one that is held).</summary>
            public async Task BootAsync() {
                await Auto.StartAsync(CancellationToken.None);
                await UntilAsync(() => Clock.PendingTimers == 1, "the start-up delay");
                Clock.Advance(EquipmentAutoConnectService.StartupDelay);
                await SettledAsync();
            }

            // Every wait that is still on has set its timer, and no try is under way but a held one.
            private Task SettledAsync() => UntilAsync(() => Auto.ExecuteTask!.IsCompleted
                || (Clock.PendingTimers >= 1 && Clock.PendingTimers >= Waits
                    && (HoldMount is { IsSet: false } || ((IBootConnect)Mounts).BootWaitState != EquipmentConnectionState.Connecting)
                    && ((IBootConnect)Rotators).BootWaitState != EquipmentConnectionState.Connecting), "the tries to settle");

            private IBootConnect Mounts => ((IBootConnectSource)Telescope).BootConnectFor(Mount)!;
            private IBootConnect Rotators => ((IBootConnectSource)RotatorService).BootConnectFor(Rotator)!;
            private int Waits => (Mounts.BootWaitState is null ? 0 : 1) + (Rotators.BootWaitState is null ? 0 : 1);

            public async Task PassAsync(int seconds) {
                for (var i = 0; i < seconds && !Auto.ExecuteTask!.IsCompleted; i++) {
                    Clock.Advance(TimeSpan.FromSeconds(1));
                    await SettledAsync();
                }
            }

            public async Task WaitIsOverAsync() {
                await PassAsync(2);
                await Auto.ExecuteTask!.WaitAsync(TimeSpan.FromSeconds(10));
            }

            public void Dispose() {
                HoldMount?.Set();
                Auto.Dispose();
                Telescope.Dispose();
                RotatorService.Dispose();
                Host.Dispose();
                _services.Dispose();
            }
        }

        [Test]
        public async Task A_mount_that_joins_the_Wi_Fi_late_is_connected_without_a_press_and_not_moved() {
            using var rig = new Rig();
            await rig.BootAsync();
            Assert.Multiple(() => {
                Assert.That(rig.MountTries, Is.EqualTo(1));
                Assert.That(rig.MountCard.State, Is.EqualTo(EquipmentConnectionState.Error));
                Assert.That(rig.MountCard.WaitingForDevice, Is.True, "the app says that Ara waits for the mount");
                Assert.That(rig.RotatorState, Is.EqualTo(EquipmentConnectionState.Connected));
            });

            await rig.PassAsync(30);
            Assert.That(rig.MountTries, Is.GreaterThan(1).And.LessThanOrEqualTo(4), "10 s between two tries");
            Assert.That(rig.MountCard.WaitingForDevice, Is.True);

            rig.MountAnswers = true;
            await rig.PassAsync(12);
            Assert.That(rig.MountCard.State, Is.EqualTo(EquipmentConnectionState.Connected));
            Assert.That(rig.MountCard.WaitingForDevice, Is.False);
            await rig.WaitIsOverAsync();
            Assert.Multiple(() => {
                Assert.That(rig.Moves, Is.Empty, "no unpark, park, home, GoTo or tracking");
                Assert.That(rig.MountDevice.Slews + rig.MountDevice.Homes + rig.MountDevice.Parks + rig.MountDevice.MoveAxisStarts, Is.Zero);
                Assert.That(rig.Log.Lines.Count(l => l.Exception is not null), Is.EqualTo(1), "one full failure, then a line a try");
                // The fake mount cannot list its tracking rates, and a read after the connect may say so.
                Assert.That(rig.Log.Lines.Where(l => l.Level >= LogLevel.Warning && !l.Text.Contains("TrackingRates", StringComparison.Ordinal)).Select(l => l.Text),
                    Has.Exactly(1).Items);
            });
        }

        [Test]
        public async Task A_long_search_holds_up_no_other_device_and_gets_no_second_try_beside_it() {
            using var search = new ManualResetEventSlim();
            using var rig = new Rig { HoldMount = search };
            await rig.BootAsync();
            Assert.That(rig.RotatorState, Is.EqualTo(EquipmentConnectionState.Connected));
            Assert.That(rig.MountCard.WaitingForDevice, Is.False, "the first try is an ordinary connect");

            await rig.PassAsync(50);
            Assert.That(rig.MountTries, Is.EqualTo(1));

            search.Set();
            await UntilAsync(() => rig.MountCard.State == EquipmentConnectionState.Error, "the search to fail");
            await rig.PassAsync(10);
            Assert.That(rig.MountTries, Is.EqualTo(1), "the pause starts when the try ended");
            await rig.PassAsync(1);
            Assert.That(rig.MountTries, Is.EqualTo(2));
        }

        // What the person does, and the tries the mount may still get after it: their own connect.
        [TestCase("connects", 1)]
        [TestCase("disconnects", 0)]
        [TestCase("picks another mount", 1)]
        [TestCase("switches the toggle off", 0)]
        [TestCase("removes the mount", 0)]
        public async Task The_wait_ends_when_the_person_decides(string what, int ownTries) {
            using var rig = new Rig();
            await rig.BootAsync();
            await rig.PassAsync(5);
            Assert.That(rig.MountTries, Is.EqualTo(1));

            switch (what) {
                case "connects":
                    await rig.Telescope.ConnectAsync(new ConnectRequestDto(Mount), null, CancellationToken.None);
                    break;
                case "disconnects":
                    await rig.Telescope.DisconnectAsync(null, CancellationToken.None);
                    break;
                case "picks another mount":
                    await rig.Telescope.ConnectAsync(new ConnectRequestDto(OtherMount), null, CancellationToken.None);
                    break;
                case "switches the toggle off":
                    rig.Toggles = rig.Toggles with { Mount = false };
                    break;
                case "removes the mount":
                    rig.Remembered.Remove(Mount);
                    await rig.PassAsync(8); // looked up before the next try
                    break;
            }
            await rig.WaitIsOverAsync();

            await UntilAsync(() => rig.MountTries == 1 + ownTries && rig.MountCard.State != EquipmentConnectionState.Connecting, "the person's own connect");
            Assert.That((rig.MountCard.State, rig.MountCard.WaitingForDevice),
                Is.EqualTo((ownTries == 0 ? EquipmentConnectionState.Disconnected : EquipmentConnectionState.Error, false)));
        }

        // The search that runs began before the mount was there: it fails, also for the person who pressed during it.
        [TestCase(1)]
        [TestCase(2)]
        public async Task A_connect_pressed_during_a_search_goes_out_when_that_search_fails(int searchUnderWay) {
            using var search = new ManualResetEventSlim(initialState: searchUnderWay > 1);
            using var rig = new Rig { HoldMount = search, MountAnswersFromTry = searchUnderWay + 1 };
            await rig.BootAsync();
            if (searchUnderWay > 1) {
                search.Reset();
                await rig.PassAsync(11);
            }
            await UntilAsync(() => rig.MountTries == searchUnderWay, "the search to be under way");

            await rig.Telescope.ConnectAsync(new ConnectRequestDto(Mount), null, CancellationToken.None);
            Assert.That(rig.MountTries, Is.EqualTo(searchUnderWay), "never a second search beside the first");
            Assert.That((rig.MountCard.State, rig.MountCard.WaitingForDevice), Is.EqualTo((EquipmentConnectionState.Connecting, false)), "the person's own connect");

            var told = rig.MountStatesTold.Count;
            search.Set();
            await UntilAsync(() => rig.MountCard.State != EquipmentConnectionState.Connecting, "the person's connect");
            Assert.That(rig.MountCard.State, Is.EqualTo(EquipmentConnectionState.Connected));
            Assert.That(rig.MountStatesTold.Skip(told), Does.Not.Contain("error"), "the old search is not the answer to the person's connect");
        }

        [Test]
        public async Task A_connect_pressed_during_a_search_that_fails_too_is_the_end_of_the_wait() {
            using var search = new ManualResetEventSlim(initialState: true);
            using var rig = new Rig { HoldMount = search };
            await rig.BootAsync();
            search.Reset();
            await rig.PassAsync(11);
            await rig.Telescope.ConnectAsync(new ConnectRequestDto(Mount), null, CancellationToken.None);
            search.Set();

            await UntilAsync(() => rig.MountCard.State == EquipmentConnectionState.Error, "the person's connect to fail");
            await rig.WaitIsOverAsync();
            Assert.That(rig.MountTries, Is.EqualTo(3));
            Assert.That(rig.MountCard.WaitingForDevice, Is.False);
        }

        // A plan's Connect Equipment, or the fault reaction, dials the mount while Ara waits for it.
        [Test]
        public async Task A_recovery_of_the_awaited_mount_shows_its_own_connect_and_not_the_failure_before_it() {
            using var search = new ManualResetEventSlim(initialState: true);
            using var rig = new Rig { HoldMount = search, MountAnswersFromTry = 2 };
            await rig.BootAsync();
            Assert.That(rig.MountCard.State, Is.EqualTo(EquipmentConnectionState.Error));
            search.Reset();

            var recovery = ((IEquipmentConnections)rig.Reconnector).RecoverAsync(EquipmentRole.Mount, CancellationToken.None);
            await UntilAsync(() => rig.MountTries == 2, "the recovery's connect");
            Assert.That((rig.MountCard.State, rig.MountCard.WaitingForDevice), Is.EqualTo((EquipmentConnectionState.Connecting, false)));

            search.Set();
            await recovery.WaitAsync(TimeSpan.FromSeconds(10)); // throws "Failed to connect" on the old failure
            Assert.That(rig.MountCard.State, Is.EqualTo(EquipmentConnectionState.Connected));
        }

        [Test]
        public async Task A_recovery_of_another_mount_ends_the_wait_for_the_first_and_is_not_undone_by_it() {
            using var search = new ManualResetEventSlim(initialState: true);
            using var rig = new Rig { HoldMount = search, MountAnswersFromTry = 2 };
            await rig.BootAsync();
            search.Reset();
            rig.Remembered.Remove(Mount);
            rig.Remembered.Add(OtherMount);

            await rig.Reconnector.RecoverAsync(DeviceType.Telescope, CancellationToken.None);
            await UntilAsync(() => rig.MountTries == 2, "the recovery's connect");
            await rig.WaitIsOverAsync();

            search.Set();
            await UntilAsync(() => rig.MountCard.State != EquipmentConnectionState.Connecting, "the other mount");
            Assert.That((rig.MountCard.State, rig.MountCard.DeviceId), Is.EqualTo((EquipmentConnectionState.Connected, OtherMount.UniqueId)));
        }

        [TestCase("switches the toggle off")]
        [TestCase("forgets the mount")]
        public async Task A_search_under_way_connects_nothing_once_the_person_ended_the_wait(string what) {
            using var search = new ManualResetEventSlim(initialState: true);
            using var rig = new Rig { HoldMount = search, MountAnswersFromTry = 2 };
            await rig.BootAsync();
            search.Reset();
            await rig.PassAsync(11);
            Assert.That(rig.MountTries, Is.EqualTo(2));

            if (what == "forgets the mount") {
                rig.Remembered.Remove(Mount);
            } else {
                rig.Toggles = rig.Toggles with { Mount = false };
            }
            await rig.WaitIsOverAsync();
            Assert.That(rig.MountCard.State, Is.EqualTo(EquipmentConnectionState.Disconnected), "it did not fail: it was let go");
            Assert.That(rig.MountStatesTold[^1], Is.EqualTo("disconnected"), "and the app hears of it");

            search.Set();
            await UntilAsync(() => rig.MountDevice.Disposed, "the mount that answered late to be let go");
            Assert.That((rig.MountCard.State, rig.MountCard.WaitingForDevice), Is.EqualTo((EquipmentConnectionState.Disconnected, false)));
            Assert.That(rig.Log.Lines.Count(l => l.Exception is not null), Is.EqualTo(1), "the first failure's");
        }

        [TestCase(1, "switches the toggle off", 0)]
        [TestCase(1, "forgets the mount", 0)]
        [TestCase(1, "shuts the rig down", 0)]
        [TestCase(2, "switches the toggle off", 1)]
        [TestCase(2, "shuts the rig down", 1)]
        public async Task What_the_person_does_during_a_slow_lookup_counts_before_the_try(int lookup, string what, int tries) {
            var slow = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var rig = new Rig { Lookup = lookup == 1 ? slow.Task : Task.CompletedTask };
            rig.Remembered.Clear();
            rig.Remembered.Add(Elsewhere(Mount));
            await rig.BootAsync();
            if (lookup == 2) {
                rig.Lookup = slow.Task;
                await rig.PassAsync(11);
            }
            Assert.That(rig.MountTries, Is.EqualTo(tries));

            switch (what) {
                case "switches the toggle off":
                    rig.Toggles = rig.Toggles with { Mount = false };
                    break;
                case "forgets the mount":
                    rig.Remembered.Clear();
                    break;
                case "shuts the rig down":
                    rig.Host.Commit();
                    break;
            }
            var nextWait = rig.Clock.TimerSet.Task;
            slow.SetResult();
            await Task.WhenAny(nextWait, rig.Auto.ExecuteTask!).WaitAsync(TimeSpan.FromSeconds(10));
            await rig.PassAsync(5);
            Assert.That(rig.MountTries, Is.EqualTo(tries));
        }

        private static readonly string[] OneFailureThenConnected = ["connecting", "error", "connected"];

        // An app that does not know waiting_for_device shows a message at each change into error: one, not one a try.
        [Test]
        public async Task The_tries_after_the_first_change_nothing_that_the_app_sees() {
            using var search = new ManualResetEventSlim(initialState: true);
            using var rig = new Rig { HoldMount = search };
            await rig.BootAsync();
            await rig.PassAsync(25);
            search.Reset();
            await rig.PassAsync(11);
            Assert.That(rig.MountTries, Is.EqualTo(4));
            Assert.That((rig.MountCard.State, rig.MountCard.WaitingForDevice), Is.EqualTo((EquipmentConnectionState.Error, true)), "during a try too");

            rig.MountAnswers = true;
            search.Set();
            await UntilAsync(() => rig.MountCard.State == EquipmentConnectionState.Connected, "the mount");
            Assert.That(rig.MountStatesTold, Is.EqualTo(OneFailureThenConnected));
        }

        [Test]
        public async Task A_switch_remembered_at_two_addresses_is_looked_for_at_both() {
            var box = Device(DeviceType.Switch, "box-1");
            var clock = new ManualMountClock();
            var dialled = new List<string>();
            using var switches = new SwitchService {
                DeviceFactory = d => new FakeSwitchDevice {
                    Trace = step => {
                        if (step != "connect") {
                            return;
                        }
                        lock (dialled) { dialled.Add(d.IpAddress); }
                        if (d.IpAddress != "192.0.2.20" || dialled.Count < 4) {
                            throw new InvalidOperationException("no answer");
                        }
                    },
                },
            };
            var profile = new Mock<IProfileStore>();
            profile.Setup(p => p.GetEquipmentConnection()).Returns(new EquipmentConnectionDto(true, true, true, true, true, false, true, true, true, true));
            var store = new Mock<IEquipmentSelectionStore>();
            store.Setup(s => s.GetAllAsync(It.IsAny<CancellationToken>())).ReturnsAsync([Elsewhere(box), Elsewhere(box, "192.0.2.20")]);
            using var services = new ServiceCollection().AddSingleton(profile.Object).AddSingleton(store.Object).AddSingleton<ISwitchService>(switches)
                .AddSingleton<IEquipmentReconnector>(sp => new EquipmentReconnector(sp, store.Object, NullLogger<EquipmentReconnector>.Instance))
                .BuildServiceProvider();
            using var auto = new EquipmentAutoConnectService(services, NullLogger<EquipmentAutoConnectService>.Instance, clock);
            EquipmentConnectionState? State() => switches.GetAllAsync(CancellationToken.None).Result.SingleOrDefault()?.State;

            await auto.StartAsync(CancellationToken.None);
            await UntilAsync(() => clock.PendingTimers == 1, "the start-up delay");
            clock.Advance(EquipmentAutoConnectService.StartupDelay);
            var wait = ((IBootConnectSource)switches).BootConnectFor(box)!;
            for (var i = 0; i < 60 && !auto.ExecuteTask!.IsCompleted; i++) {
                await UntilAsync(() => auto.ExecuteTask!.IsCompleted
                    || (clock.PendingTimers >= 1 && wait.BootWaitState != EquipmentConnectionState.Connecting), "the try to settle");
                Assert.That(clock.PendingTimers, Is.LessThanOrEqualTo(1), "one device, one wait");
                clock.Advance(TimeSpan.FromSeconds(1));
            }

            Assert.That(State(), Is.EqualTo(EquipmentConnectionState.Connected), string.Join(" ", dialled));
        }

        [Test]
        public async Task A_wheel_that_the_person_swapped_for_the_manual_one_is_not_connected_behind_it() {
            using var alpaca = new FilterWheelService { DeviceFactory = _ => new FakeFilterWheelDevice() };
            using var manual = new ManualFilterWheelService(profileStore: Mock.Of<IProfileStore>());
            using var router = new FilterWheelRouter(alpaca, manual);
            var wheel = Device(DeviceType.FilterWheel, "wheel-1");
            var boot = ((IBootConnectSource)router).BootConnectFor(wheel)!; // and its address is looked up

            await router.ConnectAsync(new ConnectRequestDto(ManualFilterWheelService.Descriptor), null, CancellationToken.None);

            Assert.That(boot.TryBootConnect(wheel), Is.False);
            Assert.That(await alpaca.GetAsync(CancellationToken.None), Is.Null);
        }

        [Test]
        public async Task No_try_goes_out_while_the_host_goes_down_and_the_wait_goes_on_if_it_stays_up() {
            using var rig = new Rig();
            await rig.BootAsync();

            rig.Host.Commit();
            await rig.PassAsync(60);
            Assert.That(rig.MountTries, Is.EqualTo(1));

            rig.Host.CallOff();
            await rig.PassAsync(1);
            Assert.That(rig.MountTries, Is.EqualTo(2));
        }

        private sealed class NoPoweroff : IHostPoweroffStarter {
            public Task<HostPoweroffResult> StartAsync(CancellationToken ct) => Task.FromResult(new HostPoweroffResult(false, "bench"));
        }

        [Test]
        public async Task No_try_goes_out_while_End_Night_puts_the_rig_to_bed() {
            var aborting = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
            var sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).Returns(aborting.Task);
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
            using var endNight = new EndNightService(new ShutdownLadder(), new NoPoweroff(), () => sequencer.Object);
            using var rig = new Rig(endNight);
            await rig.BootAsync();

            endNight.Start(shutDownHost: false);
            await rig.PassAsync(60);
            Assert.That(rig.MountTries, Is.EqualTo(1));

            aborting.SetResult(0);
            await endNight.Worker!.WaitAsync(TimeSpan.FromSeconds(10));
            await rig.PassAsync(1);
            Assert.That(rig.MountTries, Is.EqualTo(2));
        }

        [Test]
        public async Task The_daemons_stop_ends_the_wait_at_once() {
            using var rig = new Rig();
            await rig.BootAsync();

            await rig.Auto.StopAsync(CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(rig.Auto.ExecuteTask!.IsCompletedSuccessfully, Is.True);
            Assert.That(rig.MountTries, Is.EqualTo(1));
        }

        [TestCase(0, 10)]
        [TestCase(4.9, 10)]
        [TestCase(5, 60)]
        [TestCase(29, 60)]
        [TestCase(30, 300)]
        [TestCase(600, 300)]
        public void The_pause_grows_with_the_wait(double waitedMinutes, int pauseSeconds) =>
            Assert.That(EquipmentAutoConnectService.PauseBeforeNextTry(TimeSpan.FromMinutes(waitedMinutes)), Is.EqualTo(TimeSpan.FromSeconds(pauseSeconds)));
    }
}
