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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1185 — the twilight sky-flats plan as Ara writes it, read back and run whole on the in-memory fake mount: when the
    /// telescope moves, and when it must not. The clock is the real one; each test picks a site where the sun stands where
    /// it needs it now.
    /// </summary>
    [TestFixture]
    public class SkyFlatsPlanTest {

        /// <summary>A place at 40° north where the sun stands at this altitude at this moment, in the east. 20° above and below
        /// the horizon are there on every day of the year.</summary>
        internal static (double Latitude, double Longitude) WhereTheSunIsAt(double altitude) {
            const double latitude = 40;
            var now = DateTimeOffset.UtcNow;
            var (ra, dec) = SiteAstrometry.SunEquatorialDeg(now);
            var cosHourAngle = (SiteAstrometry.SinDeg(altitude) - (SiteAstrometry.SinDeg(latitude) * SiteAstrometry.SinDeg(dec)))
                / (Math.Cos(SiteAstrometry.Deg2Rad(latitude)) * Math.Cos(SiteAstrometry.Deg2Rad(dec)));
            var hourAngle = -SiteAstrometry.Rad2Deg(Math.Acos(cosHourAngle));
            return (latitude, SiteAstrometry.Mod360(ra + hourAngle - SiteAstrometry.LocalSiderealTimeDeg(now, 0) + 180) - 180);
        }

        private sealed class Night : IDisposable {
            private readonly CancellationTokenSource _stop = new();
            private readonly PauseGate _gate = new();
            private readonly SequenceRootContainer _root;
            private Task? _run;

            private readonly HeadlessProfileService _profile = new();

            public FakeMountRig Rig { get; }
            public int Sets => Volatile.Read(ref _sets);
            private int _sets;
            public bool? TrackedDuringFlats { get; private set; }
            public string? Said { get; private set; }
            public ISequenceItem[] Steps { get; }

            private Night(FakeMountRig rig, double sunAltitude, double sunSetting, string[]? onlySteps) {
                Rig = rig;
                TheSunIsNowAt(sunAltitude);
                var flats = new Mock<IFlatCaptureExecutor>();
                flats.Setup(f => f.CaptureSkyFlatSetAsync(It.IsAny<SkyFlatSetRequest>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => {
                        TrackedDuringFlats = rig.Fake.TrackingOn;
                        Interlocked.Increment(ref _sets);
                        return true;
                    });
                var body = CalibrationSequenceBuilder.BuildSkyFlatsBody("Sky flats", [new SkyFlatStepSpec(null, 3, 25000, 10, 50000, 5000, null, null, null)],
                    new SkyFlatEnvelope(SunAltitudeDeg: sunSetting, AzimuthDeg: 90, AltitudeDeg: 75));
                if (onlySteps is not null) {
                    var tree = JsonObject.Create(body)!;
                    tree["Items"] = new JsonArray(tree["Items"]!.AsArray().Where(i => onlySteps.Any(s => i!["$type"]!.GetValue<string>().Contains(s, StringComparison.Ordinal)))
                        .Select(i => i!.DeepClone()).ToArray());
                    body = JsonSerializer.SerializeToElement(tree);
                }
                var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: rig.Service, profileService: _profile, flatCaptureExecutor: flats.Object);
                Assert.That(new SequenceBodyDeserializer(factory, logger: null).TryDeserialize(body, out var plan, out var error), Is.True, error);
                Steps = plan!.GetItemsSnapshot().ToArray();
                _root = new SequenceRootContainer { PauseGate = _gate };
                _root.Add(plan);
            }

            /// <param name="sunSetting">The setting "Wait for sun altitude".</param>
            /// <param name="onlySteps">Keeps only these steps of the plan.</param>
            public static async Task<Night> AtSunAltitudeAsync(double altitude, Action<FakeTelescopeDevice>? configure = null, double sunSetting = -9, string[]? onlySteps = null) {
                TelescopeAltAzSlewTest.RequireAstrometryNatives();
                var site = WhereTheSunIsAt(altitude);
                var store = new Mock<IProfileStore>();
                store.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto("site", site.Latitude, site.Longitude, 0, "UTC", false, 20, 4, 2.0, "astronomical"));
                store.Setup(p => p.GetCustomHorizon()).Returns(new CustomHorizonDto(Array.Empty<CustomHorizonPointDto>()));
                return new Night(await FakeMountRig.ConnectAsync(store.Object, configure: configure), altitude, sunSetting, onlySteps);
            }

            /// <summary>Hours later: the site moves to where the sun stands at this altitude now.</summary>
            public void TheSunIsNowAt(double altitude) =>
                (_profile.ActiveProfile.AstrometrySettings.Latitude, _profile.ActiveProfile.AstrometrySettings.Longitude) = WhereTheSunIsAt(altitude);

            public Task Start() => _run = _root.Run(new Progress<ApplicationStatus>(s => Said = string.IsNullOrEmpty(s.Status) ? Said : s.Status), _stop.Token);

            public Task Finished() => _run!.WaitAsync(TimeSpan.FromSeconds(20));

            /// <summary>This wait for the sun holds the plan: it still does after its next look at it.</summary>
            public async Task HeldAtSunWait(int number) {
                var wait = Steps.OfType<WaitForSunAltitude>().ElementAt(number);
                await FakeMountRig.WaitForAsync(() => wait.Status == SequenceEntityStatus.RUNNING, $"sun wait {number} to run");
                await Task.Delay(1300);
                Assert.That(wait.Status, Is.EqualTo(SequenceEntityStatus.RUNNING));
            }

            public Task Paused(string reason) => FakeMountRig.WaitForAsync(() => _gate.IsPauseRequested && Said is { } said
                && said.Contains(reason, StringComparison.Ordinal) && said.EndsWith("Press Resume to try again", StringComparison.Ordinal), $"the run to pause and say: {reason}");

            public void Resume() => _gate.Resume();

            public void Dispose() {
                _stop.Cancel();
                try { _run?.Wait(TimeSpan.FromSeconds(5)); } catch (AggregateException) { }
                Rig.Dispose();
                _stop.Dispose();
            }
        }

        [Test]
        public async Task By_day_the_telescope_stays_still_until_the_sun_is_down() {
            using var night = await Night.AtSunAltitudeAsync(20);

            _ = night.Start();
            await night.HeldAtSunWait(0);

            Assert.That(night.Rig.Fake.Slews, Is.Zero, "a telescope that turns in daylight can look at the sun");
            Assert.That(night.Sets, Is.Zero);
            Assert.That(night.Rig.Fake.TrackingOn, Is.False, "nobody watches the mount until the evening");
        }

        [Test]
        public async Task In_the_dark_the_telescope_stays_still_until_the_morning() {
            using var night = await Night.AtSunAltitudeAsync(-20);

            _ = night.Start();
            await night.HeldAtSunWait(1);

            Assert.That(night.Rig.Fake.Slews, Is.Zero);
            Assert.That(night.Sets, Is.Zero);
            Assert.That(night.Rig.Fake.TrackingOn, Is.False, "nobody watches the mount until the morning");
        }

        [Test]
        public async Task A_parked_mount_waits_for_twilight_with_nothing_sent_to_it() {
            var writes = 0;
            using var night = await Night.AtSunAltitudeAsync(20, f => {
                f.AtParkScript = () => true;
                f.OnTrackingWrite = _ => Interlocked.Increment(ref writes);
            });

            _ = night.Start();
            await night.HeldAtSunWait(0);

            Assert.That(night.Steps.OfType<SetTracking>().First().Status, Is.EqualTo(SequenceEntityStatus.FINISHED), "a parked mount does not track: no failed step to report");
            Assert.That(Volatile.Read(ref writes), Is.Zero, "many mounts refuse a tracking write while parked");
        }

        // The night parks at its end, the run pauses at dawn, and the user presses Resume at breakfast.
        [Test]
        public async Task Resumed_after_sunrise_the_telescope_stays_still_and_the_run_says_that_the_sun_is_up() {
            var parked = true;
            using var night = await Night.AtSunAltitudeAsync(-5, f => f.AtParkScript = () => Volatile.Read(ref parked));

            _ = night.Start();
            await night.Paused("parked");
            night.TheSunIsNowAt(20);
            Volatile.Write(ref parked, false);
            await FakeMountRig.WaitForAsync(() => !night.Rig.Service.GetInfo().AtPark, "the unpark to be read");
            night.Resume();
            await night.Paused("The sun is up");
            Assert.That(night.Rig.Fake.Slews, Is.Zero, "a telescope that turns in daylight can look at the sun");
            Assert.That(night.Sets, Is.Zero);
            night.TheSunIsNowAt(-5);
            night.Resume();
            await night.Finished();

            Assert.That(night.Rig.Fake.Slews, Is.EqualTo(1));
            Assert.That(night.Sets, Is.EqualTo(1));
        }

        // Also a plan somebody built by hand, and a run started from the go-to step.
        [Test]
        public async Task A_plan_saved_with_no_wait_for_sunset_does_not_turn_the_telescope_by_day() {
            using var night = await Night.AtSunAltitudeAsync(20, onlySteps: ["SlewScopeToAltAz", "SequentialContainer"]);

            _ = night.Start();
            await night.Paused("The sun is up");

            Assert.That(night.Rig.Fake.Slews, Is.Zero);
            Assert.That(night.Sets, Is.Zero);
            Assert.That(night.Rig.Fake.TrackingOn, Is.False, "nobody watches the mount until the evening");
        }

        // A panel on the wall is a daytime target.
        [Test]
        public async Task By_day_a_go_to_that_is_not_for_sky_flats_still_moves_the_telescope() {
            using var night = await Night.AtSunAltitudeAsync(20, onlySteps: ["SlewScopeToAltAz"]);

            _ = night.Start();
            await night.Finished();

            Assert.That(night.Rig.Fake.Slews, Is.EqualTo(1));
        }

        [Test]
        public async Task At_twilight_it_points_at_the_patch_once_and_takes_the_flats_untracked() {
            using var night = await Night.AtSunAltitudeAsync(-5);

            _ = night.Start();
            await night.Finished();

            Assert.Multiple(() => {
                Assert.That(night.Rig.Fake.Slews, Is.EqualTo(1));
                Assert.That(night.Sets, Is.EqualTo(1));
                Assert.That(night.TrackedDuringFlats, Is.False);
                Assert.That(night.Rig.Fake.TrackingOn, Is.False, "nobody watches the mount after the flats");
            });
        }

        // The setting once took any altitude. The sun is just under sunrise here: the last moment the go-to is allowed.
        [Test]
        public async Task With_the_sun_setting_above_the_horizon_the_flats_are_still_taken_before_sunrise() {
            using var night = await Night.AtSunAltitudeAsync(-0.92, sunSetting: 5);

            _ = night.Start();
            await night.Finished();

            Assert.That(night.Rig.Fake.Slews, Is.EqualTo(1));
            Assert.That(night.Sets, Is.EqualTo(1));
        }

        [Test]
        public async Task At_twilight_a_parked_mount_takes_no_flats_until_the_user_has_unparked_it() {
            var parked = true;
            using var night = await Night.AtSunAltitudeAsync(-5, f => f.AtParkScript = () => Volatile.Read(ref parked));

            _ = night.Start();
            await night.Paused("parked");
            Assert.That(night.Rig.Fake.Slews, Is.Zero);
            Assert.That(night.Sets, Is.Zero);
            Volatile.Write(ref parked, false);
            await FakeMountRig.WaitForAsync(() => !night.Rig.Service.GetInfo().AtPark, "the unpark to be read");
            night.Resume();
            await night.Finished();

            Assert.That(night.Rig.Fake.Slews, Is.EqualTo(1));
            Assert.That(night.Sets, Is.EqualTo(1));
        }

        [Test]
        public async Task At_twilight_a_mount_that_refuses_the_go_to_pauses_the_run_with_no_flats() {
            using var night = await Night.AtSunAltitudeAsync(-5, f => f.OnCommand = () => throw new InvalidOperationException("The mount hit a limit"));

            _ = night.Start();
            await night.Paused("The mount hit a limit");

            Assert.That(night.Said, Does.StartWith("The mount did not reach the target."));
            Assert.That(night.Sets, Is.Zero);
        }
    }
}
