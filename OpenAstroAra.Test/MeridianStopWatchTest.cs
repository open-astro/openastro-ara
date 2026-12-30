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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2044 Testing Decision 7 — with the flip off and "Stop before meridian" set, the watch stops tracking
    /// and pauses the runs once when the meridian is that close, and never slews or parks. With the flip on only while a plan waits for a
    /// person (#2406).</summary>
    [TestFixture]
    public class MeridianStopWatchTest {

        private const double Lst = 3.0; // hours

        private static SafetyPoliciesDto Safety(bool flipAuto, int? stopBefore, int pause = 0) =>
            new(OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: flipAuto, MeridianPauseMin: pause, MeridianRecenter: true,
                MeridianRecalGuider: true, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: true,
                StopBeforeMeridianMin: stopBefore);

        // The target is [minutesToMeridian] sidereal minutes east of the meridian (negative = already past it).
        private static TelescopeInfo Tracking(double minutesToMeridian, bool tracking = true) => new() {
            Connected = true,
            TrackingEnabled = tracking,
            SiderealTime = Lst,
            Coordinates = new Coordinates(Angle.ByHours(Lst + minutesToMeridian / 60.0), Angle.ByDegree(30), Epoch.JNOW),
        };

        private sealed class Rig {
            public Mock<IProfileStore> Profiles { get; } = new();
            public Mock<ITelescopeMediator> Mount { get; } = new(MockBehavior.Strict);
            public Mock<ISequencerService> Sequencer { get; } = new();
            public List<(string Event, JsonElement Payload)> Published { get; } = [];
            public List<NotificationDto> Notices { get; } = [];
            public Mock<IWsBroadcaster> Ws { get; } = new();
            public int EventsBeforeNotice { get; private set; }
            public MeridianStopWatch Watch { get; }
            public TelescopeInfo Info { get; set; }
            /// <summary>A plan waits for a person, as the sequencer sees it.</summary>
            public bool PlanWaits { get; set; }

            public Rig(SafetyPoliciesDto safety, TelescopeInfo info, IReadOnlyList<Guid>? paused = null, IGuiderService? guider = null) {
                Profiles.Setup(p => p.GetSafetyPolicies()).Returns(safety);
                Info = info;
                Mount.Setup(m => m.GetInfo()).Returns(() => Info);
                Mount.Setup(m => m.SetTrackingEnabled(false)).Returns(true);
                Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                    .ReturnsAsync(paused ?? [Guid.NewGuid()]);
                Sequencer.Setup(s => s.StopTrackingWhileAPersonIsAwaitedAsync(It.IsAny<Func<bool>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync((Func<bool> stop, CancellationToken _) => PlanWaits ? stop() : null);
                Ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                    .Callback<WsEvent, JsonElement, CancellationToken>((e, p, _) => Published.Add((e.Token, p)))
                    .Returns(Task.CompletedTask);
                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => {
                        Notices.Add(n);
                        EventsBeforeNotice = Published.Count;
                    })
                    .Returns(Task.CompletedTask);
                Watch = new MeridianStopWatch(Profiles.Object, Mount.Object, () => Sequencer.Object, Ws.Object,
                    NullLogger<MeridianStopWatch>.Instance, guider: guider, notifications: notifications.Object);
            }
        }

        [Test]
        public async Task Flip_off_stop_before_10_nine_minutes_out_stops_tracking_and_pauses_runs_once() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            rig.Sequencer.Verify(s => s.LeaveToThePerson(It.Is<IReadOnlyCollection<Guid>>(ids => ids.Count == 1), false), Times.Once, "only the person ends this pause (#2406)");
            Assert.That(rig.Published, Has.Count.EqualTo(1));
            var (token, payload) = rig.Published[0];
            Assert.That(token, Is.EqualTo("telescope.limit_reached"));
            Assert.That(payload.GetProperty("limit").GetString(), Is.EqualTo("stop_before_meridian"));
            Assert.That(payload.GetProperty("minutes").GetInt32(), Is.EqualTo(10));
            Assert.That(payload.GetProperty("tracking_stopped").GetBoolean(), Is.True);
            Assert.That(payload.GetProperty("runs_paused").GetInt32(), Is.EqualTo(1));
        }

        // Full shows no live event for this stop, and an app that was closed missed it: the notice list says why.
        [Test]
        public async Task The_stop_leaves_one_critical_notice_that_says_why_and_what_to_do() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Notices, Has.Count.EqualTo(1));
            var notice = rig.Notices[0];
            Assert.That(notice.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(notice.Category, Is.EqualTo(NotificationCategory.Safety));
            Assert.That(notice.Title, Is.EqualTo("Meridian limit reached: tracking stopped"));
            Assert.That(notice.Message, Is.EqualTo("Tracking stopped 10 min before the meridian (meridian flip off). Plan paused. "
                + "Ara didn't move the mount. Skip this target, or wait until it is past the meridian. Then resume the plan."));
            Assert.That((notice.RelatedEntityType, notice.RelatedEntityId), Is.EqualTo(("condition", "mount.meridian_limit")));
            Assert.That(rig.EventsBeforeNotice, Is.EqualTo(1), "an app that showed the live event knows the notice for the same stop");
        }

        [Test]
        public async Task A_mount_that_did_not_stop_gets_a_notice_that_says_so_and_asks_for_no_slew_first() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9), paused: []);
            rig.Mount.Setup(m => m.SetTrackingEnabled(false)).Returns(false);
            await rig.Watch.TickAsync(CancellationToken.None);

            Assert.That(rig.Notices, Has.Count.EqualTo(1));
            Assert.That(rig.Notices[0].Title, Is.EqualTo("Meridian limit reached: the mount did NOT stop tracking"));
            Assert.That(rig.Notices[0].Message, Is.EqualTo("The mount did not stop tracking 10 min before the meridian (meridian flip off); "
                + "Ara keeps trying, but stop it by hand. Ara didn't move the mount."));
        }

        [Test]
        public async Task The_notice_is_posted_even_when_the_live_event_fails() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            rig.Ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("no sockets"));

            await Assert.ThatAsync(() => rig.Watch.TickAsync(CancellationToken.None), Throws.InvalidOperationException);

            Assert.That(rig.Notices, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task The_watch_never_slews_or_parks() {
            // Strict mount: any call but GetInfo and SetTrackingEnabled(false) throws, and none other is recorded.
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.GetInfo(), Times.AtLeastOnce);
            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
            rig.Mount.VerifyNoOtherCalls();
        }

        [Test]
        public async Task With_flip_auto_it_does_not_trip() {
            var rig = new Rig(Safety(flipAuto: true, stopBefore: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never);
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(rig.Published, Is.Empty);
        }

        // #2406 — the flip trigger is asked only between two steps, so while a plan waits for a person nothing else stops the mount.
        [Test]
        public async Task With_the_flip_on_a_plan_that_waits_for_a_person_is_stopped_once_and_told_to_press_Resume() {
            var rig = new Rig(Safety(flipAuto: true, stopBefore: null, pause: 10), Tracking(9.9)) { PlanWaits = true };
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never, "a little later than the setting: the flip is surely due on Resume");
            rig.Info = Tracking(9);
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None); // the person turned tracking back on: they are not fought

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never, "the plan is paused already");
            var payload = rig.Published.Single().Payload;
            Assert.That(payload.GetProperty("limit").GetString(), Is.EqualTo("stop_before_meridian"));
            Assert.That(payload.GetProperty("minutes").GetInt32(), Is.EqualTo(10));
            Assert.That(payload.GetProperty("runs_paused").GetInt32(), Is.Zero);
            Assert.That(payload.GetProperty("plan_waits").GetBoolean(), Is.True);
            var notice = rig.Notices.Single();
            Assert.That(notice.Title, Is.EqualTo("Tracking stopped before the meridian: the plan waits for you"));
            Assert.That(notice.Message, Is.EqualTo("Tracking stopped before the meridian. The plan still waits for you. Press Resume to go on: "
                + "Ara turns tracking on again, and a meridian flip that is due comes before the next frame. Ara didn't move the mount."));
            Assert.That(notice.RelatedEntityId, Is.EqualTo("mount.meridian_limit"));
            Assert.That(notice.Payload!.Value.GetRawText(), Is.EqualTo("""{"plan_waits":true,"tracking_stopped":true}"""), "the app says it in its own language");
        }

        [Test]
        public async Task With_the_flip_on_a_plan_that_starts_to_wait_inside_the_window_is_stopped_then() {
            var rig = new Rig(Safety(flipAuto: true, stopBefore: null, pause: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never, "the flip trigger looks after a plan that goes on");
            Assert.That(rig.Published, Is.Empty);
            Assert.That(rig.Notices, Is.Empty);

            (rig.PlanWaits, rig.Info) = (true, Tracking(3));
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
            Assert.That(rig.Notices, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task With_the_flip_on_a_stop_that_was_not_taken_is_sent_again_until_it_is_or_the_plan_goes_on([Values] bool personResumes) {
            var rig = new Rig(Safety(flipAuto: true, stopBefore: null, pause: 10), Tracking(9)) { PlanWaits = true };
            var takes = false;
            rig.Mount.Setup(m => m.SetTrackingEnabled(false)).Returns(() => takes);
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Notices.Single().Message, Is.EqualTo("The mount did not stop tracking before the meridian while the plan waits for you; "
                + "Ara keeps trying, but stop it by hand. Ara didn't move the mount."));
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(2));

            (takes, rig.PlanWaits) = (!personResumes, !personResumes);
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.PlanWaits = true;
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(personResumes ? 2 : 3));
            Assert.That(rig.Notices, Has.Count.EqualTo(1));
        }

        // #2355 — the plan asks the person, because nobody can say on which side the mount is past the meridian.
        [TestCase(0)]
        [TestCase(10)]
        public async Task A_mount_whose_side_nobody_knows_is_stopped_past_the_meridian_and_the_person_is_told_once(int pause) {
            var rig = new Rig(Safety(flipAuto: true, stopBefore: null, pause: pause), Tracking(-40)) { PlanWaits = true };
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never, "the plan waits for something else");
            rig.Sequencer.SetupGet(s => s.AsksAboutTheMountsSide).Returns(true);
            rig.PlanWaits = false;
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Notices, Is.Empty, "the run is still on its way to the pause");
            var takes = false;
            rig.Mount.Setup(m => m.SetTrackingEnabled(false)).Returns(() => takes);

            rig.PlanWaits = true;
            await rig.Watch.TickAsync(CancellationToken.None);
            takes = true;
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None); // the person turned tracking on by hand

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(2), "sent again until it was taken");
            var payload = rig.Published.Single().Payload;
            Assert.That((payload.GetProperty("plan_waits").GetBoolean(), payload.GetProperty("side_unknown").GetBoolean(),
                payload.GetProperty("tracking_stopped").GetBoolean()), Is.EqualTo((true, true, false)));
            var notice = rig.Notices.Single();
            Assert.That(notice.Title, Is.EqualTo("Ara cannot tell if the mount made its meridian flip, and it did NOT stop tracking"));
            Assert.That(notice.Payload!.Value.GetProperty("side_unknown").GetBoolean(), Is.True);

            rig.Sequencer.Setup(s => s.RunsSetGoing).Returns(1); // Resume, and the plan asks again
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Notices[^1].Title, Is.EqualTo("Check the mount: Ara cannot tell if it made its meridian flip"));
            Assert.That(rig.Notices[^1].Message, Does.Contain("press Resume"));
        }

        [TestCase(11.0)]
        [TestCase(-2.0)]
        public async Task Outside_the_window_or_past_the_meridian_it_does_not_trip(double minutesToMeridian) {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(minutesToMeridian));
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never);
            Assert.That(rig.Published, Is.Empty);
        }

        [Test]
        public async Task Stop_before_off_does_not_trip() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: null), Tracking(1));
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never);
            Assert.That(rig.Published, Is.Empty);
        }

        [Test]
        public async Task With_no_plan_running_it_still_stops_tracking_and_says_so() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9), paused: []);
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
            Assert.That(rig.Published, Has.Count.EqualTo(1));
            Assert.That(rig.Published[0].Payload.GetProperty("runs_paused").GetInt32(), Is.Zero);
        }

        [Test]
        public async Task It_rearms_once_the_pointing_leaves_the_window() {
            // In the window, out of it (past the meridian, or a slew to the next target), back in: a second trip.
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Info = Tracking(60);
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Info = Tracking(8);
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(2));
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Exactly(2));
            Assert.That(rig.Published, Has.Count.EqualTo(2));
        }

        // #2344 — Start and Resume send the mount to the target again, and that turns tracking on inside the same window.
        [Test]
        public async Task A_run_that_was_started_or_resumed_since_the_stop_is_stopped_again_and_a_person_who_only_turns_tracking_on_is_not() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None); // the person turned tracking back on
            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);

            rig.Sequencer.Setup(s => s.RunsSetGoing).Returns(1);
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(2));
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Exactly(2));
            Assert.That(rig.Notices, Has.Count.EqualTo(2));
        }

        // One failed tracking write must not let the mount track on into the pier: the stop is sent again each tick, past the
        // meridian too, until it is taken. The runs are paused and the event is sent once.
        [Test]
        public async Task A_stop_the_mount_did_not_take_is_sent_again_past_the_meridian_until_it_takes() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            var takes = false;
            rig.Mount.Setup(m => m.SetTrackingEnabled(false)).Returns(() => takes);
            await rig.Watch.TickAsync(CancellationToken.None);
            Assert.That(rig.Published[0].Payload.GetProperty("tracking_stopped").GetBoolean(), Is.False);

            rig.Info.SiderealTime = Lst + 12 / 60.0; // the sky moved on: the same target, 3 min past the meridian
            await rig.Watch.TickAsync(CancellationToken.None);
            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(2), "sent again past the meridian");

            takes = true;
            await rig.Watch.TickAsync(CancellationToken.None);
            await rig.Watch.TickAsync(CancellationToken.None); // taken: a user who turns tracking back on is not fought
            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Exactly(3));
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(rig.Published, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_stop_the_mount_did_not_take_is_dropped_once_it_points_elsewhere() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9));
            rig.Mount.Setup(m => m.SetTrackingEnabled(false)).Returns(false);
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Info = Tracking(60); // a GoTo to a target an hour east
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
        }

        // A guider chasing the star would push the stopped mount on.
        [Test]
        public async Task It_stops_guiding_too_and_a_guider_fault_does_not_keep_the_runs_from_pausing() {
            var guider = new Mock<IGuiderService>();
            guider.Setup(g => g.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(new GuiderDto("phd2", "PHD2", EquipmentConnectionState.Connected,
                new GuiderStateDto("guiding", null, null, null, null)));
            guider.Setup(g => g.StopGuidingAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("guider gone"));
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9), guider: guider.Object);
            await rig.Watch.TickAsync(CancellationToken.None);

            guider.Verify(g => g.StopGuidingAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()), Times.Once);
            rig.Mount.Verify(m => m.SetTrackingEnabled(false), Times.Once);
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(rig.Published, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_mount_not_tracking_is_left_alone() {
            var rig = new Rig(Safety(flipAuto: false, stopBefore: 10), Tracking(9, tracking: false));
            await rig.Watch.TickAsync(CancellationToken.None);

            rig.Mount.Verify(m => m.SetTrackingEnabled(It.IsAny<bool>()), Times.Never);
            rig.Sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
        }
    }
}
