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
using OpenAstroAra.TestHarness.Polling;
using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2355 — a mount held past the meridian whose driver works the pier side out from the hour angle: the guider stores a
    /// calibration under the wrong side. Ara still knows that after a restart of its server.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback sockets against the fake guider, and a profile file
    public class GuiderCalibrationSideRestartTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private string _dir = null!;
        private FakeNightGuider _guider = null!;
        private FileProfileStore _store = null!;
        private GuiderService _svc = null!;
        private (string Mount, string Driver) _side;

        [SetUp]
        public async Task ConnectAsync() {
            _dir = Directory.CreateTempSubdirectory("ara-2355-").FullName;
            _guider = new FakeNightGuider();
            await StartTheServerAsync().ConfigureAwait(false);
            // A flip taught Ara the Dec direction, so a calibration from the other side alone is no reason to calibrate.
            _store.PutGuiderAdvancedSettings(_store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = true });
        }

        [TearDown]
        public async Task DisconnectAsync() {
            _svc.Dispose();
            await _guider.DisposeAsync().ConfigureAwait(false);
            Directory.Delete(_dir, recursive: true);
        }

        private async Task StartTheServerAsync() {
            _store = new FileProfileStore(_dir);
            _svc = new GuiderService(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>(), profileStore: _store) {
                MountPierSide = () => _side.Mount,
                DriverPierSide = () => _side.Driver,
            };
            await _svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", _guider.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            await UntilAsync(() => _svc.GetReading().Connected, "the guider to connect").ConfigureAwait(false);
        }

        private async Task RestartTheServerAsync() {
            _svc.Dispose();
            await StartTheServerAsync().ConfigureAwait(false);
        }

        private static Task UntilAsync(Func<bool> condition, string what) =>
            Poll.UntilAsync(condition, TimeSpan.FromSeconds(15), what);

        // The guide command that a plain start sends now.
        private async Task<string> StartAsync() {
            _guider.ClearCommands();
            Assert.That(await _svc.StartGuidingAsync(false, NoProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.True);
            var sent = _guider.Commands.Single(c => c.StartsWith("guide ", StringComparison.Ordinal));
            await _svc.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);
            return sent;
        }

        private async Task TheGuiderCalibratesByItselfAsync() {
            await _guider.Server.BroadcastAsync(PhdEvents.CalibrationComplete()).ConfigureAwait(false);
            await UntilAsync(() => _svc.CalibrationTonight() is not null, "Ara to see the calibration complete").ConfigureAwait(false);
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_calibration_made_under_the_wrong_side_is_not_used_again_after_a_restart_and_the_flip(bool byTheGuiderItself) {
            _side = ("West", "East"); // held past the meridian
            if (byTheGuiderItself) {
                await TheGuiderCalibratesByItselfAsync().ConfigureAwait(false);
                await _guider.Server.BroadcastAsync(PhdEvents.GuideStep(0.1, 0.1)).ConfigureAwait(false);
                await UntilAsync(() => _store.GetCalibrationState().GuiderCalibration is not null, "the calibration to be kept in the profile").ConfigureAwait(false);
            } else {
                Assert.That(await StartAsync().ConfigureAwait(false), Is.EqualTo(FakeNightGuider.Guide(recalibrate: true)));
            }

            await RestartTheServerAsync().ConfigureAwait(false);
            _side = ("East", "East"); // flipped

            Assert.That(await StartAsync().ConfigureAwait(false), Is.EqualTo(FakeNightGuider.Guide(recalibrate: true)));
            await RestartTheServerAsync().ConfigureAwait(false);
            Assert.That(await StartAsync().ConfigureAwait(false), Is.EqualTo(FakeNightGuider.Guide(recalibrate: false)), "the new one is under the right side");
        }

        [Test]
        public async Task A_calibration_whose_start_failed_after_it_is_known_to_be_under_the_wrong_side_after_a_restart() {
            _side = ("West", "East");
            await TheGuiderCalibratesByItselfAsync().ConfigureAwait(false);
            _guider.RefuseGuide("the guide star was lost");
            Assert.That(await _svc.StartGuidingAsync(false, NoProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.False);

            await RestartTheServerAsync().ConfigureAwait(false);
            _side = ("East", "East");

            Assert.That(await StartAsync().ConfigureAwait(false), Is.EqualTo(FakeNightGuider.Guide(recalibrate: true)));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_restart_with_no_held_flip_costs_no_extra_calibration(bool keptByAnOlderServer) {
            _side = ("West", "West");
            Assert.That(await _svc.StartGuidingAsync(true, NoProgress, CancellationToken.None).Guides().ConfigureAwait(false), Is.True);
            await _svc.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);
            await UntilAsync(() => _store.GetCalibrationState().GuiderCalibration is not null, "the calibration to be kept in the profile").ConfigureAwait(false);
            if (keptByAnOlderServer) {
                var state = _store.GetCalibrationState();
                _store.PutCalibrationState(state with { GuiderCalibration = state.GuiderCalibration! with { UnderWrongPierSide = null } });
            }

            await RestartTheServerAsync().ConfigureAwait(false);
            Assert.That(await StartAsync().ConfigureAwait(false), Is.EqualTo(FakeNightGuider.Guide(recalibrate: false)));
            _side = ("East", "East"); // an ordinary flip
            Assert.That(await StartAsync().ConfigureAwait(false), Is.EqualTo(FakeNightGuider.Guide(recalibrate: false)));
        }
    }
}