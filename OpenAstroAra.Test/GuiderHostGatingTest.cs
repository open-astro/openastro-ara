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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1192 — the guider host is gated in two places. (1) §63.3 recovery reconnects only to the
    /// host:port that dropped: a re-targeted active profile (by edit, or a switch to a profile that
    /// uses another guider) abandons the pass instead of "recovering" onto the new target; a switch
    /// to a profile on the same host:port keeps it (#1234). (2) The
    /// local systemd unit is only started/restarted when the configured host IS this machine; a
    /// remote guider gets a plain reconnect and a log line, never a <c>systemctl start</c>.
    /// Driven against the bench <see cref="FakeGuider"/>.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    [Category("bench")]
    public class GuiderHostGatingTest {

        private static readonly Guid ProfileA = Guid.Parse("aaaaaaaa-0000-0000-0000-000000000001");
        private static readonly Guid ProfileB = Guid.Parse("bbbbbbbb-0000-0000-0000-000000000002");

        // A coordinator whose first backoff blocks on `gate`; the unit then reads Active → Recovered.
        private static GuiderRecoveryCoordinator GatedRecovery(Task gate, Mock<IGuiderProcessSupervisor> supervisor, HostGoingDown? goingDown = null) {
            supervisor.Setup(s => s.QueryStatusAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(GuiderProcessStatus.Active);
            return new GuiderRecoveryCoordinator(supervisor.Object, Mock.Of<INotificationService>(),
                Mock.Of<IDiagnosticsService>(), NullLogger<GuiderRecoveryCoordinator>.Instance,
                new[] { TimeSpan.Zero }, (_, ct) => gate.WaitAsync(ct), TimeSpan.FromSeconds(1), goingDown);
        }

        private static GuiderService NewService(HeadlessProfileService profile, GuiderRecoveryCoordinator recovery,
                Mock<IGuiderProcessSupervisor> supervisor, Func<Guid?>? activeProfileId = null,
                INotificationService? notifications = null) =>
            new(profile, recovery, NullLogger<GuiderService>.Instance, supervisor.Object,
                ws: null, profileStore: null, sequencerResolver: () => Mock.Of<ISequencerService>(),
                notifications: notifications ?? Mock.Of<INotificationService>(), faultSink: null,
                activeProfileIdResolver: activeProfileId) {
                ReconnectAttemptInterval = TimeSpan.FromMilliseconds(200),
                ReconnectGraceFromSeconds = _ => TimeSpan.FromSeconds(20),
            };

        private static async Task<bool> WaitUntilAsync(Func<bool> condition, int timeoutMs = 15000) {
            var sw = Stopwatch.StartNew();
            while (!condition() && sw.ElapsedMilliseconds < timeoutMs) {
                await Task.Delay(50).ConfigureAwait(false);
            }
            return condition();
        }

        private static async Task ConnectAndDropAsync(GuiderService svc, FakeGuider fake) {
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True, "never reached Connected against the fake guider");
            Assert.That(await WaitUntilAsync(() => fake.ConnectionCount >= 1), Is.True, "event stream never settled");
            Assert.That(fake.DropConnections(), Is.GreaterThan(0), "expected a live connection to drop");
            Assert.That(await WaitUntilAsync(() => !svc.GetInfo().Connected), Is.True, "the drop never surfaced");
        }

        // Connect, then take PHD2 away for good BEFORE the drop surfaces, so the recovery pass's very
        // first attempt already finds a closed port (a fake left listening is reconnected at once).
        private static async Task ConnectThenLoseForGoodAsync(GuiderService svc, FakeGuider fake) {
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True, "never reached Connected against the fake guider");
            Assert.That(await WaitUntilAsync(() => fake.ConnectionCount >= 1), Is.True, "event stream never settled");
            Assert.That(fake.DropConnections(), Is.GreaterThan(0), "expected a live connection to drop");
            await fake.DisposeAsync().ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => !svc.GetInfo().Connected), Is.True, "the drop never surfaced");
        }

        private static FakeGuider StartFake() {
            var fake = FakeGuider.Start();
            fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
            return fake;
        }

        private static async Task<EquipmentConnectionState?> StateAsync(GuiderService svc) =>
            (await svc.GetAsync(CancellationToken.None).ConfigureAwait(false))?.State;

        // A loopback port nothing listens on: bind an ephemeral one, read it back, release it.
        private static int ClosedLoopbackPort() {
            using var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            var port = ((IPEndPoint)listener.LocalEndpoint).Port;
            listener.Stop();
            return port;
        }

        // ── (1) recovery reconnects only to the connection that dropped ──

        [Test]
        public async Task Recovery_abandons_the_reconnect_when_the_profile_switched_to_another_host() {
            await using var fakeA = StartFake();
            await using var fakeB = StartFake();
            var gate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            Guid? activeId = ProfileA;
            using var svc = NewService(profile, GatedRecovery(gate.Task, supervisor), supervisor, () => activeId);
            await ConnectAndDropAsync(svc, fakeA).ConfigureAwait(false);

            // POST /profiles/{id}/select: the live store swaps to profile B (a different guider box)
            // without touching the guider, while A's recovery pass is still in flight.
            activeId = ProfileB;
            profile.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            profile.ActiveProfile.GuiderSettings.PHD2ServerPort = fakeB.Port;

            gate.SetResult(); // the unit reads Active → Recovered → auto-reconnect would run now
            await Task.Delay(2000).ConfigureAwait(false); // several ReconnectAttemptInterval ticks

            Assert.That(fakeB.ConnectionCount, Is.Zero, "recovery of profile A's guider connected to profile B's host");
            Assert.That(fakeA.ConnectionCount, Is.Zero, "a switched-away profile's guider must not be reconnected either");
            Assert.That(svc.GetInfo().Connected, Is.False);
            Assert.That(await StateAsync(svc).ConfigureAwait(false), Is.EqualTo(EquipmentConnectionState.Error),
                "an abandoned recovery leaves the guider in Error for the new profile's own connect");
            Assert.That(profile.ActiveProfile.GuiderSettings.PHD2ServerPort, Is.EqualTo(fakeB.Port),
                "the abandoned reconnect must not write profile A's target into profile B");

            // The pass is over, so the sequencer's connect falls through to B's target (a clean restart).
            Assert.That(await svc.Connect().ConfigureAwait(false), Is.True, "profile B's own connect must work after the abandoned pass");
            Assert.That(await WaitUntilAsync(() => fakeB.ConnectionCount >= 1), Is.True);
            Assert.That(fakeA.ConnectionCount, Is.Zero);
        }

        [Test]
        public async Task Recovery_reconnects_to_the_dropped_host_when_the_profile_is_unchanged() {
            await using var fake = StartFake();
            var gate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            Guid? activeId = ProfileA;
            using var svc = NewService(profile, GatedRecovery(gate.Task, supervisor), supervisor, () => activeId);
            await ConnectAndDropAsync(svc, fake).ConfigureAwait(false);

            gate.SetResult();
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True, "same profile, same host: recovery must reconnect");
            Assert.That(fake.ConnectionCount, Is.GreaterThanOrEqualTo(1));
        }

        [Test]
        public void RecoveryAbandonReason_flags_a_target_change_only() {
            var target = new GuiderService.RecoveryTarget("127.0.0.1", 4400, ProfileA);
            Assert.That(GuiderService.RecoveryAbandonReason(target, "127.0.0.1", 4400, ProfileA), Is.Null);
            // Host comparison is case-insensitive (DNS names).
            Assert.That(GuiderService.RecoveryAbandonReason(new GuiderService.RecoveryTarget("Pi.local", 4400, ProfileA), "pi.local", 4400, ProfileA), Is.Null);
            // #1234: a profile switch to the SAME target is not a reason — both profiles use this guider.
            Assert.That(GuiderService.RecoveryAbandonReason(target, "127.0.0.1", 4400, ProfileB), Is.Null, "profile switched, same target");
            Assert.That(GuiderService.RecoveryAbandonReason(target, "192.0.2.10", 4400, ProfileB), Does.Contain("active profile changed"), "a switch that re-targets names both");
            Assert.That(GuiderService.RecoveryAbandonReason(target, "192.0.2.10", 4400, ProfileA), Is.Not.Null, "host changed");
            Assert.That(GuiderService.RecoveryAbandonReason(target, "127.0.0.1", 4401, ProfileA), Is.Not.Null, "port changed");
            // No repository (benches/tests): only the target is compared.
            var noProfile = new GuiderService.RecoveryTarget("127.0.0.1", 4400, null);
            Assert.That(GuiderService.RecoveryAbandonReason(noProfile, "127.0.0.1", 4400, null), Is.Null);
        }

        // ── #1901 the connect on boot waits for a guider that is not up yet ──

        [Test]
        public async Task A_guider_that_is_not_up_at_boot_is_waited_for() {
            await using var fake = StartFake();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            profile.ActiveProfile.GuiderSettings.PHD2ServerPort = ClosedLoopbackPort();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false); // no unit here to start and wait for
            var record = new DiscoveredDeviceDto("", "", DeviceType.Guider, "", "", 0, 0, false);

            Assert.That(svc.TryBootConnect(record), Is.True);
            Assert.That(await WaitUntilAsync(() => svc.BootWaitState == EquipmentConnectionState.Error), Is.True, "the first try fails");
            Assert.That((await svc.GetAsync(CancellationToken.None))!.WaitingForDevice, Is.True);

            profile.ActiveProfile.GuiderSettings.PHD2ServerPort = fake.Port;
            Assert.That(svc.TryBootConnect(record), Is.True);
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True, "the next try connects");
            Assert.That((await svc.GetAsync(CancellationToken.None))!.WaitingForDevice, Is.False);
            Assert.That(svc.BootWaitState, Is.Null);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task The_wait_for_the_guider_ends_when_the_person_decides(bool connects) {
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            profile.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            profile.ActiveProfile.GuiderSettings.PHD2ServerPort = ClosedLoopbackPort();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);
            var record = new DiscoveredDeviceDto("", "", DeviceType.Guider, "", "", 0, 0, false);
            svc.TryBootConnect(record);
            Assert.That(await WaitUntilAsync(() => svc.BootWaitState == EquipmentConnectionState.Error), Is.True, "the first try fails");

            if (connects) {
                await svc.ConnectAsync(new GuiderConnectRequestDto(), null, CancellationToken.None);
            } else {
                await svc.DisconnectAsync(null, CancellationToken.None);
            }

            Assert.That(svc.BootWaitState, Is.Null);
            Assert.That(svc.TryBootConnect(record), Is.False);
        }

        private static readonly DiscoveredDeviceDto BootRecord = new("", "", DeviceType.Guider, "", "", 0, 0, false);

        // A guider service whose tries stand still between "nothing listens there" and the dial, until the test lets one go on.
        private static (GuiderService Service, int Port, SemaphoreSlim TryGoesOn, Func<int> Tries) HeldTries() {
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            var port = ClosedLoopbackPort();
            profile.ActiveProfile.GuiderSettings.PHD2ServerHost = "127.0.0.1";
            profile.ActiveProfile.GuiderSettings.PHD2ServerPort = port;
            var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor);
            var goesOn = new SemaphoreSlim(0);
            var tries = 0;
            svc.IsLocalGuiderHostDecision = async (_, _) => {
                Interlocked.Increment(ref tries);
                await goesOn.WaitAsync(CancellationToken.None);
                return false;
            };
            return (svc, port, goesOn, () => Volatile.Read(ref tries));
        }

        [Test]
        public async Task A_connect_pressed_during_a_try_for_the_guider_goes_out_when_that_try_fails() {
            var (svc, _, goesOn, tries) = HeldTries();
            using var disposed = svc;
            svc.TryBootConnect(BootRecord);
            Assert.That(await WaitUntilAsync(() => tries() == 1), Is.True);

            await svc.ConnectAsync(new GuiderConnectRequestDto(), null, CancellationToken.None);
            goesOn.Release(); // nothing listens yet: that try fails
            Assert.That(await WaitUntilAsync(() => tries() == 2), Is.True, "the person's connect goes out");
            Assert.That(await StateAsync(svc), Is.EqualTo(EquipmentConnectionState.Connecting));

            goesOn.Release();
            Assert.That(await WaitUntilAsync(() => StateAsync(svc).Result == EquipmentConnectionState.Error), Is.True, "it failed, and says so");
            Assert.That((await svc.GetAsync(CancellationToken.None))!.WaitingForDevice, Is.False);
            Assert.That(tries(), Is.EqualTo(2), "nobody tries again");
        }

        [Test]
        public async Task The_toggle_ends_a_try_for_the_guider_that_is_under_way_and_the_app_sees_no_failure() {
            var (svc, port, goesOn, tries) = HeldTries();
            using var disposed = svc;
            svc.TryBootConnect(BootRecord);
            goesOn.Release();
            Assert.That(await WaitUntilAsync(() => svc.BootWaitState == EquipmentConnectionState.Error), Is.True, "the first try fails");
            svc.TryBootConnect(BootRecord);
            Assert.That(await WaitUntilAsync(() => tries() == 2), Is.True);
            var seen = (await svc.GetAsync(CancellationToken.None))!;
            Assert.That((seen.State, seen.WaitingForDevice), Is.EqualTo((EquipmentConnectionState.Error, true)), "a try looks like the pause before it");

            svc.StopBootWait();
            await using var fake = FakeGuider.Start(port);
            goesOn.Release();
            Assert.That(await svc.GetAsync(CancellationToken.None), Is.Null, "let go, not failed");
            await Task.Delay(300);
            Assert.That(svc.GetInfo().Connected, Is.False);
            Assert.That(fake.ConnectionCount, Is.Zero);
        }

        [Test]
        public async Task A_boot_try_that_found_no_guider_listening_dials_none() {
            // A dial there logs its whole stack trace, at every try.
            var (svc, port, goesOn, tries) = HeldTries();
            using var disposed = svc;
            svc.TryBootConnect(BootRecord);
            Assert.That(await WaitUntilAsync(() => tries() == 1), Is.True);
            await using var fake = FakeGuider.Start(port); // up after the look: a dial now would reach it
            goesOn.Release();

            Assert.That(await WaitUntilAsync(() => svc.BootWaitState == EquipmentConnectionState.Error), Is.True);
            Assert.That(fake.ConnectionCount, Is.Zero, "the next try looks again");
        }

        private static async Task StandsStillAsync(HostGoingDown host) =>
            Assert.That(await WaitUntilAsync(() => host.Waiting > 0), Is.True, "the recovery went on while the host goes down");

        [Test]
        public async Task A_remote_guider_lost_while_the_host_goes_down_is_reported_only_if_the_host_stays_up() {
            await using var fake = StartFake();
            using var host = new HostGoingDown();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var notifications = new Mock<INotificationService>();
            using var svc = NewService(new HeadlessProfileService(), GatedRecovery(Task.CompletedTask, supervisor, host), supervisor, () => ProfileA, notifications.Object);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), null, CancellationToken.None);
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected && fake.ConnectionCount >= 1), Is.True);

            host.Commit();
            fake.DropConnections();
            await StandsStillAsync(host);
            notifications.Verify(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(fake.ConnectionCount, Is.Zero, "no reconnect");

            host.CallOff();
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True);
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == "Guider connection lost"), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task A_guider_that_did_not_come_back_is_not_reported_while_the_host_goes_down() {
            var fake = StartFake();
            using var host = new HostGoingDown();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var notifications = new Mock<INotificationService>();
            var gaveUp = 0;
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => {
                    if (n.Title == "Guider connection lost") {
                        host.Commit(); // the retries are under way when the shutdown starts
                    } else if (n.Title == "Guider not reconnected") {
                        Interlocked.Increment(ref gaveUp);
                    }
                }).Returns(Task.CompletedTask);
            using var svc = NewService(new HeadlessProfileService(), GatedRecovery(Task.CompletedTask, supervisor, host), supervisor, () => ProfileA, notifications.Object);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);
            svc.ReconnectGraceFromSeconds = _ => TimeSpan.FromMilliseconds(300);
            await ConnectThenLoseForGoodAsync(svc, fake);

            await StandsStillAsync(host);
            Assert.That(Volatile.Read(ref gaveUp), Is.Zero);

            host.CallOff();
            Assert.That(await WaitUntilAsync(() => Volatile.Read(ref gaveUp) == 1), Is.True, "the host stays up: the guider is really gone");
        }

        // ── (2) local-unit control only for a local guider host ──

        [Test]
        public void IsLocalGuiderHost_recognises_loopback_this_machine_and_its_addresses() {
            var machine = "raspberrypi";
            var addresses = new[] { IPAddress.Parse("192.168.4.1"), IPAddress.Parse("10.0.0.7") };
            foreach (var local in new[] { "localhost", "LOCALHOST", "127.0.0.1", "127.0.0.2", "::1", "[::1]", "", "  ",
                                          "raspberrypi", "RaspberryPi.local", "raspberrypi.lan", "192.168.4.1", "10.0.0.7", "0.0.0.0" }) {
                Assert.That(GuiderService.IsLocalGuiderHost(local, machine, addresses), Is.True, $"'{local}' is this machine");
            }
            foreach (var remote in new[] { "192.0.2.1", "192.168.4.2", "phd2-laptop", "phd2-laptop.lan", "raspberrypi2",
                                           "raspberrypi.site2", "raspberrypi.example.org" }) {
                Assert.That(GuiderService.IsLocalGuiderHost(remote, machine, addresses), Is.False, $"'{remote}' is not this machine by name alone");
            }
            Assert.That(GuiderService.IsLocalGuiderHost(null, machine, addresses), Is.True, "no host means the default (local) guider");
        }

        [Test]
        public void IsLocalGuiderHost_ignores_the_IPv6_scope_id_of_an_interface_address() {
            // The NIC reports its link-local address with a scope (fe80::1234%2); a profile host is
            // typed without one. IPAddress.Equals compares the scope, so this needs a byte compare.
            var addresses = new[] { IPAddress.Parse("fe80::1234%2") };
            Assert.That(GuiderService.IsLocalGuiderHost("fe80::1234", "raspberrypi", addresses), Is.True);
            Assert.That(GuiderService.IsLocalGuiderHost("[fe80::1234]", "raspberrypi", addresses), Is.True);
            Assert.That(GuiderService.IsLocalGuiderHost("fe80::1235", "raspberrypi", addresses), Is.False);
        }

        [Test]
        public async Task IsLocalGuiderHostAsync_counts_a_name_that_resolves_to_our_own_address_as_local() {
            var ours = new[] { IPAddress.Parse("192.168.4.1") };
            Task<IPAddress[]> Resolve(string name, CancellationToken _) => name switch {
                "ara-alias.lan" => Task.FromResult(new[] { IPAddress.Parse("192.168.4.1") }),
                "phd2-laptop.lan" => Task.FromResult(new[] { IPAddress.Parse("192.168.4.2") }),
                _ => Task.FromException<IPAddress[]>(new System.Net.Sockets.SocketException()),
            };
            Assert.That(await GuiderService.IsLocalGuiderHostAsync("ara-alias.lan", "raspberrypi", ours, Resolve, CancellationToken.None), Is.True,
                "a CNAME/alias for one of our own addresses is this machine");
            Assert.That(await GuiderService.IsLocalGuiderHostAsync("phd2-laptop.lan", "raspberrypi", ours, Resolve, CancellationToken.None), Is.False);
            Assert.That(await GuiderService.IsLocalGuiderHostAsync("nowhere.invalid", "raspberrypi", ours, Resolve, CancellationToken.None), Is.False,
                "an unresolvable name cannot be the local unit; the resolver fault must not escape");
            Assert.That(await GuiderService.IsLocalGuiderHostAsync("192.168.4.2", "raspberrypi", ours, Resolve, CancellationToken.None), Is.False,
                "a literal never hits the resolver");
        }

        [Test]
        public async Task Connect_to_a_remote_host_never_asks_systemd_to_start_the_local_unit() {
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false); // the profile names another machine

            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", ClosedLoopbackPort()), null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected == false && StateAsync(svc).Result == EquipmentConnectionState.Error), Is.True,
                "an unreachable remote guider must settle into Error");
            supervisor.Verify(s => s.RequestStartAsync(It.IsAny<CancellationToken>()), Times.Never, "a remote guider host must not start the LOCAL systemd unit");
        }

        [Test]
        public async Task Connect_to_a_local_host_still_asks_systemd_to_start_the_unit() {
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor);

            // 127.0.0.1 is loopback → local by the real decision; the closed port makes the probe fail.
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", ClosedLoopbackPort()), null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => supervisor.Invocations.Count > 0 && supervisor.Invocations[0].Method.Name == nameof(IGuiderProcessSupervisor.RequestStartAsync)), Is.True,
                "a local unreachable guider is started through systemd before connecting");
        }

        [Test]
        public async Task Remote_host_recovery_skips_the_systemd_tree_and_still_reconnects() {
            await using var fake = StartFake();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var notifications = new Mock<INotificationService>();
            var profile = new HeadlessProfileService();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor, () => ProfileA, notifications.Object);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);
            await ConnectAndDropAsync(svc, fake).ConfigureAwait(false);

            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True,
                "a remote guider that comes back must be reconnected within the grace window");
            supervisor.Verify(s => s.QueryStatusAsync(It.IsAny<CancellationToken>()), Times.Never,
                "a remote guider has no local unit to supervise");
            supervisor.Verify(s => s.RequestRestartAsync(It.IsAny<CancellationToken>()), Times.Never);
            supervisor.Verify(s => s.RequestStartAsync(It.IsAny<CancellationToken>()), Times.Never);
            // The skipped coordinator would have posted "Guider connection lost"; with no sequence
            // running the fault reaction stays quiet too, so the remote branch must alert on its own.
            notifications.Verify(n => n.CreateAsync(It.Is<NotificationDto>(d => d.Title == "Guider connection lost"), It.IsAny<CancellationToken>()), Times.Once,
                "a dropped remote guider must be reported before the retry window runs");
        }

        [Test]
        public async Task RestartGuiderAsync_is_a_logged_no_op_for_a_remote_guider_host() {
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var profile = new HeadlessProfileService();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor);
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);

            var accepted = await svc.RestartGuiderAsync("idem-r", CancellationToken.None).ConfigureAwait(false);
            Assert.That(accepted.OperationType, Is.EqualTo("guider.restart"));
            supervisor.Verify(s => s.RequestRestartAsync(It.IsAny<CancellationToken>()), Times.Never, "the local unit is not the guider this profile uses");
        }


        [Test]
        public void SameMachineName_compares_the_domain_when_the_profile_host_carries_one() {
            // #1234: two SBCs both named raspberrypi; a profile host raspberrypi.site2 is the OTHER one.
            Assert.That(GuiderService.SameMachineName("raspberrypi", "raspberrypi"), Is.True);
            Assert.That(GuiderService.SameMachineName("raspberrypi.local", "raspberrypi"), Is.True, "mDNS self name");
            Assert.That(GuiderService.SameMachineName("raspberrypi.lan", "raspberrypi"), Is.True, "router default suffix");
            Assert.That(GuiderService.SameMachineName("raspberrypi.site2", "raspberrypi"), Is.False, "a real domain the pure check cannot vouch for");
            Assert.That(GuiderService.SameMachineName("raspberrypi.site2", "raspberrypi.site2"), Is.True, "our own FQDN");
            Assert.That(GuiderService.SameMachineName("raspberrypi.site2.", "raspberrypi.site2"), Is.True, "trailing dot");
            Assert.That(GuiderService.SameMachineName("raspberrypi.site1", "raspberrypi.site2"), Is.False);
            Assert.That(GuiderService.SameMachineName("raspberrypi", "raspberrypi.site2"), Is.True, "bare label against our FQDN");
        }

        [Test]
        public async Task IsLocalGuiderHostAsync_lets_the_resolve_decide_a_same_label_host_in_another_domain() {
            var ours = new[] { IPAddress.Parse("192.168.4.1") };
            Task<IPAddress[]> Resolve(string name, CancellationToken _) => name switch {
                "raspberrypi.site1" => Task.FromResult(new[] { IPAddress.Parse("192.168.4.1") }),
                "raspberrypi.site2" => Task.FromResult(new[] { IPAddress.Parse("192.168.4.2") }),
                _ => Task.FromException<IPAddress[]>(new SocketException()),
            };
            Assert.That(await GuiderService.IsLocalGuiderHostAsync("raspberrypi.site1", "raspberrypi", ours, Resolve, CancellationToken.None), Is.True,
                "our label in a domain that resolves to our own address is us");
            Assert.That(await GuiderService.IsLocalGuiderHostAsync("raspberrypi.site2", "raspberrypi", ours, Resolve, CancellationToken.None), Is.False,
                "our label in a domain that resolves elsewhere is the other box: no local systemctl for it");
        }

        [Test]
        public async Task IsLocalGuiderHostAsync_returns_within_the_bound_when_the_resolver_ignores_cancellation() {
            // #1234: getaddrinfo does not honour the token on every platform; the caller must still return.
            var never = new TaskCompletionSource<IPAddress[]>(TaskCreationOptions.RunContinuationsAsynchronously);
            var sw = Stopwatch.StartNew();
            var local = await GuiderService.IsLocalGuiderHostAsync("phd2-laptop.lan", "raspberrypi", new[] { IPAddress.Parse("192.168.4.1") },
                (_, _) => never.Task, CancellationToken.None);
            Assert.That(local, Is.False);
            Assert.That(sw.Elapsed, Is.LessThan(TimeSpan.FromSeconds(4)), "the resolve must be bounded by the caller, not by the resolver");
        }

        [Test]
        public async Task Remote_host_recovery_decides_locality_once_per_pass_and_posts_a_Warning() {
            // #1234: the attempts inside one pass used to re-run the decision (interfaces + DNS) each time.
            // PHD2 goes away for good, so a 1.5 s window at 200 ms makes several attempts before giving up.
            var fake = StartFake();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var notifications = new Mock<INotificationService>();
            var posted = new System.Collections.Generic.List<NotificationDto>();
            var gaveUp = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((d, _) => {
                    lock (posted) { posted.Add(d); }
                    if (d.Title == "Guider not reconnected") { gaveUp.TrySetResult(); }
                })
                .Returns(Task.CompletedTask);
            var profile = new HeadlessProfileService();
            using var svc = NewService(profile, GatedRecovery(Task.CompletedTask, supervisor), supervisor, () => ProfileA, notifications.Object);
            svc.ReconnectGraceFromSeconds = _ => TimeSpan.FromSeconds(1.5);
            var decisions = 0;
            svc.IsLocalGuiderHostDecision = (_, _) => { Interlocked.Increment(ref decisions); return Task.FromResult(false); };
            await svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", fake.Port), null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => svc.GetInfo().Connected), Is.True, "never reached Connected against the fake guider");
            Assert.That(await WaitUntilAsync(() => fake.ConnectionCount >= 1), Is.True, "event stream never settled");
            Volatile.Write(ref decisions, 0); // count only what the recovery pass decides, whatever the user connect asked
            Assert.That(fake.DropConnections(), Is.GreaterThan(0), "expected a live connection to drop");
            await fake.DisposeAsync().ConfigureAwait(false);
            Assert.That(await WaitUntilAsync(() => !svc.GetInfo().Connected), Is.True, "the drop never surfaced");

            Assert.That(await Task.WhenAny(gaveUp.Task, Task.Delay(TimeSpan.FromSeconds(15))).ConfigureAwait(false), Is.SameAs(gaveUp.Task),
                "the pass must give up once the window passes");
            Assert.That(Volatile.Read(ref decisions), Is.EqualTo(1), "one locality decision per recovery pass, however many attempts it makes");
            NotificationDto lost;
            lock (posted) { lost = posted.Find(d => d.Title == "Guider connection lost")!; }
            Assert.That(lost, Is.Not.Null);
            Assert.That(lost.Severity, Is.EqualTo(NotificationSeverity.Warning), "same severity as the coordinator's identically titled notification");
        }

        [Test]
        public async Task A_remote_guider_that_never_returns_leaves_a_guider_process_failed_diagnostic() {
            var fake = StartFake();
            var supervisor = new Mock<IGuiderProcessSupervisor>();
            var diagnostics = new Mock<IDiagnosticsService>();
            DiagnosticEventDto? recorded = null;
            var recordedTcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            diagnostics.Setup(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()))
                .Callback<DiagnosticEventDto, string?, bool?, CancellationToken>((e, _, _, _) => { recorded = e; recordedTcs.TrySetResult(); })
                .Returns(Task.CompletedTask);
            var profile = new HeadlessProfileService();
            using var svc = new GuiderService(profile, GatedRecovery(Task.CompletedTask, supervisor), NullLogger<GuiderService>.Instance, supervisor.Object,
                ws: null, profileStore: null, sequencerResolver: () => Mock.Of<ISequencerService>(),
                notifications: Mock.Of<INotificationService>(), faultSink: null, activeProfileIdResolver: () => ProfileA,
                diagnostics: diagnostics.Object) {
                ReconnectAttemptInterval = TimeSpan.FromMilliseconds(200),
                ReconnectGraceFromSeconds = _ => TimeSpan.FromSeconds(1),
            };
            svc.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);
            await ConnectThenLoseForGoodAsync(svc, fake).ConfigureAwait(false);

            Assert.That(await Task.WhenAny(recordedTcs.Task, Task.Delay(TimeSpan.FromSeconds(15))).ConfigureAwait(false), Is.SameAs(recordedTcs.Task),
                "a remote guider that never came back must leave a §29 diagnostic like a local failure does");
            Assert.That(recorded!.EventType, Is.EqualTo("guider.process.failed"));
            Assert.That(recorded.AutoActionTaken, Is.False, "nothing was restarted — the unit is not ours");
            Assert.That(recorded.Description, Does.Contain("another machine"));
        }
    }
}