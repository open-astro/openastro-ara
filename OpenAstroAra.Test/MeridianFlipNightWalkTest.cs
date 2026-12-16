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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>How the simulated mount answers "which side of the pier are you on".</summary>
    public enum NightMountSide {

        /// <summary>From the sign of the hour angle at each read: west before the meridian, east from
        /// it on, whatever the mount has physically done (AlpacaBridge's iOptron and ZWO drivers).</summary>
        HourAngle,

        /// <summary>A mechanical side: it stays put until a go-to sent past the meridian flips it
        /// (Sky-Watcher).</summary>
        Physical,

        /// <summary>The mount cannot say.</summary>
        Unreadable,
    }

    /// <summary>One flip the trigger asked the executor for, both times measured from the meridian.</summary>
    internal sealed record NightFlipRequest(TimeSpan AskedAt, TimeSpan GoToAt);

    /// <summary>
    /// #1589 — a night around one meridian crossing, with no HTTP and no waiting. It joins the two halves
    /// no other test joins: the daemon's own flip bookkeeping
    /// (<see cref="TelescopeService.MeridianBookkeeping"/>) writes the <see cref="TelescopeInfo"/> the
    /// real <see cref="MeridianFlipTrigger"/> reads at every item boundary, on a simulated clock. The
    /// executor is a stand-in that waits out the time it is handed, sends the go-to and takes
    /// <see cref="FlipTakes"/>; a mechanical mount changes side only when that go-to goes out with the
    /// target past the meridian.
    /// </summary>
    internal sealed class MeridianFlipNight {

        /// <summary>The instant the target crosses the meridian.</summary>
        public static readonly DateTimeOffset Meridian = new(2026, 3, 20, 5, 0, 0, TimeSpan.Zero);

        public static readonly TimeSpan FlipTakes = TimeSpan.FromSeconds(90);

        // Not Greenwich, so the site longitude takes part in the sidereal time.
        private const double LongitudeDeg = -105.0;

        private readonly NightMountSide _mount;
        private readonly MeridianFlipSettings _settings = new();
        private readonly Coordinates _target;
        private readonly MeridianFlipTrigger _trigger;
        private readonly List<NightFlipRequest> _flips = new();
        private readonly List<string> _log = new();
        private DateTimeOffset _now;
        private PierSide _physicalSide;

        /// <param name="pauseMinutes">The store's <c>meridian_pause_min</c> (the store default is 5).</param>
        /// <param name="useSideOfPier">The store's <c>meridian_use_side_of_pier</c>, NINA's "use telescope
        /// side of pier" (on by default).</param>
        /// <param name="startsOn">The side a mechanical mount starts the walk on.</param>
        public MeridianFlipNight(NightMountSide mount, int pauseMinutes, bool useSideOfPier, TimeSpan startFromMeridian,
                PierSide startsOn = PierSide.pierWest) {
            _mount = mount;
            _physicalSide = startsOn;
            _now = Meridian + startFromMeridian;
            _target = new Coordinates(Angle.ByHours(LstHours(Meridian)), Angle.ByDegree(30.0), Epoch.JNOW);

            // The flip settings a running daemon has: the profile's own defaults, then the store's
            // safety policies through the real mapper, NINA's switch among them.
            var astrometry = new Mock<IAstrometrySettings>();
            astrometry.SetupGet(a => a.Longitude).Returns(LongitudeDeg);
            var profile = new Mock<IProfile>();
            profile.SetupGet(p => p.MeridianFlipSettings).Returns(_settings);
            profile.SetupGet(p => p.AstrometrySettings).Returns(astrometry.Object);
            ProfileStoreMapper.ApplyMeridian(
                ProfileSections.SafetyPolicies.Default! with { MeridianPauseMin = pauseMinutes, MeridianUseSideOfPier = useSideOfPier },
                profile.Object);
            var profileService = new Mock<IProfileService>();
            profileService.SetupGet(p => p.ActiveProfile).Returns(profile.Object);

            var telescope = new Mock<ITelescopeMediator>();
            telescope.Setup(t => t.GetInfo()).Returns(() => Info(profile.Object));
            telescope.Setup(t => t.GetCurrentPosition()).Returns(() => _target);

            var executor = new Mock<IMeridianFlipExecutor>();
            executor.Setup(e => e.MeridianFlip(It.IsAny<Coordinates>(), It.IsAny<TimeSpan>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns((Coordinates _, TimeSpan wait, IProgress<ApplicationStatus> _, CancellationToken _) =>
                    Task.FromResult(Flip(wait)));

            _trigger = new MeridianFlipTrigger(profileService.Object, telescope.Object, executor.Object);
        }

        public IReadOnlyList<NightFlipRequest> Flips => _flips;

        public IMeridianFlipSettings Settings => _settings;

        /// <summary>Item boundaries the trigger was asked at.</summary>
        public int Boundaries { get; private set; }

        public TimeSpan FromMeridian => _now - Meridian;

        /// <summary>Every boundary, for a failure message.</summary>
        public string Log => string.Join(Environment.NewLine, _log);

        /// <summary>One item boundary: ask the trigger, and run the flip when it says so.</summary>
        public async Task<bool> Boundary(TimeSpan nextItemEstimate) {
            Boundaries++;
            var next = new Mock<ISequenceItem>();
            next.Setup(n => n.GetEstimatedDuration()).Returns(nextItemEstimate);
            var line = string.Create(CultureInfo.InvariantCulture, $"{FromMeridian.TotalMinutes,7:F2} min, {Side()}");
            var fire = _trigger.ShouldTrigger(null, next.Object);
            if (fire) {
                await _trigger.Execute(null!, new Progress<ApplicationStatus>(), CancellationToken.None);
            }
            _log.Add(line + (fire ? ": flip" : ": no flip"));
            return fire;
        }

        /// <summary>Boundaries one item apart, each item taking as long as its estimate.</summary>
        public async Task Walk(TimeSpan item, TimeSpan untilFromMeridian) {
            while (FromMeridian <= untilFromMeridian) {
                await Boundary(item);
                _now += item;
            }
        }

        /// <summary>The run stood still (paused, a long autofocus, a guider recovery): the next boundary
        /// comes at this time.</summary>
        public void StallUntil(TimeSpan fromMeridian) {
            Assert.That(fromMeridian, Is.GreaterThan(FromMeridian), "a stall only moves forward");
            _now = Meridian + fromMeridian;
        }

        /// <summary>What the user needs: one flip, its go-to sent with the target past the meridian and
        /// no later than <paramref name="goToNoLaterThan"/> after it.</summary>
        public void AssertFlippedOnce(TimeSpan goToNoLaterThan) {
            Assert.That(_flips, Has.Count.EqualTo(1), "flips asked for in this walk:" + Environment.NewLine + Log);
            Assert.That(_flips[0].GoToAt, Is.GreaterThanOrEqualTo(TimeSpan.Zero),
                "a go-to sent before the meridian leaves a mechanical mount where it is");
            Assert.That(_flips[0].GoToAt, Is.LessThanOrEqualTo(goToNoLaterThan), "the go-to went out too late");
        }

        private static double LstHours(DateTimeOffset at) => SiteAstrometry.LocalSiderealTimeDeg(at, LongitudeDeg) / 15.0;

        // -12 h .. +12 h; negative before the meridian.
        private double HourAngleHours(DateTimeOffset at) =>
            AstroUtil.EuclidianModulus(LstHours(at) - _target.RA + 12.0, 24.0) - 12.0;

        private PierSide Side() => _mount switch {
            NightMountSide.HourAngle => HourAngleHours(_now) >= 0 ? PierSide.pierEast : PierSide.pierWest,
            NightMountSide.Physical => _physicalSide,
            _ => PierSide.pierUnknown,
        };

        // The fields TelescopeService.GetInfo fills for the trigger, through the same bookkeeping call.
        private TelescopeInfo Info(IProfile profile) {
            var side = Side();
            var (lst, timeToFlip) = TelescopeService.MeridianBookkeeping(
                _target, side, profile.MeridianFlipSettings, profile.AstrometrySettings.Longitude, _now);
            Assert.That(double.IsNaN(timeToFlip), Is.False, "the bookkeeping must know the flip time, or no walk proves anything");
            return new TelescopeInfo {
                Connected = true,
                TrackingEnabled = true,
                RightAscension = _target.RA,
                Declination = _target.Dec,
                Coordinates = _target,
                SideOfPier = side,
                SiderealTime = lst,
                TimeToMeridianFlip = timeToFlip,
            };
        }

        private bool Flip(TimeSpan wait) {
            var goTo = _now + wait;
            _flips.Add(new NightFlipRequest(FromMeridian, goTo - Meridian));
            if (HourAngleHours(goTo) >= 0) {
                _physicalSide = PierSide.pierEast;
            }
            _now = goTo + FlipTakes;
            return true;
        }
    }

    /// <summary>
    /// #1589 — does a run flip exactly once, in its window? Each case walks item boundaries across the
    /// meridian on a <see cref="MeridianFlipNight"/> and counts the flips the real trigger asks for.
    /// </summary>
    [TestFixture]
    public class MeridianFlipNightWalkTest {

        private static readonly TimeSpan Start = TimeSpan.FromMinutes(-20.5);
        private static readonly TimeSpan End = TimeSpan.FromMinutes(30);
        private static readonly TimeSpan ShortFrame = TimeSpan.FromSeconds(120);

        // Where the walk stands still on the default five-minute pause: the last boundary is 10.5 min
        // before the meridian, too early for the trigger to have fired.
        private static readonly TimeSpan LastBoundaryBeforeTheStall = TimeSpan.FromMinutes(-10.5);

        private static TimeSpan MaxAfter(MeridianFlipNight night) =>
            TimeSpan.FromMinutes(night.Settings.MaxMinutesAfterMeridian);

        [TestCase(NightMountSide.HourAngle)]
        [TestCase(NightMountSide.Physical)]
        public async Task Default_settings_and_short_frames_flip_once_just_after_the_meridian(NightMountSide mount) {
            var night = new MeridianFlipNight(mount, pauseMinutes: 5, useSideOfPier: true, Start);

            await night.Walk(ShortFrame, End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
            // The pause is a keep-off zone: the run is off the sky before it begins (no frame is started
            // that would end inside it), and not a whole frame sooner than that asks for.
            var pauseBegins = -TimeSpan.FromMinutes(night.Settings.PauseTimeBeforeMeridian);
            Assert.That(night.Flips[0].AskedAt, Is.LessThanOrEqualTo(pauseBegins), "the run stops before the pause begins");
            Assert.That(night.Flips[0].AskedAt, Is.GreaterThan(pauseBegins - ShortFrame), "and at the last boundary that allows");
            Assert.That(night.Flips[0].GoToAt.TotalMinutes, Is.EqualTo(night.Settings.MinutesAfterMeridian).Within(0.1));
        }

        [Test]
        public async Task Physical_side_mount_with_no_pause_and_short_frames_flips_once_inside_the_window() {
            var night = new MeridianFlipNight(NightMountSide.Physical, pauseMinutes: 0, useSideOfPier: true, Start);

            await night.Walk(ShortFrame, End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
            Assert.That(night.Flips[0].GoToAt.TotalMinutes, Is.GreaterThanOrEqualTo(night.Settings.MinutesAfterMeridian));
        }

        // 3 min: still inside the window. 15 and 45 min: past it, where only the mount's side shows
        // the flip is still owed (the trigger's delayed-flip rule).
        [TestCase(3)]
        [TestCase(15)]
        [TestCase(45)]
        public async Task Physical_side_mount_flips_at_the_first_boundary_after_a_stall_past_the_meridian(int stallEndsMinutesAfter) {
            var night = new MeridianFlipNight(NightMountSide.Physical, pauseMinutes: 5, useSideOfPier: true, Start);
            var late = TimeSpan.FromMinutes(stallEndsMinutesAfter);

            await night.Walk(ShortFrame, LastBoundaryBeforeTheStall);
            Assert.That(night.Flips, Is.Empty, "precondition: nothing fired before the stall");
            night.StallUntil(late);
            await night.Walk(ShortFrame, End + late);

            night.AssertFlippedOnce(goToNoLaterThan: late > MaxAfter(night) ? late : MaxAfter(night));
            Assert.That(night.Flips[0].AskedAt, Is.EqualTo(late), "asked at the first boundary after the stall");
        }

        [TestCase(NightMountSide.HourAngle)]
        [TestCase(NightMountSide.Physical)]
        public async Task A_next_item_longer_than_the_time_left_flips_before_it_starts(NightMountSide mount) {
            var night = new MeridianFlipNight(mount, pauseMinutes: 0, useSideOfPier: true, Start);

            // 20-minute frames: the boundary 30 s before the meridian has 10.5 min left.
            await night.Walk(TimeSpan.FromMinutes(20), End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
            Assert.That(night.Flips[0].AskedAt, Is.EqualTo(TimeSpan.FromSeconds(-30)));
        }

        [TestCase(NightMountSide.HourAngle, true)]
        [TestCase(NightMountSide.Physical, true)]
        [TestCase(NightMountSide.HourAngle, false)]
        [TestCase(NightMountSide.Physical, false)]
        public async Task A_target_an_hour_past_the_meridian_on_the_right_side_is_never_flipped(NightMountSide mount, bool useSideOfPier) {
            var night = new MeridianFlipNight(mount, pauseMinutes: 5, useSideOfPier, TimeSpan.FromMinutes(60),
                startsOn: PierSide.pierEast);

            await night.Walk(ShortFrame, TimeSpan.FromMinutes(110));

            Assert.That(night.Boundaries, Is.GreaterThan(20), "precondition: the trigger was asked all along");
            Assert.That(night.Flips, Is.Empty, night.Log);
        }

        // A run that starts two minutes past the meridian, inside the flip window: the go-to that brought
        // the mount here already put it on the right side.
        [TestCase(NightMountSide.HourAngle, 5)]
        [TestCase(NightMountSide.Physical, 5)]
        [TestCase(NightMountSide.HourAngle, 0)]
        [TestCase(NightMountSide.Physical, 0)]
        public async Task A_target_just_past_the_meridian_on_the_right_side_is_not_flipped(NightMountSide mount, int pauseMinutes) {
            var night = new MeridianFlipNight(mount, pauseMinutes, useSideOfPier: true, TimeSpan.FromMinutes(2),
                startsOn: PierSide.pierEast);

            await night.Walk(ShortFrame, TimeSpan.FromMinutes(40));

            Assert.That(night.Boundaries, Is.GreaterThan(15), "precondition: the trigger was asked all along");
            Assert.That(night.Flips, Is.Empty, night.Log);
        }

        // A mount that cannot say which side it is on, with NINA's switch on (the default). The trigger
        // goes by time alone for it, so after the flip the window still reads open: only the trigger's
        // own record of its flip keeps the boundaries left in the window from flipping again.
        // (the store's pause in minutes)
        [TestCase(5)]
        [TestCase(0)]
        public async Task Unreadable_pier_side_flips_once_and_not_again_while_the_window_is_open(int pauseMinutes) {
            var night = new MeridianFlipNight(NightMountSide.Unreadable, pauseMinutes, useSideOfPier: true, Start);

            await night.Walk(ShortFrame, End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
        }

        // NINA's switch off: the pier side is ignored, so an hour-angle side cannot mislead the trigger.
        [TestCase(NightMountSide.HourAngle)]
        [TestCase(NightMountSide.Physical)]
        [TestCase(NightMountSide.Unreadable)]
        public async Task Without_side_of_pier_no_pause_and_short_frames_flip_once_inside_the_window(NightMountSide mount) {
            var night = new MeridianFlipNight(mount, pauseMinutes: 0, useSideOfPier: false, Start);

            await night.Walk(ShortFrame, End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
            Assert.That(night.Flips[0].GoToAt.TotalMinutes, Is.GreaterThanOrEqualTo(night.Settings.MinutesAfterMeridian));
        }

        [TestCase(NightMountSide.HourAngle)]
        [TestCase(NightMountSide.Physical)]
        [TestCase(NightMountSide.Unreadable)]
        public async Task Without_side_of_pier_default_settings_flip_once_just_after_the_meridian(NightMountSide mount) {
            var night = new MeridianFlipNight(mount, pauseMinutes: 5, useSideOfPier: false, Start);

            await night.Walk(ShortFrame, End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
            Assert.That(night.Flips[0].GoToAt.TotalMinutes, Is.EqualTo(night.Settings.MinutesAfterMeridian).Within(0.1));
        }

        [TestCase(NightMountSide.HourAngle)]
        [TestCase(NightMountSide.Physical)]
        public async Task Without_side_of_pier_a_stall_that_ends_inside_the_window_still_flips_once(NightMountSide mount) {
            var night = new MeridianFlipNight(mount, pauseMinutes: 5, useSideOfPier: false, Start);
            var late = TimeSpan.FromMinutes(3);

            await night.Walk(ShortFrame, LastBoundaryBeforeTheStall);
            Assert.That(night.Flips, Is.Empty, "precondition: nothing fired before the stall");
            night.StallUntil(late);
            await night.Walk(ShortFrame, End);

            night.AssertFlippedOnce(goToNoLaterThan: MaxAfter(night));
            Assert.That(night.Flips[0].AskedAt, Is.EqualTo(late), "asked at the first boundary after the stall");
        }
    }
}
