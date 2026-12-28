#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using Microsoft.AspNetCore.Http.HttpResults;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2367 — a person's GoTo reaches the mount in the frame the mount reports, as a plan's GoTo does. It went out in JNOW
    /// unchanged, so a mount that reports J2000 stopped about a third of a degree off the target. A sync that names no epoch is in
    /// the mount's own frame already and is never converted.
    /// </summary>
    [TestFixture]
    public class TelescopePersonGotoFrameTest {

        /// <summary>M 31.</summary>
        private static readonly Coordinates Target = new(0.7123, 41.2687, Epoch.J2000, Coordinates.RAType.Hours);

        /// <summary>The RA of the GoTo asked for later, alone at the mount.</summary>
        private static readonly double[] TheSecond = [6.5];

        private const EquatorialCoordinateType OfDate = EquatorialCoordinateType.Topocentric;
        private const EquatorialCoordinateType J2000 = EquatorialCoordinateType.J2000;

        /// <summary>What the person's side of the app sends: the target in JNOW, with no epoch named.</summary>
        private static SlewRequestDto FromTheSky() {
            TelescopeAltAzSlewTest.RequireAstrometryNatives();
            var now = Target.Transform(Epoch.JNOW);
            return new SlewRequestDto(now.RA, now.Dec);
        }

        private static async Task<(FakeMountRig Rig, ConcurrentQueue<(double Ra, double Dec)> Sent)> MountAsync(
                EquatorialCoordinateType frame, RigOccupancy? occupancy = null, Action<FakeTelescopeDevice>? configure = null, IWsBroadcaster? ws = null) {
            var sent = new ConcurrentQueue<(double Ra, double Dec)>();
            var rig = await FakeMountRig.ConnectAsync(occupancy: occupancy, ws: ws, configure: f => {
                f.CoordinateSystem = frame;
                f.OnSlew = (ra, dec) => sent.Enqueue((ra, dec));
                f.SyncMovesReading = true;
                configure?.Invoke(f);
            });
            return (rig, sent);
        }

        private static async Task<(double Ra, double Dec)> SentByAsync(EquatorialCoordinateType frame, Func<TelescopeService, Task> goTo, RigOccupancy? occupancy = null) {
            var (rig, sent) = await MountAsync(frame, occupancy);
            using var _ = rig;
            await goTo(rig.Service);
            await rig.SlewedAsync();
            return sent.Single();
        }

        private static void AssertSamePlace((double Ra, double Dec) sent, (double Ra, double Dec) wanted, string because) =>
            Assert.Multiple(() => {
                Assert.That(sent.Ra, Is.EqualTo(wanted.Ra).Within(1e-6), because);
                Assert.That(sent.Dec, Is.EqualTo(wanted.Dec).Within(1e-5), because);
            });

        [Test]
        public async Task A_persons_GoTo_and_a_plans_to_one_target_send_the_mount_to_the_same_place([Values(OfDate, J2000)] EquatorialCoordinateType frame) {
            var asked = FromTheSky();

            var person = await SentByAsync(frame, svc => svc.SlewAsync(asked, null, CancellationToken.None));
            var guidingStep = await SentByAsync(frame, svc => svc.SlewWhileHoldingAsync(asked, RigOccupancy.GuidingStep, CancellationToken.None), HeldBy.Mount(RigOccupancy.GuidingStep));
            var plan = await SentByAsync(frame, svc => svc.SlewToCoordinatesAsync(Target, MoveAsker.Session, CancellationToken.None));

            AssertSamePlace(person, plan, "a person's GoTo");
            AssertSamePlace(guidingStep, plan, "the Guiding step's GoTo");
            AssertSamePlace(plan, frame == J2000 ? (Target.RA, Target.Dec) : (asked.RightAscensionHours, asked.DeclinationDegrees), "the target, as this mount counts");
        }

        [Test]
        public async Task A_GoTo_that_names_J2000_goes_where_the_one_in_JNOW_goes([Values(OfDate, J2000)] EquatorialCoordinateType frame) {
            var asked = FromTheSky();

            var ofDate = await SentByAsync(frame, svc => svc.SlewAsync(asked with { Epoch = "JNOW" }, null, CancellationToken.None));
            var catalogue = await SentByAsync(frame, svc => svc.SlewAsync(new SlewRequestDto(Target.RA, Target.Dec, Epoch: "J2000"), null, CancellationToken.None));

            AssertSamePlace(catalogue, ofDate, "one target, named in two frames");
        }

        [Test]
        public async Task A_GoTo_with_no_epoch_keeps_its_numbers_on_a_mount_of_date([Values(OfDate, EquatorialCoordinateType.Other)] EquatorialCoordinateType frame) {
            var sent = await SentByAsync(frame, svc => svc.SlewAsync(new SlewRequestDto(5.5, -12.25), null, CancellationToken.None));

            Assert.That(sent.Ra, Is.EqualTo(5.5).Within(1e-9));
            Assert.That(sent.Dec, Is.EqualTo(-12.25).Within(1e-9));
        }

        [Test]
        public async Task A_sync_with_no_epoch_reaches_the_mount_with_its_numbers_unchanged([Values(OfDate, J2000)] EquatorialCoordinateType frame) {
            var (rig, _) = await MountAsync(frame);
            using var __ = rig;

            await rig.Service.SlewAsync(new SlewRequestDto(5.5, -12.25, Sync: true), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => rig.Fake.Syncs > 0, "the sync at the mount");

            Assert.That((rig.Fake.Ra, rig.Fake.Dec), Is.EqualTo((5.5, -12.25)), "the app converted its solve already");
        }

        [Test]
        public async Task A_sync_that_names_its_epoch_is_put_in_the_frame_of_the_mount() {
            var asked = FromTheSky();
            var (rig, _) = await MountAsync(J2000);
            using var __ = rig;

            await rig.Service.SlewAsync(asked with { Sync = true, Epoch = "JNOW" }, null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => rig.Fake.Syncs > 0, "the sync at the mount");

            AssertSamePlace((rig.Fake.Ra, rig.Fake.Dec), (Target.RA, Target.Dec), "the sync");
        }

        [Test]
        public async Task The_slew_event_says_the_place_the_mount_was_sent_to() {
            var asked = FromTheSky();
            var ws = new CapturingBroadcaster();
            var (rig, sent) = await MountAsync(J2000, configure: f => f.OnCommand = () => f.IsSlewing = true, ws: ws);
            using var _ = rig;

            await rig.Service.SlewAsync(asked, null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => ws.Events.Any(e => e.EventType == "telescope.slew_started"), "the slew event");

            var started = ws.Events.First(e => e.EventType == "telescope.slew_started").Payload;
            Assert.That((started.GetProperty("target_ra_hours").GetDouble(), started.GetProperty("target_dec_degrees").GetDouble()), Is.EqualTo(sent.Single()),
                "the event gives the mount's position beside it, so both are in one frame");
        }

        [Test]
        public async Task A_GoTo_or_a_sync_to_be_converted_is_declined_while_the_mounts_frame_cannot_be_read() {
            var readable = false;
            var (rig, sent) = await MountAsync(OfDate, configure: f => f.FrameRead = () => Volatile.Read(ref readable) ? OfDate : throw new InvalidOperationException("no answer"));
            using var _ = rig;

            var goTo = await Assert.ThrowsAsync<RefusalException>(() => rig.Service.SlewAsync(new SlewRequestDto(5.5, -12.25), null, CancellationToken.None));
            var sync = await Assert.ThrowsAsync<RefusalException>(() => rig.Service.SlewAsync(new SlewRequestDto(5.5, -12.25, Sync: true, Epoch: "J2000"), null, CancellationToken.None));
            await rig.Service.SlewAsync(new SlewRequestDto(5.5, -12.25, Sync: true), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => rig.Fake.Syncs > 0, "the sync that needs no frame");
            Volatile.Write(ref readable, true);
            await rig.Service.SlewAsync(new SlewRequestDto(6.5, -12.25), null, CancellationToken.None);
            await rig.SlewedAsync();

            Assert.Multiple(() => {
                Assert.That(goTo!.Cause, Is.EqualTo(RefusalCatalog.MountFrameUnknown));
                Assert.That(goTo.Message, Does.Contain("the GoTo was not sent"));
                Assert.That(sync!.Cause, Is.EqualTo(RefusalCatalog.MountFrameUnknown));
                Assert.That(sync.Message, Does.Contain("the sync was not sent"));
                Assert.That(rig.Fake.Syncs, Is.EqualTo(1));
                Assert.That(sent.Select(s => Math.Round(s.Ra, 6)), Is.EqualTo(TheSecond), "only the GoTo asked for once the frame could be read");
            });
        }

        // The read may take seconds right after a connect. The person pressed Stop after Go to: nothing may move.
        [Test]
        public async Task A_stop_while_the_mounts_frame_is_read_drops_the_GoTo() {
            using var answer = new ManualResetEventSlim();
            var (hold, waiting) = (false, 0);
            var (rig, sent) = await MountAsync(OfDate, configure: f => f.FrameRead = () => {
                if (!Volatile.Read(ref hold)) {
                    throw new InvalidOperationException("no answer yet");
                }
                Interlocked.Increment(ref waiting);
                answer.Wait(TimeSpan.FromSeconds(10));
                return OfDate;
            });
            using var _ = rig;
            Volatile.Write(ref hold, true);
            await FakeMountRig.WaitForAsync(() => Volatile.Read(ref waiting) == 1, "the refresh in its own read");

            var goTo = rig.Service.SlewAsync(new SlewRequestDto(5.5, -12.25), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => Volatile.Read(ref waiting) == 2, "the GoTo reading the frame");
            await rig.Service.AbortSlewAsync(CancellationToken.None);
            answer.Set();
            await goTo;
            await rig.Service.SlewAsync(new SlewRequestDto(6.5, -12.25), null, CancellationToken.None);
            await rig.SlewedAsync();

            Assert.That(rig.Fake.Aborts, Is.EqualTo(1));
            Assert.That(sent.Select(s => Math.Round(s.Ra, 6)), Is.EqualTo(TheSecond), "only the GoTo asked for after the stop");
        }

        [Test]
        public async Task An_epoch_that_is_neither_J2000_nor_JNOW_is_a_400_and_nothing_is_sent([Values("B1950", "", "j2000", "0")] string epoch, [Values] bool sync) {
            var (rig, _) = await MountAsync(OfDate);
            using var __ = rig;
            var request = new SlewRequestDto(5.5, -12.25, Sync: sync, Epoch: epoch);

            var answer = await EquipmentEndpoints.SlewAsync(request, null, rig.Service, CancellationToken.None);
            await Assert.ThrowsAsync<ArgumentException>(() => rig.Service.SlewAsync(request, null, CancellationToken.None));
            await Task.Delay(100);

            Assert.That((answer as ProblemHttpResult)?.StatusCode, Is.EqualTo(400));
            Assert.That((answer as ProblemHttpResult)?.ProblemDetails.Detail, Does.Contain("J2000 or JNOW"));
            Assert.That((rig.Fake.Slews, rig.Fake.Syncs), Is.EqualTo((0, 0)));
        }

        [Test]
        public async Task The_state_says_which_frame_the_mount_counts_in() {
            var readable = false;
            var (rig, _) = await MountAsync(J2000, configure: f => f.FrameRead = () => Volatile.Read(ref readable) ? f.CoordinateSystem : throw new InvalidOperationException("no answer"));
            using var __ = rig;
            async Task<string?> FrameAsync() => (await rig.Service.GetAsync(CancellationToken.None))!.Runtime.MountEpoch;

            Assert.That(await FrameAsync(), Is.Null, "not read yet: never a guess");
            Volatile.Write(ref readable, true);
            await FakeMountRig.WaitForAsync(() => FrameAsync().Result is not null, "the frame");
            Assert.That(await FrameAsync(), Is.EqualTo("J2000"));

            var (ofDate, ___) = await MountAsync(OfDate);
            using var ____ = ofDate;
            await FakeMountRig.WaitForAsync(() => ofDate.Service.GetAsync(CancellationToken.None).Result!.Runtime.MountEpoch == "JNOW", "the frame of a mount of date");
        }
    }
}
