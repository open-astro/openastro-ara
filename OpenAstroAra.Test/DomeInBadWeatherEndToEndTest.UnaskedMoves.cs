#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    // #2397 — Ara moves the mount only when the person asked for it: not for a plan they hold, and not after bad weather when
    // they said that nothing goes on by itself.
    public partial class DomeInBadWeatherEndToEndTest {

        [Test]
        public async Task A_plan_the_person_paused_during_the_countdown_leaves_the_mount_in_its_park() {
            await StartAsync(withDome: false);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await PausedAsync();
            rig.Safety.ResumeDelayFromMinutes = _ => TimeSpan.FromSeconds(3); // room for the person on a busy machine
            await rig.WeatherAsync(safe: true);

            await ResumeAsync();
            await sequencer.PauseAsync(id, null, CancellationToken.None);
            await PausedAsync();
            Assert.That(rig.Safety.ResumeWorker.IsCompleted, Is.False, "the countdown still runs");
            await rig.Safety.ResumeWorker.WaitAsync(TimeSpan.FromSeconds(10));

            await StaysPausedAsync("the person holds the plan");
        }

        [Test]
        public async Task A_plan_the_person_paused_while_the_mount_left_its_park_is_not_centered_again() {
            await StartAsync(withDome: false, aimed: true);
            var centeredByTheWeather = 0;
            var solver = new Mock<ICenteringService>();
            solver.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                    Interlocked.Increment(ref centeredByTheWeather);
                    return new PlateSolveResult { Success = true };
                });
            rig.Restart(sequencer: () => sequencer, dome: () => null, telescope: gear.Mount.Service, centering: () => solver.Object);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await PausedAsync();
            gear.Driver.OnUnpark = () => sequencer.PauseAsync(id, null, CancellationToken.None).Wait(TimeSpan.FromSeconds(5));

            await rig.WeatherAsync(safe: true);
            await rig.Safety.ResumeWorker.WaitAsync(TimeSpan.FromSeconds(10));

            Assert.That(centeredByTheWeather, Is.Zero);
            Assert.That(await StateAsync(), Is.EqualTo(SequenceRunState.Paused));
            Assert.That(rig.Notices[^1].Message, Does.Contain("resumed no plan"));
        }

        // Ara's pause waits for the frame: the plan is Ara's all that time, so it goes on.
        [Test]
        public async Task A_plan_whose_frame_outlasts_the_countdown_goes_on_after_it() {
            await StartAsync(withFrame: true, withDome: false);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await rig.WeatherAsync(safe: true);
            await rig.Safety.ResumeWorker.WaitAsync(TimeSpan.FromSeconds(10));

            FrameInHand.Ends.SetResult();
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)));
        }

        /// <summary>A plan that lost its guide star: the guider service, its recovery and the fault reaction are real, the guider
        /// and the plate solver are stand-ins.</summary>
        private sealed class LostStar : IAsyncDisposable {
            private readonly Mock<ICenteringService> _solver = new();
            private readonly FakeGuider _fake = FakeGuider.Start();
            private readonly FaultReactionService _reaction;
            private readonly GuiderService _service;
            private int _tries, _recovered;
            /// <summary>How often a go-to to the target was asked for. The first one does not succeed.</summary>
            public int Tries => Volatile.Read(ref _tries);
            /// <summary>Where the last go-to went.</summary>
            public Coordinates? WentTo { get; private set; }
            /// <summary>The episode is over.</summary>
            public bool Recovered => Volatile.Read(ref _recovered) > 0;
            public System.Collections.Concurrent.ConcurrentQueue<string> Told { get; } = new();
            public Action OnGuiderStop { get; set; } = () => { };
            public IGuiderService Service => _service;
            public string? GuiderReads => _service.RequireConnectedGuider().AppState?.State;

            public LostStar(Func<ISequencerService> sequencer, Func<SafetyReactionService> safety) {
                _solver.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                    It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>())).ReturnsAsync((Coordinates place, CenterOptions _, IProgress<PlateSolveProgress>? _,
                        IProgress<ApplicationStatus>? _, CancellationToken _) => {
                        WentTo = place;
                        Clouds(true);
                        return new PlateSolveResult { Success = Interlocked.Increment(ref _tries) > 1 };
                    });
                _fake.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState("Guiding"));
                _fake.OnRpc("get_app_state", JsonValue.Create("Guiding"));
                _fake.OnRpc("get_connected", JsonValue.Create(true));
                _fake.OnRpc("stop_capture", _ => {
                    OnGuiderStop();
                    if (Tries == 0) {
                        _fake.BroadcastAsync(PhdEvents.GuidingStopped()).GetAwaiter().GetResult(); // a guider that only loops does not say this
                    }
                    Reads("Stopped");
                    return JsonValue.Create(0);
                });
                _fake.OnRpc("loop", _ => {
                    Reads("Looping");
                    return JsonValue.Create(0);
                });
                Clouds(false);
                var hub = new EquipmentFaultHub(Mock.Of<IWsBroadcaster>());
                hub.SubscribeRecovered(_ => Interlocked.Increment(ref _recovered));
                var profiles = new Mock<IProfileStore>();
                profiles.Setup(p => p.GetSafetyPolicies()).Returns(new SafetyPoliciesDto(OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 1,
                    MeridianFlipAuto: true, MeridianPauseMin: 2, MeridianRecenter: true, MeridianRecalGuider: false, OnAltitudeLimit: "pause",
                    ParkIfNoMoreTargets: true, OnGuiderLost: "pause_and_retry", GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false));
                var notices = new Mock<INotificationService>();
                notices.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => Told.Enqueue(n.Title)).Returns(Task.CompletedTask);
                GuiderService? guiding = null;
                _reaction = new FaultReactionService(hub, profiles: profiles.Object, sequencerResolver: sequencer, guiderEpisodes: () => guiding);
                _service = guiding = new GuiderService(new HeadlessProfileService(),
                    new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                        NullLogger<GuiderRecoveryCoordinator>.Instance),
                    NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), sequencerResolver: sequencer, notifications: notices.Object, faultSink: hub) {
                    StarLostGrace = TimeSpan.FromMilliseconds(100),
                    StarLostRecoverAfter = TimeSpan.FromMilliseconds(50),
                    StarLostProbeInterval = TimeSpan.FromMilliseconds(50),
                    StarLostRetryBackoff = [TimeSpan.FromMilliseconds(50)],
                    Recenter = new TargetRecenter(() => _solver.Object),
                    SafetyHoldsRig = () => safety().IsHoldingRig,
                };
            }

            public async Task GuidesAsync() {
                await _reaction.StartAsync(CancellationToken.None);
                await _service.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _fake.Port), null, CancellationToken.None);
                await DomeRigForSafety.UntilAsync(() => _service.GetAsync(CancellationToken.None).Result?.State == EquipmentConnectionState.Connected, "the guider");
                await _fake.BroadcastAsync(PhdEvents.GuideStep(0.1, 0.1));
                await DomeRigForSafety.UntilAsync(() => _service.GetAsync(CancellationToken.None).Result?.Runtime.RmsTotal is not null, "the guide step");
            }

            public Task LosesItsStarAsync() {
                _fake.OnRpc("get_app_state", JsonValue.Create("LostLock"));
                return _fake.BroadcastAsync(PhdEvents.StarLost(status: "low SNR"));
            }

            public void Reads(string state) {
                _fake.OnRpc("get_app_state", JsonValue.Create(state));
                _fake.BroadcastAsync(PhdEvents.AppState(state)).GetAwaiter().GetResult();
            }

            public void Clouds(bool there) => _fake.OnRpc("get_star_centroids", _ => there ? new JsonArray()
                : new JsonArray(new JsonObject { ["x"] = 400.0, ["y"] = 300.0, ["snr"] = 25.0, ["mass"] = 900.0, ["hfd"] = 2.4 }));

            public async ValueTask DisposeAsync() {
                _service.Dispose();
                _reaction.Dispose();
                await _fake.DisposeAsync();
            }
        }

        private async Task<LostStar> GuidedPlanAsync(bool autoResume, bool weatherStopsTheGuider = true, (DeepSkyObjectContainer Plan, int WaitsAt)? nested = null) {
            rig.AutoResume = autoResume;
            var star = new LostStar(() => sequencer, () => rig.Safety);
            await star.GuidesAsync();
            await StartAsync(withDome: false, aimed: true, nested: nested); // its first step takes 2 s: the star is lost right after
            rig.Restart(sequencer: () => sequencer, dome: () => null, telescope: gear.Mount.Service, guider: weatherStopsTheGuider ? star.Service : null);
            return star;
        }

        // The first try to center again failed, so the guider only loops: the stop of the weather does not end the recovery then.
        [Test]
        public async Task A_lost_guide_star_moves_nothing_after_bad_weather_unless_the_plan_goes_on_by_itself([Values] bool autoResume) {
            await using var star = await GuidedPlanAsync(autoResume);
            await star.LosesItsStarAsync();
            await PausedAsync();
            await DomeRigForSafety.UntilAsync(() => star.Tries == 1 && star.GuiderReads == "Looping", "the first try to fail");

            await ItIsUnsafeAndTheMountIsParkedAsync();
            await DomeRigForSafety.UntilAsync(() => star.GuiderReads == "Stopped", "the weather's stop of the guider");
            await rig.WeatherAsync(safe: true);
            star.Clouds(false);
            star.Reads("Looping"); // the person looks at the guide camera

            if (autoResume) {
                await CompletedAsync();
                Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "the weather brings its run back, as before");
                Assert.That(star.Tries, Is.EqualTo(1), "and the recovery adds no go-to");
                Assert.That(rig.Titles, Has.None.EqualTo(SafetyReactionService.PlanStaysPausedTitle));
                return;
            }
            await StaysPausedAsync("automatic resume is off");
            Assert.That(star.Tries, Is.EqualTo(1), "no go-to after the bad weather");
            Assert.That(star.GuiderReads, Is.EqualTo("Looping"), "and the guider is left as the person set it");
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            Assert.That(star.Recovered, Is.False, "the star is still lost");

            await ResumeAsync();
            await DomeRigForSafety.UntilAsync(() => star.Recovered, "the recovery to see that the person resumed the plan");
            Assert.That(star.Tries, Is.EqualTo(1));
        }

        // Without this look the go-to would come just after the weather's park.
        [Test]
        public async Task A_sky_that_turns_while_the_recovery_stops_the_guider_gets_no_go_to() {
            await using var star = await GuidedPlanAsync(autoResume: true, weatherStopsTheGuider: false); // its stop would end the recovery too
            Task? weather = null;
            star.OnGuiderStop = () => {
                weather ??= rig.WeatherAsync(safe: false);
                weather.Wait(TimeSpan.FromSeconds(5));
            };
            await star.LosesItsStarAsync();
            await PausedAsync();
            await DomeRigForSafety.UntilAsync(() => weather is { IsCompleted: true } && gear.Driver.Parked, "the park");

            await StaysPausedAsync("the sky is unsafe");
            Assert.That(star.Tries, Is.Zero);
            Assert.That(star.Told, Has.None.Contains("keeps trying"), "no try failed");
            await DomeRigForSafety.UntilAsync(() => star.GuiderReads == "Looping", "the guider to loop: the next look needs frames");

            await rig.WeatherAsync(safe: true);
            await CompletedAsync();
            Assert.That(gear.Driver.Moves, Is.EqualTo((1, 1)), "the weather brings its run back");
        }

        // The usual order: the weather's stop of the guider ends the recovery, and the plan waits for the person.
        [Test]
        public async Task With_automatic_resume_off_the_person_hears_that_the_plan_waits_when_it_is_safe_again() {
            rig.AutoResume = false;
            await StartAsync(withDome: false);
            await ItIsUnsafeAndTheMountIsParkedAsync();
            await PausedAsync();

            await rig.WeatherAsync(safe: true);
            await rig.ToldAsync(SafetyReactionService.PlanStaysPausedTitle);
            Assert.That(rig.Notices[^1].Message, Does.Contain("press Resume"));
            await StaysPausedAsync("automatic resume is off");
        }
    }
}