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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.FilterWheel;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Dither = OpenAstroAra.Sequencer.SequenceItem.Guider.Dither;
using DitherAfterExposures = OpenAstroAra.Sequencer.Trigger.Guider.DitherAfterExposures;
using StartGuiding = OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding;

namespace OpenAstroAra.Test {

    /// <summary>One frame of the night, as the capture stand-in saw the mount when the exposure started.
    /// <c>Side</c> is the side the mount reported, <c>MechanicalSide</c> the side it was really on.</summary>
    internal sealed record FlipNightFrame(int Number, TimeSpan FromMeridian, PierSide Side, bool Tracking, bool AtPark, bool Guiding,
        PierSide MechanicalSide);

    /// <summary>The night a <see cref="FlipNightRig"/> runs. Times are measured from the moment the target
    /// crosses the meridian (negative = before it).</summary>
    internal sealed record FlipNightPlan(FakeGemBehaviour Mount, TimeSpan StartsAt) {

        /// <summary>The store's <c>meridian_pause_min</c> (the store default is 5).</summary>
        public int PauseMinutes { get; init; }

        /// <summary>The store's <c>meridian_flip_auto</c>.</summary>
        public bool AutoFlip { get; init; } = true;

        /// <summary>The store's <c>meridian_use_side_of_pier</c>, NINA's "use telescope side of pier"
        /// (on by default).</summary>
        public bool UseSideOfPier { get; init; } = true;

        /// <summary>Null = the profile's own 5 minutes. No stored setting reaches it today; a test shortens
        /// it only to keep the executor's real-time meridian wait to a few seconds.</summary>
        public double? MinutesAfterMeridian { get; init; }

        /// <summary>The mechanical side the mount is on when the run starts.</summary>
        public PierSide MountStartsOn { get; init; } = PierSide.pierWest;

        /// <summary>How far east of a GoTo's target, in right ascension, the mount lands. Zero = on it.</summary>
        public TimeSpan MountPointingError { get; init; }

        /// <summary>
        /// True = a Simple Mode plan: the frames sit in a target block that starts with a centred go-to of
        /// the target, the flip trigger is on the block's imaging loop, and Resume re-centres on the
        /// target before the next frame. On such a night every centring really slews the mount, through
        /// the mount service. False = the frames alone, under the flip trigger; nothing centres on Resume.
        /// </summary>
        public bool TargetBlock { get; init; }

        /// <summary>
        /// With a target block: the target's filter plan, as the frames each filter takes. Every filter is
        /// a loop as the client builds it (imaging_run_body.dart): "&lt;filter&gt; Imaging", Loop x N around
        /// one Take Exposure, with a Switch Filter before it. Null = no filter plan: the one "Imaging"
        /// container that holds <see cref="Frames"/> exposures.
        /// </summary>
        public IReadOnlyList<int>? FilterFrames { get; init; }

        /// <summary>Where a filter plan carries its flip trigger.</summary>
        public FlipTriggerPlace FlipTrigger { get; init; } = FlipTriggerPlace.OnePerTarget;

        /// <summary>More target blocks after the first, each with its own go-to, its own loops and its own
        /// flip trigger.</summary>
        public IReadOnlyList<FlipNightTarget>? MoreTargets { get; init; }

        /// <summary>The declination of every target of the night.</summary>
        public double TargetDecDeg { get; init; } = FlipNightRig.TargetDecDeg;

        /// <summary>True = the plan starts as the client's does, at the root before the first target block:
        /// Unpark Scope, then Set Tracking (sidereal).</summary>
        public bool UnparksAndTracksFirst { get; init; }

        /// <summary>Where the mount stands when the run starts. Null = on the target. Otherwise at
        /// <see cref="FlipNightRig.ElsewhereDecDeg"/>, this far past the meridian (its hour angle), left
        /// there by whatever the mount did last.</summary>
        public TimeSpan? MountStartsElsewherePastMeridian { get; init; }

        /// <summary>What the mount is doing when the run starts. A mount at Home was confirmed there by
        /// the user, as the daemon asks before it takes a go-to from a Home it did not see the mount reach.</summary>
        public FakeGemStart MountStart { get; init; } = FakeGemStart.Tracking;

        /// <summary>#2355 — where the mount service keeps the side it saw, for a night after a restart of the server.</summary>
        public IPierSideStore? PierSideStore { get; init; }

        /// <summary>Whether the mount takes a pier-side write. Null = only a mechanical one does.</summary>
        public bool? MountCanSetPierSide { get; init; }

        /// <summary>False = a new profile: every flip is announced, and a completed one is recorded.</summary>
        public bool FirstFlipConfirmed { get; init; }

        /// <summary>The store's <c>flip_safety_enabled</c> (on by default): the flight check, the slew
        /// watchdog, the hard pier-side check and the park after a failed flip.</summary>
        public bool FlipSafety { get; init; } = true;

        /// <summary>Whether the guider is guiding when the run starts.</summary>
        public bool Guiding { get; init; } = true;

        /// <summary>True = the real <see cref="GuiderService"/> and guider client, connected to a
        /// <see cref="FakeNightGuider"/> on loopback. False = a stand-in that only records.</summary>
        public bool RealGuider { get; init; }

        /// <summary>The store's <c>meridian_guider_recal</c>: null (not set, the default), "auto_restore",
        /// "full" or "skip".</summary>
        public string? GuiderRecal { get; init; }

        /// <summary>The flip trigger's <c>RecalibrateGuider</c>, which a Simple Mode plan turns on.</summary>
        public bool RecalibrateGuiderAtFlip { get; init; }

        /// <summary>The profile's "Meridian flip reverses Dec". Null = nobody knows yet: the first flip calibrates
        /// the guider again (#1589). These nights know it unless they say otherwise.</summary>
        public bool? FlipReversesDec { get; init; } = false;

        /// <summary>Real guider only: whether its profile holds an earlier calibration to put back.</summary>
        public bool GuiderHasSavedCalibration { get; init; } = true;

        public int Frames { get; init; } = 8;

        /// <summary>Dither after every N frames: the client's Dither trigger, placed ahead of the flip
        /// trigger as the client builds it (imaging_run_body.dart). 0 = the plan has none. Stand-in guider
        /// only; on such a night it also records whether a start asked for a new calibration.</summary>
        public int DitherEvery { get; init; }

        /// <summary>True = the plan has a Start Guiding step, which calibrates, before its first frame. Not with a target block.</summary>
        public bool StartsGuiding { get; init; }

        /// <summary>That step stands in a parallel block: a pause does not cancel it there.</summary>
        public bool StartsGuidingInParallel { get; init; }

        public TimeSpan Exposure { get; init; } = TimeSpan.FromSeconds(60);

        /// <summary>The run stands still after this frame (a long dither, a guider recovery) until
        /// <see cref="StallUntil"/>; 0 = no stall.</summary>
        public int StallAfterFrame { get; init; }

        public TimeSpan StallUntil { get; init; }

        /// <summary>With a target block: the run stands still after the target's go-to (a cooling, an autofocus) until then,
        /// before its first frame. Null = no stall.</summary>
        public TimeSpan? StallAfterGoToUntil { get; init; }

        /// <summary>How far past the meridian a GoTo target must be for the mount to change its mechanical side.</summary>
        public TimeSpan MountOwnFlipLimit { get; init; }

        /// <summary>The executor's slew watchdog stall window; null = its own 15 s.</summary>
        public TimeSpan? WatchdogStallWindow { get; init; }

        /// <summary>For how long after a slew, in real time, the mount still answers its old pier side, as a driver does that
        /// serves its last poll. The mount service then reads the mount in the background, as in the daemon.</summary>
        public TimeSpan OldSideAfterSlew { get; init; }

        /// <summary>The mount service reads the mount in the background, as in the daemon: Resume after a stop before the meridian
        /// looks for the tracking there (#2406).</summary>
        public bool ReadsTheMountInTheBackground { get; init; }

        /// <summary>With <see cref="TargetBlock"/>: a prompt after the go-to, before the "Imaging" block that carries the flip trigger.</summary>
        public bool PromptBeforeTheFrames { get; init; }

        /// <summary>The person presses Pause while this frame is taken; 0 = they do not. A stall after the same frame
        /// (<see cref="StallAfterFrame"/>) comes first.</summary>
        public int PauseDuringFrame { get; init; }

        /// <summary>How long the mount takes to answer an AbortSlew; it answers other requests meanwhile.</summary>
        public TimeSpan AbortSlewTakes { get; init; }

        /// <summary>True = the real unattended shutdown is wired in, with its clock (<see cref="FlipNightRig.Shutdown"/>).</summary>
        public bool UnattendedShutdown { get; init; }
    }

    /// <summary>One more target of the night. <c>CrossesAt</c> is when it crosses the meridian, measured
    /// from the first target's crossing: zero = the same target again. <c>FilterFrames</c> is its filter
    /// plan (<see cref="FlipNightPlan.FilterFrames"/>); null = the first target's.</summary>
    internal sealed record FlipNightTarget(TimeSpan CrossesAt, IReadOnlyList<int>? FilterFrames = null);

    /// <summary>Where a plan with two or more filters carries its flip trigger.</summary>
    internal enum FlipTriggerPlace {

        /// <summary>One trigger for the target: the filter loops and the Switch Filter steps between them
        /// sit in one "Imaging" group (Loop x 1) inside the target block, and the group carries the
        /// trigger. The go-to and the first Switch Filter stay outside the group.</summary>
        OnePerTarget,

        /// <summary>A plan made before that: every filter loop is a direct child of the target block and
        /// carries its own trigger.</summary>
        OnePerFilterLoop,
    }

    /// <summary>
    /// #1589 — the whole flip chain in one process, on a night the test owns. Real: the
    /// <see cref="SequencerService"/> running a sequence of exposures, the <see cref="MeridianFlipTrigger"/>
    /// asked at every item boundary, the <see cref="TelescopeService"/> (its flip bookkeeping, its flip
    /// GoTo over loopback Alpaca), the <see cref="MeridianFlipExecutor"/>, the profile store and the
    /// store-backed profile the daemon runs on (so the flip settings arrive through
    /// <c>ProfileStoreMapper.ApplyMeridian</c>). Stand-ins, each only recording what it was asked: the
    /// mount (<see cref="FakeFlippingGemMount"/>), the camera (a frame takes no real time and moves the
    /// night on by its exposure), centring (always on target), the guider, autofocus, notifications.
    /// With <see cref="FlipNightPlan.RealGuider"/> the guider is real too: the daemon's <c>GuiderService</c>
    /// and its guider client, talking to a <see cref="FakeNightGuider"/> over loopback TCP.
    /// The night's clock stands still, and follows real time only while the mount stands with tracking
    /// off: the executor waits out the meridian in real seconds. From the moment the mount is told to
    /// track again the sky is fixed once more, so nothing the mount answers afterwards depends on how
    /// fast the daemon gets to it. The mount service's own 2 s background read is off: every read of the
    /// mount is one a command asked for, on the commanding thread, so no read races a command.
    /// The plan has no deep-sky target container, like a Simple Mode plan: with a target block the flip goes
    /// back to the block's own target (J2000), without one to where the mount points when the trigger fires.
    /// A plan carries one flip trigger per target: on the target's one imaging loop, or, with a filter
    /// plan of two or more filters, on the group that holds every filter loop of that target
    /// (<see cref="FlipTriggerPlace"/>).
    /// </summary>
    internal sealed class FlipNightRig : IAsyncDisposable {

        // Not Greenwich, so the site longitude takes part in the sidereal time.
        public const double LongitudeDeg = -105.0;
        public const double LatitudeDeg = 40.0;
        /// <summary>The targets' declination, unless the plan names another.</summary>
        public const double TargetDecDeg = 30.0;

        /// <summary>The declination of the place a mount that starts elsewhere points at.</summary>
        public const double ElsewhereDecDeg = 12.0;

        /// <summary>The filter names of a filter plan, in plan order.</summary>
        public static readonly IReadOnlyList<string> Filters = new[] { "L", "Ha", "OIII" };

        /// <summary>The instant the target crosses the meridian.</summary>
        public static readonly DateTimeOffset Meridian = new(2026, 3, 20, 5, 0, 0, TimeSpan.Zero);

        public static readonly double TargetRaHours = RaCrossingAt(TimeSpan.Zero);

        /// <summary>The right ascension that crosses the meridian this long after the first target does.</summary>
        public static double RaCrossingAt(TimeSpan fromMeridian) =>
            SiteAstrometry.LocalSiderealTimeDeg(Meridian + fromMeridian, LongitudeDeg) / 15.0;

        /// <summary>A flip recorded on a confirmed profile before the night: the executor must leave it alone.</summary>
        public static readonly DateTimeOffset EarlierFlip = new(2026, 3, 1, 4, 0, 0, TimeSpan.Zero);

        public const string AnnounceTitle = "Meridian flip not confirmed on this profile";
        public const string ConfirmTitle = "Confirm this profile's meridian flip";
        public const string FailedTitle = "Meridian flip failed";
        public const string MayNotHaveFlippedTitle = "The mount may not have flipped";

        private readonly object _gate = new();
        private readonly List<string> _timeline = new();
        private readonly List<FlipNightFrame> _frames = new();
        private readonly List<NotificationDto> _notifications = new();
        private readonly List<string> _events = new();
        private readonly RunEventLog _told;
        private readonly List<(string Who, Coordinates Target)> _centred = new();
        private readonly FlipNightPlan _plan;
        private readonly StoreBackedProfileService _profile;
        private readonly TelescopeService _telescope;
        private readonly GuiderService? _guiderService;
        private bool _guiding;
        private volatile bool _guiderRuns; // asked to start and not stopped since. A stop is then on record
        // also when the start failed, to show that the flip asked for it; the real service sends nothing to a guider that only loops.

        public FakeNightClock Clock { get; }
        public FakeFlippingGemMount Mount { get; }

        /// <summary>The guider program the real guider client talks to; null on a night with the stand-in.</summary>
        public FakeNightGuider? Guider { get; }
        public InMemoryProfileStore Store { get; } = new();
        public SequencerService Sequencer { get; }
        public Guid SequenceId { get; } = Guid.NewGuid();

        /// <summary>The unattended shutdown of a night that has one (<see cref="FlipNightPlan.UnattendedShutdown"/>).</summary>
        public UnattendedShutdownService? Shutdown { get; }

        /// <summary>Awaited while a step of the night is under way: <c>announce</c>, <c>recentre</c>, <c>resume recentre</c>,
        /// <c>autofocus</c>, <c>guider start</c>, <c>guider dither</c>.</summary>
        public Func<string, Task>? During { get; set; }

        /// <summary>What ends the autofocus that runs now.</summary>
        public CancellationToken FocusToken { get; private set; }

        /// <summary>The stand-in guider does not start: its calibration fails.</summary>
        public bool GuiderStartFails { get; set; }

        /// <summary>Called as the run tells each of its events, before it goes on.</summary>
        public Action<string>? OnEvent { get; set; }

        private Task DuringAsync(string step) => During?.Invoke(step) ?? Task.CompletedTask;

        /// <summary>The person presses Stop Mount, as <c>POST /telescope/abort</c> does it. The runs are told after
        /// <paramref name="runsAreToldAfter"/>, as on a machine that is busy just then.</summary>
        public async Task PressStopMountAsync(Func<Task>? runsAreToldAfter = null) {
            Note("STOP MOUNT");
            await MountStopHandler.ExecuteAsync(() => _telescope.AbortSlewAsync(CancellationToken.None), async () => {
                await (runsAreToldAfter?.Invoke() ?? Task.CompletedTask);
                await Sequencer.HoldRunsAfterMountStopAsync(CancellationToken.None);
            }, _telescope.HoldPlanMovesWhileRunsAreTold);
        }

        /// <summary>A reaction of the daemon stops the mount; nobody is there.</summary>
        public Task StopMountByReactionAsync() => _telescope.AbortSlewAsync(MountStopReasons.PoseUnverified, CancellationToken.None);

        private FlipNightRig(FlipNightPlan plan) {
            _plan = plan;
            _guiding = plan.Guiding;
            Clock = new FakeNightClock(Meridian + plan.StartsAt);
            // On the target, or at a place that crossed the meridian that long before the run starts.
            var (startRa, startDec) = plan.MountStartsElsewherePastMeridian is { } past
                ? (RaCrossingAt(plan.StartsAt - past), ElsewhereDecDeg)
                : (TargetRaHours, plan.TargetDecDeg);
            Mount = new FakeFlippingGemMount(plan.Mount, () => Clock.Now, LongitudeDeg, startRa, startDec,
                startsOn: plan.MountStartsOn, ownFlipLimit: plan.MountOwnFlipLimit, canSetPierSide: plan.MountCanSetPierSide,
                pointingError: plan.MountPointingError, starts: plan.MountStart, listsTrackingRates: plan.UnparksAndTracksFirst,
                answersAtOnce: plan.AbortSlewTakes > TimeSpan.Zero ? 4 : 1);
            Mount.CommandReceived += command => {
                Note("mount " + command);
                if (command == "abortslew") {
                    Thread.Sleep(plan.AbortSlewTakes);
                }
                if (command == "tracking=false") {
                    Clock.Run(); // the executor's meridian wait counts real seconds from here
                } else if (command == "tracking=true") {
                    Clock.Stop(); // the wait is over: the sky stands still again
                }
            };

            // The settings a daemon holds: the site and the safety policies in the store, mirrored onto the
            // NINA-side profile by the real mapper. What the store does not hold is set on the profile.
            var site = Store.GetSiteSettings() with { LatitudeDeg = LatitudeDeg, LongitudeDeg = LongitudeDeg };
            if (plan.TargetBlock) {
                // Resume's horizon guard reads the wall clock, not the night's: take the horizon out of it.
                site = site with { DefaultHorizonAltitudeDeg = -90 };
            }
            Store.PutSiteSettings(site);
            Store.PutSafetyPolicies(Store.GetSafetyPolicies() with {
                MeridianFlipAuto = plan.AutoFlip,
                MeridianPauseMin = plan.PauseMinutes,
                CalibrationCaptureDefault = "never",
                FlipSafetyEnabled = plan.FlipSafety,
                FirstFlipConfirmed = plan.FirstFlipConfirmed,
                FirstFlipCompletedUtc = plan.FirstFlipConfirmed ? EarlierFlip : null,
                FirstFlipPierSideChanged = plan.FirstFlipConfirmed,
                MeridianGuiderRecal = plan.GuiderRecal,
                MeridianUseSideOfPier = plan.UseSideOfPier,
            });
            Store.PutGuiderAdvancedSettings(Store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = plan.FlipReversesDec });
            _profile = new StoreBackedProfileService(Store);
            // Every store write maps the store onto this same profile object again (a completed flip is
            // one). The mapper leaves these three alone on this branch; once it maps one of them it would
            // put the store's value back mid-night, so they are set again after every store change, and
            // DisposeAsync checks they held. When the store holds one of them, write it with
            // Store.PutSafetyPolicies above instead, as NINA's switch is.
            SetWhatTheStoreDoesNotHold();
            Store.Changed += (_, _) => SetWhatTheStoreDoesNotHold();

            // No background read (see the class comment): the service reads the mount when a command asks.
            _telescope = new TelescopeService(profileService: _profile) {
                PierSideStore = plan.PierSideStore,
                UtcNow = () => Clock.Now,
                RefreshPeriod = plan.OldSideAfterSlew > TimeSpan.Zero || plan.ReadsTheMountInTheBackground ? TimeSpan.FromMilliseconds(50) : TimeSpan.FromHours(1),
            };
            Mount.OldSideAfterSlew = plan.OldSideAfterSlew;

            var camera = new Mock<ICameraRole>();
            camera.Setup(c => c.GetReading()).Returns(new CameraReading(true));
            var focuser = new Mock<IFocuserRole>();
            focuser.Setup(f => f.GetReading()).Returns(new FocuserReading(true, 8.0));
            var dome = new Mock<IDomeRole>();
            dome.Setup(d => d.GetReading()).Returns(default(DomeReading));

            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Returns((NotificationDto dto, CancellationToken _) => {
                    lock (_gate) {
                        _notifications.Add(dto);
                    }
                    return dto.Title == AnnounceTitle ? DuringAsync("announce") : Task.CompletedTask;
                });

            IGuiderPort guiderMediator;
            if (plan.RealGuider) {
                // The guider service the daemon runs, with the store, the sequencer and the inbox it has
                // there, and the real guider client under it. Only the guider program is a fake.
                Guider = new FakeNightGuider(calibrated: true, savedCalibration: plan.GuiderHasSavedCalibration);
                Guider.CommandReceived += command => Note("guider " + command);
                // In the store too: a store write during the night (a kept calibration) maps its port onto the profile again.
                Store.PutPhd2Settings(Store.GetPhd2Settings() with { Host = "127.0.0.1", Port = Guider.Port });
                var supervisor = new Mock<IGuiderProcessSupervisor>();
                _guiderService = new GuiderService(_profile,
                    new GuiderRecoveryCoordinator(supervisor.Object, notifications.Object, new Mock<IDiagnosticsService>().Object,
                        NullLogger<GuiderRecoveryCoordinator>.Instance),
                    NullLogger<GuiderService>.Instance, supervisor.Object, ws: null, profileStore: Store,
                    sequencerResolver: () => Sequencer, notifications: notifications.Object);
                _guiderService.ReadPierSidesFrom(() => _telescope);
                guiderMediator = _guiderService;
            } else {
                var guider = new Mock<IGuiderPort>();
                guider.SetupStatus(() => new GuiderStatus(true, Guiding));
                guider.Setup(g => g.StopGuidingAsync(It.IsAny<CancellationToken>()))
                    .ReturnsAsync(() => {
                        var guided = Guiding;
                        if (guided || _guiderRuns) {
                            _guiderRuns = false;
                            SetGuiding(false, "guider stop");
                        }
                        return guided;
                    });
                guider.Setup(g => g.AutoSelectGuideStarAsync(It.IsAny<CancellationToken>()))
                    .Returns(() => { Note("guider select star"); return Task.CompletedTask; });
                guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (bool newCalibration, IProgress<ApplicationStatus> _, CancellationToken _) => {
                        var starts = !GuiderStartFails;
                        SetGuiding(starts, plan.DitherEvery > 0 && newCalibration ? "guider start (new calibration)" : "guider start");
                        _guiderRuns = true;
                        await DuringAsync("guider start");
                        await GuiderMocks.Start(starts);
                    });
                // A dither is refused by a guider that is not guiding, as the real one refuses it.
                guider.Setup(g => g.DitherAsync(It.IsAny<CancellationToken>()))
                    .Returns(async (CancellationToken token) => {
                        var guiding = Guiding;
                        Note(guiding ? "guider dither" : "guider dither refused");
                        await DuringAsync("guider dither");
                        token.ThrowIfCancellationRequested();
                        return guiding ? new DitherResult() : throw new EquipmentRefusedException(EquipmentRefusalCause.NotGuiding, "the guider is not guiding");
                    });
                guiderMediator = guider.Object;
            }

            // Centring lands on the target it was handed (the plate solver is not under test), and the
            // target is on record. One stand-in per caller, so the night's record says who asked.
            var centering = CenteringStandIn("recentre");

            var autofocus = new Mock<IAutofocusExecutor>();
            autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (IProgress<ApplicationStatus> _, CancellationToken token) => {
                    Note("autofocus");
                    FocusToken = token;
                    await DuringAsync("autofocus");
                    return true;
                });

            var executor = new MeridianFlipExecutor(_profile, _telescope, guiderMediator, centering, dome.Object,
                new Mock<IDomeFollower>().Object, Store, notifications.Object, new Mock<IEquipmentReconnector>().Object,
                camera.Object, focuser.Object, autofocus.Object) {
                UtcNow = () => Clock.Now,
                // The 60 s "not confirmed" window, in real seconds.
                FirstFlipConfirmWait = TimeSpan.FromMilliseconds(50),
            };
            if (plan.OldSideAfterSlew == TimeSpan.Zero && !plan.ReadsTheMountInTheBackground) {
                executor.PierSidePollInterval = TimeSpan.FromMilliseconds(5); // the mount has said its last word
            }
            if (plan.WatchdogStallWindow is { } stall) {
                executor.WatchdogSampleInterval = TimeSpan.FromMilliseconds(50);
                executor.WatchdogStallWindow = stall;
            }

            // The camera: a frame takes no real time, and the night moves on by its exposure.
            var imaging = new Mock<IImagingRole>();
            imaging.Setup(m => m.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<string>()))
                .Returns((CaptureSequence capture, CancellationToken _, IProgress<ApplicationStatus> _, string _) => {
                    int number;
                    lock (_gate) {
                        number = _frames.Count + 1;
                        _frames.Add(new FlipNightFrame(number, Clock.Now - Meridian, Mount.SideOfPier, Mount.Tracking, Mount.AtPark,
                            Guider?.IsGuiding ?? _guiding, Mount.MechanicalSide));
                        _timeline.Add("frame");
                    }
                    Guider?.Settled(); // an exposure has started, so the client is done listening for "settled"
                    Clock.Advance(TimeSpan.FromSeconds(capture.ExposureTime));
                    if (number == _plan.StallAfterFrame) {
                        Clock.AdvanceTo(Meridian + _plan.StallUntil);
                    }
                    LetTheMountServiceCatchUp();
                    if (number == _plan.PauseDuringFrame) {
                        _ = Sequencer!.PauseAsync(SequenceId, null, CancellationToken.None);
                    }
                    return Task.CompletedTask;
                });

            // The plan's own go-to of its target (Simple Mode's "Slew to RA/Dec", centred).
            var planCentering = new Mock<ICenteringExecutor>();
            planCentering.Setup(c => c.CenterAsync(It.IsAny<Coordinates>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (Coordinates target, IProgress<ApplicationStatus> _, CancellationToken token) => {
                    if (!await CentreAsync("centre on target", target, token)) {
                        return CenteringResult.Failed(CenteringStep.Slew);
                    }
                    if (plan.StallAfterGoToUntil is { } until) {
                        await _telescope!.WaitForSlew(token); // stands in for the background read while the run stands still
                        Clock.AdvanceTo(Meridian + until);
                        await _telescope.WaitForSlew(token);
                    }
                    return CenteringResult.Ok;
                });

            // The filter wheel: a change takes no time and is on record. The profile knows the plan's filters,
            // as it does once a wheel has connected.
            var filterWheel = new Mock<IFilterWheelRole>();
            filterWheel.Setup(f => f.GetReading()).Returns(new FilterWheelReading(true, null));
            filterWheel.Setup(f => f.ChangeFilter(It.IsAny<FilterInfo>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns((FilterInfo filter, IProgress<ApplicationStatus> _, CancellationToken _) => {
                    Note("filter " + filter.Name);
                    return Task.FromResult<FilterInfo?>(null);
                });
            if (plan.FilterFrames is not null) {
                for (short slot = 0; slot < Filters.Count; slot++) {
                    _profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(new FilterInfo(Filters[slot], 0, slot));
                }
            }

            var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: _telescope, profileService: _profile,
                meridianFlipExecutor: executor, camera: camera.Object, imaging: imaging.Object,
                centeringExecutor: planCentering.Object, filterWheel: filterWheel.Object,
                guider: plan.DitherEvery > 0 || plan.StartsGuiding ? guiderMediator : null);
            MeridianFlipTrigger NewFlipTrigger() => new(_profile, _telescope, executor) { RecalibrateGuider = plan.RecalibrateGuiderAtFlip };
            // The flip trigger goes last: the client adds its Dither trigger ahead of it.
            void AddTheTriggers(SequentialContainer frames) {
                if (plan.DitherEvery > 0) {
                    var dither = new DitherAfterExposures { AfterExposures = plan.DitherEvery };
                    dither.TriggerRunner.Add((Dither)factory.Items.OfType<Dither>().First().Clone());
                    frames.Triggers.Add(dither);
                }
                frames.Triggers.Add(NewFlipTrigger());
            }
            TakeExposure Frame() {
                var frame = (TakeExposure)factory.Items.OfType<TakeExposure>().First().Clone();
                frame.ExposureTime = plan.Exposure.TotalSeconds;
                return frame;
            }
            SwitchFilter SwitchTo(string filter) {
                var step = (SwitchFilter)factory.Items.OfType<SwitchFilter>().First().Clone();
                step.Filter = _profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.First(f => f.Name == filter);
                return step;
            }
            // One target block, as the client builds it (buildTargetBlock, imaging_run_body.dart): the
            // centred go-to of the target, then its frames.
            SequentialContainer TargetBlock(string name, double raHours, IReadOnlyList<int>? itsFilterFrames) {
                var block = new SequentialContainer { Name = name };
                var goTo = (SlewScopeToRaDec)factory.Items.OfType<SlewScopeToRaDec>().First().Clone();
                // A plan's target is J2000; the place that crosses the meridian is its place in today's sky.
                goTo.Coordinates = new InputCoordinates(
                    new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(plan.TargetDecDeg), Epoch.JNOW).Transform(Epoch.J2000));
                goTo.Center = true;
                block.Items.Add(goTo);
                if (plan.PromptBeforeTheFrames) {
                    block.Items.Add(new WaitForUser { Text = "Swap the filter" });
                }
                if (itsFilterFrames is not { } filterFrames) {
                    var frames = new SequentialContainer { Name = "Imaging" };
                    AddTheTriggers(frames);
                    for (var i = 0; i < plan.Frames; i++) {
                        frames.Items.Add(Frame());
                    }
                    block.Items.Add(frames);
                    return block;
                }
                // A filter plan: the first Switch Filter belongs to the block; every loop is Loop x N
                // around one Take Exposure. One loop carries the flip trigger itself. Two or more sit,
                // with the Switch Filter steps between them, in one "Imaging" group that runs once and
                // carries the target's one trigger; a plan made before that has the loops in the block,
                // a trigger on each.
                var perLoop = filterFrames.Count == 1 || plan.FlipTrigger == FlipTriggerPlace.OnePerFilterLoop;
                var holder = block;
                if (!perLoop) {
                    holder = new SequentialContainer { Name = "Imaging" };
                    holder.Conditions.Add(new LoopCondition { Iterations = 1 });
                    holder.Triggers.Add(NewFlipTrigger());
                }
                for (var i = 0; i < filterFrames.Count; i++) {
                    (i == 0 ? block : holder).Items.Add(SwitchTo(Filters[i]));
                    if (i == 0 && !perLoop) {
                        block.Items.Add(holder);
                    }
                    var loop = new SequentialContainer { Name = Filters[i] + " Imaging" };
                    loop.Conditions.Add(new LoopCondition { Iterations = filterFrames[i] });
                    loop.Items.Add(Frame());
                    if (perLoop) {
                        loop.Triggers.Add(NewFlipTrigger());
                    }
                    holder.Items.Add(loop);
                }
                return block;
            }

            // No deep-sky target container on purpose (see the class comment). With no target block the
            // frames sit at the root, under the flip trigger.
            var root = new SequentialContainer { Name = "Flip night" };
            if (plan.UnparksAndTracksFirst) {
                root.Items.Add((UnparkScope)factory.Items.OfType<UnparkScope>().First().Clone());
                root.Items.Add((SetTracking)factory.Items.OfType<SetTracking>().First().Clone());
            }
            if (plan.TargetBlock) {
                root.Items.Add(TargetBlock("Target", TargetRaHours, plan.FilterFrames));
                foreach (var (target, index) in (plan.MoreTargets ?? Array.Empty<FlipNightTarget>()).Select((t, i) => (t, i))) {
                    root.Items.Add(TargetBlock(string.Create(CultureInfo.InvariantCulture, $"Target {index + 2}"),
                        RaCrossingAt(target.CrossesAt), target.FilterFrames ?? plan.FilterFrames));
                }
            } else {
                if (plan.StartsGuiding) {
                    var guide = (StartGuiding)factory.Items.OfType<StartGuiding>().First().Clone();
                    guide.ForceCalibration = true;
                    if (plan.StartsGuidingInParallel) {
                        var block = new ParallelContainer();
                        block.Items.Add(guide);
                        root.Items.Add(block);
                    } else {
                        root.Items.Add(guide);
                    }
                }
                AddTheTriggers(root);
                for (var i = 0; i < plan.Frames; i++) {
                    root.Items.Add(Frame());
                }
            }
            using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
            var body = doc.RootElement.Clone();
            var sequences = new Mock<ISequenceService>();
            sequences.Setup(s => s.GetAsync(SequenceId, It.IsAny<CancellationToken>())).ReturnsAsync(new SequenceDto(
                Id: SequenceId, Name: "Flip night", Description: null,
                CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: DateTimeOffset.UnixEpoch, Body: body, TemplateOrigin: null));

            // Resume re-centres on the plan's target when the plan has one and a centring service is wired.
            var resumeCentering = plan.TargetBlock ? CenteringStandIn("resume recentre") : null;
            _told = new RunEventLog(new RecordingWs(this));
            Shutdown = plan.UnattendedShutdown ? new UnattendedShutdownService(Store, () => Sequencer) : null;
            Sequencer = new SequencerService(new SequenceBodyDeserializer(factory), ws: _told, unattendedShutdown: Shutdown,
                sequencesResolver: () => sequences.Object, checkpoint: null, profileStore: Store, notifications: notifications.Object,
                centeringResolver: () => resumeCentering, autofocusResolver: () => autofocus.Object,
                // As the daemon wires it: Resume after a failed flip reads this mount and brings it back.
                telescopeResolver: () => _telescope,
                telescopeServiceResolver: () => _telescope,
                guiderResolver: () => guiderMediator) {
                UtcNow = () => Clock.Now, // the pause around the meridian is judged on the night's clock
            };
        }

        private void SetWhatTheStoreDoesNotHold() {
            var flip = _profile.ActiveProfile.MeridianFlipSettings;
            flip.SettleTime = 0; // the two 30 s settles, in real seconds
            if (_plan.MinutesAfterMeridian is double after) {
                flip.MinutesAfterMeridian = after;
            }
            _profile.ActiveProfile.TelescopeSettings.SettleTime = 0; // the 5 s after an ordinary go-to, in real seconds
        }

        private ICenteringService CenteringStandIn(string who) {
            var centering = new Mock<ICenteringService>();
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (Coordinates target, IProgress<PlateSolveProgress> _, IProgress<ApplicationStatus> _, CancellationToken token) =>
                    new PlateSolveResult { Success = await CentreAsync(who, target, token), Coordinates = target });
            // #1589 — the flip-safety recenter calls the options overload (5 tries, a 2° bound).
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>>(),
                    It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (Coordinates target, CenterOptions _, IProgress<PlateSolveProgress> _, IProgress<ApplicationStatus> _, CancellationToken token) =>
                    new PlateSolveResult { Success = await CentreAsync(who, target, token), Coordinates = target });
            return centering.Object;
        }

        private Func<Task>? _stopTheRecentre;

        /// <summary>The safety reaction comes during the next flip's re-centre: it pauses the run, then stops the
        /// centring. Its park is the test's to send (<see cref="ParkForSafetyAsync"/>).</summary>
        public void SafetyStopsTheNextRecentre() =>
            _stopTheRecentre = () => Sequencer.PauseActiveRunsAsync(CancellationToken.None);

        /// <summary>The safety reaction's park, through the mount service. Returns once the service reads the mount parked.</summary>
        public async Task ParkForSafetyAsync() {
            await _telescope.ParkAsync(new ParkRequestDto("safety.unsafe"), null, CancellationToken.None);
            await Poll.UntilAsync(() => Task.FromResult(_telescope.GetInfo().AtPark), TimeSpan.FromSeconds(10),
                "the mount service to read the mount as parked", TimeSpan.FromMilliseconds(20));
        }

        // What every centring stand-in does: put the request on record and call it centred. On a night
        // with a target block it first slews the mount there through the mount service, as centring
        // does, and a slew the mount refuses is a centring that failed.
        private async Task<bool> CentreAsync(string who, Coordinates target, CancellationToken token) {
            var inTheMountsFrame = target.Transform(Epoch.JNOW);
            lock (_gate) {
                _timeline.Add(who);
                _centred.Add((who, inTheMountsFrame));
            }
            if (who == "recentre" && Interlocked.Exchange(ref _stopTheRecentre, null) is { } before) {
                await before();
                throw new CenteringStoppedException();
            }
            if (who is "recentre" or "resume recentre" && During is not null) {
                await DuringAsync(who);
                await Task.Delay(500, token); // the picture and its solve, before the slew
            }
            var centred = !_plan.TargetBlock || await _telescope.SlewToCoordinatesAsync(inTheMountsFrame, MoveAsker.Center, token);
            if (_plan.ReadsTheMountInTheBackground) { // the picture that proves it takes longer than a read of the mount
                var still = 0; // in a row: a read begun during the slew can still come in late
                await Poll.UntilAsync(() => Task.FromResult((still = _telescope.GetInfo().Slewing ? 0 : still + 1) >= 10), TimeSpan.FromSeconds(10),
                    "the mount service to read the end of the slew", TimeSpan.FromMilliseconds(50), token);
            }
            return centred;
        }

        /// <summary>Builds the rig and connects the real mount service to the fake mount.</summary>
        public static async Task<FlipNightRig> ConnectAsync(FlipNightPlan plan) {
            var rig = new FlipNightRig(plan);
            await rig._telescope.ConnectAsync(new ConnectRequestDto(rig.Mount.Device), null, CancellationToken.None);
            var deadline = Stopwatch.StartNew();
            while (true) {
                var info = rig.Telescope.GetInfo();
                var readAsItStarts = plan.MountStart switch {
                    FakeGemStart.Parked => info.AtPark,
                    FakeGemStart.AtHome => info.AtHome,
                    _ => info.TrackingEnabled,
                };
                // A plan that sets the tracking rate needs the mount's rates read, as a daemon has them
                // long before a run starts: Set Tracking is skipped when its rate is not among them.
                // Only such a night's mount lists its rates (see FakeFlippingGemMount).
                var ratesRead = !plan.UnparksAndTracksFirst || info.TrackingModes.Contains(TrackingMode.Sidereal);
                if (info.Connected && info.Coordinates is not null && readAsItStarts && ratesRead && !double.IsNaN(info.TimeToMeridianFlip)) {
                    break;
                }
                if (deadline.Elapsed > TimeSpan.FromSeconds(15)) {
                    await rig.DisposeAsync();
                    Assert.Fail("the mount service never connected to the fake mount and read its position " +
                        $"(connected {info.Connected}, position {info.Coordinates is not null}, as it starts {readAsItStarts}, " +
                        $"tracking rates {ratesRead}, time to flip {!double.IsNaN(info.TimeToMeridianFlip)})");
                }
                await Task.Delay(20);
            }
            try {
                if (plan.MountStart == FakeGemStart.AtHome) {
                    await rig._telescope.ConfirmHomeAsync(CancellationToken.None); // the user's "the mount is at Home"
                }
                await rig.ConnectTheGuiderAsync();
            } catch {
                await rig.DisposeAsync();
                throw;
            }
            return rig;
        }

        // Connects the real guider service to the guider program and, on a guided night, starts guiding
        // through it, as a plan's own "start guiding" does before its first frame. What was sent up to
        // here is setup, so the night's record starts empty.
        private async Task ConnectTheGuiderAsync() {
            if (_guiderService is null || Guider is null) {
                return;
            }
            await _guiderService.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", Guider.Port), idempotencyKey: null, CancellationToken.None);
            await Poll.UntilAsync(() => Task.FromResult(_guiderService.GetReading().Connected), TimeSpan.FromSeconds(20),
                "the guider service to connect to the guider program", TimeSpan.FromMilliseconds(20));
            if (_plan.Guiding) {
                Assert.That(await _guiderService.StartGuidingAsync(forceCalibration: false, new Progress<ApplicationStatus>(_ => { }), CancellationToken.None).Guides(),
                    Is.True, "guiding started before the run");
                Guider.Settled();
                Assert.That(_guiderService.GetStatus().Guiding, Is.True, "the guider service reads the guider as guiding");
            }
            Guider.ClearCommands();
            lock (_gate) {
                _timeline.Clear();
            }
        }

        /// <summary>The real guider service, as the sequencer sees it; null on a night with the stand-in.</summary>
        public IGuiderPort? GuiderMediator => _guiderService;

        public ITelescopeMediator Telescope => _telescope;

        public IMeridianFlipSettings FlipSettings => _profile.ActiveProfile.MeridianFlipSettings;

        /// <summary>Every centring asked for, in order: who asked (<c>recentre</c> = the flip,
        /// <c>centre on target</c> = the plan's own go-to, <c>resume recentre</c> = Resume) and the
        /// target it was handed, as its place in today's sky.</summary>
        public IReadOnlyList<(string Who, Coordinates Target)> Centred {
            get {
                lock (_gate) {
                    return _centred.ToArray();
                }
            }
        }

        public bool Guiding {
            get {
                if (Guider is not null) {
                    return Guider.IsGuiding;
                }
                lock (_gate) {
                    return _guiding;
                }
            }
        }

        /// <summary>Everything the mount, the guider, centring, autofocus and the camera were asked, in order:
        /// <c>frame</c>, <c>mount &lt;command&gt;</c>, <c>guider stop</c>, <c>recentre</c>, <c>autofocus</c>,
        /// <c>guider select star</c>, <c>guider start</c>; with a target block also <c>centre on target</c>
        /// and <c>resume recentre</c>. With the real guider the guider entries are the messages the guider
        /// program received instead: <c>guider &lt;message&gt;</c> (<see cref="FakeNightGuider.Commands"/>),
        /// and <c>guider calibrated</c> / <c>guider settled</c> where the test let a held guider go on.</summary>
        public IReadOnlyList<string> Timeline {
            get {
                lock (_gate) {
                    return _timeline.ToArray();
                }
            }
        }

        public IReadOnlyList<FlipNightFrame> Frames {
            get {
                lock (_gate) {
                    return _frames.ToArray();
                }
            }
        }

        public IReadOnlyList<NotificationDto> Notifications {
            get {
                lock (_gate) {
                    return _notifications.ToArray();
                }
            }
        }

        /// <summary>The WebSocket event types the run published, in order.</summary>
        public IReadOnlyList<string> Events {
            get {
                lock (_gate) {
                    return _events.ToArray();
                }
            }
        }

        public string TimelineText => string.Join(", ", Timeline);

        /// <summary>One look of the daemon's own watch on this night's mount.</summary>
        public async Task MeridianWatchTickAsync() {
            using var watch = new MeridianStopWatch(Store, _telescope, () => Sequencer, null, Microsoft.Extensions.Logging.Abstractions.NullLogger<MeridianStopWatch>.Instance);
            await watch.TickAsync(CancellationToken.None);
        }

        public Task StartAsync() => Sequencer.StartAsync(SequenceId,
            new SequenceStartRequestDto(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false),
            null, CancellationToken.None);

        public async Task<SequenceRunStateDto> RunStateAsync() =>
            await Sequencer.GetRunStateAsync(SequenceId, CancellationToken.None)
                ?? throw new AssertionException("the sequence has no run");

        /// <summary>Waits for the run to reach <paramref name="state"/>; fails with the night's timeline.
        /// A wait for Completed fails at once when the run stops to wait for the user: nothing in the
        /// run takes it on from there.</summary>
        public Task<SequenceRunStateDto> WaitForStateAsync(SequenceRunState state, TimeSpan? timeout = null) =>
            WaitForAsync(s => s.State == state, $"the run to be {state}", timeout,
                stuck: state == SequenceRunState.Completed ? s => s.State == SequenceRunState.PausedAwaitingUser : null);

        /// <summary>Waits until the run has ended or is waiting for the user, whichever comes.</summary>
        public Task<SequenceRunStateDto> WaitForTheRunToSettleAsync() => WaitForAsync(
            s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped or SequenceRunState.PausedAwaitingUser,
            "the run to end or to wait for the user");

        /// <param name="stuck">A state the run will not leave by itself: the wait ends there.</param>
        public async Task<SequenceRunStateDto> WaitForAsync(Func<SequenceRunStateDto, bool> reached, string what, TimeSpan? timeout = null,
                Func<SequenceRunStateDto, bool>? stuck = null) {
            // The time between two looks counts as a second at the most. A test machine can stand still for half a minute (a
            // virtual one whose host is busy): the run stood still with it, and the first look after it must not be the last.
            var left = timeout ?? TimeSpan.FromSeconds(30);
            var longest = TimeSpan.Zero;
            var sinceLook = Stopwatch.StartNew();
            SequenceRunStateDto? last = null;
            var gaveUp = "timed out";
            while (left > TimeSpan.Zero) {
                last = await Sequencer.GetRunStateAsync(SequenceId, CancellationToken.None);
                if (last is not null && reached(last)) {
                    await _told.ToldAsync(Sequencer, SequenceId);
                    return last;
                }
                if (last is { State: SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped }
                        || (last is not null && stuck?.Invoke(last) == true)) {
                    gaveUp = "gave up"; // the run will not get there
                    break;
                }
                await Task.Delay(20);
                var gap = sinceLook.Elapsed;
                sinceLook.Restart();
                longest = gap > longest ? gap : longest;
                left -= gap < TimeSpan.FromSeconds(1) ? gap : TimeSpan.FromSeconds(1);
            }
            throw new AssertionException(
                $"{gaveUp} waiting for {what}; the run is {last?.State.ToString() ?? "not started"} " +
                $"(reason {last?.ReasonCode ?? "none"}, \"{last?.CurrentInstructionDescription}\"). Night so far: {TimelineText}. " +
                $"Thread pool: {ThreadPool.ThreadCount} threads, {ThreadPool.PendingWorkItemCount} waiting. Longest time between two looks: {longest.TotalSeconds:0.0} s. The mount: {Mount.Doing}. " +
                $"Alerts: {string.Join(" | ", Notifications.Select(n => n.Title + ": " + n.Message))}");
        }

        /// <summary>With the real guider: the calibration the test held is over.</summary>
        public void FinishTheGuidersCalibration() {
            Note("guider calibrated");
            Guider!.CompleteCalibration();
        }

        /// <summary>With the real guider: the settle the test held is over, the guider says "settled".</summary>
        public void LetTheGuiderSettle() {
            Note("guider settled");
            Guider!.ReleaseSettle();
        }

        /// <summary>The mount's link drops and comes back. Returns once the service has read the mount again.</summary>
        public async Task ReconnectTheMountAsync() {
            await _telescope.DisconnectAsync(null, CancellationToken.None);
            await Poll.UntilAsync(() => Task.FromResult(!_telescope.GetInfo().Connected), TimeSpan.FromSeconds(10),
                "the mount service to let go of the mount", TimeSpan.FromMilliseconds(20));
            await _telescope.ConnectAsync(new ConnectRequestDto(Mount.Device), null, CancellationToken.None);
            await Poll.UntilAsync(() => Task.FromResult(_telescope.GetInfo() is { Connected: true, TrackingEnabled: true, Coordinates: not null }),
                TimeSpan.FromSeconds(10), "the mount service to read the mount again", TimeSpan.FromMilliseconds(20));
        }

        /// <summary>What a user does at the mount after a failed flip parked it: unpark it and turn tracking
        /// back on, through the mount service. Returns once the service has read both from the mount.</summary>
        public async Task UnparkAndTrackAsync() {
            Assert.That(await _telescope.UnparkTelescope(new Progress<ApplicationStatus>(_ => { }), CancellationToken.None), Is.True,
                "the mount service unparked the mount");
            Assert.That(_telescope.SetTrackingEnabled(true), Is.True, "the mount service turned tracking on");
            await Poll.UntilAsync(() => {
                var info = _telescope.GetInfo();
                return Task.FromResult(!info.AtPark && info.TrackingEnabled);
            }, TimeSpan.FromSeconds(10), "the mount service to read the mount as unparked and tracking", TimeSpan.FromMilliseconds(20));
        }

        /// <summary>
        /// The run state at the moment the mount receives <paramref name="command"/>. The mount holds its
        /// answer until the run state is <paramref name="settled"/> (the run's reports reach it through the
        /// thread pool) or 10 s passed, so the flip cannot move on meanwhile and no timing decides the read.
        /// Call the result once the run has got past the command: it fails, with the night's timeline, when
        /// the mount never received it (a run that never flipped still completes on its frames alone).
        /// The 10 s cap is reached only on a failing night (a passing run reports within milliseconds) and
        /// the state then read fails the caller's own asserts; it is long so a slow runner's thread pool
        /// does not fail a good night.
        /// </summary>
        public Func<Task<SequenceRunStateDto>> RunStateWhenTheMountReceives(string command, Func<SequenceRunStateDto, bool> settled) {
            var seen = new TaskCompletionSource<SequenceRunStateDto>(TaskCreationOptions.RunContinuationsAsynchronously);
            Mount.CommandReceived += received => {
                if (received != command || seen.Task.IsCompleted) {
                    return;
                }
                var waited = Stopwatch.StartNew();
                while (true) {
                    var state = Sequencer.GetRunStateAsync(SequenceId, CancellationToken.None).GetAwaiter().GetResult();
                    if (state is not null && (settled(state) || waited.Elapsed > TimeSpan.FromSeconds(10))) {
                        seen.TrySetResult(state);
                        return;
                    }
                    Thread.Sleep(10);
                }
            };
            return async () => {
                if (await Task.WhenAny(seen.Task, Task.Delay(TimeSpan.FromSeconds(15))) != seen.Task) {
                    throw new AssertionException($"the mount never received '{command}'. Night: {TimelineText}");
                }
                return await seen.Task;
            };
        }

        /// <summary>
        /// Stops the run and frees the rig. Under <c>await using</c> a throw from here would replace the test
        /// body's own failure, so nothing here throws: every step runs even when one before it failed, and a
        /// failed step, or flip settings that did not last the night, fails the test through
        /// <see cref="FailWithoutThrowing"/>. A body that already threw keeps its exception as the test's.
        /// </summary>
        public async ValueTask DisposeAsync() {
            await TeardownStepAsync("stopping the run", async () => {
                var state = await Sequencer.GetRunStateAsync(SequenceId, CancellationToken.None);
                if (state is { State: not (SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped) }) {
                    await Sequencer.AbortAsync(SequenceId, null, CancellationToken.None);
                    // Let the run unwind before the mount goes away under it.
                    for (var i = 0; i < 250; i++) {
                        state = await Sequencer.GetRunStateAsync(SequenceId, CancellationToken.None);
                        if (state is null or { State: SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped }) {
                            break;
                        }
                        await Task.Delay(20);
                    }
                }
            });
            await TeardownStepAsync("disposing the unattended shutdown", () => {
                Shutdown?.Dispose();
                return Task.CompletedTask;
            });
            await TeardownStepAsync("disposing the guider service", () => {
                _guiderService?.Dispose();
                return Task.CompletedTask;
            });
            await TeardownStepAsync("disposing the fake guider", async () => {
                if (Guider is not null) {
                    await Guider.DisposeAsync();
                }
            });
            // Read before the profile goes: did the hand-set settings last the night?
            await TeardownStepAsync("reading the flip settings", () => {
                var flip = FlipSettings;
                var goToSettle = _profile.ActiveProfile.TelescopeSettings.SettleTime;
                var held = flip.UseSideOfPier == _plan.UseSideOfPier && flip.SettleTime == 0 && goToSettle == 0
                    && (_plan.MinutesAfterMeridian is not double after || flip.MinutesAfterMeridian == after);
                if (!held) {
                    FailWithoutThrowing(
                        "the flip settings the rig set on the profile did not last the night, so the night did not test what its plan says: " +
                        $"found UseSideOfPier {flip.UseSideOfPier}, MinutesAfterMeridian {flip.MinutesAfterMeridian}, SettleTime {flip.SettleTime}, " +
                        $"go-to settle {goToSettle}; the plan asked for UseSideOfPier {_plan.UseSideOfPier}, MinutesAfterMeridian " +
                        $"{_plan.MinutesAfterMeridian?.ToString(System.Globalization.CultureInfo.InvariantCulture) ?? "(the profile's own)"}, SettleTime 0, go-to settle 0.");
                }
                return Task.CompletedTask;
            });
            await TeardownStepAsync("disposing the mount service", () => {
                _telescope.Dispose();
                return Task.CompletedTask;
            });
            await TeardownStepAsync("disposing the profile", () => {
                _profile.Dispose();
                return Task.CompletedTask;
            });
            await TeardownStepAsync("disposing the fake mount", () => Mount.DisposeAsync().AsTask());
        }

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Test teardown: any failure is recorded on the test result, not swallowed, and the next step must still run.")]
        private static async Task TeardownStepAsync(string step, Func<Task> run) {
            try {
                await run();
            } catch (Exception e) {
                FailWithoutThrowing($"tearing the rig down failed {step}: {e}");
            }
        }

        /// <summary>Fails the current test without throwing: the failure is recorded on the test's result,
        /// so it fails a test that otherwise passed and stands beside, not in place of, an exception the
        /// body already threw. Written to the test output as well.</summary>
        internal static void FailWithoutThrowing(string message) {
            TestContext.Out.WriteLine("FAILED: " + message);
            NUnit.Framework.Internal.TestExecutionContext.CurrentContext.CurrentResult.RecordAssertion(
                NUnit.Framework.Interfaces.AssertionStatus.Failed, message);
        }

        private void Note(string what) {
            lock (_gate) {
                _timeline.Add(what);
            }
        }

        // A frame moves the night on in no real time. An hour-angle side changes with the clock alone, so
        // after a jump the mount service holds the side from before it; on a real night its 2 s background
        // read sees the change within 2 s out of minutes. That read is off here, so ask for one: a wait
        // for a slew that is not running reads the mount once.
        private void LetTheMountServiceCatchUp() {
            var waited = Stopwatch.StartNew();
            while (!Mount.AtPark && _telescope.GetInfo().SideOfPier != Mount.SideOfPier) {
                if (waited.Elapsed > TimeSpan.FromSeconds(15)) {
                    throw new TimeoutException("the mount service never read the mount's new pier side");
                }
                _telescope.WaitForSlew(CancellationToken.None).GetAwaiter().GetResult();
                if (_telescope.GetInfo().SideOfPier == Mount.MechanicalSide) {
                    return; // #1134: the mount reports the hour angle's side, and the service knows it did not move
                }
            }
        }

        private void SetGuiding(bool guiding, string what) {
            lock (_gate) {
                _guiding = guiding;
                _timeline.Add(what);
            }
        }

        private sealed class RecordingWs(FlipNightRig rig) : IWsBroadcaster {
            public long CurrentSequence {
                get {
                    lock (rig._gate) {
                        return rig._events.Count;
                    }
                }
            }

            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, JsonElement payload, CancellationToken ct) {
                lock (rig._gate) {
                    rig._events.Add(eventType);
                }
                rig.OnEvent?.Invoke(eventType);
                return Task.CompletedTask;
            }
        }
    }

    /// <summary>
    /// #1589 — Ara's meridian flip from end to end for the first time: a running sequence reaches an item
    /// boundary, the trigger decides from the mount service's own flip time, the executor runs, the mount
    /// service sends the flip GoTo to a mount over Alpaca, and the run carries on. Every case asserts on
    /// what the mount received and what the run published. See <see cref="FlipNightRig"/> for what is real.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP and a real-time meridian wait: not part of the quick unit run
    [Category("bench")] // loopback-only, runs in the default job too
    public class MeridianFlipEndToEndTest {

        // The night follows real time from the moment the mount stops tracking, so a time read after
        // that is later than the boundary by however long the flip took.
        private static readonly TimeSpan FlipSlack = TimeSpan.FromSeconds(30);

        // "No pause": the store's pause is 0, so the profile's own window applies (5 to 10 minutes past
        // the meridian) and the flip starts with no wait. One-minute frames from 3.5 minutes past the
        // meridian put the boundaries at 3.5, 4.5 (too early), 5.5 (flip), then 6.5 to 10.5.
        private static FlipNightPlan NoPause(FakeGemBehaviour mount) => new(mount, TimeSpan.FromMinutes(3.5));

        private static readonly TimeSpan NoPauseFlipAt = TimeSpan.FromMinutes(5.5);
        private const int NoPauseFramesBeforeFlip = 2;

        // "Pause": the store's pause is on, so the run stops before the meridian, the mount waits with
        // tracking off and flips once the target is "minutes after" past it. That wait is real time, so
        // these nights shorten it: a stall puts the boundary 0.4 s before the meridian, and "minutes
        // after" is 1.5 s (no stored setting reaches it; the profile's own is 5 minutes). The executor
        // counts the 1.9 s down in whole seconds, so the GoTo leaves a second after the boundary, 0.6 s
        // past the meridian. The mount stood still through the wait, so it comes back pointing 0.4 s
        // east of the meridian, and stays there: the night's clock stops when it is told to track again.
        private const double ShortMinutesAfter = 0.025;

        private static FlipNightPlan ShortPause(FakeGemBehaviour mount) => new(mount, TimeSpan.FromMinutes(-10)) {
            PauseMinutes = 1,
            MinutesAfterMeridian = ShortMinutesAfter,
            Frames = 5,
            StallAfterFrame = 1,
            StallUntil = TimeSpan.FromSeconds(-0.4),
        };

        private static readonly string[] FlipWithPierSideWrite = { "tracking=false", "tracking=true", "sideofpier=0", "goto" };
        private static readonly string[] FlipWithPierSideWriteRefused = { "tracking=false", "tracking=true", "sideofpier=0 (refused)", "goto" };
        private static readonly string[] FlipByGoToAlone = { "tracking=false", "tracking=true", "goto" };
        private static readonly string[] FailedFlipThenPark = { "tracking=false", "tracking=true", "goto", "park" };
        private static readonly string[] StoppedWait = { "tracking=false", "tracking=true" };
        private static readonly string[] AbortAndPark = { "abortslew", "park" };
        private static readonly string[] GuiderStop = { "guider stop" };
        private static readonly string[] JustTheAbort = { "mount abortslew" };
        private static readonly string[] AbortThenGuiderStop = { "mount abortslew", "guider stop" };
        private static readonly string[] RecoveryWithGuider = { "recentre", "autofocus", "guider select star", "guider start" };
        private static readonly string[] RecoveryUnguided = { "recentre", "autofocus" };
        private static readonly string[] OneRecentre = { "recentre" };
        private static readonly string[] AnnouncedThenAskedToConfirm = { FlipNightRig.AnnounceTitle, FlipNightRig.ConfirmTitle };
        private static readonly string[] AnnouncedWarnedThenAskedToConfirm = {
            FlipNightRig.AnnounceTitle, FlipNightRig.MayNotHaveFlippedTitle, FlipNightRig.ConfirmTitle,
        };
        private const string SwitchOffSoCheckByEye = "\"Use telescope side of pier\" is off for this profile, so check by eye";

        private static IEnumerable<string> Frames(int count) => Enumerable.Repeat("frame", count);

        private static IEnumerable<string> OnMount(string[] commands) => commands.Select(c => "mount " + c);

        private static void AssertOneGoToBackToTheTarget(FlipNightRig night) {
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Mount.GoTos[0].RaHours, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6));
            Assert.That(night.Mount.GoTos[0].DecDeg, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));
        }

        // The mount's reported side says nothing on an hour-angle-side mount (it follows the clock), so
        // these look at the side the mount is really on.
        private static void AssertTheMountReallyFlipped(FlipNightRig night, int framesBeforeFlip) {
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierEast), "the mount is on the other side, whatever it reports");
            Assert.That(night.Frames.Take(framesBeforeFlip).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(framesBeforeFlip).Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierEast),
                "every frame after the flip was taken from the other side");
        }

        [Test]
        public async Task A_run_with_no_pause_flips_a_mechanical_mount_once_inside_its_window_and_carries_on() {
            // The mount lands a minute of right ascension off its GoTo target, so the place it points at
            // after the flip slew is not the target: the re-centre has to be handed the target itself.
            var pointingError = TimeSpan.FromMinutes(1);
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with { MountPointingError = pointingError });

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            // What the mount received: tracking off and on, the pier-side write, one GoTo back to the target.
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipWithPierSideWrite));
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(NoPauseFlipAt, NoPauseFlipAt + FlipSlack));
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "the mount changed side");
            Assert.That(night.Telescope.GetInfo().SideOfPier, Is.EqualTo(PierSide.pierEast), "and the mount service saw it");
            Assert.That(night.Mount.Tracking, Is.True);

            // One re-centre, on the target the flip went back to, not on where the mount ended up.
            Assert.That(TimeSpan.FromHours(night.Mount.RightAscensionHours - FlipNightRig.TargetRaHours),
                Is.EqualTo(pointingError).Within(TimeSpan.FromSeconds(1)), "the mount landed off the target");
            Assert.That(night.Centred.Select(c => c.Who), Is.EqualTo(OneRecentre));
            Assert.That(night.Centred[0].Target.RA, Is.EqualTo(FlipNightRig.TargetRaHours).Within(1e-6));
            Assert.That(night.Centred[0].Target.Dec, Is.EqualTo(FlipNightRig.TargetDecDeg).Within(1e-6));

            // The flip's order, and the frames around it.
            Assert.That(night.Timeline, Is.EqualTo(Frames(NoPauseFramesBeforeFlip)
                .Concat(GuiderStop).Concat(OnMount(FlipWithPierSideWrite)).Concat(RecoveryWithGuider)
                .Concat(Frames(8 - NoPauseFramesBeforeFlip))));
            Assert.That(night.Frames.Take(NoPauseFramesBeforeFlip).Select(f => f.Side), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(NoPauseFramesBeforeFlip).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)),
                "the run was asked again at boundaries inside the window and after it, and never flipped back");

            // What the run and the profile published.
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(done.ReasonCode, Is.Null);
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));
            var recorded = night.Store.GetSafetyPolicies();
            Assert.That(recorded.FirstFlipCompletedUtc, Is.InRange(FlipNightRig.Meridian + NoPauseFlipAt, FlipNightRig.Meridian + NoPauseFlipAt + FlipSlack),
                "the completed flip is on record");
            Assert.That(recorded.FirstFlipPierSideChanged, Is.True);
            Assert.That(recorded.FirstFlipConfirmed, Is.False, "only the user confirms a flip");
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm));
        }

        [Test]
        public async Task A_run_with_a_pause_waits_out_the_meridian_with_tracking_off_then_flips_a_mechanical_mount() {
            // A confirmed profile and an unguided plan this time. The mount's own flip limit is a quarter
            // of a second past the meridian: a GoTo sent before that would leave it where it is.
            var plan = ShortPause(FakeGemBehaviour.Physical) with {
                FirstFlipConfirmed = true, Guiding = false, MountOwnFlipLimit = TimeSpan.FromSeconds(0.25),
            };
            await using var night = await FlipNightRig.ConnectAsync(plan);

            // What the run says at the end of the wait, read while the mount is being told to track again.
            var endOfWait = night.RunStateWhenTheMountReceives("tracking=true", s => s.ReasonCode == "meridian");

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            var waiting = await endOfWait();
            Assert.That(waiting.State, Is.EqualTo(SequenceRunState.Running));
            Assert.That(waiting.ReasonCode, Is.EqualTo("meridian"), "the run says it is waiting on the meridian");
            Assert.That(waiting.ReasonText, Does.Contain("Passing meridian"));
            Assert.That(waiting.MeridianWaitSecondsLeft, Is.InRange(1, 2));

            // The pier-side write comes while the mount still points east of the meridian (it stood still
            // through the wait), so this mount refuses it and the GoTo alone flips it.
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipWithPierSideWriteRefused));
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].SideBefore, Is.EqualTo(PierSide.pierWest));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(plan.MountOwnFlipLimit, FlipSlack),
                "the GoTo went out after the target crossed the meridian");
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.Tracking, Is.True);

            Assert.That(night.Timeline, Is.EqualTo(Frames(1)
                .Concat(OnMount(FlipWithPierSideWriteRefused)).Concat(RecoveryUnguided).Concat(Frames(4))), "an idle guider is left alone");
            Assert.That(night.Frames[0].Side, Is.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Skip(1).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);

            Assert.That(done.InstructionsCompleted, Is.EqualTo(5));
            Assert.That(done.ReasonCode, Is.Null, "the wait is over, so is its reason");
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipCompletedUtc, Is.EqualTo(FlipNightRig.EarlierFlip),
                "a confirmed profile keeps its own record");
            Assert.That(night.Notifications, Is.Empty, "a confirmed profile flips without an alert");
        }

        [Test]
        public async Task A_run_flips_an_hour_angle_side_mount_once_with_side_of_pier_off() {
            // AlpacaBridge's iOptron and ZWO drivers: the side is the hour-angle sign. With NINA's switch
            // off the trigger ignores it and the executor does not compare it before and after the GoTo.
            // The mount says it takes a pier-side write, so only the switch keeps that write from being sent.
            await using var night = await FlipNightRig.ConnectAsync(ShortPause(FakeGemBehaviour.HourAngle) with {
                UseSideOfPier = false, MountCanSetPierSide = true,
            });

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Mount.Commands, Is.EqualTo(FlipByGoToAlone), "no pier-side write with the switch off");
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].SideBefore, Is.EqualTo(PierSide.pierWest), "it stood still through the wait, east of the meridian");
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(TimeSpan.Zero, FlipSlack));
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            AssertTheMountReallyFlipped(night, framesBeforeFlip: 1);

            Assert.That(night.Timeline, Is.EqualTo(Frames(1)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider).Concat(Frames(4))));
            Assert.That(night.Frames.Skip(1).Select(f => f.Side), Is.All.EqualTo(PierSide.pierEast));

            Assert.That(done.InstructionsCompleted, Is.EqualTo(5));
            // The side this mount reports did change (west through the wait, east on the target), but
            // nothing read it: the flip is on record as one to check by eye.
            var recorded = night.Store.GetSafetyPolicies();
            Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the completed flip is on record");
            Assert.That(recorded.FirstFlipPierSideChanged, Is.False, "the pier side was not compared");
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm));
            Assert.That(night.Notifications[^1].Message, Does.Contain(SwitchOffSoCheckByEye));
        }

        // (whether the mount says it takes a pier-side write)
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_run_with_a_pause_flips_an_hour_angle_side_mount_once_with_side_of_pier_on(bool mountCanSetPierSide) {
            // What the beta rigs run: an iOptron or ZWO mount, NINA's switch on (the default) and a
            // pause before the meridian. The mount stood still through the wait, so
            // it reads west when the flip starts and east once it is on the target, past the meridian.
            await using var night = await FlipNightRig.ConnectAsync(ShortPause(FakeGemBehaviour.HourAngle) with {
                MountCanSetPierSide = mountCanSetPierSide,
            });

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            // A mount that takes the write is sent it and refuses it (it still points east of the
            // meridian); either way one GoTo, sent after the target crossed, does the flip.
            var commands = mountCanSetPierSide ? FlipWithPierSideWriteRefused : FlipByGoToAlone;
            Assert.That(night.Mount.Commands, Is.EqualTo(commands));
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].SideBefore, Is.EqualTo(PierSide.pierWest));
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(TimeSpan.Zero, FlipSlack), "the GoTo went out after the meridian");
            AssertTheMountReallyFlipped(night, framesBeforeFlip: 1);
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Mount.AtPark, Is.False);

            // The four frames after it meet boundaries past the meridian, where the mount reads east:
            // no second flip, and the run completes.
            Assert.That(night.Timeline, Is.EqualTo(Frames(1)
                .Concat(GuiderStop).Concat(OnMount(commands)).Concat(RecoveryWithGuider).Concat(Frames(4))));
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(2)));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(5));
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "no failure alert");
            var recorded = night.Store.GetSafetyPolicies();
            Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the completed flip is on record");
            Assert.That(recorded.FirstFlipPierSideChanged, Is.True);
        }

        // (the store's flip safety)
        [TestCase(true)]
        [TestCase(false)]
        public async Task With_side_of_pier_off_an_hour_angle_side_mount_flips_with_no_pause_and_the_run_carries_on(bool flipSafety) {
            // With no pause the target is already past the meridian when the flip starts, so an hour-angle
            // side reads east before the GoTo and east after it. With NINA's switch off the trigger goes
            // by time alone and the executor compares nothing, so the run carries on, with flip safety
            // on (the flight check, the watchdog and the re-centre check stay) or off.
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.HourAngle) with {
                UseSideOfPier = false, FlipSafety = flipSafety,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipByGoToAlone));
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].SideBefore, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast));
            AssertTheMountReallyFlipped(night, NoPauseFramesBeforeFlip);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Timeline, Is.EqualTo(Frames(NoPauseFramesBeforeFlip)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider)
                .Concat(Frames(8 - NoPauseFramesBeforeFlip))));
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)),
                "the run was asked again at boundaries inside the window and after it, and never flipped back");

            // No "may not have flipped" warning and no failure: the same side twice means nothing here.
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm));
            Assert.That(night.Notifications[^1].Message, Does.Contain(SwitchOffSoCheckByEye));
            var recorded = night.Store.GetSafetyPolicies();
            Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the flip is on record for the user to check by eye");
            Assert.That(recorded.FirstFlipPierSideChanged, Is.False);
        }

        // (the mount keeps answering the side it started on; else it answers "unknown")
        [TestCase(true)]
        [TestCase(false)]
        public async Task With_side_of_pier_off_a_mount_whose_pier_side_says_nothing_is_flipped_once(bool misreportsSide) {
            // A mount that flips and whose driver says nothing useful about it. With NINA's switch on
            // a mount that keeps answering its old side is flipped again at every boundary while the
            // window is open (one that answers "unknown" is not: the next case); with it off the
            // trigger goes by time and by its own memory of the flip. Flip safety stays on.
            var mount = misreportsSide ? FakeGemBehaviour.MisreportsSide : FakeGemBehaviour.Unknown;
            await using var night = await FlipNightRig.ConnectAsync(NoPause(mount) with { UseSideOfPier = false });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipByGoToAlone));
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(NoPauseFlipAt, NoPauseFlipAt + FlipSlack));
            AssertTheMountReallyFlipped(night, NoPauseFramesBeforeFlip);
            Assert.That(night.Timeline, Is.EqualTo(Frames(NoPauseFramesBeforeFlip)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider)
                .Concat(Frames(8 - NoPauseFramesBeforeFlip))), "one flip, though four more boundaries fall inside the window");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm));
        }

        [Test]
        public async Task A_mount_with_no_pier_side_is_flipped_once() {
            // NINA's switch on (the default) and a mount that answers "unknown" at every read. The
            // trigger goes by time alone for such a mount, so the boundaries at 6.5, 7.5, 8.5 and 9.5
            // minutes past the meridian are all still inside the flip window: only the trigger's own
            // record of its flip keeps each of them from running the whole routine again.
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Unknown));

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipByGoToAlone), "one flip; this mount takes no pier-side write");
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(NoPauseFlipAt, NoPauseFlipAt + FlipSlack));
            AssertTheMountReallyFlipped(night, NoPauseFramesBeforeFlip);
            Assert.That(night.Timeline, Is.EqualTo(Frames(NoPauseFramesBeforeFlip)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider)
                .Concat(Frames(8 - NoPauseFramesBeforeFlip))), "one flip, though four more boundaries fall inside the window");
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)),
                "the run was asked again at boundaries inside the window and after it");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));

            // Ara could not see the flip on this mount, and says so once: the flip is on record to check by eye.
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm));
            Assert.That(night.Notifications[^1].Message, Does.Contain("The mount did not report its pier side, so check by eye"));
            var recorded = night.Store.GetSafetyPolicies();
            Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the completed flip is on record");
            Assert.That(recorded.FirstFlipPierSideChanged, Is.False);
        }

        // (the user confirmed a flip on this profile before)
        [TestCase(false)]
        [TestCase(true)]
        public async Task On_a_mount_with_no_pier_side_a_flip_goto_that_leaves_the_mount_on_its_side_is_tried_once_and_is_not_caught(bool firstFlipConfirmed) {
            // What flipping once costs on such a mount. Its own flip point is 6 minutes past the
            // meridian and the flip GoTo comes at 5.5, so the mount stays on its side. It reports no
            // side, so Ara cannot tell: the flip counts as done, the trigger remembers it and the rest
            // of the night is taken from the old side. Before the trigger read its record here, the
            // GoTo at 6.5 minutes flipped this mount, by accident. On a profile with no confirmed flip
            // the user is asked to check by eye, and that is all that says so. On a confirmed profile
            // nothing says so: the run ends "Completed" with no message. Both are held here as they are
            // today; the same night with the switch off is in MeridianFlipEndToEndEdgesTest.
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Unknown) with {
                MountOwnFlipLimit = TimeSpan.FromMinutes(6),
                FirstFlipConfirmed = firstFlipConfirmed,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Events, Does.Contain("sequence.complete").And.Not.Contain("sequence.paused"));
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipByGoToAlone), "one flip, not tried again; no park. " + night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Mount.GoTos[0].TargetPastMeridian, Is.InRange(NoPauseFlipAt, NoPauseFlipAt + FlipSlack));
            Assert.That(night.Timeline, Is.EqualTo(Frames(NoPauseFramesBeforeFlip)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider)
                .Concat(Frames(8 - NoPauseFramesBeforeFlip))), "the whole routine ran once, and guiding came back");
            Assert.That(night.Mount.AtPark, Is.False);

            // The cost: the mount never changed side, and every frame is from the old side.
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierWest), "the mount never changed side");
            Assert.That(night.Frames, Has.Count.EqualTo(8));
            Assert.That(night.Frames.Select(f => f.MechanicalSide), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames.Select(f => f.Tracking), Is.All.True);
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)),
                "the run was asked again at boundaries inside the window and after it");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));

            if (firstFlipConfirmed) {
                Assert.That(night.Notifications, Is.Empty, "a confirmed profile gets no message of any kind. " + night.TimelineText);
            } else {
                Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedThenAskedToConfirm), "no failure alert");
                Assert.That(night.Notifications[^1].Message, Does.Contain("The mount did not report its pier side, so check by eye"));
                var recorded = night.Store.GetSafetyPolicies();
                Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the flip is on record for the user to check by eye");
                Assert.That(recorded.FirstFlipPierSideChanged, Is.False);
            }
        }

        [Test]
        public async Task With_flip_safety_off_and_side_of_pier_on_a_mount_that_reports_the_same_side_is_flipped_and_the_user_is_told_to_check() {
            // A driver that misreports: the mount flips and keeps answering the side it started on. With
            // NINA's switch on the executor compares the side; with flip safety off the same side is a
            // warning, not a failure. The flip comes before the last frame: at a later boundary the
            // trigger would read the old side again and flip again, which is what the switch is for.
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.MisreportsSide) with {
                FlipSafety = false, Frames = NoPauseFramesBeforeFlip + 1,
            });

            await night.StartAsync();
            var done = await night.WaitForTheRunToSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), night.TimelineText);
            Assert.That(night.Mount.Commands, Is.EqualTo(FlipByGoToAlone), "this mount takes no pier-side write");
            AssertOneGoToBackToTheTarget(night);
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierWest), "the mount still answers its old side");
            AssertTheMountReallyFlipped(night, NoPauseFramesBeforeFlip);
            Assert.That(night.Timeline, Is.EqualTo(Frames(NoPauseFramesBeforeFlip)
                .Concat(GuiderStop).Concat(OnMount(FlipByGoToAlone)).Concat(RecoveryWithGuider).Concat(Frames(1))));

            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(AnnouncedWarnedThenAskedToConfirm));
            Assert.That(night.Notifications[1].Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(night.Notifications[1].Message, Does.Contain("same pier side (pierWest)").And.Contain("turn off \"Use telescope side of pier\""));
            var recorded = night.Store.GetSafetyPolicies();
            Assert.That(recorded.FirstFlipCompletedUtc, Is.Not.Null, "the flip is on record for the user to check by eye");
            Assert.That(recorded.FirstFlipPierSideChanged, Is.False);
        }

        [Test]
        public async Task A_mount_that_stays_on_its_side_is_parked_and_the_run_waits_for_the_user() {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.NeverSwaps));

            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await Task.Delay(300); // nothing moves on while it waits
            paused = await night.RunStateAsync();

            Assert.That(night.Mount.Commands, Is.EqualTo(FailedFlipThenPark), "the GoTo was sent, then the safe rest parked the mount");
            Assert.That(night.Mount.AtPark, Is.True);
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierWest));

            Assert.That(paused.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(paused.InstructionsCompleted, Is.EqualTo(NoPauseFramesBeforeFlip));
            Assert.That(night.Frames, Has.Count.EqualTo(NoPauseFramesBeforeFlip), "no frame on the wrong side");
            Assert.That(night.Events, Does.Contain("sequence.paused").And.Not.Contain("sequence.complete"));
            Assert.That(night.Timeline, Does.Not.Contain("recentre").And.Not.Contain("autofocus").And.Not.Contain("guider start"),
                "nothing re-centres or guides a mount that did not flip");
            Assert.That(night.Guiding, Is.False, "the guider stays stopped");

            var failure = night.Notifications.Single(n => n.Title == FlipNightRig.FailedTitle);
            Assert.That(failure.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(failure.Message, Does.Contain("same pier side (pierWest)").And.Contain("the mount was parked"));
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipCompletedUtc, Is.Null, "a failed flip is not on record");
        }

        [Test]
        public async Task A_flip_slew_that_never_ends_is_stopped_by_the_watchdog_and_the_mount_parked() {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.NeverArrives) with {
                WatchdogStallWindow = TimeSpan.FromMilliseconds(400),
            });

            await night.StartAsync();
            var paused = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            Assert.That(night.Mount.Commands.Take(3), Is.EqualTo(FlipByGoToAlone));
            Assert.That(night.Mount.Commands.Skip(3), Is.EquivalentTo(AbortAndPark), "the slew was stopped and the mount parked");
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1));
            Assert.That(night.Mount.AtPark, Is.True);
            Assert.That(night.Mount.Slewing, Is.False);

            Assert.That(paused.InstructionsCompleted, Is.EqualTo(NoPauseFramesBeforeFlip));
            Assert.That(night.Frames, Has.Count.EqualTo(NoPauseFramesBeforeFlip), "no frame after the failed flip");
            Assert.That(night.Timeline, Does.Not.Contain("recentre").And.Not.Contain("guider start"));
            var failure = night.Notifications.Single(n => n.Title == FlipNightRig.FailedTitle);
            Assert.That(failure.Message, Does.Contain("watchdog").And.Contain("stalled slew").And.Contain("the mount was parked"));
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipCompletedUtc, Is.Null);
        }

        // #2436 — a Celestron CGX looks for its home switches before it goes to the other side: for longer than the stall
        // window it slews and has no position. The same position comes back, and then the mount goes to the target.
        [Test]
        public async Task A_flip_goes_through_on_a_mount_that_has_no_position_while_it_looks_for_home([Values] bool takesThePierSideWrite) {
            var stallWindow = TimeSpan.FromSeconds(2);
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with {
                MountCanSetPierSide = takesThePierSideWrite,
                WatchdogStallWindow = stallWindow,
                ReadsTheMountInTheBackground = true,
            });
            night.Mount.SlewsLookForHome = true;

            await night.StartAsync();
            await Poll.UntilAsync(() => Task.FromResult(night.Mount.Slewing), TimeSpan.FromSeconds(30), "the flip to start its slew", TimeSpan.FromMilliseconds(20));
            await Task.Delay(stallWindow * 2);
            Assert.That(night.Mount.Slewing, Is.True, "nobody stopped the search");
            Assert.That(night.Telescope.GetInfo(), Has.Property("Slewing").True.And.Property("SideOfPier").EqualTo(PierSide.pierUnknown));
            night.Mount.SlewsLookForHome = false;
            await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Mount.Commands, Is.EqualTo(takesThePierSideWrite ? FlipWithPierSideWrite : FlipByGoToAlone));
            Assert.That(night.Mount.MechanicalSide, Is.EqualTo(PierSide.pierEast));
            Assert.That(night.Frames[^1].Side, Is.EqualTo(PierSide.pierEast), "the plan took its next pictures on the new side");
            Assert.That(night.Notifications.Select(n => n.Title), Does.Not.Contain(FlipNightRig.FailedTitle));
        }

        [Test]
        public async Task Stop_Mount_ends_a_flip_while_the_mount_looks_for_home() {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with { MountCanSetPierSide = false });
            night.Mount.SlewsLookForHome = true;
            await night.StartAsync();
            await Poll.UntilAsync(() => Task.FromResult(night.Mount.Slewing), TimeSpan.FromSeconds(30), "the flip to start its slew", TimeSpan.FromMilliseconds(20));

            await night.PressStopMountAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            Assert.That(night.Mount.Slewing, Is.False);
            Assert.That(night.Mount.Commands.Skip(FlipByGoToAlone.Length), Is.All.EqualTo("abortslew"), "stopped, and left where it is");
        }

        // #2067 — a person presses Stop Mount at any moment of the flip: the mount stays, guiding stays off, and no clock runs whose
        // end would park the mount. The flip runs through the pause that Stop Mount asks for, so that pause does not hold it.
        [Test]
        public async Task Stop_Mount_at_any_moment_of_a_flip_leaves_the_mount_and_starts_no_shutdown_clock(
                [Values("announce", "wait", "slew", "recentre", "autofocus", "guider start")] string moment, [Values] bool flipSafety) {
            var plan = moment == "wait"
                ? new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-20)) {
                    PauseMinutes = 5, StallAfterFrame = 1, StallUntil = TimeSpan.FromSeconds(-30), FirstFlipConfirmed = true,
                }
                : NoPause(moment == "slew" ? FakeGemBehaviour.NeverArrives : FakeGemBehaviour.Physical) with {
                    TargetBlock = moment != "slew", MountOwnFlipLimit = TimeSpan.FromMinutes(5), FirstFlipConfirmed = moment != "announce",
                };
            await using var night = await FlipNightRig.ConnectAsync(plan with { FlipSafety = flipSafety, UnattendedShutdown = true });
            var pressed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            async Task PressAsync() {
                await night.PressStopMountAsync();
                pressed.TrySetResult();
            }
            night.During = step => step == moment ? PressAsync() : Task.CompletedTask;
            if (moment == "slew") {
                night.Mount.CommandReceived += command => {
                    if (command == "goto") {
                        _ = Task.Run(PressAsync);
                    }
                };
            }

            await night.StartAsync();
            if (moment == "wait") {
                await night.WaitForAsync(s => s.ReasonText?.StartsWith("Passing meridian", StringComparison.Ordinal) == true, "the run to report the meridian wait");
                await PressAsync();
            }
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await pressed.Task.WaitAsync(TimeSpan.FromSeconds(15));
            await Task.Delay(300); // nothing follows

            // Once each: a stop that comes while the GoTo's own call is still open is sent a second time behind it.
            var after = night.Timeline.SkipWhile(e => e != "STOP MOUNT").Skip(1).Distinct().ToList();
            Assert.That(after, Is.EqualTo(moment == "guider start" ? AbortThenGuiderStop : JustTheAbort), night.TimelineText);
            Assert.That(night.Guiding, Is.EqualTo(moment == "announce"), "the flip had not touched the guider yet, or it stays off");
            Assert.That(night.Shutdown!.IsCountingDown, Is.False, "its end parks the mount");
            var failure = night.Notifications.Single(n => n.Title == FlipNightRig.FailedTitle);
            Assert.That(failure.Message, Does.StartWith("The mount was stopped during the flip"));
            Assert.That(failure.Message.Contains("The guider is stopped", StringComparison.Ordinal), Is.EqualTo(moment != "announce"));
        }

        // #2409 — the pause of that Stop Mount has no clock. A Resume that is held because the mount does not track gives the run back
        // to the usual rule: a countdown, which a sign of the person starts again.
        [Test]
        public async Task A_Resume_that_is_held_after_a_Stop_Mount_during_the_meridian_wait_has_a_countdown_that_a_sign_starts_again() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-20)) {
                PauseMinutes = 5, StallAfterFrame = 1, StallUntil = TimeSpan.FromSeconds(-30), FirstFlipConfirmed = true, UnattendedShutdown = true,
            });
            await night.StartAsync();
            await night.WaitForAsync(s => s.ReasonText?.StartsWith("Passing meridian", StringComparison.Ordinal) == true, "the run to report the meridian wait");
            await night.PressStopMountAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Shutdown!.IsCountingDown, Is.False, "precondition");

            await night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);
            var held = await night.RunStateAsync();
            Assert.That(held.CurrentInstructionDescription, Does.StartWith("The mount is not tracking after the failed meridian flip"), "precondition: the Resume was held");
            Assert.That(night.Shutdown.IsCountingDown, Is.True);

            night.Shutdown.NotifyUserActivity("notification.dismiss");
            Assert.That(night.Shutdown.IsCountingDown, Is.True);
        }

        // The other way round: nobody is there when a reaction of the daemon stops the mount, so the clock runs as after any failed flip.
        [Test]
        public async Task A_flip_that_a_reaction_stopped_starts_the_shutdown_clock() {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with { UnattendedShutdown = true, FirstFlipConfirmed = true });
            night.During = step => step == "autofocus" ? night.StopMountByReactionAsync() : Task.CompletedTask;

            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            Assert.That(night.Timeline[^1], Is.EqualTo("mount abortslew"), night.TimelineText);
            Assert.That(night.Shutdown!.IsCountingDown, Is.True);
        }

        // The alert says who stopped the mount: a person who finds the plan waiting in the morning did not.
        [Test]
        public async Task A_flip_that_a_reaction_stopped_before_its_end_says_that_Ara_did_it() {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with { UnattendedShutdown = true, FirstFlipConfirmed = true });
            night.During = step => step == "recentre" ? night.StopMountByReactionAsync() : Task.CompletedTask;

            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);

            Assert.That(night.Shutdown!.IsCountingDown, Is.True);
            Assert.That(night.Notifications.Single(n => n.Title == FlipNightRig.FailedTitle).Message, Does.StartWith("Ara itself parked or stopped the mount"));
        }

        // The stop is counted at once, which ends the GoTo. The run is told of the stop right after: before the GoTo has ended, or
        // after it, and then the GoTo's own end pauses the run.
        [TestCase(false, TestName = "{m}(the run is told first)")]
        [TestCase(true, TestName = "{m}(the GoTo ends first)")]
        public async Task Stop_Mount_during_a_plans_GoTo_is_an_ordinary_pause_with_no_shutdown_clock_also_on_a_slow_mount(bool goToEndsFirst) {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.NeverArrives) with {
                TargetBlock = true, UnattendedShutdown = true, AbortSlewTakes = TimeSpan.FromSeconds(1),
            });

            await night.StartAsync();
            await Poll.UntilAsync(() => Task.FromResult(night.Mount.SlewWasSeen), TimeSpan.FromSeconds(15), "the plan's GoTo to be under way", TimeSpan.FromMilliseconds(5));
            Task<SequenceRunStateDto> PausedAsync() => night.WaitForAsync(s => s.State is SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser, "the run to pause");
            var pressed = night.PressStopMountAsync(goToEndsFirst ? PausedAsync : null);
            var paused = await PausedAsync();
            await pressed.WaitAsync(TimeSpan.FromSeconds(15));
            await Task.Delay(300); // nothing follows

            Assert.That(paused.State, Is.EqualTo(SequenceRunState.Paused));
            Assert.That((await night.RunStateAsync()).State, Is.EqualTo(SequenceRunState.Paused));
            Assert.That(night.Shutdown!.IsCountingDown, Is.False, "its end parks the mount");
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Frames, Is.Empty);
        }

        [Test]
        public async Task Stopping_the_run_during_the_meridian_wait_sends_no_goto_and_turns_tracking_back_on() {
            // The store's own defaults: the run stops 5 minutes before the meridian and would wait until
            // 5 minutes after it. The boundary lands 30 s before the meridian; the user stops the run.
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-20)) {
                PauseMinutes = 5, StallAfterFrame = 1, StallUntil = TimeSpan.FromSeconds(-30),
            });

            await night.StartAsync();
            // Past the notice of an unconfirmed flip, which counts down to the same moment with the mount still tracking.
            var waiting = await night.WaitForAsync(s => s.ReasonText?.StartsWith("Passing meridian", StringComparison.Ordinal) == true, "the run to report the meridian wait");
            Assert.That(waiting.MeridianWaitSecondsLeft, Is.InRange(300, 331), "30 s to the meridian and 5 minutes after it");
            Assert.That(night.Mount.Tracking, Is.False);

            await night.Sequencer.StopAsync(night.SequenceId, null, CancellationToken.None);
            var stopped = await night.WaitForStateAsync(SequenceRunState.Stopped);
            await Poll.UntilAsync(() => Task.FromResult(night.Mount.Tracking), TimeSpan.FromSeconds(10),
                "the mount to be told to track again after the stop", TimeSpan.FromMilliseconds(20));
            await Task.Delay(300); // nothing follows

            Assert.That(night.Mount.Commands, Is.EqualTo(StoppedWait), "tracking is back on, and no GoTo was sent");
            Assert.That(night.Mount.GoTos, Is.Empty);
            Assert.That(night.Mount.Tracking, Is.True);
            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierWest));
            Assert.That(stopped.InstructionsCompleted, Is.EqualTo(1));
            Assert.That(night.Frames, Has.Count.EqualTo(1));
            Assert.That(night.Timeline, Does.Not.Contain("recentre").And.Not.Contain("guider start"), "a stop restarts nothing");
            Assert.That(night.Store.GetSafetyPolicies().FirstFlipCompletedUtc, Is.Null);
        }

        [Test]
        public async Task With_auto_flip_off_the_run_images_through_the_window_and_sends_the_mount_nothing() {
            // The same night as the first case, where the flip does fire, with the one setting changed.
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with { AutoFlip = false });

            await night.StartAsync();
            var done = await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Mount.Commands, Is.Empty, "no unasked mount motion, and tracking left alone");
            Assert.That(night.Timeline, Is.EqualTo(Frames(8)));
            Assert.That(night.Frames.Select(f => f.Side), Is.All.EqualTo(PierSide.pierWest));
            Assert.That(night.Frames[^1].FromMeridian, Is.GreaterThan(TimeSpan.FromMinutes(night.FlipSettings.MaxMinutesAfterMeridian)));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(8));
            Assert.That(night.Notifications, Is.Empty);
            Assert.That(night.Guiding, Is.True);
        }

        // The flip begins with the write of the pier side, on which some mounts start to move: a stop that comes just before it, or
        // while it is on its way, holds the mount too.
        [Test]
        public async Task A_stop_at_the_pier_side_write_holds([Values] bool beforeIt, [Values] bool byAPerson) {
            await using var night = await FlipNightRig.ConnectAsync(NoPause(FakeGemBehaviour.Physical) with {
                FirstFlipConfirmed = true, AbortSlewTakes = TimeSpan.FromMilliseconds(100), FlipSafety = false, // no watchdog to end a flip that goes on
            });
            night.Mount.SlewsGoOn = true;
            Task? stopped = null;
            night.Mount.OnRequest = request => {
                if (request == (beforeIt ? "get cansetpierside" : "put sideofpier")) {
                    night.Mount.OnRequest = null;
                    stopped = Task.Run(byAPerson ? () => night.PressStopMountAsync() : night.StopMountByReactionAsync);
                    SpinWait.SpinUntil(() => night.Mount.Commands.Contains("abortslew"), TimeSpan.FromSeconds(15));
                }
            };

            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await stopped!.WaitAsync(TimeSpan.FromSeconds(15));
            await Task.Delay(300); // nothing follows

            Assert.That(night.Mount.Commands.Where(c => c is "abortslew" or "goto" || c.StartsWith("sideofpier", StringComparison.Ordinal)),
                Is.EqualTo(beforeIt ? JustOneAbort : AbortedAgainBehindTheWrite), night.TimelineText);
            Assert.That((night.Mount.MechanicalSide, night.Mount.Slewing), Is.EqualTo((PierSide.pierWest, false)));
        }

        private static readonly string[] JustOneAbort = ["abortslew"];
        private static readonly string[] AbortedAgainBehindTheWrite = ["abortslew", "sideofpier=0", "abortslew"];
    }
}
