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
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Trigger.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0011 (#1808, slice 2d) - the Sequencer's mount commands (park, unpark, find home, goto,
    /// WaitForSlew, the meridian-flip pier-side hint and Sync) through the command module, against the fake
    /// mount with millisecond timeouts.</summary>
    [TestFixture]
    public class TelescopeCommandTest {

        private static readonly DiscoveredDeviceDto Mount = new(
            UniqueId: "mount-1", Name: "Bench Mount", Type: DeviceType.Telescope,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        // The fake mount sits at 5 h, +30 deg and reports the local-apparent system, so this target is "here".
        private static readonly Coordinates Here = new(Angle.ByHours(5.0), Angle.ByDegree(30.0), Epoch.JNOW);

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public void Publish(EquipmentFaultEvent fault) { lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        private sealed class ListLogger : ILogger<TelescopeService> {
            private readonly List<string> _lines = new();
            public List<string> Lines { get { lock (_lines) { return _lines.ToList(); } } }
            /// <summary>Hears each line before the service goes on.</summary>
            public Action<string>? OnLine { get; set; }
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                var line = $"{logLevel}: {formatter(state, exception)}";
                lock (_lines) { _lines.Add(line); }
                OnLine?.Invoke(line);
            }
        }

        private FaultSink _faults = null!;
        private ListLogger _log = null!;
        private OpenAstroAra.Profile.Profile? _profile;

        [SetUp]
        public void SetUp() {
            _faults = new FaultSink();
            _log = new ListLogger();
        }

        [TearDown]
        public void TearDown() => _profile?.Dispose();

        private async Task<TelescopeService> ConnectedAsync(FakeTelescopeDevice mount, Action<TelescopeService>? configure = null, bool useSideOfPier = false) {
            var profile = _profile = new OpenAstroAra.Profile.Profile();
            // Put the local sidereal time 3 h before the fake mount's 5 h, so a flip to it is expected on the west
            // side while the fake reports east: the pier-side hint is due.
            profile.AstrometrySettings.Longitude = ((2.0 - LstHours() + 24.0) % 24.0) * 15.0;
            profile.MeridianFlipSettings.UseSideOfPier = useSideOfPier;
            var profiles = new Mock<IProfileService>();
            profiles.SetupGet(p => p.ActiveProfile).Returns(profile);
            var svc = new TelescopeService(_log, faults: _faults, profileService: profiles.Object) {
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                DeviceFactory = _ => mount,
            };
            configure?.Invoke(svc);
            await svc.ConnectAsync(new ConnectRequestDto(Mount), null, CancellationToken.None);
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!(((ITelescopeMediator)svc).GetInfo() is { Connected: true, Coordinates: not null })) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out waiting for the connect and the first position");
                await Task.Delay(5);
            }
            return svc;
        }

        private static double LstHours() => SiteAstrometry.LocalSiderealTimeDeg(DateTimeOffset.UtcNow, 0.0) / 15.0;

        // ── Sync: no fault, false on failure, the sequencer's token is ignored (Decision 2026-11-16) ───────

        [Test]
        public async Task Sync_is_false_with_no_fault_when_the_driver_throws() {
            using var mount = new FakeTelescopeDevice { OnSync = () => throw new InvalidOperationException("driver says no") };
            using var svc = await ConnectedAsync(mount);
            Assert.That(await svc.Sync(Here), Is.False);
            Assert.That(mount.Syncs, Is.EqualTo(1));
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task Sync_on_a_mount_without_CanSync_is_false_and_sends_nothing() {
            using var mount = new FakeTelescopeDevice { SyncCapable = false };
            using var svc = await ConnectedAsync(mount);
            Assert.That(await svc.Sync(Here), Is.False);
            Assert.That(mount.Syncs, Is.Zero);
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task Sync_ignores_a_cancelled_sequencer_token() {
            using var mount = new FakeTelescopeDevice();
            using var svc = await ConnectedAsync(mount);
            using var cancelled = new CancellationTokenSource();
            await cancelled.CancelAsync();
            Assert.That(await svc.Sync(Here, cancelled.Token), Is.True);
            Assert.That(mount.Syncs, Is.EqualTo(1));
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_good_Sync_is_true_and_sends_one_sync() {
            using var mount = new FakeTelescopeDevice();
            using var svc = await ConnectedAsync(mount);
            Assert.That(await svc.Sync(Here), Is.True);
            Assert.That(mount.Syncs, Is.EqualTo(1));
        }

        // ── The meridian-flip pier-side hint: best-effort, never a fault, the goto still runs ───────────────

        [Test]
        public async Task A_pier_side_hint_the_mount_refuses_is_logged_and_the_goto_still_runs() {
            using var mount = new FakeTelescopeDevice {
                CanSetPierSideValue = true,
                OnSideOfPierWrite = () => throw new InvalidOperationException("not from this state"),
            };
            using var svc = await ConnectedAsync(mount, useSideOfPier: true);
            Assert.That(await svc.MeridianFlip(Here, CancellationToken.None), Is.True);
            Assert.That(mount.Gotos, Is.EqualTo(1), "the goto runs after a refused hint");
            Assert.That(_log.Lines, Has.Some.Contains("the pier-side hint was refused"));
            Assert.That(_faults.Faults, Is.Empty, "the hint never publishes a fault");
        }

        [Test]
        public async Task A_mount_still_moving_after_the_pier_side_write_logs_it_and_the_goto_still_runs() {
            var written = false;
            var goneTo = false;
            using var mount = new FakeTelescopeDevice { CanSetPierSideValue = true };
            mount.OnSideOfPierWrite = () => Volatile.Write(ref written, true);
            mount.SlewingScript = () => Volatile.Read(ref written) && !Volatile.Read(ref goneTo);
            mount.OnCommand = () => Volatile.Write(ref goneTo, true);
            using var svc = await ConnectedAsync(mount, s => s.SlewSettleMaxPolls = 5, useSideOfPier: true);
            Assert.That(await svc.MeridianFlip(Here, CancellationToken.None), Is.True);
            Assert.That(written, Is.True, "the hint was written");
            Assert.That(mount.Gotos, Is.EqualTo(1), "the goto runs although the mount was still moving");
            Assert.That(_log.Lines, Has.Some.Contains("still moving after the pier-side write"));
            Assert.That(_faults.Faults, Is.Empty, "the hint never publishes a fault");
        }

        // ── The command module's policies (ADR 0011 rule 5): today's numbers, injectable bounds ───────────────

        // Built from the production declarations, so the device type and the required-flag rule under test are
        // the mount's own; only the timings shrink to milliseconds.
        // A test about a call that never returns sets a short hard timeout. The others make calls that return at once, and a
        // short one can run out on a busy machine before such a call has even started.
        private static DeviceCommandPolicy Mounted(int maxPolls = 40, double hardTimeoutMs = 10_000, double pollMs = 1) =>
            TelescopeService.MountOpPolicy with {
                HardTimeout = TimeSpan.FromMilliseconds(hardTimeoutMs),
                PollInterval = TimeSpan.FromMilliseconds(pollMs),
                MaxPolls = maxPolls,
            };

        private static DeviceCommandPolicy Slew(int maxPolls = 40, double hardTimeoutMs = 10_000, double pollMs = 1) =>
            TelescopeService.SlewPolicy with {
                HardTimeout = TimeSpan.FromMilliseconds(hardTimeoutMs),
                PollInterval = TimeSpan.FromMilliseconds(pollMs),
                MaxPolls = maxPolls,
            };

        [Test]
        public void The_mount_op_policy_keeps_todays_timeouts_and_required_motion_flag() {
            Assert.That(TelescopeService.MountOpPolicy, Is.EqualTo(new DeviceCommandPolicy(DeviceType.Telescope,
                TimeSpan.FromMinutes(5), TimeSpan.FromMilliseconds(100), 1800,
                MotionFlagOptional: false, UnreadableReadsBeforeSettled: 0, PublishFaults: true)));
        }

        [Test]
        public void The_slew_policy_is_the_mount_op_policy_with_6000_polls() {
            Assert.That(TelescopeService.SlewPolicy, Is.EqualTo(TelescopeService.MountOpPolicy with { MaxPolls = 6000 }));
        }

        [Test]
        public async Task The_slew_poll_knob_sets_the_slew_policys_poll_count() {
            // #1265: a bench fixture shortens the slew's settle through SlewSettleMaxPolls; it still does.
            using var mount = new FakeTelescopeDevice();
            using var svc = await ConnectedAsync(mount, s => s.SlewSettleMaxPolls = 7);
            Assert.That(svc.SlewCommandPolicy.MaxPolls, Is.EqualTo(7));
            Assert.That(svc.SlewCommandPolicy, Is.EqualTo(TelescopeService.SlewPolicy with { MaxPolls = 7 }));
            Assert.That(svc.CommandPolicy, Is.EqualTo(TelescopeService.MountOpPolicy), "the knob leaves the mount ops alone");
        }

        // ── Hard timeout: a call that never returns is one StallTimeout, and the abandoned call is observed ───

        // The handler is process-wide: count only this call's exception, not a stray task from another test.
        private async Task AssertAbandonedCallObservedAsync(Action<FakeTelescopeDevice, Action> hang, Func<TelescopeService, Task> run, Action<TelescopeService> configure, bool expectFault) {
            const string Marker = "late abandoned mount call (#1808)";
            var unobserved = 0;
            void OnUnobserved(object? s, UnobservedTaskExceptionEventArgs e) {
                if (e.Exception.InnerExceptions.Any(x => x.Message.Contains(Marker, StringComparison.Ordinal))) {
                    Interlocked.Increment(ref unobserved);
                }
            }
            TaskScheduler.UnobservedTaskException += OnUnobserved;
            using var release = new ManualResetEventSlim(false);
            using var thrown = new ManualResetEventSlim(false);
            using var mount = new FakeTelescopeDevice();
            hang(mount, () => { release.Wait(TimeSpan.FromSeconds(60)); thrown.Set(); throw new InvalidOperationException(Marker); });
            using var svc = await ConnectedAsync(mount, configure, useSideOfPier: true);
            try {
                var watch = Stopwatch.StartNew();
                await run(svc);
                // The bound is the policy's 100 ms: waiting out the hung call (released only below) is the old, unbounded wait.
                // The rest up to 30 s is room for a busy machine.
                Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(30)), "the command waited for the hung call");
                Assert.That(_faults.Faults.Select(f => f.Kind), expectFault ? Is.EqualTo(new[] { EquipmentFaultKind.StallTimeout }) : Is.Empty);
                // The abandoned call faults after the verdict; it must be observed, never an unobserved task.
                release.Set();
                Assert.That(thrown.Wait(TimeSpan.FromSeconds(10)), Is.True, "the abandoned call never faulted");
                await Task.Delay(100);
                GC.Collect();
                GC.WaitForPendingFinalizers();
                Assert.That(unobserved, Is.Zero);
                Assert.That(_faults.Faults, expectFault ? Has.Count.EqualTo(1) : Is.Empty);
            } finally {
                release.Set();
                TaskScheduler.UnobservedTaskException -= OnUnobserved;
            }
        }

        [TestCase("park")]
        [TestCase("unpark")]
        [TestCase("findhome")]
        public async Task A_mount_op_call_that_never_returns_fails_with_one_StallTimeout_and_the_abandoned_call_is_observed(string op) {
            await AssertAbandonedCallObservedAsync((m, blocked) => m.OnCommand = blocked, async svc => {
                await Assert.ThrowsAsync<SequenceEntityFailedException>(() => op switch {
                    "park" => svc.ParkTelescope(null!, MoveAsker.Session, CancellationToken.None),
                    "unpark" => svc.UnparkTelescope(null!, CancellationToken.None),
                    _ => svc.FindHome(null!, MoveAsker.Session, CancellationToken.None),
                });
            }, svc => svc.CommandPolicy = Mounted(hardTimeoutMs: 100), expectFault: true);
        }

        // #2067 — the checks before the send can wait on the mount; who asked may have been stopped meanwhile.
        [Test]
        public async Task A_Find_Home_whose_asker_was_stopped_before_the_send_is_not_sent() {
            var sent = 0;
            using var mount = new FakeTelescopeDevice { OnCommand = () => Interlocked.Increment(ref sent) };
            using var svc = await ConnectedAsync(mount);
            using var stopped = new CancellationTokenSource();
            await stopped.CancelAsync();

            await Assert.CatchAsync<OperationCanceledException>(() => svc.FindHome(null!, MoveAsker.Session, stopped.Token));
            await Task.Delay(200); // the call runs on its own thread

            Assert.That(Volatile.Read(ref sent), Is.Zero);
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_goto_call_that_never_returns_fails_with_one_StallTimeout_and_the_abandoned_call_is_observed() {
            await AssertAbandonedCallObservedAsync((m, blocked) => m.OnCommand = blocked, async svc => {
                await Assert.ThrowsAsync<SequenceEntityFailedException>(() => svc.SlewToCoordinatesAsync(Here, MoveAsker.Session, CancellationToken.None));
            }, svc => svc.SlewCommandPolicy = Slew(hardTimeoutMs: 100), expectFault: true);
        }

        [Test]
        public async Task A_Sync_call_that_never_returns_is_false_with_no_fault_and_the_abandoned_call_is_observed() {
            await AssertAbandonedCallObservedAsync((m, blocked) => m.OnSync = blocked, async svc => {
                Assert.That(await svc.Sync(Here), Is.False);
            }, svc => svc.CommandPolicy = Mounted(hardTimeoutMs: 100), expectFault: false);
        }

        [Test]
        public async Task A_pier_side_write_that_never_returns_leaves_a_log_line_and_the_goto_still_runs_with_no_fault() {
            FakeTelescopeDevice? mount = null;
            await AssertAbandonedCallObservedAsync((m, blocked) => { mount = m; m.CanSetPierSideValue = true; m.OnSideOfPierWrite = blocked; }, async svc => {
                _log.OnLine = line => { // the short limit is for the write, not for the goto after it
                    if (line.Contains("the pier-side hint was refused", StringComparison.Ordinal)) { svc.SlewCommandPolicy = Slew(); }
                };
                Assert.That(await svc.MeridianFlip(Here, CancellationToken.None), Is.True);
                // A hard timeout carries its TimeoutException: logged as refused, not as still moving.
                Assert.That(_log.Lines, Has.Some.Contains("the pier-side hint was refused"));
                Assert.That(mount!.Gotos, Is.EqualTo(1), "the goto runs after the abandoned write");
            }, svc => svc.SlewCommandPolicy = Slew(hardTimeoutMs: 100), expectFault: false);
        }

        // ── #2067: a stop while a GoTo is under way ends it at once, and nothing sends the mount off again ───────────

        private static readonly Coordinates There = new(Angle.ByHours(6.0), Angle.ByDegree(40.0), Epoch.JNOW);

        // The real bound is 6000 polls of 100 ms: this one, 60 s, is far over the 15 s the test gives the GoTo to end in.
        private static void KeepTheLongSettleBound(TelescopeService svc) => svc.SlewCommandPolicy = Slew(maxPolls: 6000, pollMs: 10);

        /// <summary>The mount moves from its GoTo until a stop; the test waits here until it does.</summary>
        private static async Task UntilItSlewsAsync(FakeTelescopeDevice mount) {
            var watch = Stopwatch.StartNew();
            while (mount.Gotos + mount.Parks == 0) {
                Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(15)), "no GoTo went out");
                await Task.Delay(5);
            }
        }

        private static void SlewUntilStopped(FakeTelescopeDevice mount) {
            mount.OnSlew = (_, _) => mount.IsSlewing = true;
            mount.OnAbort = () => mount.IsSlewing = false;
        }

        [TestCase(false)]
        [TestCase(true)] // Emergency Stop counts its stop first; its AbortSlew comes seconds later
        public async Task A_GoTo_that_is_stopped_under_way_ends_at_once_as_stopped_with_no_fault(bool countedOnly) {
            using var mount = new FakeTelescopeDevice();
            SlewUntilStopped(mount);
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);

            var goTo = svc.SlewToCoordinatesAsync(There, MoveAsker.Session, CancellationToken.None);
            await UntilItSlewsAsync(mount);
            if (countedOnly) {
                svc.FenceMotion(MountStopReasons.EmergencyStop);
            } else {
                await svc.AbortSlewAsync(CancellationToken.None);
            }

            await Assert.ThatAsync(() => goTo.WaitAsync(TimeSpan.FromSeconds(15)), Throws.InstanceOf<MountStoppedException>());
            Assert.That(mount.Gotos, Is.EqualTo(1));
            Assert.That(_faults.Faults, Is.Empty, "three faults in a row park the mount");
        }

        // #2067 — the stop is counted, the runs are told a moment later, and a plan begins its next GoTo in between.
        [Test]
        public async Task A_plans_GoTo_that_begins_before_the_run_heard_of_Stop_Mount_is_dropped_and_a_persons_is_not() {
            using var mount = new FakeTelescopeDevice { ArrivesAtTarget = true };
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);

            var before = svc.AbortEpoch;
            await MountStopHandler.ExecuteAsync(() => svc.AbortSlewAsync(CancellationToken.None),
                () => {
                    Assert.That((svc.PlanAbortEpoch, svc.AbortEpoch), Is.EqualTo((before, before + 1)), "a routine that begins now ends with the stop");
                    return Assert.ThatAsync(() => svc.SlewToCoordinatesAsync(There, MoveAsker.Session, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(15)),
                        Throws.InstanceOf<MountStoppedException>());
                },
                svc.HoldPlanMovesWhileRunsAreTold);
            Assert.That(mount.Gotos, Is.Zero);
            Assert.That(svc.PlanAbortEpoch, Is.EqualTo(svc.AbortEpoch));

            Assert.That(await svc.SlewToCoordinatesAsync(There, MoveAsker.Session, CancellationToken.None), Is.True, "a plan that was resumed goes on");
            using (svc.HoldPlanMovesWhileRunsAreTold()) {
                await svc.AbortSlewAsync(CancellationToken.None);
                await svc.SlewAsync(new SlewRequestDto(5.5, 12.0), null, CancellationToken.None);
                await UntilTheGoToAsync(mount, 2);
            }
        }

        private static async Task UntilTheGoToAsync(FakeTelescopeDevice mount, int number) {
            var watch = Stopwatch.StartNew();
            while (mount.Gotos < number) {
                Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(15)), "the person's GoTo went out");
                await Task.Delay(5);
            }
        }

        [Test]
        public async Task A_GoTo_of_a_routine_that_began_before_a_stop_is_dropped() {
            using var mount = new FakeTelescopeDevice { ArrivesAtTarget = true };
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);
            var began = svc.AbortEpoch;
            await svc.AbortSlewAsync(CancellationToken.None);

            using (svc.HoldGoTosAfterStopSince(began)) {
                await Assert.ThatAsync(() => svc.SlewToCoordinatesAsync(There, MoveAsker.Center, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(15)),
                    Throws.InstanceOf<MountStoppedException>());
            }
            Assert.That(mount.Gotos, Is.Zero);
            Assert.That(await svc.SlewToCoordinatesAsync(There, MoveAsker.Center, CancellationToken.None), Is.True, "the hold ends with the routine");
        }

        [Test]
        public async Task A_GoTo_whose_plan_paused_before_it_was_sent_is_not_sent() {
            using var mount = new FakeTelescopeDevice { ArrivesAtTarget = true };
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);
            await Assert.ThatAsync(() => svc.SlewToCoordinatesAsync(There, MoveAsker.Session, new CancellationToken(canceled: true)), Throws.InstanceOf<OperationCanceledException>());
            await Task.Delay(100);
            Assert.That(mount.Gotos, Is.Zero);
        }

        // The driver ends the call of a GoTo that is stopped with an error.
        [Test]
        public async Task A_GoTo_whose_call_fails_after_a_stop_is_a_stopped_one_with_no_fault() {
            using var mount = new FakeTelescopeDevice();
            using var stopped = new ManualResetEventSlim();
            mount.OnSlew = (_, _) => { stopped.Wait(TimeSpan.FromSeconds(15)); throw new InvalidOperationException("the slew was aborted"); };
            mount.OnAbort = stopped.Set;
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);

            var goTo = svc.SlewToCoordinatesAsync(There, MoveAsker.Session, CancellationToken.None);
            await UntilItSlewsAsync(mount);
            await svc.AbortSlewAsync(CancellationToken.None);

            await Assert.ThatAsync(() => goTo.WaitAsync(TimeSpan.FromSeconds(15)), Throws.InstanceOf<MountStoppedException>());
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task A_plan_whose_GoTo_is_stopped_under_way_pauses_and_slews_again_only_after_Resume() {
            using var mount = new FakeTelescopeDevice();
            SlewUntilStopped(mount);
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            root.Add(new SlewScopeToRaDec(svc, Mock.Of<IGuiderRole>()) { Coordinates = new InputCoordinates(There) });

            var run = root.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
            await UntilItSlewsAsync(mount);
            await svc.AbortSlewAsync(CancellationToken.None);
            var watch = Stopwatch.StartNew();
            while (!gate.IsPauseRequested) {
                Assert.That(watch.Elapsed, Is.LessThan(TimeSpan.FromSeconds(15)), "the run never paused");
                await Task.Delay(5);
            }
            await Task.Delay(200);
            Assert.That(mount.Gotos, Is.EqualTo(1), "the mount moved again after the stop");

            mount.OnSlew = null;
            mount.ArrivesAtTarget = true;
            gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(30));
            Assert.That(mount.Gotos, Is.EqualTo(2));
        }

        // #2067 — Stop Mount in each step of a plan that moves the mount, on a mount that takes its time to answer the AbortSlew: no
        // other move and no guiding until Resume, no clock of the unattended shutdown (an ordinary pause), and then the step again.
        [Test]
        public async Task After_Stop_Mount_no_step_of_a_plan_moves_the_mount_again_before_Resume(
                [Values("slew", "center", "center again after an autofocus", "center after drift", "park")] string step, [Values(300, 1000)] int abortTakesMs) {
            using var mount = new FakeTelescopeDevice { ArrivesAtTarget = true };
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound);
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var guider = new Mock<IGuiderRole>();
            var focusing = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var focus = new Mock<IAutofocusExecutor>();
            focus.SetupGet(f => f.CurrentFocus).Returns(new FocusPlace(5000, null));
            focus.Setup(f => f.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async () => { focusing.TrySetResult(); await Task.Delay(400); return true; });
            var blurred = step == "center again after an autofocus";
            var centering = new Mock<ICenteringExecutor>();
            centering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (Coordinates target, IProgress<ApplicationStatus> _, CancellationToken token) => {
                    await svc.SlewToCoordinatesAsync(target, MoveAsker.Center, token);
                    return blurred && !focusing.Task.IsCompleted ? new CenteringResult(CenteringStep.Centre, FrameStars.Blurred) : CenteringResult.Ok;
                });
            centering.Setup(c => c.CenterAgainAsync(It.IsAny<Coordinates>(), It.IsAny<double?>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (Coordinates target, double? _, IProgress<ApplicationStatus> _, CancellationToken token) => {
                    await svc.SlewToCoordinatesAsync(target, MoveAsker.Center, token);
                    return CenteringResult.Ok;
                });
            if (!blurred) {
                mount.OnSlew = (_, _) => mount.IsSlewing = true;
            }
            mount.OnAbort = () => { Thread.Sleep(abortTakesMs); mount.IsSlewing = false; };
            Func<Task> plan;
            if (step == "center after drift") {
                var trigger = new CenterAfterDriftTrigger(null, centering.Object) { Coordinates = new InputCoordinates(There) };
                plan = () => trigger.Execute(root, new Progress<ApplicationStatus>(), CancellationToken.None);
            } else {
                root.Add(step switch {
                    "slew" => new SlewScopeToRaDec(svc, guider.Object) { Coordinates = new InputCoordinates(There) },
                    "park" => new ParkScope(svc, guider.Object),
                    _ => new CenterAndRotate(centering.Object, autofocusExecutor: focus.Object) { Coordinates = new InputCoordinates(There) },
                });
                if (blurred) {
                    root.Add(new RunAutofocus(focus.Object)); // the plan uses autofocus
                }
                plan = () => root.Run(new Progress<ApplicationStatus>(), CancellationToken.None);
            }
            if (step == "park") {
                mount.OnCommand = () => mount.IsSlewing = true;
            }

            var run = plan();
            if (blurred) {
                await focusing.Task.WaitAsync(TimeSpan.FromSeconds(15));
            } else {
                await UntilItSlewsAsync(mount);
            }
            var before = (mount.Gotos, mount.Parks);
            await MountStopHandler.ExecuteAsync(() => svc.AbortSlewAsync(CancellationToken.None),
                () => { gate.RequestPause(); return Task.CompletedTask; }, svc.HoldPlanMovesWhileRunsAreTold);
            await Task.Delay(900);

            Assert.That((mount.Gotos, mount.Parks), Is.EqualTo(before), "the mount moved again after the stop");
            Assert.That((mount.IsSlewing, run.IsCompleted, gate.IsPauseRequested), Is.EqualTo((false, false, true)));
            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.User), "any other kind starts the clock whose end parks the mount");
            guider.Verify(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(_faults.Faults, Is.Empty);

            (mount.OnSlew, mount.OnCommand, mount.ReportsArrival) = (null, null, true);
            gate.Resume();
            await run.WaitAsync(TimeSpan.FromSeconds(30));
            Assert.That(mount.Gotos + mount.Parks, Is.EqualTo(before.Gotos + before.Parks + 1), "Resume runs the step again");
        }

        // Some mounts start the flip on the write of the pier side: a stop then ends that move, and the GoTo must not follow it. A stop
        // that overtakes the write is sent again after it, whoever it came from.
        [Test]
        public async Task A_stop_while_the_pier_side_write_moves_the_mount_drops_the_flips_GoTo(
                [Values(MountStopReasons.UserRequest, MountStopReasons.PoseUnverified, "the watchdog")] string by, [Values] bool overtakesIt) {
            using var mount = new FakeTelescopeDevice { CanSetPierSideValue = true };
            SlewUntilStopped(mount);
            using var written = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim(!overtakesIt);
            mount.OnSideOfPierWrite = () => {
                if (overtakesIt) {
                    written.Set();
                    answer.Wait(TimeSpan.FromSeconds(15));
                }
                mount.IsSlewing = true;
                written.Set();
            };
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound, useSideOfPier: true);

            var flip = svc.MeridianFlip(Here, CancellationToken.None);
            Assert.That(written.Wait(TimeSpan.FromSeconds(15)), Is.True, "the pier side was never written");
            if (by == "the watchdog") {
                svc.StopSlew();
                await Poll.UntilAsync(() => Task.FromResult(mount.Aborts >= 1), TimeSpan.FromSeconds(15), "the watchdog's stop", TimeSpan.FromMilliseconds(5));
            } else {
                await svc.AbortSlewAsync(by, CancellationToken.None);
            }
            answer.Set();

            await Assert.ThatAsync(() => flip.WaitAsync(TimeSpan.FromSeconds(15)), Throws.InstanceOf<MountStoppedException>());
            Assert.That(mount.IsSlewing, Is.False);
            Assert.That((mount.Gotos, mount.PierSideWrites), Is.EqualTo((0, 1)));
            Assert.That(mount.Aborts, Is.InRange(overtakesIt ? 2 : 1, 2), "a stop right behind the write may go out twice too");
        }

        // A mount that slews may ignore the write. A stop that overtook an older GoTo is then sent again all the same, and at once.
        [Test]
        public async Task A_flips_pier_side_write_stands_in_for_no_older_GoTo() {
            using var mount = new FakeTelescopeDevice { CanSetPierSideValue = true };
            using var sent = new ManualResetEventSlim();
            using var goToArrives = new ManualResetEventSlim();
            using var written = new ManualResetEventSlim();
            using var writeEnds = new ManualResetEventSlim();
            SlewUntilStopped(mount);
            var slews = mount.OnSlew!;
            mount.OnSlew = (ra, dec) => {
                sent.Set();
                goToArrives.Wait(TimeSpan.FromSeconds(15)); // it hangs on its way
                slews(ra, dec);
            };
            mount.OnSideOfPierWrite = () => {
                written.Set();
                writeEnds.Wait(TimeSpan.FromSeconds(15));
            };
            using var svc = await ConnectedAsync(mount, KeepTheLongSettleBound, useSideOfPier: true);
            await svc.SlewAsync(new SlewRequestDto(8.0, 10.0), idempotencyKey: null, CancellationToken.None);
            Assert.That(sent.Wait(TimeSpan.FromSeconds(15)), Is.True, "the GoTo never went out");
            svc.FenceMotion(MountStopReasons.UserRequest);
            using var stop = new CancellationTokenSource();
            var flip = svc.MeridianFlip(Here, stop.Token);
            Assert.That(written.Wait(TimeSpan.FromSeconds(15)), Is.True, "the pier side was never written");

            goToArrives.Set();

            await Poll.UntilAsync(() => Task.FromResult(mount.Aborts == 1 && !mount.IsSlewing), TimeSpan.FromSeconds(5), "the older GoTo to be stopped", TimeSpan.FromMilliseconds(5));
            await stop.CancelAsync();
            writeEnds.Set();
            await Assert.ThatAsync(() => flip.WaitAsync(TimeSpan.FromSeconds(15)), Throws.Exception);
        }

        // ── Stall: the motion flag never clears ──────────────────────────────────────────────────────────────

        [Test]
        public async Task A_mount_that_keeps_slewing_past_the_bound_is_one_StallTimeout() {
            using var mount = new FakeTelescopeDevice { SlewingScript = () => true, AtParkScript = () => true };
            using var svc = await ConnectedAsync(mount, s => s.CommandPolicy = Mounted(maxPolls: 10));
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => svc.ParkTelescope(null!, MoveAsker.Session, CancellationToken.None));
            Assert.That(ex!.Message, Does.Contain("telescope.park was not confirmed settled within the"));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
        }

        [Test]
        public async Task A_Slewing_that_is_always_unreadable_keeps_polling_and_fails_at_the_bound() {
            // Unpark, not park: an unreadable Slewing leaves the position unverified, which refuses a park (#2085).
            var reads = 0;
            using var mount = new FakeTelescopeDevice {
                AtParkScript = () => false,
                SlewingScript = () => { Interlocked.Increment(ref reads); throw new InvalidOperationException("no Slewing"); },
            };
            using var svc = await ConnectedAsync(mount, s => s.CommandPolicy = Mounted(maxPolls: 12));
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => svc.UnparkTelescope(null!, CancellationToken.None));
            // The motion flag is required (rule 6): an optional one would have settled after five reads.
            Assert.That(reads, Is.GreaterThanOrEqualTo(12));
            Assert.That(_faults.Faults.Count(f => f.Kind == EquipmentFaultKind.StallTimeout), Is.EqualTo(1));
        }

        [Test]
        public async Task A_command_fault_leaves_the_connection_healthy_and_adds_no_degraded_fault() {
            // ADR 0011 rule 7: the stall goes to the fault hub only; the lifecycle's read health never sees it.
            using var mount = new FakeTelescopeDevice { SlewingScript = () => true, AtParkScript = () => true };
            using var svc = await ConnectedAsync(mount, s => s.CommandPolicy = Mounted(maxPolls: 5));
            var before = mount.FailedReads;
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => svc.ParkTelescope(null!, MoveAsker.Session, CancellationToken.None));
            await Task.Delay(150);
            Assert.That(mount.FailedReads, Is.EqualTo(before));
            Assert.That((await svc.GetAsync(CancellationToken.None))?.State, Is.EqualTo(EquipmentConnectionState.Connected));
            Assert.That(_faults.Faults.Select(f => f.Kind), Is.EqualTo(new[] { EquipmentFaultKind.StallTimeout }));
        }

        [Test]
        public async Task A_disconnect_mid_wait_fails_the_command_with_no_fault() {
            using var mount = new FakeTelescopeDevice { SlewingScript = () => true, AtParkScript = () => true };
            using var svc = await ConnectedAsync(mount, s => s.CommandPolicy = Mounted(maxPolls: 2000));
            await Assert.ThrowsAsync<SequenceEntityFailedException>(async () => {
                var park = svc.ParkTelescope(null!, MoveAsker.Session, CancellationToken.None);
                await Task.Delay(30);
                await svc.DisconnectAsync(null, CancellationToken.None);
                await park;
            });
            Assert.That(_faults.Faults, Is.Empty);
        }

        // ── WaitForSlew runs on the slew policy: a mount still moving at the bound is a stall, not a quiet return

        [Test]
        public async Task WaitForSlew_on_a_mount_that_keeps_slewing_is_one_StallTimeout() {
            using var mount = new FakeTelescopeDevice { SlewingScript = () => true };
            using var svc = await ConnectedAsync(mount, s => s.SlewCommandPolicy = Slew(maxPolls: 5));
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => svc.WaitForSlew(CancellationToken.None));
            Assert.That(_faults.Faults.Single().Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
        }

        [Test]
        public async Task WaitForSlew_run_without_op_faults_throws_at_the_bound_and_publishes_nothing() {
            // #1536: Polar Align waits for its slews inside RunWithoutOpFaultsAsync; the stall is its own to report.
            using var mount = new FakeTelescopeDevice { SlewingScript = () => true };
            using var svc = await ConnectedAsync(mount, s => s.SlewCommandPolicy = Slew(maxPolls: 5));
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() => TelescopeService.RunWithoutOpFaultsAsync(async () => {
                await svc.WaitForSlew(CancellationToken.None);
                return true;
            }));
            Assert.That(_faults.Faults, Is.Empty);
        }

        [Test]
        public async Task WaitForSlew_on_a_mount_that_is_not_slewing_returns_and_publishes_nothing() {
            using var mount = new FakeTelescopeDevice();
            using var svc = await ConnectedAsync(mount, s => s.SlewCommandPolicy = Slew());
            await svc.WaitForSlew(CancellationToken.None);
            Assert.That(_faults.Faults, Is.Empty);
        }
    }
}
