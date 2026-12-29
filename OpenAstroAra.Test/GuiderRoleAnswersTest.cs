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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Guider;
using System;
using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>What the guider role answers when the guider did not do what it was asked (#1545): never that it did, and with
    /// the guider's own reason. The guider service the daemon runs, against the bench <see cref="FakeGuider"/>.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — loopback sockets: not part of the quick unit run
    [Category("bench")]
    public class GuiderRoleAnswersTest {
        private FakeGuider? _guider;
        private GuiderService? _service;
        private FakeGuider Fake => _guider!;
        private GuiderService Svc => _service!;

        private async Task ConnectAsync(string? state, bool greets = true) {
            _guider = FakeGuider.Start();
            Fake.SetOnConnectEvents(greets ? [PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState(state ?? "Guiding")] : []);
            Fake.OnRpc("get_app_state", state is null ? null : JsonValue.Create(state));
            Fake.OnRpc("get_connected", JsonValue.Create(true));
            _service = new GuiderService(new HeadlessProfileService(),
                new GuiderRecoveryCoordinator(Mock.Of<IGuiderProcessSupervisor>(), Mock.Of<INotificationService>(), Mock.Of<IDiagnosticsService>(),
                    NullLogger<GuiderRecoveryCoordinator>.Instance),
                NullLogger<GuiderService>.Instance, Mock.Of<IGuiderProcessSupervisor>());
            await Svc.ConnectAsync(new GuiderConnectRequestDto("127.0.0.1", Fake.Port), idempotencyKey: null, CancellationToken.None).ConfigureAwait(false);
            Assert.That(await Until(() => Svc.GetReading().Connected).ConfigureAwait(false), Is.True);
        }

        [TearDown]
        public async Task DisconnectAsync() {
            _service?.Dispose();
            if (_guider is not null) {
                await _guider.DisposeAsync().ConfigureAwait(false);
            }
            (_service, _guider) = (null, null);
        }

        private static async Task<bool> Until(Func<bool> condition) {
            var clock = Stopwatch.StartNew();
            while (!condition() && clock.Elapsed < TimeSpan.FromSeconds(15)) {
                await Task.Delay(20).ConfigureAwait(false);
            }
            return condition();
        }

        private void Refuses(string method, string message) =>
            Fake.OnRawRpc(method, id => "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":1,\"message\":\"" + message + "\"},\"id\":" + id + "}");

        private static NUnit.Framework.Constraints.EqualStringConstraint RefusedWith(EquipmentRefusalCause cause, string message) =>
            Throws.InstanceOf<EquipmentRefusedException>().With.Property(nameof(EquipmentRefusedException.Cause)).EqualTo(cause).And.Message.EqualTo(message);

        private static NUnit.Framework.Constraints.EqualStringConstraint FailedWith(string message) =>
            Throws.TypeOf<SequenceEntityFailedException>().With.Message.EqualTo(message);

        [Test]
        public async Task A_stop_the_guider_refuses_is_not_a_guider_with_nothing_to_stop() {
            await ConnectAsync("Guiding").ConfigureAwait(false);
            Refuses("stop_capture", "the camera is busy");

            await Assert.ThatAsync(() => Svc.StopGuidingAsync(CancellationToken.None), FailedWith("the guider did not stop: the camera is busy")).ConfigureAwait(false);
        }

        [Test]
        public async Task A_guider_that_does_not_say_its_state_is_not_taken_as_one_that_does_not_guide() {
            await ConnectAsync(null).ConfigureAwait(false);

            await Assert.ThatAsync(() => Svc.StopGuidingAsync(CancellationToken.None),
                RefusedWith(EquipmentRefusalCause.NotKnown, "the guider did not say whether it is guiding")).ConfigureAwait(false);
            await Assert.ThatAsync(() => Svc.DitherAsync(CancellationToken.None),
                RefusedWith(EquipmentRefusalCause.NotKnown, "the guider did not say whether it is guiding")).ConfigureAwait(false);
        }

        [Test]
        public async Task A_guider_that_has_said_nothing_yet_has_no_known_guiding_state() {
            await ConnectAsync(null, greets: false).ConfigureAwait(false);

            Assert.That(Svc.GetStatus(), Is.EqualTo(new GuiderStatus(true, Guiding: null)));
        }

        [TestCase("Stopped", EquipmentRefusalCause.NotGuiding, "the guider is not guiding")]
        [TestCase("Calibrating", EquipmentRefusalCause.Busy, "the guider is calibrating")]
        [TestCase("Paused", EquipmentRefusalCause.Busy, "the guider is paused")]
        public async Task A_dither_that_was_not_sent_says_why(string state, EquipmentRefusalCause cause, string says) {
            await ConnectAsync(state).ConfigureAwait(false);

            await Assert.ThatAsync(() => Svc.DitherAsync(CancellationToken.None), RefusedWith(cause, says)).ConfigureAwait(false);

            Assert.That(Fake.ReceivedMethods, Has.No.Member("dither"));
        }

        [Test]
        public async Task A_link_that_drops_while_the_guider_settles_is_not_a_settled_dither() {
            await ConnectAsync("Guiding").ConfigureAwait(false);
            Fake.OnRpc("dither", JsonValue.Create(0));

            var dither = Svc.DitherAsync(CancellationToken.None);
            Assert.That(await Until(() => Fake.ReceivedMethods.Contains("dither")).ConfigureAwait(false), Is.True);
            await Task.Delay(200).ConfigureAwait(false); // the answer arrives, and the wait for the settle begins
            Fake.DropConnections();

            Assert.That((await dither.WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(false)).SettleError,
                Is.EqualTo("the connection to the guider was lost before it settled"));
        }

        [Test]
        public async Task A_guide_star_the_guider_did_not_pick_is_not_a_picked_one() {
            await ConnectAsync("Looping").ConfigureAwait(false);
            Refuses("find_star", "no star in the frame");

            await Assert.ThatAsync(() => Svc.AutoSelectGuideStarAsync(CancellationToken.None), FailedWith("the guider did not pick a guide star: no star in the frame")).ConfigureAwait(false);
        }

        [Test]
        public async Task A_learned_Dec_direction_the_guider_does_not_take_has_its_reason() {
            await ConnectAsync("Stopped").ConfigureAwait(false);
            Refuses("set_mount_options", "no such option");

            await Assert.ThatAsync(() => Svc.SetFlipReversesDecAsync(true, CancellationToken.None),
                Throws.TypeOf<SequenceEntityFailedException>().With.Message.Contains("no such option")).ConfigureAwait(false);
        }

        /// <summary>The service reads the link a moment before the guider client uses it: a drop in between ends here.</summary>
        [Test]
        public async Task A_guider_client_without_a_link_never_says_that_a_command_was_done() {
            using var client = new PHD2Guider(new HeadlessProfileService());
            var noProgress = new Progress<ApplicationStatus>();

            Assert.That(await client.Dither(noProgress, CancellationToken.None).ConfigureAwait(false), Is.False);
            Assert.That(client.LastDitherFailure, Is.EqualTo(GuiderDitherFailure.NotConnected));
            Assert.That(await client.ClearCalibration(CancellationToken.None).ConfigureAwait(false), Is.False);
            Assert.That(await client.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false),
                Is.EqualTo(new GuiderStop(GuiderStopOutcome.NotConnected, "the guider is not connected")));
            Assert.That(await client.PickGuideStarAsync().ConfigureAwait(false), Is.EqualTo("the guider is not connected"));
            Assert.That(await client.StartGuiding(false, noProgress, CancellationToken.None).ConfigureAwait(false), Is.False);
            Assert.That(client.LastStartError, Is.EqualTo("the guider is not connected"));
        }
    }
}
