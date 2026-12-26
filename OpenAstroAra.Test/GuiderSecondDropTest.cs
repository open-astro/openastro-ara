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
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1185 — the guider link drops again while the §63.3 recovery of the first drop is finishing: it has
    /// seen the guider back and is posting its "reconnected" notice. That drop used to start nothing, and the
    /// guider stayed in Error for the rest of the night. Driven against the bench <see cref="FakeGuider"/>;
    /// the test holds the notice to keep the recovery at that point. The other end of a recovery is here too: what
    /// it does and says when its retry window is over.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    [Category("bench")]
    public class GuiderSecondDropTest {

        private const string Reconnected = "Guider reconnected automatically";
        private const string GaveUp = "Guider recovered but not reconnected";

        private sealed class Rig : IAsyncDisposable {
            private readonly TaskCompletionSource _finish = new(TaskCreationOptions.RunContinuationsAsynchronously);
            private readonly ConcurrentQueue<string> _titles = new();
            private int _passes;
            private bool _guiderGone;

            public Rig() {
                Fake = FakeGuider.Start();
                Fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Stopped"));
                var supervisor = new Mock<IGuiderProcessSupervisor>();
                supervisor.Setup(s => s.QueryStatusAsync(It.IsAny<CancellationToken>()))
                    .Callback(() => Interlocked.Increment(ref _passes)) // the unit is active at the first look: one look per recovery
                    .ReturnsAsync(GuiderProcessStatus.Active);
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Returns<NotificationDto, CancellationToken>((n, _) => {
                        _titles.Enqueue(n.Title);
                        return n.Title == Reconnected ? _finish.Task : Task.CompletedTask;
                    });
                Service = new GuiderService(Profile,
                    new GuiderRecoveryCoordinator(supervisor.Object, Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                        NullLogger<GuiderRecoveryCoordinator>.Instance, [TimeSpan.Zero], static (_, _) => Task.CompletedTask, TimeSpan.FromSeconds(5), Host),
                    NullLogger<GuiderService>.Instance, supervisor.Object, notifications: notifications.Object) {
                    ReconnectAttemptInterval = TimeSpan.FromMilliseconds(100),
                    ReconnectGraceFromSeconds = _ => TimeSpan.FromSeconds(20),
                };
            }

            public FakeGuider Fake { get; }
            public HostGoingDown Host { get; } = new();
            public GuiderService Service { get; }
            public HeadlessProfileService Profile { get; } = new();
            public int Passes => Volatile.Read(ref _passes);
            public bool Connected => Service.GetInfo().Connected;
            public int Posted(string title) => _titles.Count(t => t == title);
            public void LetTheRecoveryFinish() => _finish.TrySetResult();

            public async Task<EquipmentConnectionState?> StateAsync() => (await Service.GetAsync(CancellationToken.None))?.State;

            public async Task ConnectAsync() {
                await Service.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", Fake.Port), null, CancellationToken.None);
                Assert.That(await WaitUntilAsync(() => Connected && Fake.ConnectionCount >= 1), Is.True, "never reached Connected against the fake guider");
            }

            public async Task DropAsync() {
                Assert.That(await WaitUntilAsync(() => Fake.DropConnections() > 0), Is.True, "expected a live connection to drop");
                Assert.That(await WaitUntilAsync(() => !Connected), Is.True, "the drop never surfaced");
            }

            // Connected, dropped, reconnected by the recovery, dropped again before that recovery is over.
            public async Task DropTwiceAsync() {
                await ConnectAsync();
                await DropAsync();
                Assert.That(await WaitUntilAsync(() => Posted(Reconnected) == 1), Is.True, "the first recovery never reconnected");
                await DropAsync();
            }

            public async Task LoseTheGuiderForGoodAsync() {
                if (!_guiderGone) {
                    _guiderGone = true;
                    await Fake.DisposeAsync();
                }
            }

            public async ValueTask DisposeAsync() {
                LetTheRecoveryFinish();
                Service.Dispose();
                await LoseTheGuiderForGoodAsync();
                Host.Dispose();
            }
        }

        private static async Task<bool> WaitUntilAsync(Func<bool> condition, int timeoutMs = 20000) {
            var sw = Stopwatch.StartNew();
            while (sw.ElapsedMilliseconds < timeoutMs) {
                if (condition()) {
                    return true; // asked once per look: dropping a connection is a condition here too
                }
                await Task.Delay(20);
            }
            return false;
        }

        [Test]
        public async Task A_link_that_drops_again_while_its_recovery_finishes_is_recovered_too() {
            await using var rig = new Rig();
            await rig.DropTwiceAsync();
            Assert.That(rig.Passes, Is.EqualTo(1), "one recovery at a time");

            rig.LetTheRecoveryFinish();

            Assert.That(await WaitUntilAsync(() => rig.Connected), Is.True, "the second drop was lost: the guider stays in Error");
            Assert.That(await WaitUntilAsync(() => rig.Posted(Reconnected) == 2), Is.True);
            Assert.That(rig.Passes, Is.EqualTo(2));
        }

        [Test]
        public async Task The_sequencers_connect_waits_for_the_second_recovery_as_well() {
            await using var rig = new Rig();
            await rig.DropTwiceAsync();
            var connect = rig.Service.Connect(CancellationToken.None);

            rig.LetTheRecoveryFinish();

            Assert.That(await connect.WaitAsync(TimeSpan.FromSeconds(30)), Is.True, "the run failed while the second recovery was bringing the guider back");
        }

        [Test]
        public async Task A_connect_the_user_makes_after_the_second_drop_ends_the_recovery() {
            await using var rig = new Rig();
            await rig.DropTwiceAsync();
            // The guider is gone, and it is on another machine: nothing to start, so the connect fails at once.
            rig.Service.IsLocalGuiderHostDecision = static (_, _) => Task.FromResult(false);
            await rig.LoseTheGuiderForGoodAsync();
            await rig.Service.ConnectAsync(new GuiderConnectRequestDto(), null, CancellationToken.None);
            Assert.That(await WaitUntilAsync(() => rig.StateAsync().Result == EquipmentConnectionState.Error), Is.True, "the connect failed, and says so");

            rig.LetTheRecoveryFinish();

            await Task.Delay(500);
            Assert.That(rig.Posted("Guider connection lost"), Is.Zero, "the user has the guider now: no recovery of the old drop");
            Assert.That(await rig.StateAsync(), Is.EqualTo(EquipmentConnectionState.Error));
        }

        // From here on every connection dies in the setup after the connect: the running recovery's own attempts drop.
        private static void EveryConnectionDies(Rig rig, Action? before = null) =>
            rig.Fake.OnRpc("get_version", _ => {
                before?.Invoke();
                rig.Fake.DropConnections();
                return 0;
            });

        [Test]
        public async Task A_recovery_that_gave_up_does_not_start_again_for_the_drop_of_its_own_last_attempt() {
            await using var rig = new Rig();
            // One attempt, and the window is over before the recovery looks at what became of it.
            rig.Service.ReconnectGraceFromSeconds = _ => TimeSpan.FromMilliseconds(200);
            rig.Service.ReconnectAttemptInterval = TimeSpan.FromMilliseconds(400);
            await rig.ConnectAsync();
            EveryConnectionDies(rig);
            await rig.DropAsync();

            Assert.That(await WaitUntilAsync(() => rig.Posted(GaveUp) == 1), Is.True, "the recovery never gave up");
            await Task.Delay(1000);
            Assert.That(rig.Passes, Is.EqualTo(1), "it said it gave up, and then started again");
        }

        [Test]
        public async Task A_guider_that_connects_after_the_last_look_at_it_is_not_reported_as_not_reconnected() {
            await using var rig = new Rig();
            rig.LetTheRecoveryFinish();
            // The one attempt is slower than the window, and a shutdown that is called off later holds the
            // recovery between its last look in the window and its verdict.
            rig.Service.ReconnectGraceFromSeconds = _ => {
                rig.Host.Commit();
                return TimeSpan.FromMilliseconds(200);
            };
            await rig.ConnectAsync();
            using var connects = new ManualResetEventSlim();
            rig.Fake.OnRpc("get_version", _ => {
                connects.Wait(TimeSpan.FromSeconds(10));
                return 0;
            });
            await rig.DropAsync();
            Assert.That(await WaitUntilAsync(() => rig.Host.Waiting > 0), Is.True, "the window never ended");
            Assert.That(await rig.StateAsync(), Is.EqualTo(EquipmentConnectionState.Connecting));

            connects.Set();
            Assert.That(await WaitUntilAsync(() => rig.Connected), Is.True, "the attempt never connected");
            rig.Host.CallOff();

            Assert.That(await WaitUntilAsync(() => rig.Posted(Reconnected) + rig.Posted(GaveUp) > 0), Is.True, "the recovery never said how it ended");
            Assert.That((rig.Posted(Reconnected), rig.Posted(GaveUp)), Is.EqualTo((1, 0)), "the guider is connected, and the user is told to connect it");
        }

        [Test]
        public async Task A_recovery_the_profile_moved_away_from_does_not_start_again_for_a_drop_it_had_seen() {
            await using var rig = new Rig();
            await rig.ConnectAsync();
            var attempts = 0;
            EveryConnectionDies(rig, () => Interlocked.Increment(ref attempts));
            await rig.DropAsync();
            Assert.That(await WaitUntilAsync(() => Volatile.Read(ref attempts) >= 2), Is.True, "the recovery never tried again");

            rig.Profile.ActiveProfile.GuiderSettings.PHD2ServerHost = "192.0.2.10"; // another guider: this recovery ends

            await Task.Delay(1000);
            Assert.That((rig.Passes, rig.Posted("Guider connection lost")), Is.EqualTo((1, 0)),
                "a recovery that ended because the guider is another one started again, for the old guider or for the new one");
        }
    }
}
