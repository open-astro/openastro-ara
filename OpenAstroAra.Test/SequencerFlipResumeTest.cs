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
using OpenAstroAra.Equipment.Equipment.MySafetyMonitor;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — what Resume does after a failed meridian flip left the mount at rest. The run, its pause
    /// gate, the flip trigger and the sequencer service are real; the mount, the flip routine, centring
    /// and the safety monitor are stand-ins that record what they were asked. The whole flip, on a mount
    /// over Alpaca, is in <see cref="MeridianFlipEndToEndResumeParkedTest"/>.
    /// </summary>
    [TestFixture]
    public class SequencerFlipResumeTest {

        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        // The moment the target crosses the meridian at the site (longitude 0).
        private static readonly DateTimeOffset Meridian = new(2026, 3, 20, 5, 0, 0, TimeSpan.Zero);
        private static readonly double TargetRaHours = SiteAstrometry.LocalSiderealTimeDeg(Meridian, 0) / 15.0;
        private static readonly Coordinates Target = new(Angle.ByHours(TargetRaHours), Angle.ByDegree(0), Epoch.J2000);

        private static readonly string StillParked = MeridianFlipTrigger.FailedFlipRestLine(new TelescopeInfo { Connected = true, AtPark = true })!;

        private static TelescopeInfo Tracking(double hoursToFlip) =>
            new() { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = hoursToFlip, Coordinates = Target };

        private static TelescopeInfo Parked() =>
            new() { Connected = true, AtPark = true, TimeToMeridianFlip = 0.2, Coordinates = Target };

        private static TelescopeInfo Stopped() =>
            new() { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 0.2, Coordinates = Target };

        private sealed class RecordingWs(List<string> events) : IWsBroadcaster {
            public long CurrentSequence {
                get {
                    lock (events) {
                        return events.Count;
                    }
                }
            }

            public Task PublishAsync(OpenAstroAra.Server.Contracts.WsEvents.WsEvent eventType, JsonElement payload, CancellationToken ct) {
                lock (events) {
                    events.Add(eventType);
                }
                return Task.CompletedTask;
            }
        }

        /// <summary>The flip routine: the first flip fails and leaves the mount as the bench says; a later one works.</summary>
        private sealed class FlipRoutine(Bench bench) : IMeridianFlipExecutor {
            public int Flips;

            public Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip, IProgress<ApplicationStatus> progress, CancellationToken token) {
                if (Interlocked.Increment(ref Flips) == 1) {
                    bench.Mount = bench.AfterTheFailedFlip();
                    return Task.FromResult(false);
                }
                bench.Mount = Tracking(hoursToFlip: 11);
                return Task.FromResult(true);
            }
        }

        /// <summary>One run on a stand-in mount: a target block (its go-to, then two steps under the flip
        /// trigger), or the two steps alone under the trigger.</summary>
        private sealed class Bench : IDisposable {
            private readonly List<string> _sent = new();
            private readonly List<string> _events = new();
            private readonly List<NotificationDto> _alerts = new();
            private TelescopeInfo _mount = Tracking(hoursToFlip: 0.2);
            private int _centred;

            public Guid Id { get; } = Guid.NewGuid();
            public SequencerService Svc { get; }
            public UnattendedShutdownService Shutdown { get; } = new();
            public InMemoryProfileStore Store { get; } = new();
            public FlipRoutine Routine { get; }

            /// <summary>What the flip's safe rest leaves: parked, unless a test says otherwise.</summary>
            public Func<TelescopeInfo> AfterTheFailedFlip { get; set; } = Parked;

            /// <summary>Null = the mount unparks. Otherwise what the unpark answers.</summary>
            public Func<CancellationToken, Task<bool>>? Unpark { get; set; }

            /// <summary>Null = the mount arrives, tracking. Otherwise what the go-to answers.</summary>
            public Func<CancellationToken, Task<bool>>? GoTo { get; set; }

            /// <summary>What the mount reads after a go-to that arrived: at first twelve minutes short of
            /// its latest flip time (the plan's go-to, so the flip is due at once), and hours short of the
            /// next one once the flip has failed (Resume's go-to lands on the other side).</summary>
            public Func<TelescopeInfo> AfterTheGoTo { get; set; } = () => Tracking(hoursToFlip: 0.2);

            public bool ParkWorks { get; set; } = true;

            /// <summary>Null = no safety monitor connected.</summary>
            public bool? SkyIsSafe { get; set; }

            public TelescopeInfo Mount {
                get { lock (_sent) { return _mount; } }
                set { lock (_sent) { _mount = value; } }
            }

            public string[] Sent { get { lock (_sent) { return _sent.ToArray(); } } }
            public IReadOnlyList<string> Events { get { lock (_events) { return _events.ToArray(); } } }
            public IReadOnlyList<NotificationDto> Alerts { get { lock (_alerts) { return _alerts.ToArray(); } } }
            public int Centred => Volatile.Read(ref _centred);

            public void ForgetWhatWasSent() { lock (_sent) { _sent.Clear(); } }

            private void Note(string what) { lock (_sent) { _sent.Add(what); } }

            public Bench(bool target = true, double pauseBeforeMeridianMin = 0, double horizonFloorDeg = -20, bool promptFirst = false) {
                Routine = new FlipRoutine(this);
                // A near-pole site: the dec-0 target hugs the horizon whatever the hour, so the flat floor
                // alone decides the horizon guard (which reads the wall clock): -20 clears it, +20 does not.
                Store.PutSiteSettings(Store.GetSiteSettings() with { LatitudeDeg = 89.9, LongitudeDeg = 0, UseCustomHorizon = false, DefaultHorizonAltitudeDeg = horizonFloorDeg });

                var profile = new HeadlessProfileService();
                var flip = profile.ActiveProfile.MeridianFlipSettings;
                flip.AutoFlip = true;
                flip.UseSideOfPier = false;
                flip.MinutesAfterMeridian = 5;
                flip.MaxMinutesAfterMeridian = 20;
                flip.PauseTimeBeforeMeridian = pauseBeforeMeridianMin;

                var telescope = new Mock<ITelescopeMediator>();
                telescope.Setup(t => t.GetInfo()).Returns(() => Mount);
                telescope.Setup(t => t.GetCurrentPosition()).Returns(Target);
                telescope.Setup(t => t.UnparkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async (IProgress<ApplicationStatus> _, CancellationToken token) => {
                        Note("unpark");
                        var unparked = Unpark is null || await Unpark(token);
                        if (unparked) {
                            Mount = Stopped();
                        }
                        return unparked;
                    });
                telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                    .Returns(async (Coordinates to, CancellationToken token) => {
                        Note(FormattableString.Invariant($"goto {to.RA:F4}h {to.Dec:F1}"));
                        var arrived = GoTo is null || await GoTo(token);
                        if (arrived) {
                            Mount = AfterTheGoTo();
                        }
                        return arrived;
                    });
                telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(() => {
                        Note("park");
                        if (ParkWorks) {
                            Mount = Parked();
                        }
                        return Task.FromResult(ParkWorks);
                    });
                telescope.Setup(t => t.SetTrackingEnabled(It.IsAny<bool>()))
                    .Returns((bool on) => {
                        Note(on ? "tracking=true" : "tracking=false");
                        Mount = on ? Tracking(hoursToFlip: 11) : Stopped();
                        return true;
                    });

                var safety = new Mock<ISafetyMonitorMediator>();
                safety.Setup(s => s.GetInfo()).Returns(() => new SafetyMonitorInfo { Connected = SkyIsSafe is not null, IsSafe = SkyIsSafe == true });

                var centering = new Mock<ICenteringService>();
                centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                        It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                    .Returns(() => {
                        Interlocked.Increment(ref _centred);
                        Note("centre");
                        return Task.FromResult(new PlateSolveResult { Success = true });
                    });

                var notifications = new Mock<INotificationService>();
                notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Returns((NotificationDto dto, CancellationToken _) => {
                        lock (_alerts) {
                            _alerts.Add(dto);
                        }
                        return Task.CompletedTask;
                    });

                var factory = HeadlessSequencerFactory.WithDefaults(telescopeMediator: telescope.Object, profileService: profile, meridianFlipExecutor: Routine);
                WaitForTimeSpan Step() {
                    var step = (WaitForTimeSpan)factory.Items.OfType<WaitForTimeSpan>().First().Clone();
                    step.Time = 0;
                    return step;
                }
                var imaging = new SequentialContainer { Name = "Imaging" };
                imaging.Triggers.Add(new MeridianFlipTrigger(profile, telescope.Object, Routine));
                if (promptFirst) {
                    var prompt = (WaitForUser)factory.Items.OfType<WaitForUser>().First().Clone();
                    prompt.Text = "Put the lens cap on, then press Resume";
                    imaging.Items.Add(prompt);
                }
                imaging.Items.Add(Step());
                imaging.Items.Add(Step());
                var root = new SequentialContainer { Name = "night" };
                if (target) {
                    var block = new SequentialContainer { Name = "M42" };
                    var goTo = (SlewScopeToRaDec)factory.Items.OfType<SlewScopeToRaDec>().First().Clone();
                    goTo.Coordinates = new InputCoordinates(Target);
                    goTo.Center = false;
                    block.Items.Add(goTo);
                    block.Items.Add(imaging);
                    root.Items.Add(block);
                } else {
                    root.Items.Add(imaging);
                }
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
                var body = doc.RootElement.Clone();
                var sequences = new Mock<ISequenceService>();
                sequences.Setup(s => s.GetAsync(Id, It.IsAny<CancellationToken>())).ReturnsAsync(new SequenceDto(
                    Id: Id, Name: "night", Description: null,
                    CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: DateTimeOffset.UnixEpoch, Body: body, TemplateOrigin: null));

                Svc = new SequencerService(new SequenceBodyDeserializer(factory), ws: new RecordingWs(_events),
                    sequencesResolver: () => sequences.Object, checkpoint: null, unattendedShutdown: Shutdown, profileStore: Store,
                    notifications: notifications.Object, centeringResolver: () => centering.Object,
                    telescopeResolver: () => telescope.Object, safetyMonitorResolver: () => safety.Object) {
                    UtcNow = () => Meridian + TimeSpan.FromMinutes(30), // long past any pause around the meridian
                };
            }

            public async Task<SequenceRunStateDto> StateAsync() =>
                await Svc.GetRunStateAsync(Id, CancellationToken.None) ?? throw new AssertionException("the sequence has no run");

            public async Task<SequenceRunStateDto> WaitForAsync(Func<SequenceRunStateDto, bool> reached, string what) {
                var waited = Stopwatch.StartNew();
                SequenceRunStateDto? last = null;
                while (waited.Elapsed < TimeSpan.FromSeconds(15)) {
                    last = await Svc.GetRunStateAsync(Id, CancellationToken.None);
                    if (last is not null && reached(last)) {
                        return last;
                    }
                    await Task.Delay(10);
                }
                throw new AssertionException($"timed out waiting for {what}; the run is {last?.State.ToString() ?? "not started"} " +
                    $"(\"{last?.CurrentInstructionDescription}\"). Mount was sent: {string.Join(", ", Sent)}. Events: {string.Join(", ", Events)}");
            }

            public int Count(string eventType) => Events.Count(e => e == eventType);

            /// <summary>Starts the run and waits until the failed flip has it paused awaiting the user.</summary>
            public async Task<SequenceRunStateDto> RunUntilTheFlipFailedAsync() {
                await Svc.StartAsync(Id, StartReq, null, CancellationToken.None);
                var paused = await WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser, "the failed flip to pause the run");
                Assert.That(Routine.Flips, Is.EqualTo(1), "precondition: the flip routine ran once and failed");
                AfterTheGoTo = () => Tracking(hoursToFlip: 11);
                ForgetWhatWasSent();
                return paused;
            }

            public async Task ResumeAsync(bool? recenter = null) =>
                await Svc.ResumeAsync(Id, recenter is null ? null : new SequenceResumeRequestDto(Recenter: recenter.Value, Refocus: false), null, CancellationToken.None);

            /// <summary>Resume, then the run's next settled state: ended, or paused again (one more
            /// <c>sequence.paused</c> than before the tap).</summary>
            public async Task<SequenceRunStateDto> ResumeAndSettleAsync(bool? recenter = null) {
                var pausesBefore = Count("sequence.paused");
                await ResumeAsync(recenter);
                return await WaitForAsync(
                    s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped
                        || (s.State == SequenceRunState.PausedAwaitingUser && Count("sequence.paused") > pausesBefore),
                    "the resumed run to end or to wait for the user again");
            }

            public void Dispose() {
                Svc.AbortAsync(Id, null, CancellationToken.None).GetAwaiter().GetResult();
                Shutdown.Dispose();
            }
        }

        private static readonly string[] ResumedThenPausedAgain = { "sequence.resumed", "sequence.paused" };
        private static readonly string[] OnlyTheUnpark = { "unpark" };

        private static string GoToTheTarget => FormattableString.Invariant($"goto {Target.RA:F4}h {Target.Dec:F1}");

        // The run did not move: still paused awaiting the user, on the step it was on, and Resume was
        // settled without ever leaving the pause.
        private static void AssertHeld(Bench bench, SequenceRunStateDto before, SequenceRunStateDto after, string line) {
            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(after.CurrentInstructionDescription, Is.EqualTo(line), "the Run tab says why");
            Assert.That(after.InstructionsCompleted, Is.EqualTo(before.InstructionsCompleted), "no step ran");
            Assert.That(bench.Sent, Is.Empty, "the mount was sent nothing");
            Assert.That(bench.Events, Has.None.EqualTo("sequence.resumed"), "the run never left its pause");
            var told = bench.Alerts.Where(a => a.Title == SequencerService.FlipHoldTitle).ToList();
            Assert.That(told, Has.Count.EqualTo(1), "one alert for the tap");
            Assert.That(told[0].Message, Is.EqualTo(line + "."));
            Assert.That(bench.Shutdown.IsCountingDown, Is.True, "the tap stopped the unattended clock; the run still waits, so it starts again");
        }

        [Test]
        public async Task Resume_unparks_a_mount_the_failed_flip_parked_goes_back_to_the_target_and_re_centres_before_any_step_runs() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            Assert.That(paused.InstructionsCompleted, Is.EqualTo(1), "precondition: the plan's go-to, and nothing under the trigger yet");

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }), "unpark, the go-to to the plan's target, then the plate solve");
            Assert.That(bench.Routine.Flips, Is.EqualTo(1), "back on the target with hours to the next flip: no flip was due");
            Assert.That(bench.Count("sequence.paused"), Is.EqualTo(1), "the run did not stop again");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
            // Safe rest stopped the guider and nothing here starts it: the user is told, not left to find out.
            var told = bench.Alerts.Single(a => a.Title == SequencerService.FlipRecoveredTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(told.Message, Does.Contain("stopped the guider").And.Contain("unguided until you start guiding"));
        }

        [Test]
        public async Task While_the_mount_is_being_brought_back_the_run_says_so() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            var moving = await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");

            Assert.That(moving.CurrentInstructionDescription, Is.EqualTo(SequencerService.FlipRecoveryDescription));
            hold.SetResult(true);
            await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
        }

        [Test]
        public async Task Resume_without_re_centring_still_confirms_the_pointing_after_bringing_the_mount_back() {
            // The Simple Mode pill's Resume asks for no re-centre. The mount came from the park position,
            // so the pointing is confirmed by plate solve all the same.
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();

            var done = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
        }

        public static IEnumerable<TestCaseData> RecoveriesThatFail() {
            yield return new TestCaseData("the unpark is refused").Returns("the mount did not unpark. The mount is still parked");
            yield return new TestCaseData("the go-to does not arrive").Returns("the mount did not reach the target. The mount was parked again");
            yield return new TestCaseData("the go-to is refused in words").Returns("Target is above the clearance limit. The mount was parked again");
            yield return new TestCaseData("the mount is not tracking after the go-to").Returns("the mount is not tracking on the target. The mount was parked again");
            yield return new TestCaseData("the sky turns unsafe on the way").Returns("conditions turned unsafe. The mount was parked again");
            yield return new TestCaseData("the park fails too").Returns("the mount did not reach the target. The park failed, so tracking was stopped instead");
        }

        [TestCaseSource(nameof(RecoveriesThatFail))]
        public async Task<string> A_recovery_that_fails_puts_the_mount_back_to_rest_and_the_run_waits_again_until_the_next_tap(string what) {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            var expectedSent = new List<string> { "unpark", GoToTheTarget, "park" };
            switch (what) {
                case "the unpark is refused":
                    bench.Unpark = _ => Task.FromResult(false);
                    expectedSent = new List<string> { "unpark" };
                    break;
                case "the go-to does not arrive":
                    bench.GoTo = _ => Task.FromResult(false);
                    break;
                case "the go-to is refused in words":
                    bench.GoTo = _ => throw new SequenceEntityFailedException("Target is above the clearance limit.");
                    break;
                case "the mount is not tracking after the go-to":
                    bench.AfterTheGoTo = Stopped;
                    break;
                case "the sky turns unsafe on the way":
                    bench.GoTo = _ => {
                        bench.SkyIsSafe = false;
                        return Task.FromResult(true);
                    };
                    break;
                case "the park fails too":
                    bench.GoTo = _ => Task.FromResult(false);
                    bench.ParkWorks = false;
                    expectedSent.Add("tracking=false");
                    break;
            }

            var after = await bench.ResumeAndSettleAsync();

            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "the run waits for the user again");
            Assert.That(after.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran: the gate stayed shut");
            Assert.That(bench.Sent, Is.EqualTo(expectedSent));
            Assert.That(bench.Mount.AtPark || !bench.Mount.TrackingEnabled, Is.True, "the mount is at rest again");
            Assert.That(bench.Centred, Is.Zero, "nothing was plate-solved");
            Assert.That(bench.Events.TakeLast(2), Is.EqualTo(ResumedThenPausedAgain), "the client is told the run paused again");
            Assert.That(bench.Shutdown.IsCountingDown, Is.True, "the unattended clock runs again");
            const string start = "Resume could not bring the mount back to the target: ";
            const string end = ". Check the mount, then press Resume";
            var line = after.CurrentInstructionDescription ?? string.Empty;
            Assert.That(line, Does.StartWith(start).And.EndWith(end));
            var told = bench.Alerts.Single(a => a.Title == SequencerService.FlipHoldTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(told.Message, Is.EqualTo(line + "."));

            // One try per tap. The next tap tries again, and this time the mount does as it is told.
            if (bench.Mount.AtPark) {
                bench.Unpark = null;
                bench.GoTo = null;
                bench.AfterTheGoTo = () => Tracking(hoursToFlip: 11);
                bench.SkyIsSafe = null;
                bench.ForgetWhatWasSent();
                var done = await bench.ResumeAndSettleAsync();
                Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), "the second tap brought the mount back");
                Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
            }
            return line[start.Length..^end.Length];
        }

        [Test]
        public async Task Resume_leaves_the_mount_parked_while_the_safety_monitor_reads_unsafe() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.SkyIsSafe = false; // rain, an hour after the flip failed

            var after = await bench.ResumeAndSettleAsync();
            AssertHeld(bench, paused, after, SequencerService.SkyUnsafeLine);

            // Safe again: the next tap brings the mount back.
            bench.SkyIsSafe = true;
            var done = await bench.ResumeAndSettleAsync();
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
        }

        [Test]
        public async Task Resume_leaves_the_mount_parked_when_the_target_is_below_the_horizon_limit() {
            using var bench = new Bench(horizonFloorDeg: 20);
            var paused = await bench.RunUntilTheFlipFailedAsync();

            var after = await bench.ResumeAndSettleAsync();

            Assert.That(after.CurrentInstructionDescription, Does.Match(
                @"^The target is at -?\d+°, below your 20° horizon limit, so the mount stays parked\. Unpark it yourself to carry on, or stop the run$"));
            AssertHeld(bench, paused, after, after.CurrentInstructionDescription!);
        }

        // (the profile's pause before the meridian in minutes, where the target is when the user taps
        // Resume in minutes past the meridian, the minutes Resume asks the user to wait; 0 = it goes ahead).
        // The profile flips 5 minutes after the meridian.
        [TestCase(5, -2.5, 8)]
        [TestCase(5, 2.0, 3)]
        [TestCase(5, 4.5, 1)]
        [TestCase(5, -6.0, 0)] // before the pause starts
        [TestCase(5, 5.5, 0)] // after it ends
        [TestCase(0, 2.0, 0)] // a profile with no pause before the meridian has no such zone
        public async Task Resume_leaves_the_mount_parked_while_the_target_is_inside_the_profiles_pause_around_the_meridian(
                double pauseBeforeMin, double minutesPastMeridian, int waitMin) {
            using var bench = new Bench(pauseBeforeMeridianMin: pauseBeforeMin);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.Svc.UtcNow = () => Meridian + TimeSpan.FromMinutes(minutesPastMeridian);

            var after = await bench.ResumeAndSettleAsync();

            if (waitMin == 0) {
                Assert.That(after.State, Is.EqualTo(SequenceRunState.Completed));
                Assert.That(bench.Sent.Take(2), Is.EqualTo(new[] { "unpark", GoToTheTarget }));
                return;
            }
            AssertHeld(bench, paused, after, FormattableString.Invariant(
                $"The target is crossing the meridian, where your profile pauses the mount, so the mount stays parked. Press Resume in {waitMin} min"));
        }

        [Test]
        public async Task Resume_does_not_unpark_a_mount_that_the_failed_flip_did_not_park() {
            // The flip was refused and left the mount tracking. Someone parked it afterwards (the user, or
            // the weather reaction): that park is not Ara's to undo.
            using var bench = new Bench { AfterTheFailedFlip = () => Tracking(hoursToFlip: 0.2) };
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.Mount = Parked();

            var after = await bench.ResumeAndSettleAsync();

            AssertHeld(bench, paused, after, StillParked);
        }

        [Test]
        public async Task On_a_plan_with_no_target_Resume_sends_a_parked_mount_nothing_and_the_run_keeps_waiting() {
            using var bench = new Bench(target: false);
            var paused = await bench.RunUntilTheFlipFailedAsync();

            var after = await bench.ResumeAndSettleAsync();
            AssertHeld(bench, paused, after, StillParked);

            // The user unparks the mount and points it: the next tap is the usual Resume.
            bench.Mount = Tracking(hoursToFlip: 11);
            var done = await bench.ResumeAndSettleAsync();
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.Empty, "the mount is the user's to move on such a plan");
        }

        public static IEnumerable<TestCaseData> RestsThatAreNotAPark() {
            yield return new TestCaseData(Stopped()).SetArgDisplayNames("not tracking");
            yield return new TestCaseData(new TelescopeInfo { Connected = false, TimeToMeridianFlip = double.NaN }).SetArgDisplayNames("not connected");
        }

        [TestCaseSource(nameof(RestsThatAreNotAPark))]
        public async Task Resume_keeps_the_run_paused_while_the_mount_is_not_connected_or_not_tracking(TelescopeInfo atRest) {
            // A mount that cannot park is left with its tracking stopped; a flip can also fail because the
            // mount dropped its connection. Resume does not start tracking or reconnect by itself.
            using var bench = new Bench { AfterTheFailedFlip = () => atRest };
            var paused = await bench.RunUntilTheFlipFailedAsync();

            var after = await bench.ResumeAndSettleAsync();

            AssertHeld(bench, paused, after, MeridianFlipTrigger.FailedFlipRestLine(atRest)!);
        }

        [Test]
        public async Task A_second_tap_while_the_mount_is_being_brought_back_does_not_open_the_gate() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");
            await bench.ResumeAsync(); // the impatient second tap, with the mount still parked
            await Task.Delay(200);

            var during = await bench.StateAsync();
            Assert.That(during.State, Is.EqualTo(SequenceRunState.Running), "the recovery still owns the run");
            Assert.That(bench.Count("sequence.paused"), Is.EqualTo(1), "the gate was not opened under it");
            Assert.That(during.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran on the parked mount");
            Assert.That(bench.Sent, Is.EqualTo(OnlyTheUnpark), "and no second recovery started");

            hold.SetResult(true);
            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
        }

        [Test]
        public async Task Stop_while_the_mount_is_being_brought_back_ends_the_run_and_sends_the_mount_nothing_more() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.GoTo = async token => {
                await Task.Delay(Timeout.Infinite, token);
                return true;
            };

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running && bench.Sent.Length == 2, "the go-to to be on its way");
            await bench.Svc.StopAsync(bench.Id, null, CancellationToken.None);
            var stopped = await bench.WaitForAsync(s => s.State == SequenceRunState.Stopped, "the run to stop");
            await Task.Delay(200);

            Assert.That(stopped.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran");
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget }), "a Stop is the user's: the go-to is cancelled, and no park is sent on top of it");
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle).And.None.EqualTo(SequencerService.FlipRecoveredTitle));
        }

        [Test]
        public async Task A_plans_own_prompt_with_the_mount_parked_resumes_as_before_and_the_mount_is_sent_nothing() {
            // A darks run: the mount is parked on purpose and the plan asks for the lens cap. No flip
            // failed, so Resume is the usual one, and the trigger skips the parked mount as in NINA.
            using var bench = new Bench(target: false, promptFirst: true);
            bench.Mount = Parked();
            await bench.Svc.StartAsync(bench.Id, StartReq, null, CancellationToken.None);
            await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser, "the plan's prompt");

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.Empty);
            Assert.That(bench.Routine.Flips, Is.Zero);
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle));
        }
    }
}
