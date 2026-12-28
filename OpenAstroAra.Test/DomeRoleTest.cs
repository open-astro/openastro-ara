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
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Dome;
using OpenAstroAra.Sequencer.Validations;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0023 (#1545): the Sequencer's dome is <see cref="IDomeRole"/>, and the daemon's own routines use
    /// <see cref="IDomePort"/>. What the dome did not say is unknown, and a command that was not done never counts as done.</summary>
    [TestFixture]
    public class DomeRoleTest {

        private static readonly ConnectRequestDto Bench = new(new DiscoveredDeviceDto(
            "Dome-1", "Bench Dome", DeviceType.Dome, "127.0.0.1", "127.0.0.1", 11111, 0, false));

        private sealed class FaultSink : IEquipmentFaultSink {
            private int _count;
            public int Count => Volatile.Read(ref _count);
            public void Publish(EquipmentFaultEvent fault) => Interlocked.Increment(ref _count);
        }

        private static async Task WaitForAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), $"timed out waiting for {what}");
                await Task.Delay(5);
            }
        }

        private static async Task<DomeService> ConnectedAsync(FakeDomeDevice dome, IEquipmentFaultSink? faults = null) {
            var svc = new DomeService(faults: faults) {
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                DeviceFactory = _ => dome,
                CommandPolicy = DomeService.DomePolicy with { PollInterval = TimeSpan.FromMilliseconds(1), MaxPolls = 40 },
            };
            await svc.ConnectAsync(Bench, null, CancellationToken.None);
            await WaitForAsync(() => svc.IsCleanlyConnected, "the dome's first clean read");
            return svc;
        }

        private static Task Run(OpenAstroAra.Sequencer.SequenceItem.SequenceItem step) =>
            step.Execute(new Progress<ApplicationStatus>(), CancellationToken.None);

        private static (Func<Task> Run, string NotDone)[] Commands(DomeService dome) => [
            (() => Run(new OpenDomeShutter(dome)), "The dome shutter was not opened"),
            (() => Run(new CloseDomeShutter(dome)), "The dome shutter was not closed"),
            (() => Run(new ParkDome(dome)), "The dome was not parked"),
            (() => Run(new FindHomeDome(dome)), "The dome did not go to its home position"),
            (() => Run(new SlewDomeAzimuth(dome) { AzimuthDegrees = 90 }), "The dome did not turn to 90°"),
            (() => dome.EnableFollowingAsync(CancellationToken.None), "The dome could not start to follow the mount"),
        ];

        [Test]
        public async Task A_sequencer_built_without_a_dome_refuses_its_steps() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            foreach (var step in new OpenAstroAra.Sequencer.SequenceItem.SequenceItem[] {
                    factory.GetItem<OpenDomeShutter>()!, factory.GetItem<CloseDomeShutter>()!, factory.GetItem<ParkDome>()!,
                    factory.GetItem<FindHomeDome>()!, factory.GetItem<SlewDomeAzimuth>()! }) {
                Assert.That(((IValidatable)step).Validate(), Is.False, step.GetType().Name);
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => Run(step), step.GetType().Name);
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported), step.GetType().Name);
            }
        }

        [Test]
        public async Task A_dome_that_is_not_connected_refuses_every_command_and_says_why() {
            using var svc = new DomeService();
            foreach (var (run, notDone) in Commands(svc)) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => run(), notDone);
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotConnected), notDone);
                Assert.That(ex.Message, Is.EqualTo(notDone + ": the dome is not connected."));
            }
        }

        // The weather reaction must not take a daemon that stops for a rig without a dome.
        [Test]
        public void A_dome_that_is_not_connected_says_nothing_and_after_the_daemon_stopped_it_is_not_seen() {
            var svc = new DomeService();
            Assert.That((svc.GetReading(), svc.GetStatus()), Is.EqualTo((default(DomeReading), new DomeStatus(EquipmentConnectionState.Disconnected))));
            svc.Dispose();
            Assert.That((svc.GetReading(), svc.GetStatus()), Is.EqualTo((default(DomeReading), new DomeStatus(EquipmentConnectionState.Error))));
        }

        [Test]
        public async Task What_the_dome_has_not_said_yet_is_unknown() {
            using var release = new ManualResetEventSlim(false);
            using var dome = new FakeDomeDevice { SlewingScript = () => { release.Wait(TimeSpan.FromSeconds(10)); return false; } };
            using var svc = new DomeService { DeviceFactory = _ => dome };
            try {
                await svc.ConnectAsync(Bench, null, CancellationToken.None);
                await WaitForAsync(() => svc.GetReading().Connected, "the connect");

                Assert.That(svc.GetReading(), Is.EqualTo(new DomeReading(true)));
                Assert.That(svc.GetStatus(), Is.EqualTo(new DomeStatus(EquipmentConnectionState.Connected, "Bench Dome")));
            } finally {
                release.Set();
            }
            await WaitForAsync(() => svc.GetReading() == new DomeReading(true, DomeShutter.Closed, true, true), "the dome's answers");
            Assert.That(svc.GetStatus(), Is.EqualTo(new DomeStatus(EquipmentConnectionState.Connected, "Bench Dome", DomeShutter.Closed, true, true, 180, false)));
        }

        [Test]
        public async Task An_answer_that_failed_is_asked_for_again() {
            var asked = 0;
            using var dome = new FakeDomeDevice {
                CanSetShutterScript = () => Interlocked.Increment(ref asked) > 3 ? true : throw new InvalidOperationException("no answer"),
            };
            using var svc = await ConnectedAsync(dome);

            await WaitForAsync(() => svc.GetStatus().CanSetShutter == true, "the answer");
        }

        [TestCase(double.NaN)]
        [TestCase(double.PositiveInfinity)]
        public async Task An_azimuth_that_is_no_number_is_unknown(double said) {
            using var dome = new FakeDomeDevice { StandsAt = said };
            using var svc = await ConnectedAsync(dome);

            Assert.That(svc.GetStatus().AzimuthDeg, Is.Null);
            Assert.That((await svc.GetAsync(CancellationToken.None))!.Runtime.AzimuthDeg, Is.Null);
        }

        [TestCase(AscomShutter.Open, DomeShutter.Open)]
        [TestCase(AscomShutter.Closed, DomeShutter.Closed)]
        [TestCase(AscomShutter.Opening, DomeShutter.Opening)]
        [TestCase(AscomShutter.Closing, DomeShutter.Closing)]
        [TestCase(AscomShutter.Error, DomeShutter.Error)]
        [TestCase((AscomShutter)9, DomeShutter.Unknown)]
        [TestCase(null, DomeShutter.Unknown)]
        public async Task The_shutter_reads_what_the_dome_says_and_nothing_else(AscomShutter? said, DomeShutter reads) {
            using var dome = new FakeDomeDevice { ShutterScript = () => said ?? throw new InvalidOperationException("no answer") };
            using var svc = await ConnectedAsync(dome);

            Assert.That(svc.GetReading().Shutter, Is.EqualTo(reads));
        }

        // The step runs, and afterwards the shutter reads otherwise: somebody moved it, or it does not say.
        [Test]
        public async Task A_shutter_that_does_not_read_open_or_closed_after_its_step_fails_the_step([Values] DomeShutter reads) {
            var dome = new Mock<IDomeRole>();
            dome.Setup(d => d.GetReading()).Returns(new DomeReading(true, reads));
            foreach (var (step, wanted) in new (OpenAstroAra.Sequencer.SequenceItem.SequenceItem, DomeShutter)[] {
                    (new OpenDomeShutter(dome.Object), DomeShutter.Open), (new CloseDomeShutter(dome.Object), DomeShutter.Closed) }) {
                if (reads == wanted) {
                    await Assert.DoesNotThrowAsync(() => Run(step));
                } else {
                    var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => Run(step));
                    Assert.That(ex!.Message, Does.EndWith("Current shutter state: " + reads));
                }
            }
        }

        [Test]
        public async Task A_dome_that_says_it_cannot_refuses_the_command_and_gets_nothing_but_a_close() {
            var sent = 0;
            var faults = new FaultSink();
            using var dome = new FakeDomeDevice {
                CanSetShutterScript = () => false, CanSetAzimuth = false, CanRest = false, OnCommand = () => Interlocked.Increment(ref sent),
            };
            using var svc = await ConnectedAsync(dome, faults);
            using var follower = new DomeFollower(svc, Mock.Of<ITelescopeMediator>(), Mock.Of<OpenAstroAra.Equipment.Interfaces.IDomeSynchronization>(),
                Mock.Of<OpenAstroAra.Profile.Interfaces.IProfileService>(), new InMemoryProfileStore());

            foreach (var (run, notDone) in Commands(svc).Where(c => !c.NotDone.Contains("closed", StringComparison.Ordinal))) {
                var ex = await Assert.ThrowsAsync<EquipmentRefusedException>(() => run(), notDone);
                Assert.That(ex!.Cause, Is.EqualTo(EquipmentRefusalCause.NotSupported), notDone);
                Assert.That(ex.Message, Does.StartWith(notDone + ": it says that it cannot "));
            }
            Assert.That((Volatile.Read(ref sent), faults.Count), Is.EqualTo((0, 0)));

            await Run(new CloseDomeShutter(svc)); // an open dome in the rain is worse than a try
            Assert.That(Volatile.Read(ref sent), Is.EqualTo(1));
        }

        // Neither step runs yet, as before, but the reason is no longer that the dome cannot do it.
        [Test]
        public void A_dome_step_does_not_say_that_the_dome_cannot_before_the_dome_said_so() {
            var dome = Mock.Of<IDomeRole>(d => d.GetReading() == new DomeReading(true, DomeShutter.Closed, null, null));
            var turn = new SlewDomeAzimuth(dome);
            var home = new FindHomeDome(dome);

            Assert.That((turn.Validate(), home.Validate()), Is.EqualTo((false, false)));
            Assert.That(turn.Issues.Concat(home.Issues), Has.Exactly(2).Items.And.All.Contain("has not said yet"));
        }
    }
}
