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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Ara remembers a calibration it saw the guider complete, until something replaces it. A meridian flip learns the Dec
    /// direction only from these. Against the real guider client and a fake guider that keeps its state.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback sockets against the fake guider
    public class GuiderMeasuredCalibrationTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private FakeNightGuider _guider = null!;
        private GuiderService _svc = null!;
        private DateTimeOffset _now;

        [SetUp]
        public async Task ConnectAsync() {
            _guider = new FakeNightGuider();
            _now = new DateTimeOffset(2026, 12, 16, 3, 0, 0, TimeSpan.Zero);
            _svc = new GuiderService(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>()) {
                CalibrationNightClock = () => _now,
            };
            await _svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _guider.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await Until(() => _svc.GetReading().Connected).ConfigureAwait(false), Is.True);
        }

        [TearDown]
        public async Task DisconnectAsync() {
            _svc.Dispose();
            await _guider.DisposeAsync().ConfigureAwait(false);
        }

        private static async Task<bool> Until(Func<bool> condition) {
            var clock = Stopwatch.StartNew();
            while (clock.Elapsed < TimeSpan.FromSeconds(15)) {
                if (condition()) {
                    return true;
                }
                await Task.Delay(20).ConfigureAwait(false);
            }
            return condition();
        }

        [TestCase("nothing")]
        [TestCase("cleared")]
        [TestCase("failed")]
        [TestCase("put back")]
        [TestCase("reconnected")]
        public async Task A_measured_calibration_is_remembered_until_something_replaces_it(string what) {
            // The second flip of 2026-12-15: -83.9/9.5 is what a West calibration gave.
            _guider.Server.OnRpc("get_calibration_data", _ => new JsonObject { ["calibrated"] = true, ["xAngle"] = -83.9, ["yAngle"] = 9.5 });
            _svc.MountPierSide = () => "West";
            Assert.That(await _svc.GetMeasuredCalibrationAsync(CancellationToken.None).ConfigureAwait(false), Is.Null, "the guider had one, but Ara did not see it");
            Assert.That(await _svc.StartGuidingAsync(true, NoProgress, CancellationToken.None).Refusal().ConfigureAwait(false), Is.Null);
            var measured = await _svc.GetMeasuredCalibrationAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(measured?.Data.XAngleDeg, Is.EqualTo(-83.9));
            Assert.That(measured!.MountSide, Is.EqualTo("West"));
            await _svc.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);

            switch (what) {
                case "cleared":
                    await _svc.ClearCalibration(CancellationToken.None).ConfigureAwait(false);
                    break;
                case "failed":
                    await _guider.Server.BroadcastAsync(PhdEvents.CalibrationFailed("DEC Calibration Failed: star did not move enough")).ConfigureAwait(false);
                    Assert.That(await Until(() => _svc.ConnectedGuiderOrNull()!.CalibrationRun.State == "failed").ConfigureAwait(false), Is.True);
                    break;
                case "put back":
                    _guider.RefuseGuide("no star"); // the new calibration does not start, so the saved one comes back
                    Assert.That(await _svc.RecalibrateAndGuideAsync(NoProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.True);
                    break;
                case "reconnected":
                    await _svc.DisconnectAsync(idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                    await _svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _guider.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
                    Assert.That(await Until(() => _svc.GetReading().Connected).ConfigureAwait(false), Is.True);
                    break;
                default:
                    Assert.That(await _svc.StartGuidingAsync(false, NoProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.True);
                    break;
            }

            var now = await _svc.GetMeasuredCalibrationAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(now, what == "nothing" ? Is.SameAs(measured) : Is.Null);
        }
    }
}
