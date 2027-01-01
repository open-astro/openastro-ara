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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Camera;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1185 — a plan starts while the sky flats that Ara started by itself move something: the real sequencer and the
    /// real telescope service on the in-memory fake mount.</summary>
    public partial class SequencerServiceTest {

        /// <summary>A step that does what the test says, found by its key: "flats" in the flats, "first" in the other plan.</summary>
        [Newtonsoft.Json.JsonObject(Newtonsoft.Json.MemberSerialization.OptIn)]
        private sealed class ScriptedItem(Dictionary<string, Func<CancellationToken, Task>> steps) : SequenceItem {
            [Newtonsoft.Json.JsonProperty]
            public string Key { get; set; } = "";
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) => steps[Key](token);
            public override object Clone() => new ScriptedItem(steps) { Key = Key };
        }

        /// <summary>The night is over, its flats run <c>"flats"</c>, and the user's plan begins with a step that looks at the mount.</summary>
        private sealed class FlatsThatMove : IDisposable {
            public required FakeMountRig Rig { get; init; }
            public required SkyFlatsAfterARun Night { get; init; }
            public SequencerService Service => Night.Service;
            /// <summary>What the first step of the plan found; null: it has not run.</summary>
            public (bool Slewing, bool Tracking, int Aborts)? Found { get; private set; }

            /// <param name="flats">What the flats do; ends by itself or when it is canceled.</param>
            public static async Task<FlatsThatMove> BeginAsync(Func<TelescopeService, CancellationToken, Task> flats, Action<FakeTelescopeDevice>? mount = null) {
                var rig = await TurningMountAsync();
                mount?.Invoke(rig.Fake);
                FlatsThatMove? it = null;
                var steps = new Dictionary<string, Func<CancellationToken, Task>> {
                    ["flats"] = async ct => {
                        await flats(rig.Service, ct);
                        await Task.Delay(Timeout.Infinite, ct);
                    },
                    ["first"] = _ => { it!.Look(); return Task.CompletedTask; },
                };
                var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: rig.Service);
                factory.Items.Add(new ScriptedItem(steps));
                var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), factory: factory,
                    body: BuildBody(c => c.Items.Add(new ScriptedItem(steps) { Key = "flats" }), factory),
                    otherPlan: BuildBody(c => c.Items.Add(new ScriptedItem(steps) { Key = "first" }), factory));
                it = new FlatsThatMove { Rig = rig, Night = night };
                await night.TheNightEnds();
                await WaitForInstructionInFlightAsync(night.Service, night.FlatsId, 0);
                return it;
            }

            public void Look() => Found = (Rig.Fake.IsSlewing, Rig.Fake.TrackingOn, Rig.Fake.Aborts);
            public async Task StartThePlan() => await Service.StartAsync(Night.OtherPlanId, StartReq, null, CancellationToken.None);
            public async Task<SequenceRunStateDto> ThePlanEnds() => (await WaitForTerminalAsync(Service, Night.OtherPlanId))!;
            public async Task ThePersonStopsTheFlats() {
                await Service.AbortAsync(Night.FlatsId, null, CancellationToken.None);
                await WaitForTerminalAsync(Service, Night.FlatsId);
            }
            public void Dispose() => Rig.Dispose();
        }

        /// <summary>Its elapsed time goes on by 10 ms each time somebody asks for it. So the time between two looks at the mount is
        /// the same on a slow machine, where the daemon would else rightly send one more stop.</summary>
        private sealed class AskedClock : TimeProvider {
            private long _ticks;
            public override long TimestampFrequency => TimeSpan.TicksPerSecond;
            public override long GetTimestamp() => Interlocked.Add(ref _ticks, TimeSpan.FromMilliseconds(10).Ticks);
        }

        /// <summary>A mount that turns from each GoTo, park, Home or unpark on, until an AbortSlew or the test ends it.</summary>
        private static async Task<FakeMountRig> TurningMountAsync(IProfileStore? store = null, IWsBroadcaster? ws = null) {
            var rig = await FakeMountRig.ConnectAsync(store, ws: ws, clock: new AskedClock());
            rig.Service.LeftMotionPoll = TimeSpan.FromMilliseconds(5);
            rig.Service.LeftMotionStillFor = TimeSpan.FromMilliseconds(30);
            rig.Service.LeftMotionNotBefore = TimeSpan.FromMilliseconds(60);
            rig.Fake.TrackingOn = false;
            rig.Fake.OnCommand = () => rig.Fake.IsSlewing = true;
            rig.Fake.OnAbort = () => rig.Fake.IsSlewing = false;
            return rig;
        }

        private static readonly Coordinates FlatsPlace = new(Angle.ByHours(9), Angle.ByDegree(40), Epoch.JNOW);
        private static Task GoTo(TelescopeService mount, CancellationToken ct) => mount.SlewToCoordinatesAsync(FlatsPlace, MoveAsker.Session, ct);
        private static Task Park(TelescopeService mount, CancellationToken ct) => mount.ParkTelescope(new Progress<ApplicationStatus>(), MoveAsker.Session, ct);

        // The flats as Ara writes them, on their way to the bright patch of sky.
        [Test]
        public async Task A_plan_that_starts_stops_the_GoTo_of_the_sky_flats_and_begins_when_the_mount_stands_still() {
            TelescopeAltAzSlewTest.RequireAstrometryNatives();
            var site = SkyFlatsPlanTest.WhereTheSunIsAt(-5);
            var store = new Mock<IProfileStore>();
            store.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto("site", site.Latitude, site.Longitude, 0, "UTC", false, 20, 4, 2.0, "astronomical"));
            store.Setup(p => p.GetCustomHorizon()).Returns(new CustomHorizonDto(Array.Empty<CustomHorizonPointDto>()));
            var events = new RecordingWsBroadcaster();
            using var rig = await TurningMountAsync(store.Object, events);
            // The mount needs a moment to slow down.
            rig.Fake.OnAbort = () => _ = Task.Delay(150).ContinueWith(_ => rig.Fake.IsSlewing = false, TaskScheduler.Default);
            var profile = new HeadlessProfileService();
            (profile.ActiveProfile.AstrometrySettings.Latitude, profile.ActiveProfile.AstrometrySettings.Longitude) = site;
            (bool Slewing, bool Tracking)? found = null;
            var steps = new Dictionary<string, Func<CancellationToken, Task>> { ["first"] = _ => { found = (rig.Fake.IsSlewing, rig.Fake.TrackingOn); return Task.CompletedTask; } };
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: rig.Service, profileService: profile, flatCaptureExecutor: Mock.Of<IFlatCaptureExecutor>());
            factory.Items.Add(new ScriptedItem(steps));
            var night = new SkyFlatsAfterARun(site, factory: factory, otherPlan: BuildBody(c => c.Items.Add(new ScriptedItem(steps) { Key = "first" }), factory),
                body: CalibrationSequenceBuilder.BuildSkyFlatsBody("Sky flats", [new SkyFlatStepSpec(null, 3, 25000, 10, 50000, 5000, null, null, null)], new SkyFlatEnvelope(-9, 90, 75)));
            await night.TheNightEnds();
            await rig.SlewedAsync();
            await FakeMountRig.WaitForAsync(() => events.Events.Contains("telescope.slew_started"), "the mount to turn");

            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            var plan = await WaitForTerminalAsync(night.Service, night.OtherPlanId);

            Assert.That(plan!.State, Is.EqualTo(SequenceRunState.Completed), plan.ReasonText);
            Assert.That(found, Is.EqualTo((false, false)), "at rest, and not tracking on for the flats, before the plan's first step");
            Assert.That(rig.Fake.Aborts, Is.Not.Zero);
            Assert.That(events.Records.First(e => e.Type == "telescope.slew_aborted").Payload.GetProperty("reason").GetString(), Is.EqualTo("sky_flats"),
                "the app asks nobody about this stop (stop_mount_overlay.dart)");
        }

        [Test]
        public async Task A_plan_that_starts_stops_the_park_of_the_sky_flats_and_begins_when_the_mount_stands_still() {
            using var rig = await TurningMountAsync();
            rig.Fake.AtParkScript = () => false;
            bool? found = null;
            var steps = new Dictionary<string, Func<CancellationToken, Task>> { ["first"] = _ => { found = rig.Fake.IsSlewing; return Task.CompletedTask; } };
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: rig.Service);
            factory.Items.Add(new ScriptedItem(steps));
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), factory: factory,
                body: BuildBody(c => c.Items.Add(new ParkScope(rig.Service, Mock.Of<IGuiderRole>())), factory),
                otherPlan: BuildBody(c => c.Items.Add(new ScriptedItem(steps) { Key = "first" }), factory));
            await night.TheNightEnds();
            // A plan that starts while the call is still open gives one more stop.
            await FakeMountRig.WaitForAsync(() => rig.Fake.IsSlewing && !rig.Service.HasOpenMotionCall, "the mount to turn, and the end of the call");

            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            var plan = await WaitForTerminalAsync(night.Service, night.OtherPlanId);

            Assert.That(plan!.State, Is.EqualTo(SequenceRunState.Completed), plan.ReasonText);
            Assert.That((found, rig.Fake.Parks, rig.Fake.Aborts, rig.Fake.TrackingOn), Is.EqualTo((false, 1, 1, false)));
        }

        // As in the flats that Ara writes: a GoTo that arrived, then a park. This mount answers a park only when it has ended.
        [Test]
        public async Task A_park_that_the_mount_has_not_answered_is_stopped_too_after_a_GoTo_of_the_sky_flats_that_arrived() {
            using var it = await FlatsThatMove.BeginAsync(async (mount, ct) => { await GoTo(mount, ct); await Park(mount, ct); }, mount => {
                mount.AtParkScript = () => false;
                mount.OnCommand = () => {
                    if (mount.Parks > 0) {
                        mount.IsSlewing = true;
                        SpinWait.SpinUntil(() => !mount.IsSlewing, TimeSpan.FromSeconds(20));
                    }
                };
            });
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the park");
            it.Service.RigWaitLimit = TimeSpan.FromSeconds(4);

            await it.StartThePlan();
            var plan = await it.ThePlanEnds();

            Assert.That(plan.State, Is.EqualTo(SequenceRunState.Completed), plan.ReasonText);
            Assert.That((it.Found?.Slewing, it.Found?.Tracking, it.Rig.Fake.Parks), Is.EqualTo(((bool?)false, (bool?)false, 1)));
            Assert.That(it.Rig.Fake.Aborts, Is.Not.Zero);
        }

        // The mount answers the GoTo only after the first stop, and turns then.
        [Test]
        public async Task A_plan_does_not_begin_while_the_mount_may_still_take_the_GoTo_of_the_sky_flats() {
            using var answer = new ManualResetEventSlim();
            using var it = await FlatsThatMove.BeginAsync(GoTo, mount => mount.OnSlew = (_, _) => answer.Wait());
            await it.Rig.SlewedAsync();

            await it.StartThePlan();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Aborts > 0, "the first stop");
            await Task.Delay(300);
            var early = it.Found;
            answer.Set();
            await it.ThePlanEnds();

            Assert.That(early, Is.Null, "a mount that stands still may still take the GoTo");
            Assert.That(it.Found, Is.Not.Null);
            // A look between the turn and the end of the call gives one more. DeviceCommandTest counts them without that moment.
            Assert.That((it.Found!.Value.Slewing, it.Found.Value.Aborts), Is.EqualTo((false, 2)).Or.EqualTo((false, 3)));
        }

        // The mount has not answered the first GoTo and refused the one after it (a Resume): it may still take the first.
        [Test]
        public async Task A_plan_does_not_begin_while_the_mount_may_still_take_an_earlier_GoTo_of_the_sky_flats() {
            using var answer = new ManualResetEventSlim();
            using var it = await FlatsThatMove.BeginAsync(async (mount, ct) => {
                using var gaveUp = CancellationTokenSource.CreateLinkedTokenSource(ct);
                gaveUp.CancelAfter(100);
                await GoTo(mount, gaveUp.Token).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
                await GoTo(mount, ct).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            }, mount => mount.OnSlew = (_, _) => {
                if (mount.Slews > 1) {
                    throw new InvalidOperationException("refused");
                }
                answer.Wait();
            });
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Slews == 2, "the second GoTo");

            await it.StartThePlan();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Aborts > 0, "the first stop");
            await Task.Delay(300);
            var early = it.Found;
            answer.Set();
            await it.ThePlanEnds();

            Assert.That(early, Is.Null, "a mount that stands still may still take the GoTo");
            Assert.That(it.Found?.Slewing, Is.False);
        }

        // The person stops the flats and starts the same ones again: the mount still turns for the first time.
        [Test]
        public async Task What_the_sky_flats_left_moving_is_stopped_too_when_a_person_starts_the_same_flats_again() {
            var times = 0;
            using var it = await FlatsThatMove.BeginAsync((mount, ct) => Interlocked.Increment(ref times) == 1 ? GoTo(mount, ct) : Task.CompletedTask);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the flats' GoTo");
            await it.ThePersonStopsTheFlats();

            await it.Service.StartAsync(it.Night.FlatsId, StartReq, null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => Volatile.Read(ref times) == 2, "the flats again");
            var again = it.Rig.Fake.IsSlewing;
            await it.ThePersonStopsTheFlats();
            await it.StartThePlan();
            await it.ThePlanEnds();

            Assert.That((again, it.Found?.Slewing), Is.EqualTo((false, (bool?)false)));
        }

        [TestCase("a GoTo", true)]
        [TestCase("a park", true)]
        [TestCase("Home", true)]
        [TestCase("an unpark", true)]
        [TestCase("the direction pad", true)]
        [TestCase("a GoTo", false)]
        public async Task A_move_a_person_made_after_the_sky_flats_own_is_never_stopped(string move, bool flatsMoved) {
            using var it = await FlatsThatMove.BeginAsync(flatsMoved ? GoTo : (_, _) => Task.CompletedTask);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing == flatsMoved, "the flats' own move");
            if (flatsMoved) {
                await it.ThePersonStopsTheFlats();
            }
            var asked = 0;
            it.Rig.Fake.OnCommand = () => { it.Rig.Fake.IsSlewing = true; Interlocked.Increment(ref asked); };
            var mount = it.Rig.Service;
            await (move switch {
                "a GoTo" => mount.SlewAsync(new SlewRequestDto(12, 45), null, CancellationToken.None),
                "a park" => mount.ParkAsync(new ParkRequestDto(), null, CancellationToken.None),
                "Home" => mount.FindHomeAsync(null, CancellationToken.None),
                "an unpark" => mount.UnparkAsync(null, CancellationToken.None),
                _ => mount.MoveAxisAsync(0, 2, null, CancellationToken.None),
            });
            await FakeMountRig.WaitForAsync(() => Volatile.Read(ref asked) > 0 || it.Rig.Fake.MoveAxisStarts > 0, "the person's move");

            await it.StartThePlan();
            await it.ThePlanEnds();

            Assert.That(it.Found, Is.Not.Null);
            Assert.That((it.Found!.Value.Slewing, it.Found.Value.Aborts), Is.EqualTo((true, 0)));
        }

        // The mount has not answered the person's GoTo yet: a stop could reach it after the GoTo.
        [Test]
        public async Task A_persons_GoTo_that_is_on_its_way_to_the_mount_is_never_stopped() {
            using var answer = new ManualResetEventSlim();
            using var it = await FlatsThatMove.BeginAsync(GoTo);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the flats' GoTo");
            await it.ThePersonStopsTheFlats();
            it.Rig.Fake.OnSlew = (_, _) => answer.Wait();
            await it.Rig.Service.SlewAsync(new SlewRequestDto(12, 45), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Slews == 2, "the person's GoTo");

            await it.StartThePlan();
            await Task.Delay(300);
            var early = it.Found;
            answer.Set();
            await it.ThePlanEnds();

            Assert.That(early, Is.Null, "not before it is known whose move it is");
            Assert.That((it.Found?.Slewing, it.Rig.Fake.Aborts), Is.EqualTo(((bool?)true, 0)));
        }

        // The person's GoTo was ready before the flats' one was sent, and read the tracking that the flats' one had turned on.
        [Test]
        public async Task A_persons_GoTo_that_was_ready_before_the_flats_GoTo_was_sent_keeps_its_tracking_and_is_not_stopped() {
            using var goFlats = new ManualResetEventSlim();
            using var goPerson = new ManualResetEventSlim();
            using var flatsReady = new ManualResetEventSlim();
            using var personReady = new ManualResetEventSlim();
            using var it = await FlatsThatMove.BeginAsync(GoTo, fake => fake.OnTrackingWrite = on => {
                if (on && !flatsReady.IsSet) {
                    flatsReady.Set();
                    goFlats.Wait(TimeSpan.FromSeconds(20));
                }
            });
            await FakeMountRig.WaitForAsync(() => flatsReady.IsSet, "the flats' GoTo before its call");
            it.Rig.Fake.OnRead = what => {
                if (what == "tracking") {
                    personReady.Set();
                    goPerson.Wait(TimeSpan.FromSeconds(20));
                }
            };
            await it.Rig.Service.SlewAsync(new SlewRequestDto(12, 45), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => personReady.IsSet, "the person's GoTo before its call");
            await Task.Delay(200); // the refresh reads tracking too: the GoTo's own read has come by then
            goFlats.Set();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Slews == 1, "the flats' slew");
            var tracksAtTheGoTo = false;
            it.Rig.Fake.OnSlew = (_, _) => tracksAtTheGoTo = it.Rig.Fake.TrackingOn;

            await it.StartThePlan();
            await Task.Delay(300);
            var abortsBefore = it.Rig.Fake.Aborts;
            goPerson.Set();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Slews == 2, "the person's slew");
            await it.ThePlanEnds();

            Assert.That((abortsBefore, it.Rig.Fake.Aborts, tracksAtTheGoTo), Is.EqualTo((0, 0, true)));
        }

        // The stop is on its way when the person asks: it must not land on their GoTo, nor drop it, nor take its tracking.
        [Test]
        public async Task A_GoTo_a_person_asks_for_during_the_stop_of_the_sky_flats_reaches_the_mount_after_it() {
            using var landed = new ManualResetEventSlim();
            using var it = await FlatsThatMove.BeginAsync(GoTo);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the flats' GoTo");
            var stops = 0;
            it.Rig.Fake.OnAbort = () => { landed.Wait(); it.Rig.Fake.IsSlewing = false; Interlocked.Increment(ref stops); };
            var stopsBeforeTheGoTo = -1;
            it.Rig.Fake.OnSlew = (_, _) => stopsBeforeTheGoTo = Volatile.Read(ref stops);

            await it.StartThePlan();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Aborts == 1, "the stop");
            await it.Rig.Service.SlewAsync(new SlewRequestDto(12, 45), null, CancellationToken.None);
            await Task.Delay(200);
            landed.Set();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Slews == 2, "the person's GoTo");
            await it.ThePlanEnds();

            Assert.That((stopsBeforeTheGoTo, it.Rig.Fake.Aborts, it.Rig.Fake.IsSlewing, it.Rig.Fake.TrackingOn), Is.EqualTo((1, 1, true, true)));
        }

        [Test]
        public async Task A_plan_does_not_start_when_the_mount_does_not_come_to_rest_and_says_why() {
            using var it = await FlatsThatMove.BeginAsync(GoTo, mount => mount.OnAbort = null);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the flats' GoTo");
            using var timeUp = new CancellationTokenSource();
            it.Service.RigWaitTimeUp = timeUp.Token;

            await it.StartThePlan();
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.Aborts == 3, "the third stop");
            await Task.Delay(300); // no fourth
            await timeUp.CancelAsync();
            var plan = await it.ThePlanEnds();
            var stops = it.Rig.Fake.Aborts;

            Assert.Multiple(() => {
                Assert.That((plan.State, plan.ReasonCode), Is.EqualTo((SequenceRunState.Failed, "rig_not_free")));
                Assert.That(plan.ReasonText, Is.EqualTo("The plan did not start: the telescope still turned for the flats and did not come to rest. Check the telescope, then start the plan again."));
                Assert.That(it.Found, Is.Null, "no step of the plan has run");
                Assert.That(stops, Is.EqualTo(3));
            });

            // The next try looks again: the mount is not taken for one at rest.
            it.Service.RigWaitTimeUp = CancellationToken.None;
            it.Rig.Fake.OnAbort = () => it.Rig.Fake.IsSlewing = false;
            await it.StartThePlan();
            await FakeMountRig.WaitForAsync(() => it.Found is not null, "the plan's first step");
            Assert.That((it.Found!.Value.Slewing, it.Found.Value.Aborts), Is.EqualTo((false, stops + 1)));
        }

        [Test]
        public async Task A_plan_does_not_start_when_the_mount_drops_off_before_it_stands_still() {
            using var it = await FlatsThatMove.BeginAsync(GoTo);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the flats' GoTo");
            it.Rig.Fake.OnAbort = () => _ = it.Rig.Service.DisconnectAsync(null, CancellationToken.None);
            it.Service.RigWaitLimit = TimeSpan.FromMilliseconds(800);

            await it.StartThePlan();
            var plan = await it.ThePlanEnds();

            Assert.That((plan.State, it.Found), Is.EqualTo((SequenceRunState.Failed, ((bool, bool, int)?)null)), plan.ReasonText);
        }

        [Test]
        public async Task A_park_of_the_sky_flats_that_reached_the_park_position_gets_no_stop() {
            using var it = await FlatsThatMove.BeginAsync(Park, mount => mount.AtParkScript = () => !mount.IsSlewing);
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the park");
            await it.ThePersonStopsTheFlats();
            it.Rig.Fake.IsSlewing = false;

            await it.StartThePlan();
            await it.ThePlanEnds();

            Assert.That(it.Found?.Aborts, Is.Zero, "the plan's own start handles a parked mount");
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_GoTo_of_the_sky_flats_that_arrived_leaves_its_tracking_on_only_if_a_person_wants_it(bool wanted) {
            var arrived = false;
            using var it = await FlatsThatMove.BeginAsync(async (mount, ct) => { await GoTo(mount, ct); Volatile.Write(ref arrived, true); });
            await FakeMountRig.WaitForAsync(() => it.Rig.Fake.IsSlewing, "the flats' GoTo");
            it.Rig.Fake.IsSlewing = false;
            await FakeMountRig.WaitForAsync(() => Volatile.Read(ref arrived), "the end of the GoTo");
            Assert.That(it.Rig.Fake.TrackingOn, Is.True, "precondition: a GoTo turns tracking on");
            if (wanted) {
                await it.Rig.Service.SetTrackingAsync(true, CancellationToken.None);
            }

            await it.StartThePlan();
            await it.ThePlanEnds();

            Assert.That(it.Found, Is.EqualTo((false, wanted, 0)));
        }

        // A canceled filter change goes on in the wheel. The plan's first frame would be taken through the wrong filter.
        [Test]
        public async Task A_plan_begins_when_the_filter_wheel_that_the_sky_flats_had_turned_is_at_rest() {
            var turning = true;
            using var wheel = new FakeFilterWheelDevice();
            using var wheels = await ConnectedAsync(wheel);
            using var it = await FlatsThatMove.BeginAsync((_, ct) => {
                wheel.PositionScript = () => (short)(Volatile.Read(ref turning) ? -1 : 0);
                return wheels.ChangeFilter(new FilterInfo("L", 0, 0), token: ct);
            });
            await FakeMountRig.WaitForAsync(() => wheel.PositionScript is not null, "the filter change");
            await Task.Delay(150);

            await it.StartThePlan();
            await Task.Delay(400);
            var early = it.Found;
            Volatile.Write(ref turning, false);
            await it.ThePlanEnds();

            Assert.That(early, Is.Null, "the wheel still turns");
            Assert.That(it.Found, Is.Not.Null);
        }

        // The person stopped the flats during a filter change and has chosen another filter since.
        [Test]
        public async Task A_plan_begins_when_the_filter_wheel_rests_at_a_filter_that_a_person_chose_since() {
            var position = -1;
            using var wheel = new FakeFilterWheelDevice();
            using var wheels = await ConnectedAsync(wheel);
            using var it = await FlatsThatMove.BeginAsync((_, ct) => {
                wheel.PositionScript = () => (short)Volatile.Read(ref position);
                return wheels.ChangeFilter(new FilterInfo("L", 0, 0), token: ct);
            });
            await FakeMountRig.WaitForAsync(() => wheel.PositionScript is not null, "the filter change");
            await Task.Delay(150);
            await it.ThePersonStopsTheFlats();
            Volatile.Write(ref position, 1);
            it.Service.RigWaitLimit = TimeSpan.FromSeconds(5);

            await it.StartThePlan();
            var plan = await it.ThePlanEnds();

            Assert.That(plan.State, Is.EqualTo(SequenceRunState.Completed), plan.ReasonText);
        }

        private static async Task<FilterWheelService> ConnectedAsync(FakeFilterWheelDevice wheel) {
            var wheels = new FilterWheelService { DeviceFactory = _ => wheel };
            await wheels.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => wheels.GetReading().Connected, "the filter wheel");
            return wheels;
        }

        [Test]
        public async Task A_plan_that_waits_for_the_sky_flats_to_stop_says_so_and_does_not_start_beside_them() {
            using var it = await FlatsThatMove.BeginAsync(async (mount, _) => {
                await GoTo(mount, CancellationToken.None); // it arrived: the telescope is not what holds the plan
                await Task.Delay(TimeSpan.FromSeconds(20), CancellationToken.None);
            }, mount => mount.OnCommand = null);
            using var timeUp = new CancellationTokenSource();
            it.Service.RigWaitTimeUp = timeUp.Token;

            await it.StartThePlan();
            SequenceRunStateDto? waiting = null;
            await FakeMountRig.WaitForAsync(() => (waiting = it.Service.GetRunStateAsync(it.Night.OtherPlanId, CancellationToken.None).Result)?.CurrentInstructionDescription is not null, "a word on the run");
            await timeUp.CancelAsync();
            var plan = await it.ThePlanEnds();

            Assert.Multiple(() => {
                Assert.That((waiting!.State, waiting.CurrentInstructionDescription), Is.EqualTo((SequenceRunState.Starting, "Waiting for the flats to stop")));
                Assert.That((plan.State, plan.ReasonCode), Is.EqualTo((SequenceRunState.Failed, "rig_not_free")));
                Assert.That(plan.ReasonText, Is.EqualTo("The plan did not start: the flats did not stop in time. Wait a moment, then start the plan again."));
                Assert.That(it.Found, Is.Null, "no step of the plan has run");
            });
        }

        [Test]
        public async Task A_Stop_ends_the_wait_of_a_plan_for_the_sky_flats() {
            using var it = await FlatsThatMove.BeginAsync((_, _) => Task.Delay(TimeSpan.FromSeconds(20), CancellationToken.None));
            await it.StartThePlan();
            await Task.Delay(100);

            await it.Service.StopAsync(it.Night.OtherPlanId, null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => it.Night.Told.Contains("plan stopped", StringComparison.Ordinal), "the end of the plan");

            var plan = await it.ThePlanEnds();
            Assert.That((plan.State, plan.ReasonText, it.Found), Is.EqualTo((SequenceRunState.Stopped, (string?)null, ((bool, bool, int)?)null)));
        }

        [Test]
        public async Task Sky_flats_that_only_park_and_warm_up_are_not_reported_as_canceled() {
            using var rig = await TurningMountAsync();
            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: rig.Service);
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), factory: factory, otherPlanSeconds: 0, body: BuildBody(c => {
                c.Items.Add(new Annotation { Name = "the frames" });
                c.Items.Add(new ParkScope(rig.Service, Mock.Of<IGuiderRole>()));
                c.Items.Add(new WarmCamera(Mock.Of<ICameraRole>()));
            }, factory));
            await night.TheNightEnds();
            await WaitForInstructionInFlightAsync(night.Service, night.FlatsId, 1);

            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            await WaitForTerminalAsync(night.Service, night.OtherPlanId);

            Assert.That(night.Said.Single().Title, Is.EqualTo("Twilight sky flats armed"));
        }

        // Both sides see the other when the flats and a plan start at the same moment.
        [Test]
        public async Task The_same_sky_flats_are_reported_as_canceled_once() {
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), body: BuildBody(c => c.Items.Add(new WaitForTimeSpan { Time = 3600 })));
            await night.TheNightEnds();
            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(night.Service, night.OtherPlanId, SequenceRunState.Running);

            await night.TheNightEnds();
            await night.Service.AbortAsync(night.OtherPlanId, null, CancellationToken.None);

            Assert.That(night.Said.Count(n => n.RelatedEntityId == "flats.sky_other_plan"), Is.EqualTo(1));
        }

        // The rig waits for its user and counts down to put itself to bed. A plan that ends beside it is not the user.
        [Test]
        public async Task Sky_flats_that_Ara_starts_do_not_count_as_the_user_being_back() {
            using var shutdown = new UnattendedShutdownService();
            var night = new SkyFlatsAfterARun(SkyFlatsPlanTest.WhereTheSunIsAt(-5), unattended: shutdown);
            await night.Service.StartAsync(night.OtherPlanId, StartReq, null, CancellationToken.None);
            await WaitForInstructionInFlightAsync(night.Service, night.OtherPlanId, 0);
            await night.Service.PauseActiveRunsAsync(adoptable: false, interruptFrames: true, CancellationToken.None);
            await WaitForStateAsync(night.Service, night.OtherPlanId, SequenceRunState.Paused);
            await night.Service.HoldRunsForUserAsync([night.OtherPlanId], "tracking_lost", "The mount stopped tracking.", CancellationToken.None);
            await WaitForStateAsync(night.Service, night.OtherPlanId, SequenceRunState.PausedAwaitingUser);
            Assert.That(shutdown.IsCountingDown, Is.True, "precondition");

            await night.TheNightEnds();

            var counting = shutdown.IsCountingDown;
            await night.Service.AbortAsync(night.OtherPlanId, null, CancellationToken.None);
            Assert.That(counting, Is.True);
        }
    }
}
