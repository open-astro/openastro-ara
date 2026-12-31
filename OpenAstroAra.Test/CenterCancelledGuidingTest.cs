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
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using Coordinates = OpenAstroAra.Astrometry.Coordinates;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2449 — a person's Center is cancelled, or the mount is stopped, while guiding starts again after it. The real guider
    /// client goes on with a start that is cancelled, so the job has to stop the guider itself. Against a fake guider program.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback sockets against the fake guider
    public class CenterCancelledGuidingTest {

        private const string Stop = "stop_capture";

        private FakeNightGuider _guider = null!;
        private GuiderService _svc = null!;

        [SetUp]
        public async Task GuideAsync() {
            _guider = new FakeNightGuider();
            _svc = new GuiderService(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await _svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _guider.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await Until(() => _svc.GetReading().Connected, "the guider to connect").ConfigureAwait(false);
            await _svc.StartGuidingAsync(forceCalibration: false, new Progress<Core.Model.ApplicationStatus>(), CancellationToken.None).ConfigureAwait(false);
            _guider.Settled();
            Assert.That(_guider.IsGuiding, Is.True, "precondition: the rig guides");
            _guider.ClearCommands();
        }

        [TearDown]
        public async Task DisconnectAsync() {
            _svc.Dispose();
            await _guider.DisposeAsync().ConfigureAwait(false);
        }

        private static Task Until(Func<bool> condition, string what) =>
            Poll.UntilAsync(() => Task.FromResult(condition()), TimeSpan.FromSeconds(20), what, TimeSpan.FromMilliseconds(20));

        /// <summary>Holds the next start of guiding where <paramref name="moment"/> says; true once it is there.</summary>
        private Func<bool> Hold(string moment) {
            switch (moment) {
                case "settle":
                    _guider.HoldSettle = true;
                    return () => _guider.SettleOwed;
                case "calibration": // the guider's own is from the other side of the pier
                    _guider.Server.OnRpc("get_calibration_data", _ => new JsonObject { ["calibrated"] = true, ["xAngle"] = -83.9, ["yAngle"] = 9.5, ["pierSide"] = "West" });
                    _svc.MountPierSide = () => "East";
                    _guider.HoldCalibration = true;
                    return () => _guider.State == FakeNightGuider.Calibrating;
                default: // it took the request and still looks for a star
                    var asked = false;
                    _guider.Server.OnRpc("guide", _ => {
                        asked = true;
                        return JsonValue.Create(0);
                    });
                    return () => asked;
            }
        }

        [TestCase("settle", false)]
        [TestCase("settle", true)]
        [TestCase("calibration", false)]
        [TestCase("calibration", true)]
        [TestCase("star", false)]
        [TestCase("star", true)]
        public async Task A_center_that_is_ended_while_guiding_starts_again_leaves_the_guider_stopped(string moment, bool mountStops) {
            var isThere = Hold(moment);
            var stops = 0L;
            var mount = new Mock<IMountMotionControl>();
            mount.SetupGet(m => m.AbortEpoch).Returns(() => Interlocked.Read(ref stops));
            mount.Setup(m => m.AbortReasonsSince(It.IsAny<long>())).Returns([MountStopReasons.UserRequest]);
            var centering = new Mock<ICenteringService>();
            centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                It.IsAny<IProgress<Core.Model.ApplicationStatus>?>(), It.IsAny<CancellationToken>())).ReturnsAsync(new PlateSolveResult());
            var target = new Coordinates(5.5, 20, Astrometry.Epoch.J2000, Coordinates.RAType.Hours);
            var jobs = new InMemoryBatchJobService(null);
            var job = jobs.Enqueue("center", totalSteps: 1, PlateSolveEndpoints.CenterWork(centering.Object, target, 1, _svc, mount.Object)).JobId;
            await Until(isThere, "the start of guiding to be held").ConfigureAwait(false);

            if (mountStops) {
                Interlocked.Increment(ref stops);
            } else {
                jobs.TryCancel(job);
            }
            await Until(() => jobs.GetJob(job)?.State is "complete" or "failed" or "cancelled", "the job to end").ConfigureAwait(false);

            Assert.That(jobs.GetJob(job)!.State, Is.EqualTo(mountStops ? "failed" : "cancelled"));
            await Until(() => _guider.Commands.Count(c => c == Stop) > 1, "the guider to be stopped a second time").ConfigureAwait(false);
            Assert.That(_guider.State, Is.EqualTo(FakeNightGuider.Stopped));
        }
    }
}
