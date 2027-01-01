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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1362 — every device's Alpaca UniqueID is re-read on connect and before a sequence starts; a
    /// first sighting is recorded quietly, a changed id posts the gear-change notice and clears the calibrations
    /// measured through the old device.</summary>
    [TestFixture]
    public class EquipmentIdentityReconcilerTest {

        private static readonly DateTimeOffset Now = new(2026, 10, 18, 2, 0, 0, TimeSpan.Zero);

        private static DeviceIdentityDto Stored(string id, string name = "Old") => new(id, name, Now.AddDays(-1));

        // ---- pure decision ----

        [Test]
        public void Decide_records_a_first_sighting_and_ignores_a_blank_live_id() {
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, null, new("ZWO EAF", "EAF_1")), Is.EqualTo(EquipmentIdentityOutcome.FirstSeen));
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored(""), new("ZWO EAF", "EAF_1")), Is.EqualTo(EquipmentIdentityOutcome.FirstSeen));
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("EAF_1"), new("ZWO EAF", "")), Is.EqualTo(EquipmentIdentityOutcome.Unchanged));
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, null, null), Is.EqualTo(EquipmentIdentityOutcome.Unchanged));
        }

        [Test]
        public void Decide_compares_ids_ordinally_after_trimming() {
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("EAF_1", "ZWO EAF"), new("ZWO EAF", " EAF_1 ")), Is.EqualTo(EquipmentIdentityOutcome.Unchanged));
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("EAF_1"), new("ZWO EAF", "eaf_1")), Is.EqualTo(EquipmentIdentityOutcome.Changed));
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("EAF_1"), new("Pegasus FocusCube", "PEG_FC3_77")), Is.EqualTo(EquipmentIdentityOutcome.Changed));
        }

        [Test]
        public void Decide_reads_a_new_device_name_under_the_same_id_as_a_swap() {
            // #1589 field report: a different camera in the same slot answered with the slot's UniqueID; no
            // warning, and the profile kept the old name.
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("CAM_0", "ZWO ASI2600MC Pro"), new("ZWO ASI294MC Pro", "CAM_0")),
                Is.EqualTo(EquipmentIdentityOutcome.Changed));
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("CAM_0", "ZWO ASI2600MC Pro"), new(" zwo asi2600mc pro ", "CAM_0")),
                Is.EqualTo(EquipmentIdentityOutcome.Unchanged), "case and spaces are not a new device");
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("CAM_0", ""), new("ZWO ASI294MC Pro", "CAM_0")),
                Is.EqualTo(EquipmentIdentityOutcome.Unchanged), "no stored name: nothing to compare");
            Assert.That(EquipmentIdentityReconcile.Decide(GearSlot.Camera, Stored("CAM_0", "ZWO ASI2600MC Pro"), new("", "CAM_0")),
                Is.EqualTo(EquipmentIdentityOutcome.Unchanged), "no live name: nothing to compare");
        }

        [Test]
        public void Slots_cover_every_alpaca_device_type_and_skip_the_guider() {
            foreach (var type in Enum.GetValues<DeviceType>()) {
                var slot = EquipmentIdentityReconcile.SlotOf(type);
                if (type == DeviceType.Guider) {
                    Assert.That(slot, Is.Null, "the guider is a daemon, not an Alpaca device");
                } else {
                    Assert.That(slot, Is.Not.Null, type.ToString());
                }
            }
            Assert.That(EquipmentIdentityReconcile.SlotOf(DeviceType.FlatDevice), Is.EqualTo(GearSlot.CoverCalibrator));
            Assert.That(EquipmentIdentityReconcile.Key(GearSlot.FilterWheel), Is.EqualTo("filterwheel"));
            Assert.That(EquipmentIdentityReconcile.Key(GearSlot.GuideCamera), Is.EqualTo("guidecamera"));
            Assert.That(EquipmentIdentityReconcile.DeviceKey(DeviceType.FlatDevice, 2), Is.EqualTo("covercalibrator/2"));
        }

        // ---- the service ----

        private sealed class Rig : IDisposable {
            public InMemoryProfileStore Store = new();
            public Mock<IAlpacaManagementClient> Alpaca = new();
            public Mock<INotificationService> Notifications = new();
            public Mock<IGuiderLiveService> GuiderLive = new();
            public EquipmentEventPublisher Publisher = new(Mock.Of<IWsBroadcaster>());
            public Dictionary<DeviceType, DiscoveredDeviceDto?> Retained = new();
            public List<NotificationDto> Posted = new();
            public int GuiderPushes;
            public Func<Task<string?>> GuiderAnswer = () => Task.FromResult<string?>(null);
            public int GuideCameraRuns;
            public EquipmentIdentityReconciler Svc = null!;

            public static Rig Start(bool withGuider = true) {
                var rig = new Rig();
                rig.Notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                    .Callback<NotificationDto, CancellationToken>((n, _) => { lock (rig.Posted) { rig.Posted.Add(n); } })
                    .Returns(Task.CompletedTask);
                rig.GuiderLive.Setup(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>())).Returns(Task.CompletedTask);
                rig.Svc = new EquipmentIdentityReconciler(rig.Store, rig.Alpaca.Object,
                    type => rig.Retained.TryGetValue(type, out var d) ? d : null,
                    rig.Notifications.Object, withGuider ? () => rig.GuiderLive.Object : null,
                    ct => { Interlocked.Increment(ref rig.GuideCameraRuns); return Task.CompletedTask; },
                    rig.Publisher, clock: () => Now,
                    pushGuiderTuning: _ => { Interlocked.Increment(ref rig.GuiderPushes); return rig.GuiderAnswer(); });
                return rig;
            }

            public void Offer(string host, int port, Dictionary<string, AlpacaConfiguredDevice> devices) =>
                Alpaca.Setup(a => a.GetConfiguredDevicesAsync(host, port, It.IsAny<CancellationToken>())).ReturnsAsync(devices);

            public DiscoveredDeviceDto Hold(DeviceType type, int number, string host = "192.0.2.10", int port = 11111) {
                var d = new DiscoveredDeviceDto("stale-at-boot", "remembered", type, "openastro", host, port, number, false);
                Retained[type] = d;
                return d;
            }

            public async Task ConnectAsync(DeviceType type) {
                var before = Svc.Starts;
                Publisher.StateChanged(type, "x", "x", EquipmentConnectionState.Connected);
                Assert.That(Svc.Starts, Is.EqualTo(before + 1));
                await Svc.LastReconcile.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
            }

            public DeviceIdentityDto? Identity(GearSlot slot) =>
                Store.GetEquipmentIdentity().Devices.TryGetValue(EquipmentIdentityReconcile.Key(slot), out var d) ? d : null;

            public void Dispose() => Svc.Dispose();
        }

        private static readonly DeviceType[] FocuserOnly = { DeviceType.Focuser };
        private static readonly string[] ReconcileThenStart = { "reconcile", "start" };

        private static FocusCalibrationDto Focus() => new([], Now, null, null, CurveHalfWidthSteps: 21);
        private static TrackingCalibrationDto Tracking() => new(120, Now, null, 1.2, null, null, "measured", []);

        [Test]
        public async Task A_first_connect_records_the_identity_quietly() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Focuser, 0);
            rig.Offer("192.0.2.10", 11111, new() { ["focuser/0"] = new("ZWO EAF", "EAF_1") });
            rig.Store.PutFocusCalibration(Focus());
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);
            var id = rig.Identity(GearSlot.Focuser);
            Assert.That(id, Is.Not.Null);
            Assert.That(id!.UniqueId, Is.EqualTo("EAF_1"));
            Assert.That(id.Name, Is.EqualTo("ZWO EAF"));
            Assert.That(id.SeenUtc, Is.EqualTo(Now));
            Assert.That(rig.Posted, Is.Empty, "a first sighting is not a change");
            Assert.That(rig.Store.GetFocusCalibration(), Is.Not.Null, "nothing is invalidated on a first sighting");
        }

        [Test]
        public async Task The_same_device_again_changes_nothing() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Focuser, 0);
            rig.Offer("192.0.2.10", 11111, new() { ["focuser/0"] = new("ZWO EAF", "EAF_1") });
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);
            var first = rig.Identity(GearSlot.Focuser);
            var writes = 0;
            rig.Store.Changed += (_, _) => writes++;
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);
            Assert.That(rig.Identity(GearSlot.Focuser), Is.SameAs(first));
            Assert.That(writes, Is.Zero, "no profile write on an unchanged identity");
            Assert.That(rig.Posted, Is.Empty);
        }

        [Test]
        public async Task A_swapped_focuser_clears_the_focus_calibration_and_tells_the_user() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Focuser, 0);
            rig.Offer("192.0.2.10", 11111, new() { ["focuser/0"] = new("ZWO EAF", "EAF_1") });
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);
            rig.Store.PutFocusCalibration(Focus());
            rig.Store.PutTrackingCalibration(Tracking());

            rig.Offer("192.0.2.10", 11111, new() { ["focuser/0"] = new("Pegasus FocusCube3", "PEG_FC3_77") });
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);

            Assert.That(rig.Identity(GearSlot.Focuser)!.UniqueId, Is.EqualTo("PEG_FC3_77"));
            Assert.That(rig.Store.GetFocusCalibration(), Is.Null, "measured through the old focuser");
            Assert.That(rig.Store.GetTrackingCalibration(), Is.Not.Null, "the mount did not change");
            Assert.That(rig.Posted, Has.Count.EqualTo(1));
            var n = rig.Posted[0];
            Assert.That(n.Title, Is.EqualTo("Focuser changed: ZWO EAF → Pegasus FocusCube3"));
            Assert.That(n.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(n.Category, Is.EqualTo(NotificationCategory.Equipment));
            Assert.That(n.Message, Does.Contain("Smart Focus calibration"));
            Assert.That(n.RelatedEntityId, Is.EqualTo("focuser"));
            rig.GuiderLive.Verify(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task A_swapped_camera_clears_focus_tracking_and_sky_model() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Camera, 0);
            rig.Offer("192.0.2.10", 11111, new() { ["camera/0"] = new("ZWO ASI533MC Pro", "ZWO_SN_1") });
            await rig.ConnectAsync(DeviceType.Camera).ConfigureAwait(false);
            rig.Store.PutFocusCalibration(Focus());
            rig.Store.PutTrackingCalibration(Tracking());
            rig.Store.PutSkyModelCalibration(new SkyModelCalibrationDto(Now, 1, []));

            rig.Offer("192.0.2.10", 11111, new() { ["camera/0"] = new("ZWO ASI2600MM Pro", "ZWO_SN_2") });
            await rig.ConnectAsync(DeviceType.Camera).ConfigureAwait(false);

            Assert.That(rig.Store.GetFocusCalibration(), Is.Null);
            Assert.That(rig.Store.GetTrackingCalibration(), Is.Null);
            Assert.That(rig.Store.GetSkyModelCalibration(), Is.Null);
            Assert.That(rig.Posted.Single().Title, Is.EqualTo("Camera changed: ZWO ASI533MC Pro → ZWO ASI2600MM Pro"));
            Assert.That(rig.Posted.Single().Message, Does.Contain("Settings → Optics"));
        }

        [Test]
        public async Task A_swapped_mount_clears_tracking_and_the_guider_calibration() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Telescope, 0);
            rig.Offer("192.0.2.10", 11111, new() { ["telescope/0"] = new("EQMOD", "EQMOD_1") });
            await rig.ConnectAsync(DeviceType.Telescope).ConfigureAwait(false);
            rig.Store.PutTrackingCalibration(Tracking());
            rig.Store.PutFocusCalibration(Focus());
            rig.Store.PutGuiderAdvancedSettings(rig.Store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = true });

            rig.Offer("192.0.2.10", 11111, new() { ["telescope/0"] = new("OnStep", "ONSTEP_9") });
            await rig.ConnectAsync(DeviceType.Telescope).ConfigureAwait(false);

            Assert.That(rig.Store.GetTrackingCalibration(), Is.Null);
            Assert.That(rig.Store.GetGuiderAdvancedSettings().CalFlipRequiresDecFlip, Is.Null, "it was the old mount's answer (#1589)");
            Assert.That(rig.Store.GetFocusCalibration(), Is.Not.Null);
            rig.GuiderLive.Verify(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(rig.Posted.Single().Title, Is.EqualTo("Mount changed: EQMOD → OnStep"));
        }

        [Test]
        public async Task A_new_mount_drops_the_guiding_steps_calibration_and_assistant_run() {
            using var rig = Rig.Start();
            rig.Store.PutCalibrationState(rig.Store.GetCalibrationState() with {
                GuiderCalibration = new GuidingTuneRecordDto(Now, "rig"), GuidingAssistant = new GuidingTuneRecordDto(Now, "rig") });
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("EQMOD", "EQMOD_1"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(rig.Store.GetCalibrationState().GuidingAssistant, Is.Not.Null, "a first sighting keeps them");

            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("OnStep", "ONSTEP_9"), CancellationToken.None).ConfigureAwait(false);

            Assert.That(rig.Store.GetCalibrationState().GuiderCalibration, Is.Null);
            Assert.That(rig.Store.GetCalibrationState().GuidingAssistant, Is.Null, "the assistant measured the old mount");
        }

        /// <summary>#2518 — the CGX's values, on a rig whose mount is then changed to an AM5.</summary>
        private static async Task ChangeTheMountAsync(Rig rig, string mode, string? setBy) {
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("Celestron CGX", "CGX_1"), CancellationToken.None).ConfigureAwait(false);
            rig.Store.PutPhd2Settings(rig.Store.GetPhd2Settings() with { DecGuideMode = mode, DecGuideModeSetBy = setBy });
            rig.Store.PutGuiderAdvancedSettings(rig.Store.GetGuiderAdvancedSettings() with {
                BacklashEnabled = true, BacklashPulseMs = 420, BacklashFloorMs = 20, BacklashCeilingMs = 800, DitherRaOnly = true, DitherRaOnlySetBy = setBy,
            });
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("ZWO AM5", "AM5_1"), CancellationToken.None).ConfigureAwait(false);
        }

        [TestCase("north", SettingSetBy.Ara)]
        [TestCase("north", null)] // from before Ara kept who set it
        [TestCase("north", SettingSetBy.Person)]
        [TestCase("off", SettingSetBy.Person)]
        public async Task Another_mount_resets_the_Dec_mode_the_backlash_values_and_RA_only_dither_whoever_set_them(string mode, string? setBy) {
            using var rig = Rig.Start();
            await ChangeTheMountAsync(rig, mode, setBy).ConfigureAwait(false);

            Assert.That(rig.Store.GetPhd2Settings().DecGuideMode, Is.EqualTo("auto"));
            var a = rig.Store.GetGuiderAdvancedSettings();
            Assert.That((a.BacklashEnabled, a.BacklashPulseMs, a.BacklashFloorMs, a.BacklashCeilingMs), Is.EqualTo(((bool?)false, (int?)null, (int?)null, (int?)null)));
            Assert.That(a.DitherRaOnly, Is.False);
            Assert.That(rig.GuiderPushes, Is.EqualTo(1), "a connected guider gets them too");
            Assert.That(rig.Posted.Single().Message, Does.Contain($"Dec guide mode went from {mode} to auto").And.Contain("backlash compensation is off (its pulse was 420 ms)").And.Contain("both axes"));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task The_mount_notice_says_when_the_guider_does_not_have_the_reset_settings(bool throws) {
            using var rig = Rig.Start();
            rig.GuiderAnswer = throws ? () => Task.FromException<string?>(new TimeoutException()) : () => Task.FromResult<string?>(GuiderService.DecTuningOnConnect);
            await ChangeTheMountAsync(rig, "north", SettingSetBy.Ara).ConfigureAwait(false);
            Assert.That(rig.Posted.Single().Message, Does.EndWith(throws ? GuiderService.DecTuningNotTaken : GuiderService.DecTuningOnConnect));
        }

        [Test]
        public async Task A_guider_that_does_not_answer_holds_a_mount_change_only_for_a_short_time() {
            using var rig = Rig.Start();
            rig.Svc.GuiderPushTimeout = TimeSpan.FromMilliseconds(50);
            var answer = new TaskCompletionSource<string?>();
            rig.GuiderAnswer = () => answer.Task;
            await ChangeTheMountAsync(rig, "north", SettingSetBy.Ara).WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(false);
            Assert.That(rig.Posted.Single().Message, Does.EndWith(GuiderService.DecTuningNotTaken));
        }

        [Test]
        public async Task Another_mount_turns_off_a_backlash_compensation_that_only_the_guider_holds() {
            using var rig = Rig.Start();
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("Celestron CGX", "CGX_1"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(rig.Store.GetGuiderAdvancedSettings().BacklashEnabled, Is.Null, "precondition: left to the guider");
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("ZWO AM5", "AM5_1"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(rig.Store.GetGuiderAdvancedSettings().BacklashEnabled, Is.False);
            Assert.That(rig.GuiderPushes, Is.EqualTo(1));
        }

        [TestCase("auto", false)]
        [TestCase("auto", null)] // the guider's own, which was the old mount's
        public async Task Another_mount_writes_the_dither_out_and_sends_it_also_when_the_rest_was_right(string mode, bool? raOnly) {
            using var rig = Rig.Start();
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("Celestron CGX", "CGX_1"), CancellationToken.None).ConfigureAwait(false);
            rig.Store.PutPhd2Settings(rig.Store.GetPhd2Settings() with { DecGuideMode = mode });
            rig.Store.PutGuiderAdvancedSettings(rig.Store.GetGuiderAdvancedSettings() with { BacklashEnabled = false, DitherRaOnly = raOnly });
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("ZWO AM5", "AM5_1"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(rig.Store.GetGuiderAdvancedSettings().DitherRaOnly, Is.False);
            Assert.That(rig.GuiderPushes, Is.EqualTo(raOnly is null ? 1 : 0));
        }

        [Test]
        public async Task A_swapped_guide_camera_invalidates_darks_and_the_guider_calibration() {
            using var rig = Rig.Start();
            rig.Store.PutCalibrationState(new CalibrationStateDto(
                new GuiderCalibrationEntryDto(true, Now.AddDays(-3)), new GuiderCalibrationEntryDto(true, Now.AddDays(-2)),
                GuideDarks: new GuideDarksRecordDto("ZWO ASI120MM Mini|", 50, null, [new GuideDarkSetDto(1, 500, 4000, Now)], PendingBinnings: [2]),
                CameraAngle: new CameraAngleDto(35, 20, true)));
            var first = await rig.Svc.ObserveAsync(GearSlot.GuideCamera, new("ZWO ASI120MM Mini", "ZWO_MINI_1"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(first, Is.EqualTo(EquipmentIdentityOutcome.FirstSeen));
            Assert.That(rig.Store.GetCalibrationState().DarkLibrary.Valid, Is.True);

            var swap = await rig.Svc.ObserveAsync(GearSlot.GuideCamera, new("QHY5III585M", "QHY_585_42"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(swap, Is.EqualTo(EquipmentIdentityOutcome.Changed));
            var state = rig.Store.GetCalibrationState();
            Assert.That(state.CameraAngle, Is.EqualTo(new CameraAngleDto(35, 20, true)), "the main camera did not change (#2361)");
            Assert.That(state.DarkLibrary.Valid, Is.False);
            Assert.That(state.DarkLibrary.LastBuiltAt, Is.EqualTo(Now.AddDays(-3)), "the build time is history, kept");
            Assert.That(state.DefectMap.Valid, Is.False);
            Assert.That(state.GuideDarks!.CameraKey, Is.EqualTo("ZWO ASI120MM Mini|"), "kept, so that the page can say: another guide camera");
            Assert.That(state.GuideDarks.PendingBinnings, Is.Empty, "the other camera waited for that binning");
            rig.GuiderLive.Verify(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(rig.Posted.Single().Title, Is.EqualTo("Guide camera changed: ZWO ASI120MM Mini → QHY5III585M"));
            Assert.That(rig.Posted.Single().Message, Does.Contain("guide focal length").And.Contain("dark library"));
        }

        // Rig night 2026-12-15: AlpacaBridge calls the mount "iOptron Telescope" until it has read the model, and
        // reads the model again on every connect. Both names answered for this id within half a second.
        private const string NightMountId = "2606a1f5-8294-46b5-ae21-5a270430f567";

        [Test]
        public async Task A_mount_that_answers_with_the_bridges_generic_name_is_the_same_mount() {
            using var rig = Rig.Start();
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("iOptron HAE29C EQ", NightMountId), CancellationToken.None).ConfigureAwait(false);
            rig.Store.PutGuiderAdvancedSettings(rig.Store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = true });

            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("iOptron Telescope", NightMountId), CancellationToken.None).ConfigureAwait(false);

            Assert.That(rig.Store.GetGuiderAdvancedSettings().CalFlipRequiresDecFlip, Is.True, "the learned Dec answer is still this mount's");
            rig.GuiderLive.Verify(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(rig.Posted, Is.Empty);
            Assert.That(rig.Identity(GearSlot.Telescope)!.Name, Is.EqualTo("iOptron HAE29C EQ"), "the model already known is kept");

            // Kept on purpose: another model after the generic name is still seen as another mount.
            var swap = await rig.Svc.ObserveAsync(GearSlot.Telescope, new("iOptron HEM27", NightMountId), CancellationToken.None).ConfigureAwait(false);
            Assert.That(swap, Is.EqualTo(EquipmentIdentityOutcome.Changed));
            Assert.That(rig.Store.GetGuiderAdvancedSettings().CalFlipRequiresDecFlip, Is.Null);
            rig.GuiderLive.Verify(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(rig.Posted.Single().Title, Is.EqualTo("Mount changed: iOptron HAE29C EQ → iOptron HEM27"));
        }

        [Test]
        public async Task A_mount_first_seen_under_the_generic_name_takes_its_model_name_quietly() {
            using var rig = Rig.Start();
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("iOptron Telescope", NightMountId), CancellationToken.None).ConfigureAwait(false);
            rig.Store.PutGuiderAdvancedSettings(rig.Store.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = true });

            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("iOptron HAE29C EQ", NightMountId), CancellationToken.None).ConfigureAwait(false);

            Assert.That(rig.Identity(GearSlot.Telescope)!.Name, Is.EqualTo("iOptron HAE29C EQ"));
            Assert.That(rig.Store.GetGuiderAdvancedSettings().CalFlipRequiresDecFlip, Is.True);
            rig.GuiderLive.Verify(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(rig.Posted, Is.Empty);
        }

        [Test]
        public void Only_the_same_makers_generic_mount_name_under_the_same_id_is_excused() {
            static EquipmentIdentityOutcome Decide(GearSlot slot, string stored, string live, string liveId = "ID_0") =>
                EquipmentIdentityReconcile.Decide(slot, Stored("ID_0", stored), new(live, liveId));
            Assert.That(Decide(GearSlot.Telescope, "ZWO AM5", "iOptron Telescope"), Is.EqualTo(EquipmentIdentityOutcome.Changed), "another maker");
            Assert.That(Decide(GearSlot.Telescope, "iOptron HAE29C EQ", "iOptron Telescope", "ID_1"), Is.EqualTo(EquipmentIdentityOutcome.Changed), "another id");
            Assert.That(Decide(GearSlot.Telescope, "Zeta Two", "Telescope"), Is.EqualTo(EquipmentIdentityOutcome.Changed), "no maker at all");
            Assert.That(Decide(GearSlot.Camera, "iOptron HAE29C EQ", "iOptron Telescope"), Is.EqualTo(EquipmentIdentityOutcome.Changed), "the mount slot only");
        }

        [Test]
        public async Task The_notice_is_posted_even_when_the_callers_bound_fires_after_the_store_write() {
            // The identity is stored before the clear and the notice; a bound that fires in between must not
            // leave a swap that nobody hears about (the next connect reads Unchanged).
            using var rig = Rig.Start();
            using var bound = new CancellationTokenSource();
            rig.GuiderLive.Setup(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()))
                .Returns<CancellationToken>(ct => bound.CancelAsync());
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("EQMOD", "EQMOD_1"), CancellationToken.None).ConfigureAwait(false);
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("OnStep", "ONSTEP_9"), bound.Token).ConfigureAwait(false);
            Assert.That(rig.Posted, Has.Count.EqualTo(1));
            rig.Notifications.Verify(n => n.CreateAsync(It.IsAny<NotificationDto>(), CancellationToken.None), Times.Once);
        }

        [Test]
        public async Task A_known_previous_identity_turns_a_first_sighting_into_a_change() {
            // A pre-#1362 profile has no guidecamera entry but does carry the old #1308 pin: a swap on the
            // first post-upgrade connect must still be told and invalidated, not recorded as a first sighting.
            using var rig = Rig.Start();
            rig.Store.PutCalibrationState(new CalibrationStateDto(new GuiderCalibrationEntryDto(true, Now), new GuiderCalibrationEntryDto(true, Now)));
            var outcome = await rig.Svc.ObserveAsync(GearSlot.GuideCamera, new("QHY5III585M", "QHY_585_42"), CancellationToken.None,
                previous: new DeviceIdentityDto("ZWO_MINI_1", "", DateTimeOffset.MinValue)).ConfigureAwait(false);
            Assert.That(outcome, Is.EqualTo(EquipmentIdentityOutcome.Changed));
            Assert.That(rig.Store.GetCalibrationState().DarkLibrary.Valid, Is.False);
            Assert.That(rig.Posted.Single().Title, Is.EqualTo("Guide camera changed: the previous device → QHY5III585M"));
            // ...and the stored entry wins over the hint once there is one.
            var again = await rig.Svc.ObserveAsync(GearSlot.GuideCamera, new("QHY5III585M", "QHY_585_42"), CancellationToken.None,
                previous: new DeviceIdentityDto("SOMETHING_ELSE", "", DateTimeOffset.MinValue)).ConfigureAwait(false);
            Assert.That(again, Is.EqualTo(EquipmentIdentityOutcome.Unchanged));
        }

        [Test]
        public async Task A_guider_clear_that_hangs_is_abandoned_and_the_notice_still_posts() {
            using var rig = Rig.Start();
            rig.GuiderLive.Setup(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>()))
                .Returns<CancellationToken>(ct => Task.Delay(Timeout.Infinite, ct));
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("EQMOD", "EQMOD_1"), CancellationToken.None).ConfigureAwait(false);
            var swap = rig.Svc.ObserveAsync(GearSlot.Telescope, new("OnStep", "ONSTEP_9"), CancellationToken.None);
            await swap.WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(false);
            Assert.That(rig.Posted, Has.Count.EqualTo(1));
        }

        [Test]
        public async Task A_guider_that_refuses_to_clear_does_not_block_the_notice() {
            using var rig = Rig.Start();
            rig.GuiderLive.Setup(g => g.ClearCalibrationAsync(It.IsAny<CancellationToken>())).ThrowsAsync(new InvalidOperationException("guider is not connected"));
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("EQMOD", "EQMOD_1"), CancellationToken.None).ConfigureAwait(false);
            await rig.Svc.ObserveAsync(GearSlot.Telescope, new("OnStep", "ONSTEP_9"), CancellationToken.None).ConfigureAwait(false);
            Assert.That(rig.Posted, Has.Count.EqualTo(1));
            Assert.That(rig.Identity(GearSlot.Telescope)!.UniqueId, Is.EqualTo("ONSTEP_9"));
        }

        [Test]
        public async Task An_unreachable_management_api_leaves_the_profile_alone() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Rotator, 0);
            rig.Alpaca.Setup(a => a.GetConfiguredDevicesAsync(It.IsAny<string>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new HttpRequestException("refused"));
            await rig.ConnectAsync(DeviceType.Rotator).ConfigureAwait(false);
            Assert.That(rig.Identity(GearSlot.Rotator), Is.Null);
            Assert.That(rig.Posted, Is.Empty);

            // ...and so does a server that lists no such device, or one that reports a blank id.
            rig.Offer("192.0.2.10", 11111, new() { ["rotator/3"] = new("Elsewhere", "ROT_3") });
            await rig.ConnectAsync(DeviceType.Rotator).ConfigureAwait(false);
            Assert.That(rig.Identity(GearSlot.Rotator), Is.Null);
            rig.Offer("192.0.2.10", 11111, new() { ["rotator/0"] = new("Nameless bridge", "") });
            await rig.ConnectAsync(DeviceType.Rotator).ConfigureAwait(false);
            Assert.That(rig.Identity(GearSlot.Rotator), Is.Null);
        }

        [Test]
        public async Task The_reconcile_uses_the_retained_devices_address_not_its_boot_time_id() {
            // Auto-connect replays the remembered DTO, whose UniqueId can be stale: the live management API decides.
            using var rig = Rig.Start();
            rig.Hold(DeviceType.FilterWheel, 1, host: "10.0.0.5", port: 6800);
            rig.Offer("10.0.0.5", 6800, new() { ["filterwheel/1"] = new("ZWO EFW", "EFW_7") });
            await rig.ConnectAsync(DeviceType.FilterWheel).ConfigureAwait(false);
            Assert.That(rig.Identity(GearSlot.FilterWheel)!.UniqueId, Is.EqualTo("EFW_7"));
            rig.Alpaca.Verify(a => a.GetConfiguredDevicesAsync("10.0.0.5", 6800, It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task Disconnect_and_error_drop_the_device_from_the_connected_set() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Focuser, 0);
            rig.Offer("192.0.2.10", 11111, new() { ["focuser/0"] = new("ZWO EAF", "EAF_1") });
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);
            Assert.That(rig.Svc.Connected, Is.EquivalentTo(FocuserOnly));
            rig.Publisher.StateChanged(DeviceType.Focuser, "x", "x", EquipmentConnectionState.Disconnected);
            Assert.That(rig.Svc.Connected, Is.Empty);
            rig.Publisher.StateChanged(DeviceType.Guider, "x", "x", EquipmentConnectionState.Connected);
            Assert.That(rig.Svc.Connected, Is.Empty, "the guider is not an Alpaca slot");
            Assert.That(rig.Svc.Starts, Is.EqualTo(1));
        }

        [Test]
        public async Task A_sequence_start_re_reads_every_connected_device_and_the_guide_camera() {
            using var rig = Rig.Start();
            rig.Hold(DeviceType.Focuser, 0);
            rig.Hold(DeviceType.Telescope, 0);
            rig.Offer("192.0.2.10", 11111, new() {
                ["focuser/0"] = new("ZWO EAF", "EAF_1"),
                ["telescope/0"] = new("EQMOD", "EQMOD_1"),
            });
            await rig.ConnectAsync(DeviceType.Focuser).ConfigureAwait(false);
            await rig.ConnectAsync(DeviceType.Telescope).ConfigureAwait(false);
            Assert.That(rig.GuideCameraRuns, Is.Zero);

            // A swap since the connects, found before the first frame.
            rig.Offer("192.0.2.10", 11111, new() {
                ["focuser/0"] = new("Pegasus FocusCube3", "PEG_FC3_77"),
                ["telescope/0"] = new("EQMOD", "EQMOD_1"),
            });
            rig.Store.PutFocusCalibration(Focus());
            await rig.Svc.ReconcileConnectedAsync(CancellationToken.None).ConfigureAwait(false);

            Assert.That(rig.GuideCameraRuns, Is.EqualTo(1));
            Assert.That(rig.Identity(GearSlot.Focuser)!.UniqueId, Is.EqualTo("PEG_FC3_77"));
            Assert.That(rig.Identity(GearSlot.Telescope)!.UniqueId, Is.EqualTo("EQMOD_1"));
            Assert.That(rig.Store.GetFocusCalibration(), Is.Null);
            Assert.That(rig.Posted.Single().Title, Does.StartWith("Focuser changed"));
        }

        [Test]
        public async Task A_sequence_start_survives_a_guider_reconcile_that_throws() {
            using var rig = Rig.Start();
            using var svc = new EquipmentIdentityReconciler(rig.Store, rig.Alpaca.Object, _ => null,
                guideCameraReconcile: _ => throw new InvalidOperationException("boom"));
            await svc.ReconcileConnectedAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.Pass();
        }

        [Test]
        public async Task Start_sequence_awaits_the_reconcile_before_starting() {
            var order = new List<string>();
            var identity = new Mock<IEquipmentIdentityReconciler>();
            identity.Setup(i => i.ReconcileConnectedAsync(It.IsAny<CancellationToken>()))
                .Returns(() => { order.Add("reconcile"); return Task.CompletedTask; });
            var id = Guid.NewGuid();
            var accepted = new OperationAcceptedDto(Guid.NewGuid(), "sequence.start", Now, null);
            var sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.StartAsync(id, It.IsAny<SequenceStartRequestDto>(), null, It.IsAny<CancellationToken>()))
                .Returns(() => { order.Add("start"); return Task.FromResult(accepted); });
            var bahtinov = new Mock<IBahtinovFocusService>();
            bahtinov.SetupGet(b => b.IsActive).Returns(false);
            var result = await OpenAstroAra.Server.Endpoints.SequenceEndpoints.StartSequenceAsync(id,
                new SequenceStartRequestDto(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false), null,
                sequencer.Object, bahtinov.Object, new Mock<ICameraService>().Object, CancellationToken.None, identity.Object).ConfigureAwait(false);
            Assert.That((result as Microsoft.AspNetCore.Http.HttpResults.Accepted<OperationAcceptedDto>)?.Value, Is.SameAs(accepted));
            Assert.That(order, Is.EqualTo(ReconcileThenStart));
        }
    }

    /// <summary>#1362 — the equipment-identity profile section: round-trip through profile.json, the normalizer's
    /// back-fill for a pre-#1362 file, the profile-select Capture/Apply path and the share-export strip.</summary>
    [TestFixture]
    [Category("IO")]
    public class EquipmentIdentityStoreTest {

        private static readonly DateTimeOffset Seen = new(2026, 10, 15, 22, 0, 0, TimeSpan.Zero);
        private static readonly string[] CameraAndGuideCamera = { "camera", "guidecamera" };
        private static readonly string[] FocuserOnlyKey = { "focuser" };

        private static EquipmentIdentityDto Two() => new(new Dictionary<string, DeviceIdentityDto> {
            ["camera"] = new("ZWO_SN_1", "ZWO ASI533MC Pro", Seen),
            ["guidecamera"] = new("QHY_585_42", "QHY5III585M", Seen),
        });

        private static string TempDir() {
            var dir = Path.Combine(Path.GetTempPath(), "ara-equip-identity-" + Path.GetRandomFileName());
            Directory.CreateDirectory(dir);
            return dir;
        }

        [Test]
        public void A_fresh_store_has_seen_nothing() {
            Assert.That(new InMemoryProfileStore().GetEquipmentIdentity().Devices, Is.Empty);
        }

        [Test]
        public void Identities_round_trip_through_profile_json_in_snake_case() {
            var dir = TempDir();
            try {
                new FileProfileStore(dir).PutEquipmentIdentity(Two());
                var json = File.ReadAllText(Path.Combine(dir, "profile.json"));
                Assert.That(json, Does.Contain("\"equipment_identity\"").And.Contain("\"unique_id\": \"QHY_585_42\"").And.Contain("\"seen_utc\""));
                var back = new FileProfileStore(dir).GetEquipmentIdentity();
                Assert.That(back.Devices.Keys, Is.EquivalentTo(CameraAndGuideCamera));
                Assert.That(back.Devices["guidecamera"], Is.EqualTo(Two().Devices["guidecamera"]));
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        [Test]
        public void A_pre_1362_file_reads_as_nothing_seen() {
            var dir = TempDir();
            try {
                File.WriteAllText(Path.Combine(dir, "profile.json"), "{}");
                Assert.That(new FileProfileStore(dir).GetEquipmentIdentity().Devices, Is.Empty);
                // A hand-edited file with a null map, a null entry and a blank-field entry: the normalizer back-fills.
                File.WriteAllText(Path.Combine(dir, "profile.json"),
                    "{\"equipment_identity\": {\"devices\": {\"camera\": null, \"focuser\": {\"unique_id\": \"EAF_1\"}}}}");
                var identity = new FileProfileStore(dir).GetEquipmentIdentity();
                Assert.That(identity.Devices.Keys, Is.EquivalentTo(FocuserOnlyKey));
                Assert.That(identity.Devices["focuser"].Name, Is.EqualTo(""));
                File.WriteAllText(Path.Combine(dir, "profile.json"), "{\"equipment_identity\": {\"devices\": null}}");
                Assert.That(new FileProfileStore(dir).GetEquipmentIdentity().Devices, Is.Empty);
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        [Test]
        public void Profile_select_carries_the_identities_and_a_blank_profile_clears_them() {
            var a = new InMemoryProfileStore();
            a.PutEquipmentIdentity(Two());
            var snap = ProfileStoreSnapshot.Capture(a);
            Assert.That(snap.EquipmentIdentity!.Devices, Has.Count.EqualTo(2));
            var b = new InMemoryProfileStore();
            ProfileStoreSnapshot.Apply(b, snap);
            Assert.That(b.GetEquipmentIdentity().Devices.Keys, Is.EquivalentTo(CameraAndGuideCamera));
            ProfileStoreSnapshot.Apply(b, snap with { EquipmentIdentity = null });
            Assert.That(b.GetEquipmentIdentity().Devices, Is.Empty, "a never-connected profile must not inherit the previous rig's serials");
        }
    }
}
