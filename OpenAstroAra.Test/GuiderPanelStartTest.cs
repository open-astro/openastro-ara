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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Guiding started from the guider panel while a run waits (the rig night of 2026-12-15): it follows the run's own rules
    /// for a new calibration, and the run is told how it ended. Against the real guider client and a fake guider.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback sockets against the fake guider
    public class GuiderPanelStartTest {

        private static readonly string Reuse = FakeNightGuider.Guide(recalibrate: false);
        private static readonly string Calibrate = FakeNightGuider.Guide(recalibrate: true);

        private FakeNightGuider _guider = null!;
        private GuiderService _svc = null!;
        private ConcurrentQueue<bool> _toldTheRun = null!;

        [SetUp]
        public async Task ConnectAsync() {
            _guider = new FakeNightGuider();
            _toldTheRun = new ConcurrentQueue<bool>();
            var sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.UnfinishedRunIdsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
            sequencer.Setup(s => s.ActiveRunIdsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(Array.Empty<Guid>());
            sequencer.Setup(s => s.PanelGuidingStartEndedAsync(It.IsAny<bool>(), It.IsAny<CancellationToken>()))
                .Returns((bool guiding, CancellationToken _) => {
                    _toldTheRun.Enqueue(guiding);
                    return Task.CompletedTask;
                });
            _svc = new GuiderService(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), sequencerResolver: () => sequencer.Object);
            await _svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _guider.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => _svc.GetReading().Connected, "the guider to connect").ConfigureAwait(false);
        }

        [TearDown]
        public async Task DisconnectAsync() {
            _svc.Dispose();
            await _guider.DisposeAsync().ConfigureAwait(false);
        }

        private static async Task Until(Func<bool> condition, string what) {
            var clock = Stopwatch.StartNew();
            while (!condition()) {
                Assert.That(clock.Elapsed, Is.LessThan(TimeSpan.FromSeconds(20)), "waited for " + what);
                await Task.Delay(20).ConfigureAwait(false);
            }
        }

        /// <summary>One tap on Guide, to its end; the guide messages it sent.</summary>
        private async Task<string> TapGuideAsync() {
            await _svc.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);
            _guider.ClearCommands();
            var before = _toldTheRun.Count;
            await _svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => _toldTheRun.Count > before, "the start to end").ConfigureAwait(false);
            return string.Join(", ", _guider.Commands.Where(c => c != "stop_capture"));
        }

        [Test]
        public async Task Guide_on_the_panel_calibrates_again_on_the_other_side_of_the_pier_as_the_plan_does() {
            _guider.Server.OnRpc("get_calibration_data", _ => new JsonObject { ["calibrated"] = true, ["xAngle"] = -83.9, ["yAngle"] = 9.5, ["pierSide"] = "West" });
            _svc.MountPierSide = () => "West";
            Assert.That(await TapGuideAsync().ConfigureAwait(false), Is.EqualTo(Reuse), "the same side");
            _svc.MountPierSide = () => "East";
            Assert.That(await TapGuideAsync().ConfigureAwait(false), Is.EqualTo(Calibrate), "the other side");
            Assert.That(_toldTheRun, Is.EqualTo(Enumerable.Repeat(true, 2)));
        }

        [Test]
        public async Task Guiding_cannot_be_started_while_the_Guiding_step_moves_the_mount() {
            var running = true;
            _svc.Occupancy = () => HeldBy.Mount(RigOccupancy.GuidingStep, () => running);
            _guider.ClearCommands();

            var refused = Assert.Throws<RefusalException>(() => _svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None));

            Assert.That(refused!.Cause, Is.EqualTo(RefusalCatalog.AnotherRoutineRunning));
            Assert.That(refused.Parameters!["routine"], Is.EqualTo("guiding_step"));
            Assert.That((_svc.IsStartingGuiding, _guider.Commands.Count(c => c != "stop_capture")), Is.EqualTo((false, 0)));

            running = false;
            Assert.That(await TapGuideAsync().ConfigureAwait(false), Is.Not.Empty, "the step is over");
        }

        [Test]
        public async Task A_plan_that_holds_the_mount_does_not_keep_the_panel_from_starting_guiding() {
            _svc.Occupancy = () => HeldBy.Mount(RigOccupancy.Session);
            Assert.That(await TapGuideAsync().ConfigureAwait(false), Is.Not.Empty, "a paused plan gets its guiding back from here");
        }

        [Test]
        public async Task A_panel_start_that_is_refused_is_told_to_the_run_as_not_guiding() {
            _guider.RefuseGuide("RA Calibration Failed: star did not move enough", times: 3);

            await TapGuideAsync().ConfigureAwait(false);

            Assert.That(_toldTheRun, Is.EqualTo(Enumerable.Repeat(false, 1)));
        }

        // #2438 — the cap from the guide darks is still on.
        // A calibration that failed too: the plan and the Guiding step word that reason, and must not lose the question.
        [TestCase("could not find a guide star", "could not find a guide star")]
        [TestCase("RA Calibration Failed: star did not move enough", "the calibration failed: the guide star did not move enough in RA")]
        public async Task A_start_that_fails_with_only_black_in_the_guide_camera_asks_about_the_cap_first(string guidersReason, string plain) {
            var looks = CapIsOn(black: true);
            _guider.RefuseGuide(guidersReason, times: 3);

            var failed = await _svc.StartGuidingAsync(false, new Progress<ApplicationStatus>(), CancellationToken.None).Refusal().ConfigureAwait(false);

            var asks = "Is the cap still on the guide scope? The guide camera sees only black. The guider said: " + plain;
            Assert.That(failed!.Message, Is.EqualTo(asks));
            Assert.That(OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(failed.Message), Is.EqualTo(asks));
            Assert.That(looks(), Is.EqualTo(1));
            Assert.That((await _svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.GuideScopeCap, Is.EqualTo("still_on"));
        }

        [Test]
        public async Task A_start_that_fails_under_a_dark_sky_keeps_the_guiders_reason() {
            CapIsOn(black: false);
            _guider.RefuseGuide("could not find a guide star", times: 3);

            var failed = await _svc.StartGuidingAsync(false, new Progress<ApplicationStatus>(), CancellationToken.None).Refusal().ConfigureAwait(false);

            Assert.That(failed!.Message, Is.EqualTo("could not find a guide star"));
            Assert.That((await _svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.GuideScopeCap, Is.EqualTo("take_off"));
        }

        [Test]
        public async Task Guiding_that_starts_ends_the_reminder_of_the_cap() {
            var looks = CapIsOn(black: true);
            await _svc.StartGuidingAsync(false, new Progress<ApplicationStatus>(), CancellationToken.None).ConfigureAwait(false);
            Assert.That((await _svc.GetAsync(CancellationToken.None).ConfigureAwait(false))!.Runtime.GuideScopeCap, Is.Null);
            Assert.That(looks(), Is.Zero, "a start that works takes no frame");
        }

        private Func<int> CapIsOn(bool black) {
            var looks = 0;
            _svc.Cap = new GuideScopeCap(null);
            _svc.Cap.PutOn(FakeGuideDarksRig.SmallCamera.Pair());
            _svc.SeesOnlyBlack = _ => {
                looks++;
                return Task.FromResult(black);
            };
            return () => looks;
        }

        [Test]
        public async Task The_guider_is_starting_until_its_calibration_and_settle_have_ended() {
            Assert.That(_svc.IsStartingGuiding, Is.False);
            _guider.Server.OnRpc("get_calibration_data", _ => new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" });
            _svc.MountPierSide = () => "East"; // so the start calibrates
            _guider.HoldCalibration = true;
            await _svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(_svc.IsStartingGuiding, Is.True, "from the tap on, not only once the guider calibrates");
            await Until(() => _guider.State == FakeNightGuider.Calibrating, "the calibration").ConfigureAwait(false);
            Assert.That(_svc.IsStartingGuiding, Is.True);

            _guider.CompleteCalibration();

            await Until(() => !_toldTheRun.IsEmpty, "the start to end").ConfigureAwait(false);
            Assert.That(_svc.IsStartingGuiding, Is.False);
        }

        // #2067 — a person's Stop Mount. The calibration's pulses move the mount, so it ends, whoever asked for it; guiding that runs goes on.
        [Test]
        public async Task Stop_Mount_ends_a_calibration_and_the_starts_behind_it_and_leaves_guiding_that_runs() {
            using var asked = new ManualResetEventSlim();
            using var answer = new ManualResetEventSlim(true);
            _guider.Server.OnRpc("get_calibration_data", _ => {
                asked.Set();
                answer.Wait(TimeSpan.FromSeconds(15));
                return new JsonObject { ["calibrated"] = true, ["pierSide"] = "West" };
            });
            _svc.MountPierSide = () => "East"; // so the start calibrates
            _guider.HoldCalibration = true;
            await _svc.StartGuidingAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => _guider.State == FakeNightGuider.Calibrating, "the calibration").ConfigureAwait(false);
            asked.Reset();
            answer.Reset();
            var second = _svc.StartGuidingAsync(false, new Progress<ApplicationStatus>(), CancellationToken.None).Refusal();
            Assert.That(asked.Wait(TimeSpan.FromSeconds(15)), Is.True, "the second start never asked for the calibration");

            _svc.EndStartAfterMountStop(); // while the second start still waits for that answer
            await Task.Delay(200).ConfigureAwait(false);
            answer.Set();

            Assert.That(await second.WaitAsync(TimeSpan.FromSeconds(15)).ConfigureAwait(false), Is.InstanceOf<GuidingNotStartedException>().With.Property(nameof(GuidingNotStartedException.EndedForGood)).True, "nobody asks a second time");
            await Until(() => !_svc.IsStartingGuiding && _guider.State == FakeNightGuider.Stopped, "the guider to stop").ConfigureAwait(false);
            Assert.That(_guider.Commands.Count(c => c.StartsWith("guide", StringComparison.Ordinal)), Is.EqualTo(1));

            _guider.HoldCalibration = false;
            Assert.That(await _svc.StartGuidingAsync(false, new Progress<ApplicationStatus>(), CancellationToken.None).Guides().ConfigureAwait(false), Is.True, "a later start works");
            _guider.ClearCommands();
            _svc.EndStartAfterMountStop();
            await Task.Delay(500).ConfigureAwait(false);
            Assert.That((_guider.IsGuiding, _guider.Commands.Count), Is.EqualTo((true, 0)));
        }
    }
}
