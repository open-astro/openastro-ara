#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.SafetyMonitor;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1545 — the Sequencer steps that protect the gear, on the real safety monitor service over a fake monitor.
    /// Only a connected monitor whose last read said safe is safe (ADR 0011 rule 3); anything else is not.</summary>
    [TestFixture]
    public class SafetyMonitorRoleTest {

        public enum Situation {
            NothingSelected,
            Connecting,
            ConnectFailed,
            ConnectedAndNotReadYet,
            ReadsSafe,
            ReadsUnsafe,
            ReadFailedAfterSafe,
            StoppedAnsweringAfterSafe,
            DisconnectedAfterSafe,
            ReconnectedAfterSafeAndNotReadYet,
            RemovedAfterSafe,
            DaemonStoppedAfterSafe,
        }

        private static readonly DiscoveredDeviceDto Monitor = new(
            UniqueId: "monitor-1", Name: "Bench Monitor", Type: DeviceType.SafetyMonitor,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        // Set at the end of a test: no fake holds a call after it.
        private ManualResetEventSlim _hold = null!;
        private FakeSafetyMonitorDevice? _device;
        private Action<FakeSafetyMonitorDevice> _prepare = null!;
        private SafetyMonitorService _service = null!;

        [SetUp]
        public void SetUp() {
            _hold = new ManualResetEventSlim(false);
            _device = null;
            _prepare = _ => { };
            _service = new SafetyMonitorService {
                RefreshPeriod = TimeSpan.FromMilliseconds(10),
                DeviceFactory = _ => {
                    var device = new FakeSafetyMonitorDevice();
                    _prepare(device);
                    return _device = device;
                },
            };
        }

        [TearDown]
        public void TearDown() {
            _hold.Set();
            _service.Dispose();
            _device?.Dispose();
            _hold.Dispose();
        }

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(5);
            }
        }

        private EquipmentConnectionState? State => _service.GetAsync(CancellationToken.None).Result?.State;

        private Task<OperationAcceptedDto> DialAsync() => _service.ConnectAsync(new ConnectRequestDto(Monitor), null, CancellationToken.None);

        private async Task ConnectedAsync(bool safe) {
            _prepare = d => d.Safe = safe;
            await DialAsync();
            await WaitForAsync(() => _service.HasCleanReadSinceConnect, "the first clean read");
        }

        private async Task ConnectedAndNotReadYetAsync() {
            _prepare = d => d.HoldReads = _hold;
            await DialAsync();
            await WaitForAsync(() => State == EquipmentConnectionState.Connected, "the connect");
        }

        private async Task ReachAsync(Situation situation) {
            switch (situation) {
                case Situation.NothingSelected:
                    return;
                case Situation.Connecting:
                    using (var dialing = new ManualResetEventSlim(false)) {
                        _prepare = d => d.Trace = _ => { dialing.Set(); _hold.Wait(TimeSpan.FromSeconds(10)); };
                        await DialAsync();
                        Assert.That(dialing.Wait(TimeSpan.FromSeconds(10)), Is.True, "the connect did not start");
                    }
                    Assert.That(State, Is.EqualTo(EquipmentConnectionState.Connecting));
                    return;
                case Situation.ConnectFailed:
                    _prepare = _ => throw new InvalidOperationException("connection refused");
                    await DialAsync();
                    await WaitForAsync(() => State == EquipmentConnectionState.Error, "the failed connect");
                    return;
                case Situation.ConnectedAndNotReadYet:
                    await ConnectedAndNotReadYetAsync();
                    return;
                case Situation.ReadsUnsafe:
                    await ConnectedAsync(safe: false);
                    return;
            }
            await ConnectedAsync(safe: true);
            Assert.That(_service.GetReading(), Is.EqualTo(SafetyReading.Safe), "the monitor was safe before");
            switch (situation) {
                case Situation.ReadFailedAfterSafe:
                    _device!.ReadFails = true;
                    await WaitForAsync(() => State == EquipmentConnectionState.Error, "the failed read");
                    return;
                case Situation.StoppedAnsweringAfterSafe:
                    _device!.Answers = false;
                    await WaitForAsync(() => State == EquipmentConnectionState.Error, "the failed probe");
                    return;
                case Situation.DisconnectedAfterSafe:
                    await _service.DisconnectAsync(null, CancellationToken.None);
                    return;
                case Situation.ReconnectedAfterSafeAndNotReadYet:
                    await _service.DisconnectAsync(null, CancellationToken.None);
                    await ConnectedAndNotReadYetAsync();
                    return;
                case Situation.RemovedAfterSafe:
                    await _service.DisconnectAsync(null, CancellationToken.None);
                    Assert.That(await _service.ForgetAsync(CancellationToken.None), Is.True);
                    return;
                case Situation.DaemonStoppedAfterSafe:
                    _service.Dispose();
                    return;
            }
        }

        // The table of the old interface, taken before it went: (Connected, IsSafe) of each situation was
        // (false, false) for NotConnected, (true, false) for Unsafe and (true, true) for Safe.
        [TestCase(Situation.NothingSelected, SafetyReading.NotConnected)]
        [TestCase(Situation.Connecting, SafetyReading.NotConnected)]
        [TestCase(Situation.ConnectFailed, SafetyReading.NotConnected)]
        [TestCase(Situation.ConnectedAndNotReadYet, SafetyReading.Unsafe)]
        [TestCase(Situation.ReadsSafe, SafetyReading.Safe)]
        [TestCase(Situation.ReadsUnsafe, SafetyReading.Unsafe)]
        [TestCase(Situation.ReadFailedAfterSafe, SafetyReading.NotConnected)]
        [TestCase(Situation.StoppedAnsweringAfterSafe, SafetyReading.NotConnected)]
        [TestCase(Situation.DisconnectedAfterSafe, SafetyReading.NotConnected)]
        [TestCase(Situation.ReconnectedAfterSafeAndNotReadYet, SafetyReading.Unsafe)]
        [TestCase(Situation.RemovedAfterSafe, SafetyReading.NotConnected)]
        [TestCase(Situation.DaemonStoppedAfterSafe, SafetyReading.NotConnected)]
        public async Task The_step_and_the_two_loops_read_safe_only_after_a_good_read_of_a_connected_monitor(Situation situation, SafetyReading expected) {
            await ReachAsync(situation);
            var wait = new WaitUntilSafe(_service);
            var whileSafe = new SafetyMonitorCondition(_service);
            var whileUnsafe = new LoopWhileUnsafe(_service);

            Assert.Multiple(() => {
                Assert.That(_service.GetReading(), Is.EqualTo(expected));

                var connected = expected != SafetyReading.NotConnected;
                Assert.That(wait.Validate(), Is.EqualTo(connected), "the check of Wait until safe asks for a connected monitor");
                Assert.That(wait.Issues, Has.Count.EqualTo(connected ? 0 : 1));
                Assert.That(wait.IsSafe, Is.EqualTo(expected == SafetyReading.Safe));

                foreach (var loop in new[] { whileSafe, whileUnsafe }) {
                    Assert.That(loop.Validate(), Is.True, "a loop is evaluated also without a monitor");
                    Assert.That(loop.Issues, Has.Count.EqualTo(connected ? 0 : 1));
                    Assert.That(loop.IsSafe, Is.EqualTo(expected == SafetyReading.Safe));
                }
                Assert.That(whileSafe.Check(null, null), Is.EqualTo(expected == SafetyReading.Safe), "Loop while safe goes on");
                Assert.That(whileUnsafe.Check(null, null), Is.EqualTo(expected != SafetyReading.Safe), "Loop while unsafe goes on");
            });
        }

        [TestCase(Situation.ReadsSafe, true)]
        [TestCase(Situation.ReadsUnsafe, false)]
        [TestCase(Situation.NothingSelected, false)]
        [TestCase(Situation.ConnectedAndNotReadYet, false)]
        [TestCase(Situation.ReadFailedAfterSafe, false)]
        [TestCase(Situation.StoppedAnsweringAfterSafe, false)]
        [TestCase(Situation.DaemonStoppedAfterSafe, false)]
        public async Task Wait_until_safe_ends_by_itself_only_when_the_monitor_reads_safe(Situation situation, bool ends) {
            await ReachAsync(situation);
            using var stop = new CancellationTokenSource();
            var polls = 0;
            // The step reports "waiting" once for each not-safe reading.
            var progress = new CountedProgress(() => Interlocked.Increment(ref polls));

            var run = new WaitUntilSafe(_service) { WaitInterval = TimeSpan.FromMilliseconds(5) }.Execute(progress, stop.Token);

            if (ends) {
                await run.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(polls, Is.Zero);
                return;
            }
            await WaitForAsync(() => run.IsCompleted || Volatile.Read(ref polls) >= 5, "five readings");
            Assert.That(run.IsCompleted, Is.False, "the step let the plan go on");
            await stop.CancelAsync();
            await Assert.ThatAsync(() => run, Throws.InstanceOf<OperationCanceledException>());
        }

        [Test]
        public async Task Wait_until_safe_ends_when_an_unsafe_monitor_turns_safe() {
            await ConnectedAsync(safe: false);
            var polls = 0;
            var run = new WaitUntilSafe(_service) { WaitInterval = TimeSpan.FromMilliseconds(5) }
                .Execute(new CountedProgress(() => Interlocked.Increment(ref polls)), CancellationToken.None);
            await WaitForAsync(() => Volatile.Read(ref polls) >= 2, "the step to wait");

            _device!.Safe = true;

            await run.WaitAsync(TimeSpan.FromSeconds(10));
        }

        // A stored plan names the step by its type, in Ara's words or in NINA's.
        [TestCase("OpenAstroAra")]
        [TestCase("NINA")]
        public async Task A_stored_wait_until_safe_step_loads_and_reads_the_live_monitor(string origin) {
            await ConnectedAsync(safe: false);
            var json = $$"""
            {
              "$type": "{{origin}}.Sequencer.Container.SequentialContainer, {{origin}}.Sequencer",
              "Strategy": { "$type": "{{origin}}.Sequencer.Container.ExecutionStrategy.SequentialStrategy, {{origin}}.Sequencer" },
              "Name": "Root", "Conditions": [], "Triggers": [],
              "Items": [ { "$type": "{{origin}}.Sequencer.SequenceItem.SafetyMonitor.WaitUntilSafe, {{origin}}.Sequencer" } ]
            }
            """;
            var root = new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults(_service)).Deserialize(json);

            var step = (WaitUntilSafe)((SequentialContainer)root).Items.Single();
            Assert.That(step.Validate(), Is.True, "the monitor is connected");
            Assert.That(step.IsSafe, Is.False);

            _device!.Safe = true;
            await WaitForAsync(() => step.Validate() && step.IsSafe, "the live monitor to read safe through the step");
        }

        private static SequentialContainer Block(SequenceRootContainer root) => (SequentialContainer)root.Items.Single();

        private SequenceRootContainer StoredBlock(string origin, string loop, string item) {
            var strategy = $$"""{ "$type": "{{origin}}.Sequencer.Container.ExecutionStrategy.SequentialStrategy, {{origin}}.Sequencer" }""";
            var root = (SequenceRootContainer)new SequenceJsonConverter(HeadlessSequencerFactory.WithDefaults(_service)).Deserialize($$"""
            {
              "$type": "{{origin}}.Sequencer.Container.SequenceRootContainer, {{origin}}.Sequencer",
              "Strategy": {{strategy}}, "Name": "Root", "Conditions": [], "Triggers": [],
              "Items": [ {
                "$type": "{{origin}}.Sequencer.Container.SequentialContainer, {{origin}}.Sequencer",
                "Strategy": {{strategy}}, "Name": "Guarded", "Triggers": [],
                "Conditions": [ { "$type": "{{origin}}.Sequencer.Conditions.{{loop}}, {{origin}}.Sequencer" } ],
                "Items": [ { "$type": "{{origin}}.Sequencer.SequenceItem.Utility.{{item}}, {{origin}}.Sequencer" } ]
              } ]
            }
            """);
            ((SequenceCondition)Block(root).Conditions.Single()).ConditionWatchdog!.Delay = TimeSpan.FromMilliseconds(10);
            return root;
        }

        [TestCase("OpenAstroAra", "SafetyMonitorCondition", true)]
        [TestCase("NINA", "SafetyMonitorCondition", true)]
        [TestCase("OpenAstroAra", "LoopWhileUnsafe", false)]
        [TestCase("NINA", "LoopWhileUnsafe", false)]
        public async Task A_stored_safety_loop_repeats_its_block_until_the_live_monitor_turns(string origin, string loop, bool goesOnWhenSafe) {
            await ConnectedAsync(safe: goesOnWhenSafe);
            var root = StoredBlock(origin, loop, "Annotation");

            var run = root.Run(new CountedProgress(() => { }), CancellationToken.None);
            await WaitForAsync(() => run.IsCompleted || Block(root).Iterations >= 3, "three rounds");
            Assert.That(run.IsCompleted, Is.False, "the block goes on");

            _device!.Safe = !goesOnWhenSafe;
            await run.WaitAsync(TimeSpan.FromSeconds(10));
        }

        [TestCase("SafetyMonitorCondition", Situation.ReadsUnsafe)]
        [TestCase("SafetyMonitorCondition", Situation.NothingSelected)]
        [TestCase("SafetyMonitorCondition", Situation.StoppedAnsweringAfterSafe)]
        [TestCase("LoopWhileUnsafe", Situation.ReadsSafe)]
        public async Task A_stored_safety_loop_that_is_not_met_leaves_its_block_out(string loop, Situation situation) {
            await ReachAsync(situation);
            var root = StoredBlock("NINA", loop, "Annotation");
            Assert.That(Block(root).Conditions.Single().GetType().Name, Is.EqualTo(loop));

            await root.Run(new CountedProgress(() => { }), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(Block(root).Iterations, Is.Zero);
        }

        [Test]
        public async Task A_stored_loop_while_safe_stops_the_step_in_progress_when_the_monitor_turns_unsafe() {
            await ConnectedAsync(safe: true);
            var root = StoredBlock("NINA", "SafetyMonitorCondition", "WaitForTimeSpan");
            ((WaitForTimeSpan)Block(root).Items.Single()).Time = 600;

            var run = root.Run(new CountedProgress(() => { }), CancellationToken.None);
            await WaitForAsync(() => Block(root).Items.Single().Status == SequenceEntityStatus.RUNNING, "the wait to start");
            _device!.Safe = false;

            await run.WaitAsync(TimeSpan.FromSeconds(10));
        }

        [Test]
        public void A_plan_built_without_a_monitor_reads_not_connected() {
            var step = HeadlessSequencerFactory.WithDefaults().GetItem<WaitUntilSafe>();

            Assert.That(step.Validate(), Is.False);
            Assert.That(step.IsSafe, Is.False);
            Assert.That(step.Issues, Has.Count.EqualTo(1));
        }

        private sealed class CountedProgress(Action report) : IProgress<ApplicationStatus> {
            public void Report(ApplicationStatus value) => report();
        }
    }
}
