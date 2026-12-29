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
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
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

        // The plan's target is a J2000 position, as every plan's is. Its place in today's sky is about a
        // minute and a half of right ascension further on (precession since 2000), and that place is the
        // one that crosses the meridian: Crossing is that moment at the site (longitude 0).
        private static readonly DateTimeOffset Catalogue = new(2026, 3, 20, 5, 0, 0, TimeSpan.Zero);
        private static readonly double TargetRaHours = SiteAstrometry.LocalSiderealTimeDeg(Catalogue, 0) / 15.0;
        private static readonly Coordinates Target = new(Angle.ByHours(TargetRaHours), Angle.ByDegree(0), Epoch.J2000);
        private static readonly Coordinates NextTarget = new(Angle.ByHours(TargetRaHours + 3), Angle.ByDegree(40), Epoch.J2000);
        private const double SiderealHoursInAnHour = 1.00273790935;
        private static readonly TimeSpan Precession = TimeSpan.FromHours((Target.Transform(Epoch.JNOW).RA - TargetRaHours) / SiderealHoursInAnHour);
        private static readonly DateTimeOffset Crossing = Catalogue + Precession;

        private static readonly string StillParked = MeridianFlipTrigger.FailedFlipRestLine(new TelescopeInfo { Connected = true, AtPark = true })!;

        private static TelescopeInfo Tracking(double hoursToFlip) =>
            new() { Connected = true, TrackingEnabled = true, TimeToMeridianFlip = hoursToFlip, Coordinates = Target };

        private static TelescopeInfo Parked() =>
            new() { Connected = true, AtPark = true, TimeToMeridianFlip = 0.2, Coordinates = Target };

        private static TelescopeInfo Stopped() =>
            new() { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 0.2, Coordinates = Target };

        // Unparked by hand: tracking where the park left it, far from the target.
        private static TelescopeInfo TrackingElsewhere() => new() {
            Connected = true, TrackingEnabled = true, TimeToMeridianFlip = 11,
            Coordinates = new Coordinates(Angle.ByHours(TargetRaHours + 6), Angle.ByDegree(80), Epoch.JNOW),
        };

        private sealed class Autofocus : OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor {
            public int Runs;
            public Action? Meanwhile { get; set; }

            public Task<bool> RunAutofocusAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Interlocked.Increment(ref Runs);
                Meanwhile?.Invoke();
                return Task.FromResult(true);
            }
        }

        private sealed class RecordingWs(List<string> events) : IWsBroadcaster {
            /// <summary>Runs inside the next <c>sequence.paused</c>, on another thread as a request does; the daemon's thread waits for it.</summary>
            public Func<Task>? OnNextPaused;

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
                if (eventType == "sequence.paused" && Interlocked.Exchange(ref OnNextPaused, null) is { } act) {
                    WaitForTheAnswer(act);
                }
                return Task.CompletedTask;
            }

            private static void WaitForTheAnswer(Func<Task> act) => Task.Run(act).Wait(TimeSpan.FromSeconds(15));
        }

        /// <summary>The flip routine: the first flip fails and leaves the mount as the bench says; a later one works.</summary>
        private sealed class FlipRoutine(Bench bench) : IMeridianFlipExecutor {
            public int Flips;

            public async Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip, IProgress<ApplicationStatus> progress, CancellationToken token) {
                if (Interlocked.Increment(ref Flips) == 1 || (Flips == 2 && bench.SecondFlipFailsToo)) {
                    if (bench.DuringTheFirstFlip is { } during) {
                        await during();
                    }
                    if (bench.GuidingLost) {
                        // The flip worked but guiding did not come back: the mount tracks on the new side.
                        bench.Mount = Tracking(hoursToFlip: 11);
                        throw new GuidingNotRestoredException();
                    }
                    bench.Mount = bench.AfterTheFailedFlip();
                    return false;
                }
                bench.Mount = Tracking(hoursToFlip: 11);
                return true;
            }

            // The routine owns the guider: what it is asked about guiding is on the bench's record, with
            // what the mount was sent, so the order of the two can be read.
            // As the real routine: the wait for a guider that will not stop ends when the token is cancelled,
            // and the stop that was sent still leaves guiding owed.
            public async Task<bool> StopGuidingBeforeMountMove(CancellationToken token) {
                if (!bench.GuiderIsGuiding) {
                    return false;
                }
                bench.GuiderIsGuiding = false;
                bench.NoteGuider("guider stop");
                if (bench.GuiderStop is { } stop) {
                    try {
                        await stop(token);
                    } catch (OperationCanceledException) when (token.IsCancellationRequested) {
                        // the stop was sent; the caller decides what the cancel means
                    }
                }
                return true;
            }

            public Task<bool> RestoreGuiding(bool recalibrateGuider, IProgress<ApplicationStatus> progress, CancellationToken token, Func<bool>? pauseCame = null) {
                bench.GuiderIsGuiding = true;
                bench.NoteGuider("guider start");
                return Task.FromResult(true);
            }
        }

        /// <summary>One run on a stand-in mount: a target block (its go-to, then two steps under the flip
        /// trigger), or the two steps alone under the trigger.</summary>
        private sealed class Bench : IDisposable {
            private readonly List<string> _sent = new();
            private readonly List<string> _events = new();
            private readonly RecordingWs _ws;
            private readonly RunEventLog _told;
            private readonly List<NotificationDto> _alerts = new();
            private readonly List<string> _stops = new();
            private TelescopeInfo _mount = Tracking(hoursToFlip: 0.2);
            private int _centred;

            public Guid Id { get; } = Guid.NewGuid();
            public SequencerService Svc { get; }
            public UnattendedShutdownService Shutdown { get; }
            public InMemoryProfileStore Store { get; } = new();
            public FlipRoutine Routine { get; }
            public Autofocus Focus { get; } = new();

            /// <summary>The daemon's safety reaction, with a weather station and no safety monitor.</summary>
            public SafetyReactionService Safety { get; }

            /// <summary>What the weather station reads; null = it is not connected.</summary>
            public double? WindKmh { get; set; }

            /// <summary>What the flip's safe rest leaves: parked, unless a test says otherwise.</summary>
            public Func<TelescopeInfo> AfterTheFailedFlip { get; set; } = Parked;

            /// <summary>The first flip works but guiding does not come back (the routine throws
            /// <see cref="GuidingNotRestoredException"/>), in place of a failed flip.</summary>
            public bool GuidingLost { get; set; }

            /// <summary>Null = the mount unparks. Otherwise what the unpark answers.</summary>
            public Func<CancellationToken, Task<bool>>? Unpark { get; set; }

            /// <summary>Null = the mount arrives, tracking. Otherwise what the go-to answers.</summary>
            public Func<CancellationToken, Task<bool>>? GoTo { get; set; }

            /// <summary>What the mount reads after a go-to that arrived: at first twelve minutes short of
            /// its latest flip time (the plan's go-to, so the flip is due at once), and hours short of the
            /// next one once the flip has failed (Resume's go-to lands on the other side).</summary>
            public Func<TelescopeInfo> AfterTheGoTo { get; set; } = () => Tracking(hoursToFlip: 0.2);

            public bool ParkWorks { get; set; } = true;

            /// <summary>Runs inside the first flip, before it fails (the run is still Running there).</summary>
            public Func<Task>? DuringTheFirstFlip { get; set; }

            /// <summary>The mount service's tracking side (2026-12-03): the tracking watch a Resume re-arms, and
            /// the tracking-on write a tracking_lost hold's Resume sends.</summary>
            public Mock<ITelescopeService> TrackingService { get; } = new();

            /// <summary>Null = no safety monitor connected.</summary>
            public bool? SkyIsSafe { get; set; }

            /// <summary>A guider in a guiding session (the user started it while the run waited).</summary>
            public bool GuiderIsGuiding { get; set; }

            /// <summary>A start of guiding from the panel is still running (it calibrates).</summary>
            public bool GuiderIsStarting { get; set; }

            /// <summary>Null = the guider stops at once. Otherwise how long its stop takes.</summary>
            public Func<CancellationToken, Task>? GuiderStop { get; set; }

            public void NoteGuider(string what) => Note(what);

            public TelescopeInfo Mount {
                get { lock (_sent) { return _mount; } }
                set { lock (_sent) { _mount = value; } }
            }

            public string[] Sent { get { lock (_sent) { return _sent.ToArray(); } } }
            public string[] Events { get { lock (_events) { return _events.ToArray(); } } }
            public IReadOnlyList<NotificationDto> Alerts { get { lock (_alerts) { return _alerts.ToArray(); } } }
            public int Centred => Volatile.Read(ref _centred);

            public void ForgetWhatWasSent() { lock (_sent) { _sent.Clear(); } }

            /// <summary>The mount service counts a stop, as it does for Stop Mount (<c>user_request</c>), a park
            /// (<c>park</c>) or a Find Home.</summary>
            public void CountMountStop(string reason) { lock (_sent) { _stops.Add(reason); } }

            private long MountStops { get { lock (_sent) { return _stops.Count; } } }

            private string? MountStopSince(long since, string? except) {
                lock (_sent) {
                    return _stops.Skip((int)since).FirstOrDefault(r => r != except);
                }
            }

            /// <summary>The mount service has let go of the oldest stops (it keeps only the last few).</summary>
            public bool OldStopsForgotten { get; set; }

            private List<string>? MountStopsSince(long since) {
                lock (_sent) {
                    return since < _stops.Count && OldStopsForgotten ? null : _stops.Skip((int)since).ToList();
                }
            }

            private void Note(string what) { lock (_sent) { _sent.Add(what); } }

            /// <summary>The next target's own flip fails as the first one did.</summary>
            public bool SecondFlipFailsToo { get; set; }
            /// <summary>The plate solve waits for this.</summary>
            public Task Centering { get; set; } = Task.CompletedTask;

            public Bench(bool target = true, double pauseBeforeMeridianMin = 0, double horizonFloorDeg = -20, bool promptFirst = false, bool nextTarget = false, bool nextFlips = false) {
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
                // The daemon's mount is the mount service, which also keeps the stop count.
                var stops = telescope.As<IMountMotionControl>();
                stops.SetupGet(m => m.AbortEpoch).Returns(() => MountStops);
                stops.Setup(m => m.AbortReasonSince(It.IsAny<long>(), It.IsAny<string?>()))
                    .Returns((long since, string? except) => MountStopSince(since, except));
                stops.Setup(m => m.AbortReasonsSince(It.IsAny<long>())).Returns((long since) => MountStopsSince(since));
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
                telescope.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Returns(async (Coordinates to, MoveAsker _, CancellationToken token) => {
                        Note(FormattableString.Invariant($"goto {to.RA:F4}h {to.Dec:F1}"));
                        var arrived = GoTo is null || await GoTo(token);
                        if (arrived) {
                            Mount = AfterTheGoTo();
                        }
                        return arrived;
                    });
                telescope.Setup(t => t.ParkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Returns(() => {
                        Note("park");
                        CountMountStop("park");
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

                var safety = new Mock<ISafetyMonitorRole>();
                safety.Setup(s => s.GetReading()).Returns(() => SkyIsSafe switch {
                    null => SafetyReading.NotConnected,
                    true => SafetyReading.Safe,
                    false => SafetyReading.Unsafe,
                });

                var weather = new Mock<IObservingConditionsService>();
                weather.Setup(w => w.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new ObservingConditionsDto(
                    "w1", "Weather", WindKmh is null ? EquipmentConnectionState.Disconnected : EquipmentConnectionState.Connected,
                    null, null, null, null, null, WindKmh / 3.6, null, null, null, Safe: true, CapturedAt: "2026-03-20T05:00:00Z"));
                Safety = new SafetyReactionService(weather: weather.Object, profiles: Store);

                var centering = new Mock<ICenteringService>();
                centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                        It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                    .Returns(async () => {
                        Interlocked.Increment(ref _centred);
                        Note("centre");
                        await Centering;
                        return new PlateSolveResult { Success = true };
                    });
                // #1589 — the flip-safety recenter calls the options overload (5 tries, a 2° bound).
                centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                        It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                    .Returns(async (Coordinates target, CenterOptions _, IProgress<PlateSolveProgress>? _, IProgress<ApplicationStatus>? _, CancellationToken _) => {
                        Interlocked.Increment(ref _centred);
                        Note("centre");
                        await Centering;
                        return new PlateSolveResult { Success = true, Coordinates = target };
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
                    if (nextTarget) {
                        // Simple Mode's next block, with the error setting the app writes on its go-to.
                        var next = new SequentialContainer { Name = "M43" };
                        var nextGoTo = (SlewScopeToRaDec)factory.Items.OfType<SlewScopeToRaDec>().First().Clone();
                        nextGoTo.Coordinates = new InputCoordinates(NextTarget);
                        nextGoTo.Center = false;
                        nextGoTo.ErrorBehavior = OpenAstroAra.Sequencer.Utility.InstructionErrorBehavior.SkipInstructionSetOnError;
                        next.Items.Add(nextGoTo);
                        if (nextFlips) {
                            var nextImaging = new SequentialContainer { Name = "Imaging M43" };
                            nextImaging.Triggers.Add(new MeridianFlipTrigger(profile, telescope.Object, Routine));
                            nextImaging.Items.Add(Step());
                            nextImaging.Items.Add(Step());
                            next.Items.Add(nextImaging);
                            next.Items.Add((SlewScopeToRaDec)nextGoTo.Clone()); // the plan still needs the mount, as light frames do
                        }
                        next.Items.Add(Step());
                        root.Items.Add(next);
                    }
                } else {
                    root.Items.Add(imaging);
                }
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
                var body = doc.RootElement.Clone();
                var sequences = new Mock<ISequenceService>();
                sequences.Setup(s => s.GetAsync(Id, It.IsAny<CancellationToken>())).ReturnsAsync(new SequenceDto(
                    Id: Id, Name: "night", Description: null,
                    CreatedUtc: DateTimeOffset.UnixEpoch, ModifiedUtc: DateTimeOffset.UnixEpoch, Body: body, TemplateOrigin: null));

                _ws = new RecordingWs(_events);
                _told = new RunEventLog(_ws);
                Shutdown = new UnattendedShutdownService(sequencerResolver: () => Svc);
                Svc = new SequencerService(new SequenceBodyDeserializer(factory), ws: _told,
                    sequencesResolver: () => sequences.Object, checkpoint: null, unattendedShutdown: Shutdown, profileStore: Store,
                    notifications: notifications.Object, centeringResolver: () => centering.Object, autofocusResolver: () => Focus,
                    telescopeResolver: () => telescope.Object, safetyMonitorResolver: () => safety.Object,
                    safetyReactionResolver: () => Safety, telescopeServiceResolver: () => TrackingService.Object,
                    guiderResolver: () => Mock.Of<IGuiderPort>(g => g.IsStartingGuiding == GuiderIsStarting)) {
                    UtcNow = () => Crossing + TimeSpan.FromMinutes(30), // long past any pause around the meridian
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
                        await _told.ToldAsync(Svc, Id);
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

            public async Task ResumeAsync(bool? recenter = null, bool refocus = false) =>
                await Svc.ResumeAsync(Id, recenter is null && !refocus ? null : new SequenceResumeRequestDto(Recenter: recenter ?? true, Refocus: refocus), null, CancellationToken.None);

            /// <summary>Runs <paramref name="act"/> at the moment the run says that it is paused.</summary>
            public void OnNextPaused(Func<Task> act) => _ws.OnNextPaused = act;

            private int Told => Alerts.Count(a => a.Title == SequencerService.FlipHoldTitle);

            /// <summary>Resume, then the run's next settled state: ended, or paused again by Resume itself.
            /// The alert is the last thing a Resume that keeps or puts the run back in its pause does, so
            /// once it is there the description, the event and the unattended clock are too.</summary>
            public async Task<SequenceRunStateDto> ResumeAndSettleAsync(bool? recenter = null, bool refocus = false) {
                var pausesBefore = Count("sequence.paused");
                var toldBefore = Told;
                await ResumeAsync(recenter, refocus);
                return await WaitForAsync(
                    s => s.State is SequenceRunState.Completed or SequenceRunState.Failed or SequenceRunState.Stopped
                        || (s.State == SequenceRunState.PausedAwaitingUser && Count("sequence.paused") > pausesBefore && Told > toldBefore),
                    "the resumed run to end or to wait for the user again");
            }

            /// <summary>The weather station reads this wind and the safety reaction takes its reading.</summary>
            public async Task WindAsync(double kmh) {
                WindKmh = kmh;
                await Safety.TickAsync();
            }

            public void Dispose() {
                Svc.AbortAsync(Id, null, CancellationToken.None).GetAwaiter().GetResult();
                Safety.Dispose();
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
            Assert.That(bench.Shutdown.IsCountingDown, Is.True, "the run still waits, so the unattended clock runs on");
        }

        // #2409 — the morning after: the shutdown parked the mount, so the first Resume is held. That is no new pause.
        [Test]
        public async Task A_Resume_that_is_held_after_a_finished_unattended_shutdown_starts_no_countdown() {
            using var bench = new Bench();
            bench.Shutdown.WaitFromMinutes = _ => TimeSpan.FromMilliseconds(50);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            await Poll.UntilAsync(() => Task.FromResult(!bench.Shutdown.IsCountingDown && !bench.Shutdown.IsShuttingDown), TimeSpan.FromSeconds(15), "the shutdown");
            bench.Shutdown.WaitFromMinutes = minutes => TimeSpan.FromMinutes(minutes);
            bench.Mount = new TelescopeInfo { Connected = false };

            await bench.ResumeAsync();

            Assert.That((await bench.StateAsync()).State, Is.EqualTo(paused.State), "precondition: the Resume was held");
            Assert.That(bench.Alerts.Select(a => a.Title), Has.Some.EqualTo(SequencerService.FlipHoldTitle), "precondition");
            Assert.That(bench.Shutdown.IsCountingDown, Is.False);
        }

        // The other way to go on that morning: "Skip this target" walks the engine to the next entry, where the same pause holds it.
        [Test]
        public async Task A_skip_after_a_finished_unattended_shutdown_starts_no_countdown() {
            using var bench = new Bench(nextTarget: true);
            bench.Shutdown.WaitFromMinutes = _ => TimeSpan.FromMilliseconds(50);
            await bench.RunUntilTheFlipFailedAsync();
            await Poll.UntilAsync(() => Task.FromResult(!bench.Shutdown.IsCountingDown && !bench.Shutdown.IsShuttingDown), TimeSpan.FromSeconds(15), "the shutdown");
            bench.Shutdown.WaitFromMinutes = minutes => TimeSpan.FromMinutes(minutes);
            bench.Shutdown.NotifyUserActivity("ws.connect");

            await SkipTheTargetAsync(bench);
            await Task.Delay(500); // the engine walks on behind the skip

            Assert.That(bench.Shutdown.IsCountingDown, Is.False);
        }

        // Stop Mount ended the countdown for good. A Resume after it gives the run back to the usual rule, also when it is held, and
        // also when the stop came while Resume brought the mount back: that pause was the person's own.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_Resume_that_is_held_after_Stop_Mount_starts_the_countdown(bool whileTheMountComesBack) {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            if (whileTheMountComesBack) {
                bench.GoTo = async token => {
                    await Task.Delay(Timeout.Infinite, token);
                    return true;
                };
                await bench.ResumeAsync();
                await bench.WaitForAsync(s => s.State == SequenceRunState.Running && bench.Sent.Length == 2, "the go-to to be on its way");
            }
            await StopMountAsync(bench);
            await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser, "the run to wait for the user");
            Assert.That(bench.Shutdown.IsCountingDown, Is.False, "precondition");
            bench.Mount = new TelescopeInfo { Connected = false };

            await bench.ResumeAsync();
            Assert.That(bench.Shutdown.IsCountingDown, Is.True);

            bench.Shutdown.NotifyUserActivity("notification.dismiss");
            Assert.That(bench.Shutdown.IsCountingDown, Is.True, "a sign of the person starts it again");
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
            // The alert says what Ara did to the mount. Guiding is the flip trigger's to bring back (#1589),
            // and the trigger says so itself when it cannot.
            var told = bench.Alerts.Single(a => a.Title == SequencerService.FlipRecoveredTitle);
            Assert.That(told.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(told.Message, Is.EqualTo("Ara unparked the mount and went back to the target."));
        }

        // "Skip this target" while the failed flip has the run waiting: the target that owns the flip ends, and the
        // Resume that follows gets the parked mount ready for the next one, without going back to the one skipped.

        private static string GoToTheNextTarget => FormattableString.Invariant($"goto {NextTarget.RA:F4}h {NextTarget.Dec:F1}");

        private static async Task<SequenceRunStateDto> SkipTheTargetAsync(Bench bench) {
            Assert.That(await bench.Svc.SkipTargetAsync(bench.Id, null, CancellationToken.None), Is.Not.Null, "precondition: a target was in hand");
            Assert.That(bench.Sent, Is.Empty, "skipping moves nothing");
            var held = await bench.StateAsync();
            Assert.That(held.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "skipping does not resume");
            return held;
        }

        [Test]
        public async Task Resume_after_skipping_the_target_of_a_failed_flip_unparks_the_mount_for_the_next_target() {
            using var bench = new Bench(nextTarget: true);
            await bench.RunUntilTheFlipFailedAsync();
            await SkipTheTargetAsync(bench);

            var done = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", "tracking=true", GoToTheNextTarget }), "never back to the skipped target");
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(done.ReasonText, Is.Null, "no step failed");
            Assert.That(bench.Mount.AtPark, Is.False);
            Assert.That(bench.Alerts.Single(a => a.Title == SequencerService.FlipRecoveredTitle).Message,
                Is.EqualTo("Ara unparked the mount for the next target."));
        }

        [Test]
        public async Task Resume_after_a_skip_leaves_a_park_made_since_the_failed_flip_and_says_the_mount_is_still_parked() {
            using var bench = new Bench(nextTarget: true);
            await bench.RunUntilTheFlipFailedAsync();
            bench.CountMountStop("park");
            var held = await SkipTheTargetAsync(bench);

            AssertHeld(bench, held, await bench.ResumeAndSettleAsync(recenter: false), StillParked);

            // Unparked by hand: the next target's own go-to does the rest.
            bench.Mount = TrackingElsewhere();
            var done = await bench.ResumeAndSettleAsync(recenter: false);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { GoToTheNextTarget }));
        }

        [Test]
        public async Task Resume_after_a_skip_leaves_the_mount_parked_while_conditions_are_unsafe() {
            using var bench = new Bench(nextTarget: true);
            await bench.RunUntilTheFlipFailedAsync();
            bench.SkyIsSafe = false;
            var held = await SkipTheTargetAsync(bench);

            AssertHeld(bench, held, await bench.ResumeAndSettleAsync(recenter: false), SequencerService.SkyUnsafeParkedLine);
        }

        [Test]
        public async Task An_unpark_that_fails_after_a_skip_keeps_the_run_waiting_and_the_next_tap_tries_again() {
            using var bench = new Bench(nextTarget: true);
            await bench.RunUntilTheFlipFailedAsync();
            await SkipTheTargetAsync(bench);
            bench.Unpark = _ => Task.FromResult(false);

            var again = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(again.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(again.CurrentInstructionDescription, Is.EqualTo(
                "Resume could not get the mount ready for the next target: the mount did not unpark. The mount is still parked. Check the mount, then press Resume"));

            bench.Unpark = null;
            bench.ForgetWhatWasSent();
            var done = await bench.ResumeAndSettleAsync(recenter: false);
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", "tracking=true", GoToTheNextTarget }));
        }

        [Test]
        public async Task A_skip_after_a_failed_recovery_restarts_the_clock() {
            using var bench = new Bench(nextTarget: true);
            await bench.RunUntilTheFlipFailedAsync();
            bench.Unpark = _ => Task.FromResult(false);
            Assert.That((await bench.ResumeAndSettleAsync()).State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "precondition: the mount did not come back");

            Assert.That(await bench.Svc.SkipTargetAsync(bench.Id, null, CancellationToken.None), Is.Not.Null);
            for (var i = 0; i < 100 && !bench.Shutdown.IsCountingDown; i++) {
                await Task.Delay(20);
            }

            Assert.That(bench.Shutdown.IsCountingDown, Is.True, "the run still waits for the user");
        }

        [Test]
        public async Task Resume_after_the_last_target_was_skipped_leaves_the_mount_parked() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            Assert.That(await bench.Svc.SkipTargetAsync(bench.Id, null, CancellationToken.None), Is.Not.Null);

            await bench.ResumeAsync(recenter: false);
            await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to end");

            Assert.That(bench.Sent, Is.Empty, "nothing left needs the mount: it is not set tracking for the rest of the night");
            Assert.That(bench.Mount.AtPark, Is.True);
        }

        [Test]
        public async Task A_skip_while_the_mount_is_being_brought_back_does_not_show_the_run_as_paused() {
            using var bench = new Bench(nextTarget: true);
            await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;
            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");

            Assert.That(await bench.Svc.SkipTargetAsync(bench.Id, null, CancellationToken.None), Is.Not.Null);
            await Task.Delay(200);
            Assert.That((await bench.StateAsync()).State, Is.EqualTo(SequenceRunState.Running), "Resume's own task holds the gate, not a new pause");

            hold.SetResult(true);
            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(done.ReasonText, Is.Null);
            Assert.That(bench.Sent.Last(), Is.EqualTo(GoToTheNextTarget));
        }

        // Skipped while Resume plate-solves the target (guiding was lost after its flip): the mount is in use, so nothing of that
        // flip is left over. The next target's own flip then fails and parks the mount: Resume brings it back to that target.
        [Test]
        public async Task A_skip_during_the_plate_solve_leaves_the_next_targets_failed_flip_to_Resume() {
            using var bench = new Bench(nextTarget: true, nextFlips: true) { GuidingLost = true };
            await bench.Svc.StartAsync(bench.Id, StartReq, null, CancellationToken.None);
            await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser, "guiding lost after the flip");
            bench.GuidingLost = false;
            bench.SecondFlipFailsToo = true;
            bench.AfterTheGoTo = () => Tracking(hoursToFlip: 0.2);
            var solve = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Centering = solve.Task;
            await bench.ResumeAsync();
            await bench.WaitForAsync(_ => bench.Sent.Contains("centre"), "the plate solve");
            Assert.That(await bench.Svc.SkipTargetAsync(bench.Id, null, CancellationToken.None), Is.Not.Null);
            solve.SetResult();
            await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser && bench.Routine.Flips == 2 && bench.Mount.AtPark, "the next target's flip to fail");

            bench.AfterTheGoTo = () => Tracking(hoursToFlip: 11);
            bench.ForgetWhatWasSent();
            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheNextTarget, "centre", GoToTheNextTarget }));
        }

        // The same skip, and a pause that has no flip to do with it: the user parks the mount there and presses Resume. The run
        // goes on to its next go-to, which says that the mount is parked; it is not held for the target that was skipped.
        [Test]
        public async Task A_skip_during_the_plate_solve_says_nothing_about_a_later_pause() {
            using var bench = new Bench(nextTarget: true, nextFlips: true) { GuidingLost = true };
            await bench.Svc.StartAsync(bench.Id, StartReq, null, CancellationToken.None);
            await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser, "guiding lost after the flip");
            bench.AfterTheGoTo = () => Tracking(hoursToFlip: 11);
            var solve = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Centering = solve.Task;
            await bench.ResumeAsync();
            await bench.WaitForAsync(_ => bench.Sent.Contains("centre"), "the plate solve");
            Assert.That(await bench.Svc.SkipTargetAsync(bench.Id, null, CancellationToken.None), Is.Not.Null);
            bench.GoTo = async _ => await bench.Svc.HoldRunsForUserAsync(new[] { bench.Id }, "test", "Look at the rig", CancellationToken.None) == 1;
            solve.SetResult();
            await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser, "the pause on the next target");
            bench.GoTo = null;
            bench.Mount = Parked();

            await bench.ResumeAsync(recenter: false);
            var held = await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser
                && s.CurrentInstructionDescription?.Contains("did not reach the target", StringComparison.Ordinal) == true, "the next target's own go-to to be refused");

            Assert.That(held.CurrentInstructionDescription, Does.Contain("parked"), "the go-to's own reason, not the flip of the target that was skipped");
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle));
        }

        [Test]
        public async Task Resume_stops_a_guider_that_is_guiding_before_it_moves_the_mount_and_guiding_comes_back_after_the_plate_solve() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.GuiderIsGuiding = true; // the user started guiding while the run waited

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "guider stop", "unpark", GoToTheTarget, "centre", "guider start" }),
                "no go-to under a guider that is guiding; guiding is asked for again once the mount is back and the pointing confirmed");
            Assert.That(bench.Routine.Flips, Is.EqualTo(1), "no flip was due");
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task Resume_does_not_go_back_to_the_target_while_the_guider_calibrates(bool guidingLost) {
            using var bench = new Bench { GuidingLost = guidingLost };
            var paused = await bench.RunUntilTheFlipFailedAsync();
            if (guidingLost) {
                bench.Mount = TrackingElsewhere(); // unparked by hand
            }
            bench.GuiderIsStarting = true; // the user pressed Guide on the panel

            AssertHeld(bench, paused, await bench.ResumeAndSettleAsync(), SequencerService.GuiderStartingLine);

            bench.GuiderIsStarting = false;
            Assert.That((await bench.ResumeAndSettleAsync()).State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Does.Contain(GoToTheTarget));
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

        private const string TrackingStopText = "The mount stopped tracking. Check the mount, then press Resume to turn tracking back on.";

        // 2026-12-03 — the mount stopped tracking while the flip ran, and the tracking watch held the run for the
        // user; then the flip failed and parked the mount.
        private static void HoldForATrackingStopDuringTheFlip(Bench bench) =>
            bench.DuringTheFirstFlip = async () => Assert.That(
                await bench.Svc.HoldRunsForUserAsync(new[] { bench.Id }, SequencerService.TrackingLostReasonCode, TrackingStopText, CancellationToken.None),
                Is.EqualTo(1), "precondition: the run is Running inside the flip");

        [Test]
        public async Task A_failed_flip_Resume_after_a_tracking_hold_goes_back_the_flip_way_re_arms_the_tracking_watch_and_clears_the_reason() {
            using var bench = new Bench();
            HoldForATrackingStopDuringTheFlip(bench);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            Assert.That(paused.ReasonCode, Is.EqualTo(SequencerService.TrackingLostReasonCode), "precondition: the hold's reason stands");
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            var moving = await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");

            Assert.That(moving.ReasonCode, Is.Null, "the tap settled the tracking hold: no stale tracking_lost (and its alarm) over the go-to");
            bench.TrackingService.Verify(t => t.RearmTrackingWatch(), Times.Once,
                "a mount that does not track after the go-to holds the run again");
            hold.SetResult(true);
            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }), "the flip's own way back: its go-to turns tracking on");
            bench.TrackingService.Verify(t => t.SetTrackingAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never,
                "no tracking-on at the park position or past the meridian before the go-to");
            Assert.That(done.ReasonCode, Is.Null);
        }

        [Test]
        public async Task A_failed_flip_Resume_that_holds_after_a_tracking_hold_clears_the_reason_and_neither_turns_tracking_on_nor_re_arms() {
            using var bench = new Bench();
            HoldForATrackingStopDuringTheFlip(bench);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            Assert.That(paused.ReasonCode, Is.EqualTo(SequencerService.TrackingLostReasonCode), "precondition: the hold's reason stands");
            bench.SkyIsSafe = false;

            var after = await bench.ResumeAndSettleAsync();

            AssertHeld(bench, paused, after, SequencerService.SkyUnsafeParkedLine);
            Assert.That(after.ReasonCode, Is.Null, "the flip's hold says why now; the tracking alarm the user answered does not ring on");
            bench.TrackingService.Verify(t => t.SetTrackingAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()), Times.Never,
                "the mount stays parked");
            bench.TrackingService.Verify(t => t.RearmTrackingWatch(), Times.Never, "the run did not go on");
        }

        // 2026-12-03 merge review — the flip WORKED (the mount sits on its new side) but guiding did not come back,
        // and the mount stopped tracking meanwhile: the hold's "press Resume to turn tracking back on" holds here too.
        [Test]
        public async Task After_guiding_did_not_come_back_a_tracking_hold_Resume_turns_tracking_on_and_the_run_goes_on() {
            using var bench = new Bench();
            HoldForATrackingStopDuringTheFlip(bench);
            var paused = await RunUntilGuidingWasLostAsync(bench);
            Assert.That(paused.ReasonCode, Is.EqualTo(SequencerService.TrackingLostReasonCode), "precondition: the hold's reason stands");
            bench.Mount = new TelescopeInfo { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 11, Coordinates = Target };
            bench.TrackingService.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Returns(() => {
                    bench.Mount = Tracking(hoursToFlip: 11);
                    return Task.CompletedTask;
                });

            var done = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed), $"the run went on (\"{done.CurrentInstructionDescription}\")");
            bench.TrackingService.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once,
                "the user's Resume is the go-ahead to turn tracking back on");
            bench.TrackingService.Verify(t => t.RearmTrackingWatch(), Times.Once, "a mount that stops again holds the run again");
            Assert.That(done.ReasonCode, Is.Null);
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle));
        }

        // #2067 — the re-center is done and Resume refocuses. A stop on the direction pad is counted and pauses no plan.
        [Test]
        public async Task A_mount_stopped_while_Resume_refocuses_keeps_the_run_paused() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.Focus.Meanwhile = () => bench.CountMountStop("pad_stop");

            await bench.ResumeAsync(recenter: true, refocus: true);
            var held = await bench.WaitForAsync(s => bench.Focus.Runs == 1 && s.State is SequenceRunState.Paused or SequenceRunState.Completed, "the refocus to end");

            Assert.That(held.State, Is.EqualTo(SequenceRunState.Paused));
            Assert.That(bench.Svc.WaitsAfterMountStop(bench.Id), Is.True);
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.StartsWith("Sequence resumed"));
        }

        // #2067 — turning tracking on takes seconds on a slow mount, and the run reads paused all that time: the pause that Stop Mount
        // asks for finds nothing to pause.
        [Test]
        public async Task Stop_Mount_while_Resume_turns_tracking_on_ends_that_Resume() {
            using var bench = new Bench();
            HoldForATrackingStopDuringTheFlip(bench);
            await RunUntilGuidingWasLostAsync(bench);
            bench.Mount = new TelescopeInfo { Connected = true, TrackingEnabled = false, TimeToMeridianFlip = 11, Coordinates = Target };
            bench.TrackingService.Setup(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()))
                .Returns(async () => {
                    bench.Mount = Tracking(hoursToFlip: 11);
                    await StopMountAsync(bench);
                });

            await bench.ResumeAsync(recenter: false);
            await Task.Delay(300);

            Assert.That((await bench.StateAsync()).State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(bench.Svc.WaitsAfterMountStop(bench.Id), Is.True);
            Assert.That(bench.Events, Has.None.EqualTo("sequence.resumed"), "nothing says that the run goes on");
            Assert.That(bench.Shutdown.IsCountingDown, Is.False);
        }

        // 2026-12-03 merge review — the tracking watch holds the run while Resume's go-to owns the gate (the run reads
        // Running): when the mount is back the run waits for the user, with the unattended clock, not as a bare Pause.
        [Test]
        public async Task A_tracking_hold_while_the_mount_is_being_brought_back_waits_for_the_user_when_the_mount_is_back() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");
            // As the tracking-stop reaction does: a daemon pause, then the hold for the user.
            Assert.That(await bench.Svc.PauseRunsAsync(new[] { bench.Id }, interruptFrames: true, CancellationToken.None), Has.Count.EqualTo(1));
            Assert.That(await bench.Svc.HoldRunsForUserAsync(new[] { bench.Id }, SequencerService.TrackingLostReasonCode, TrackingStopText, CancellationToken.None),
                Is.EqualTo(1));
            hold.SetResult(true);
            var held = await bench.WaitForAsync(s => s.State is SequenceRunState.PausedAwaitingUser or SequenceRunState.Paused or SequenceRunState.Completed
                && bench.Sent.Contains("centre"), "the mount to be back");
            await Task.Delay(200);
            held = await bench.StateAsync();

            Assert.That(held.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "a hold for the user, not a Pause nobody owns");
            Assert.That(held.ReasonCode, Is.EqualTo(SequencerService.TrackingLostReasonCode));
            Assert.That(held.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran: the gate stayed shut");
            Assert.That(bench.Shutdown.IsCountingDown, Is.True, "the unattended clock runs for a run that waits for the user");

            // The user's Resume settles it: tracking on, the run goes on.
            await bench.ResumeAsync(recenter: false);
            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(done.ReasonCode, Is.Null);
            bench.TrackingService.Verify(t => t.SetTrackingAsync(true, It.IsAny<CancellationToken>()), Times.Once);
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
            // A slow motorised unpark: the mount service gives up waiting, but the mount has left its park position.
            // The mount service's own wording is for the log; the user reads a plain sentence.
            yield return new TestCaseData("the unpark throws after the mount left its park position")
                .Returns("the mount did not finish the move in time. The mount was parked again");
            yield return new TestCaseData("the go-to fails with a driver error").Returns("the mount reported an error. The mount was parked again");
            yield return new TestCaseData("the unpark answers no after the mount left its park position").Returns("the mount did not unpark. The mount was parked again");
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
                case "the unpark throws after the mount left its park position":
                    bench.Unpark = _ => {
                        bench.Mount = Tracking(hoursToFlip: 11);
                        throw new SequenceEntityFailedException("mount op telescope.unpark dispatched but did not reach its terminal state within the settle bound.");
                    };
                    expectedSent = new List<string> { "unpark", "park" };
                    break;
                case "the go-to fails with a driver error":
                    bench.GoTo = _ => throw new SequenceEntityFailedException("telescope.slew failed: The driver reported error 0x80040401.");
                    break;
                case "the unpark answers no after the mount left its park position":
                    bench.Unpark = _ => {
                        bench.Mount = Tracking(hoursToFlip: 11);
                        return Task.FromResult(false);
                    };
                    expectedSent = new List<string> { "unpark", "park" };
                    break;
            }

            var after = await bench.ResumeAndSettleAsync();

            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser), "the run waits for the user again");
            Assert.That(after.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran: the gate stayed shut");
            Assert.That(bench.Sent, Is.EqualTo(expectedSent));
            Assert.That(bench.Mount.AtPark || !bench.Mount.TrackingEnabled, Is.True, "the mount is at rest again");
            Assert.That(bench.Centred, Is.Zero, "nothing was plate-solved");
            // The run's progress can be told between the two.
            Assert.That(bench.Events.Where(e => e != "sequence.progress").TakeLast(2), Is.EqualTo(ResumedThenPausedAgain), "the client is told the run paused again");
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

        // The try that failed is still ending while it tells of the pause: a tap that answers the event is a tap for a new try.
        [Test]
        public async Task A_Resume_at_the_moment_a_failed_recovery_pauses_the_run_again_tries_again() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.GoTo = _ => Task.FromResult(false);
            bench.OnNextPaused(() => {
                bench.GoTo = null;
                return bench.ResumeAsync();
            });

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the second try to bring the mount back");

            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "park", "unpark", GoToTheTarget, "centre" }));
            Assert.That(bench.Shutdown.IsCountingDown, Is.False, "the user is there");
        }

        [Test]
        public async Task Resume_leaves_the_mount_parked_while_the_safety_monitor_reads_unsafe() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.SkyIsSafe = false; // rain, an hour after the flip failed

            var after = await bench.ResumeAndSettleAsync();
            AssertHeld(bench, paused, after, SequencerService.SkyUnsafeParkedLine);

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

        // (the profile's pause before the meridian in minutes, where the target is in today's sky when the
        // user taps Resume in minutes past the meridian, the minutes Resume asks the user to wait; 0 = it
        // goes ahead). The profile flips 5 minutes after the meridian. The plan's J2000 numbers alone put
        // the target about 1.6 minutes further past the meridian than it is. Bringing the mount back can
        // take up to the re-centre's 5 minutes before the flip trigger is asked: a target that would reach
        // the pause in that time is held too.
        [TestCase(5, -2.5, 8)]
        [TestCase(5, 2.0, 3)]
        [TestCase(5, 4.5, 1)]
        [TestCase(5, 4.2, 1)] // by the J2000 numbers the pause would be over
        [TestCase(5, -6.2, 12)] // the mount would track into the pause while Ara brings it back
        [TestCase(5, -9.5, 15)] // the same, at the edge of that time
        [TestCase(5, -10.5, 0)] // before the pause and that time; by the J2000 numbers it would be inside
        [TestCase(5, 5.5, 0)] // after it ends
        [TestCase(0, 2.0, 0)] // a profile with no pause before the meridian has no such zone
        public async Task Resume_leaves_the_mount_parked_while_the_target_is_inside_the_profiles_pause_around_the_meridian(
                double pauseBeforeMin, double minutesPastMeridian, int waitMin) {
            using var bench = new Bench(pauseBeforeMeridianMin: pauseBeforeMin);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            Assert.That(Precession, Is.GreaterThan(TimeSpan.FromMinutes(1)), "precondition: the J2000 target and its place in today's sky are over a minute apart");
            bench.Svc.UtcNow = () => Crossing + TimeSpan.FromMinutes(minutesPastMeridian);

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

        // ---- the user unparked the mount by hand --------------------------------------------------

        // (what the tap asks: null = the Run tab's default, false = Simple Mode's "no re-centre")
        [TestCase(null)]
        [TestCase(false)]
        public async Task After_a_hand_unpark_Resume_goes_back_to_the_target_and_confirms_the_pointing_before_any_step_runs(bool? recenter) {
            // The user unparked the mount and pressed Resume. The mount tracks where the park left it,
            // not on the target: frames from there are as worthless as frames on a parked mount.
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.Mount = TrackingElsewhere();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.GoTo = _ => hold.Task;

            await bench.ResumeAsync(recenter);
            var moving = await bench.WaitForAsync(s => s.State == SequenceRunState.Running && bench.Sent.Length == 1, "the go-to to be on its way");

            Assert.That(moving.CurrentInstructionDescription, Is.EqualTo(SequencerService.FlipGoBackDescription));
            Assert.That(moving.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step runs before the mount is back");
            hold.SetResult(true);
            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(bench.Sent, Is.EqualTo(new[] { GoToTheTarget, "centre" }), "no unpark: the go-to to the plan's target, then the plate solve");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
            var told = bench.Alerts.Single(a => a.Title == SequencerService.FlipRecoveredTitle);
            Assert.That(told.Message, Is.EqualTo("Ara went back to the target."));
        }

        // (the failed flip parked the mount, what the mount is left as when the go-to back fails)
        [TestCase(true, "The mount was parked again")]
        [TestCase(false, "The mount was left where it is")]
        public async Task After_a_hand_unpark_a_go_to_that_fails_pauses_the_run_again_and_parks_only_a_mount_the_flip_had_parked(bool parkedByTheFlip, string leftAs) {
            using var bench = new Bench();
            if (!parkedByTheFlip) {
                bench.AfterTheFailedFlip = () => Tracking(hoursToFlip: 0.2); // flip safety off: the refused flip left the mount tracking
            }
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.Mount = TrackingElsewhere();
            bench.GoTo = _ => Task.FromResult(false);

            var after = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(after.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(after.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran");
            Assert.That(after.CurrentInstructionDescription, Is.EqualTo(
                $"Resume could not bring the mount back to the target: the mount did not reach the target. {leftAs}. Check the mount, then press Resume"));
            Assert.That(bench.Sent, Is.EqualTo(parkedByTheFlip ? new[] { GoToTheTarget, "park" } : new[] { GoToTheTarget }));
            Assert.That(bench.Centred, Is.Zero);
        }

        [Test]
        public async Task After_a_hand_unpark_Resume_does_not_move_the_mount_while_conditions_are_unsafe_or_the_target_is_in_the_pause_around_the_meridian() {
            using var bench = new Bench(pauseBeforeMeridianMin: 5);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.Mount = TrackingElsewhere();

            bench.SkyIsSafe = false;
            var unsafeSky = await bench.ResumeAndSettleAsync(recenter: false);
            Assert.That(unsafeSky.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(unsafeSky.CurrentInstructionDescription, Is.EqualTo(SequencerService.SkyUnsafeNotMovedLine));

            bench.SkyIsSafe = true;
            bench.Svc.UtcNow = () => Crossing + TimeSpan.FromMinutes(2);
            var crossing = await bench.ResumeAndSettleAsync(recenter: false);
            Assert.That(crossing.State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(crossing.CurrentInstructionDescription, Is.EqualTo(
                "The target is crossing the meridian, where your profile pauses the mount, so Ara does not move the mount. Press Resume in 3 min"));

            Assert.That(bench.Sent, Is.Empty, "the mount was sent nothing");
            Assert.That(crossing.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran");
            Assert.That(bench.Events, Has.None.EqualTo("sequence.resumed"), "the run never left its pause");
        }

        [Test]
        public async Task After_a_hand_unpark_a_target_below_the_horizon_limit_is_left_to_the_usual_Resume() {
            // Ara does not slew to a target under the horizon limit. The user has the mount in hand: the
            // usual Resume goes on and the plan's own conditions decide what is next.
            using var bench = new Bench(horizonFloorDeg: 20);
            await bench.RunUntilTheFlipFailedAsync();
            bench.Mount = TrackingElsewhere();

            var done = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.Empty);
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle).And.None.EqualTo(SequencerService.FlipRecoveredTitle));
        }

        // ---- After guiding did not come back from a flip that worked -----------------------------------
        // The same holds as after a hand unpark following a failed flip: the user unparked the mount while the
        // run waited for guiding, and it points away from the target.

        private static async Task<SequenceRunStateDto> RunUntilGuidingWasLostAsync(Bench bench) {
            bench.GuidingLost = true;
            return await bench.RunUntilTheFlipFailedAsync();
        }

        [Test]
        public async Task After_guiding_did_not_come_back_Resume_does_not_move_a_hand_unparked_mount_while_conditions_are_unsafe() {
            using var bench = new Bench();
            var paused = await RunUntilGuidingWasLostAsync(bench);
            bench.Mount = TrackingElsewhere();
            bench.SkyIsSafe = false;

            var after = await bench.ResumeAndSettleAsync(recenter: false);

            AssertHeld(bench, paused, after, SequencerService.SkyUnsafeNotMovedLine);
        }

        [Test]
        public async Task After_guiding_did_not_come_back_Resume_does_not_move_a_hand_unparked_mount_while_the_target_is_in_the_pause_around_the_meridian() {
            using var bench = new Bench(pauseBeforeMeridianMin: 5);
            var paused = await RunUntilGuidingWasLostAsync(bench);
            bench.Mount = TrackingElsewhere();
            bench.Svc.UtcNow = () => Crossing + TimeSpan.FromMinutes(2);

            var after = await bench.ResumeAndSettleAsync(recenter: false);

            AssertHeld(bench, paused, after,
                "The target is crossing the meridian, where your profile pauses the mount, so Ara does not move the mount. Press Resume in 3 min");
        }

        private static readonly string[] OnlyTheGuiderStart = { "guider start" };

        [Test]
        public async Task After_guiding_did_not_come_back_a_target_below_the_horizon_limit_is_left_to_the_usual_Resume() {
            using var bench = new Bench(horizonFloorDeg: 20);
            await RunUntilGuidingWasLostAsync(bench);
            bench.Mount = TrackingElsewhere();

            var done = await bench.ResumeAndSettleAsync(recenter: false);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(OnlyTheGuiderStart),
                "Ara does not slew to a target under the horizon limit; the trigger brings guiding back before the next frame");
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle).And.None.EqualTo(SequencerService.GuidingLostRecoveredTitle));
        }

        // ---- Ara's unsafe verdict ------------------------------------------------------------------

        [Test]
        public async Task Resume_leaves_the_mount_parked_while_the_weather_limits_are_breached_with_no_safety_monitor() {
            // A weather station and no safety monitor: wind over the profile's limit is Ara's own unsafe
            // verdict, the one its weather reaction parks on.
            using var bench = new Bench();
            bench.Store.PutSafetyPolicies(bench.Store.GetSafetyPolicies() with { OnUnsafe = "park_only", WeatherTriggersEnabled = true, MaxWindKmh = 36 });
            await bench.WindAsync(10);
            var paused = await bench.RunUntilTheFlipFailedAsync();
            await bench.WindAsync(54);

            var after = await bench.ResumeAndSettleAsync();
            AssertHeld(bench, paused, after, SequencerService.SkyUnsafeParkedLine);

            // The wind drops: the next tap brings the mount back.
            await bench.WindAsync(10);
            var done = await bench.ResumeAndSettleAsync();
            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
        }

        [Test]
        public async Task With_the_safety_policy_set_to_take_no_action_an_unsafe_reading_does_not_hold_Resume() {
            // "Take no action" is the user's word that unsafe readings do not stop imaging on this rig.
            using var bench = new Bench();
            bench.Store.PutSafetyPolicies(bench.Store.GetSafetyPolicies() with { OnUnsafe = "ignore" });
            await bench.RunUntilTheFlipFailedAsync();
            bench.SkyIsSafe = false;

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
        }

        // ---- Pause, Stop and refocus around the recovery -------------------------------------------

        [Test]
        public async Task A_Pause_tapped_while_the_mount_is_being_brought_back_holds_the_run_when_the_mount_is_back() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");
            await bench.Svc.PauseAsync(bench.Id, null, CancellationToken.None); // the user changes their mind
            hold.SetResult(true);
            var held = await bench.WaitForAsync(s => s.State == SequenceRunState.Paused && bench.Count("sequence.paused") == 2, "the run to stay paused");
            await Task.Delay(200);

            Assert.That((await bench.StateAsync()).State, Is.EqualTo(SequenceRunState.Paused));
            Assert.That(held.CurrentInstructionDescription, Is.EqualTo(SequencerService.PausedDescription));
            Assert.That(held.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran: the gate stayed shut");
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }), "the mount was brought back all the same");

            // The next tap is the usual Resume: the mount is on the target.
            await bench.ResumeAsync(recenter: false);
            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }), "and sends the mount nothing more");
        }

        [Test]
        public async Task A_Resume_tapped_after_that_Pause_while_the_mount_is_still_being_brought_back_lets_the_run_go_on() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");
            await bench.Svc.PauseAsync(bench.Id, null, CancellationToken.None);
            await bench.ResumeAsync(); // the last tap wins
            hold.SetResult(true);

            var done = await bench.WaitForAsync(s => s.State == SequenceRunState.Completed, "the run to finish");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }), "one recovery");
        }

        [Test]
        public async Task After_a_Pause_during_the_recovery_the_run_is_only_paused_and_the_next_Resume_is_the_usual_one() {
            // The recovery finished under the kept Pause: the mount is on the target and the run is
            // Paused, not waiting for the user. There is nothing left for Resume to hold or to bring
            // back: also not when the target has meanwhile come into the profile's pause around the meridian.
            using var bench = new Bench(pauseBeforeMeridianMin: 5);
            await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;
            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");
            await bench.Svc.PauseAsync(bench.Id, null, CancellationToken.None);
            hold.SetResult(true);
            await bench.WaitForAsync(s => s.State == SequenceRunState.Paused && bench.Count("sequence.paused") == 2, "the run to stay paused");
            bench.Svc.UtcNow = () => Crossing + TimeSpan.FromMinutes(2);
            bench.ForgetWhatWasSent();

            await bench.ResumeAsync(recenter: false);
            var done = await bench.WaitForAsync(s => s.State is SequenceRunState.Completed or SequenceRunState.PausedAwaitingUser, "the run to finish");

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.Empty, "the mount was sent nothing more");
            Assert.That(bench.Alerts.Select(a => a.Title), Has.None.EqualTo(SequencerService.FlipHoldTitle));
            Assert.That(bench.Shutdown.IsCountingDown, Is.False, "no unattended clock for a run the user paused and resumed");
        }

        [TestCase(true, 1)]
        [TestCase(false, 0)]
        public async Task Resume_with_refocus_runs_autofocus_after_the_mount_is_back_only_when_the_tap_asked_for_it(bool refocus, int runs) {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();

            var done = await bench.ResumeAndSettleAsync(recenter: true, refocus: refocus);

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
            Assert.That(bench.Focus.Runs, Is.EqualTo(runs));
        }

        // ---- the mount stopped, parked or due to flip while Ara brings it back -----------------------

        private const string StoppedLine = "Resume could not bring the mount back to the target: the mount was stopped. "
            + "Ara left it where it is. Check the mount, then press Resume";

        /// <summary>What the Stop Mount button does: the mount service counts the stop, then every running run is paused.</summary>
        private static async Task StopMountAsync(Bench bench) {
            bench.CountMountStop("user_request");
            await bench.Svc.HoldRunsAfterMountStopAsync(CancellationToken.None);
        }

        [Test]
        public async Task Stop_Mount_while_the_mount_is_being_brought_back_ends_the_move_at_once_and_sends_no_park() {
            // The go-to never arrives once the mount is stopped: the mount service would wait out its bound
            // (about ten minutes) and the recovery would then park the mount the user had just stopped.
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.GoTo = async token => {
                await Task.Delay(Timeout.Infinite, token);
                return true;
            };

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running && bench.Sent.Length == 2, "the go-to to be on its way");
            await StopMountAsync(bench);
            var after = await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser
                && bench.Alerts.Any(a => a.Title == SequencerService.FlipHoldTitle), "the run to wait for the user again");

            Assert.That(after.CurrentInstructionDescription, Is.EqualTo(StoppedLine));
            Assert.That(after.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran");
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget }), "no park on top of the user's stop");
            Assert.That(bench.Shutdown.IsCountingDown, Is.False, "the end of the countdown parks the mount");
        }

        private static readonly string[] OnlyTheGuiderStop = { "guider stop" };

        [Test]
        public async Task Stop_Mount_while_a_guider_will_not_stop_before_Resumes_go_to_ends_the_wait_and_the_mount_is_not_moved() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.GuiderIsGuiding = true; // the user started guiding while the run waited
            bench.GuiderStop = token => Task.Delay(Timeout.Infinite, token); // the guider never answers the stop

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => bench.Sent.Length == 1, "the guider to be asked to stop");
            await StopMountAsync(bench);
            var after = await bench.WaitForAsync(s => s.State == SequenceRunState.PausedAwaitingUser
                && bench.Alerts.Any(a => a.Title == SequencerService.FlipHoldTitle), "the run to wait for the user again");

            Assert.That(after.CurrentInstructionDescription, Is.EqualTo(StoppedLine));
            Assert.That(after.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran");
            Assert.That(bench.Sent, Is.EqualTo(OnlyTheGuiderStop), "the Stop Mount ends the wait, and the mount is sent nothing");
        }

        [Test]
        public async Task A_go_to_that_answers_no_after_a_Stop_Mount_sends_no_park() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.GoTo = _ => {
                bench.CountMountStop("user_request"); // the user stops the mount; the go-to then reports it did not arrive
                return Task.FromResult(false);
            };

            var after = await bench.ResumeAndSettleAsync();

            Assert.That(after.CurrentInstructionDescription, Is.EqualTo(StoppedLine));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget }));
        }

        [Test]
        public async Task A_park_made_since_the_run_paused_is_not_undone_by_Resume() {
            // The user unparked the mount after the failed flip, then parked it again from the app.
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.Mount = TrackingElsewhere();
            bench.Mount = Parked();
            bench.CountMountStop("park");

            var after = await bench.ResumeAndSettleAsync();

            AssertHeld(bench, paused, after, StillParked);
        }

        [Test]
        public async Task A_Stop_Mount_since_the_run_paused_is_not_a_park_and_Resume_still_unparks() {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.CountMountStop("user_request");

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
        }

        // #1589 — only the stops that park the mount or take it from the flip's rest count (an allow-list): Polar
        // Align's own stop and a direction-pad stop end a move and park nothing, as a Stop Mount does.
        [TestCase("polar_align")]
        [TestCase("pad_stop")]
        public async Task A_Polar_Align_or_pad_stop_since_the_run_paused_is_not_a_park_and_Resume_still_unparks(string reason) {
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.CountMountStop(reason);

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget, "centre" }));
        }

        // #1589 — the safety and fault reactions' parks and stops, Emergency Stop and a Find Home take the mount from the
        // flip's rest: Resume does not undo them, even after a Stop Mount came first.
        [TestCase("safety_park")]
        [TestCase("fault_park")]
        [TestCase("fault_reaction")]
        [TestCase("pose_unverified")]
        [TestCase("emergency_stop")]
        [TestCase("findhome")]
        public async Task A_reaction_park_Emergency_Stop_or_Find_Home_since_the_run_paused_is_not_undone_by_Resume(string reason) {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.CountMountStop("user_request");
            bench.CountMountStop(reason);

            var after = await bench.ResumeAndSettleAsync();

            AssertHeld(bench, paused, after, StillParked);
        }

        // #1589 — the mount service keeps only the last few stops. When the ones since the pause are no longer all kept, a
        // park among them cannot be ruled out: Resume holds rather than unpark a mount someone else may have parked.
        [Test]
        public async Task When_the_stops_since_the_run_paused_are_no_longer_all_kept_Resume_does_not_unpark() {
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            bench.CountMountStop("user_request");
            bench.OldStopsForgotten = true;

            var after = await bench.ResumeAndSettleAsync();

            AssertHeld(bench, paused, after, StillParked);
        }

        [Test]
        public async Task When_the_go_to_back_leaves_the_flip_due_the_flip_runs_before_any_plate_solve() {
            // The mount's own limit let the go-to keep it on the side the flip must leave: the flip trigger is
            // asked at once, as NINA asks it before a Center step, so the mount does not track on through a
            // plate solve past the flip time.
            using var bench = new Bench();
            await bench.RunUntilTheFlipFailedAsync();
            bench.AfterTheGoTo = () => Tracking(hoursToFlip: 0.1);

            var done = await bench.ResumeAndSettleAsync();

            Assert.That(done.State, Is.EqualTo(SequenceRunState.Completed));
            Assert.That(bench.Sent, Is.EqualTo(new[] { "unpark", GoToTheTarget }), "no plate solve before the flip");
            Assert.That(bench.Routine.Flips, Is.EqualTo(2), "the flip ran again, and worked");
            Assert.That(done.InstructionsCompleted, Is.EqualTo(3));
        }

        [Test]
        public async Task A_safety_pause_while_the_mount_is_being_brought_back_holds_the_run_when_the_mount_is_back() {
            // A safety reaction (or any daemon pause) that lands during the move: kept, as a user's Pause is.
            using var bench = new Bench();
            var paused = await bench.RunUntilTheFlipFailedAsync();
            var hold = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Unpark = _ => hold.Task;

            await bench.ResumeAsync();
            await bench.WaitForAsync(s => s.State == SequenceRunState.Running, "the recovery to start");
            await bench.Svc.PauseActiveRunsAsync(CancellationToken.None);
            hold.SetResult(true);
            var held = await bench.WaitForAsync(s => s.State is SequenceRunState.Paused or SequenceRunState.Completed
                && bench.Sent.Contains("centre"), "the mount to be back");

            Assert.That(held.State, Is.EqualTo(SequenceRunState.Paused), "the gate stayed shut");
            Assert.That(held.InstructionsCompleted, Is.EqualTo(paused.InstructionsCompleted), "no step ran");
        }

        // ---- which target ---------------------------------------------------------------------------

        [Test]
        public void Resume_goes_back_only_to_the_target_the_run_paused_on_while_the_plan_is_still_on_it() {
            SequentialContainer Block(string name, double raHours) {
                var block = new SequentialContainer { Name = name };
                block.Items.Add(new SlewScopeToRaDec(Mock.Of<ITelescopeMediator>(), Mock.Of<IGuiderRole>()) {
                    Coordinates = new InputCoordinates(new Coordinates(Angle.ByHours(raHours), Angle.ByDegree(10), Epoch.J2000)),
                });
                return block;
            }
            var root = new SequentialContainer { Name = "night" };
            var first = Block("M42", 5.5);
            var second = Block("M81", 9.9);
            var flip = NewFlipTrigger();
            first.Add(flip);
            root.Items.Add(first);
            root.Items.Add(second);
            first.Status = OpenAstroAra.Core.Enums.SequenceEntityStatus.RUNNING;

            Assert.That(SequencerService.TargetToGoBackTo(first, root, flip), Is.SameAs(first), "still on the target it paused on");
            Assert.That(SequencerService.TargetToGoBackTo(null, root, flip), Is.Null, "the pause had no target");

            // The plan moved on while the run was paused: the target was taken out by a live edit (its own
            // status still reads running), or skipped.
            root.Items.Remove(first);
            second.Status = OpenAstroAra.Core.Enums.SequenceEntityStatus.RUNNING;
            Assert.That(SequencerService.TargetToGoBackTo(first, root, flip), Is.Null, "Ara does not slew back to a target taken out of the plan");
            root.Items.Insert(0, first);
            first.Status = OpenAstroAra.Core.Enums.SequenceEntityStatus.SKIPPED;
            Assert.That(SequencerService.TargetToGoBackTo(first, root, flip), Is.Null, "Ara does not slew back to a target the plan has left");
        }

        private static MeridianFlipTrigger NewFlipTrigger() =>
            new(new HeadlessProfileService(), Mock.Of<ITelescopeMediator>(m => m.GetInfo() == new TelescopeInfo()), Mock.Of<IMeridianFlipExecutor>());

        private static DeepSkyObjectContainer DsoTarget(string name, OpenAstroAra.Core.Enums.SequenceEntityStatus status) {
            var dso = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = name };
            dso.Status = status;
            return dso;
        }

        [Test]
        public void Resume_does_not_go_back_to_a_target_outside_the_part_of_the_plan_whose_flip_failed() {
            // An advanced plan: a target, then a loop with its own flip trigger and no target (frames where a
            // plain go-to put the mount). The loop's flip failed: the target is not where its frames belong.
            var root = new SequentialContainer { Name = "night" };
            var m42 = DsoTarget("M42", OpenAstroAra.Core.Enums.SequenceEntityStatus.RUNNING);
            var loop = new SequentialContainer { Name = "loop" };
            var flip = NewFlipTrigger();
            loop.Add(flip);
            root.Add(m42);
            root.Add(loop);

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(m42), "precondition: the finder gives the target");
            Assert.That(SequencerService.TargetToGoBackTo(m42, root, flip), Is.Null);
        }

        [Test]
        public void Resume_does_not_go_back_to_a_target_that_already_ran() {
            // The flip trigger sits on the whole plan. The target has finished and a loop with no target runs:
            // the finder falls back to the finished target, and Ara does not slew back to it.
            var root = new SequentialContainer { Name = "night" };
            var flip = NewFlipTrigger();
            root.Add(flip);
            var m42 = DsoTarget("M42", OpenAstroAra.Core.Enums.SequenceEntityStatus.FINISHED);
            var loop = new SequentialContainer { Name = "loop", Status = OpenAstroAra.Core.Enums.SequenceEntityStatus.RUNNING };
            root.Add(m42);
            root.Add(loop);

            Assert.That(SequencerService.FindActiveTarget(root), Is.SameAs(m42), "precondition: the finder falls back to the finished target");
            Assert.That(SequencerService.TargetToGoBackTo(m42, root, flip), Is.Null);
        }
    }
}
