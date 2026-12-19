#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Profile;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System.IO;
using System.Text.Json;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Sim-free coverage for the §14e profile source-of-truth bridge: the
    /// <see cref="StoreBackedProfileService"/> lifecycle (hydrate at construction, re-hydrate on
    /// store change, unsubscribe on dispose) plus every <see cref="ProfileStoreMapper"/> section
    /// mapping against fabricated store DTOs.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class StoreBackedProfileServiceTest {

        private static SiteSettingsDto Site(double lat = 47.5, double lon = -122.3, double elev = 120.0) => new(
            SiteName: "Backyard", LatitudeDeg: lat, LongitudeDeg: lon, ElevationM: elev,
            TimeZone: "America/Los_Angeles", UseCustomHorizon: false, DefaultHorizonAltitudeDeg: 20,
            BortleClass: 6, TypicalSeeingArcsec: 2.5, TwilightDefinition: "astronomical");

        [Test]
        public void Hydrates_ActiveProfile_from_the_store_at_construction() {
            var store = new InMemoryProfileStore();
            store.PutSiteSettings(Site(lat: -33.9, lon: 18.4, elev: 42.0));

            using var svc = new StoreBackedProfileService(store);

            Assert.That(svc.ActiveProfile.AstrometrySettings.Latitude, Is.EqualTo(-33.9));
            Assert.That(svc.ActiveProfile.AstrometrySettings.Longitude, Is.EqualTo(18.4));
            Assert.That(svc.ActiveProfile.AstrometrySettings.Elevation, Is.EqualTo(42.0));
        }

        [Test]
        public void Rehydrates_when_the_store_changes() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutSiteSettings(Site(lat: 51.48));

            Assert.That(svc.ActiveProfile.AstrometrySettings.Latitude, Is.EqualTo(51.48),
                "a settings PUT must propagate to the live ActiveProfile");
        }

        [Test]
        public void Dispose_unsubscribes_from_store_changes() {
            var store = new InMemoryProfileStore();
            var svc = new StoreBackedProfileService(store);
            svc.Dispose();

            store.PutSiteSettings(Site(lat: 0.123));

            Assert.That(svc.ActiveProfile.AstrometrySettings.Latitude, Is.Not.EqualTo(0.123),
                "after Dispose the bridge must stop tracking the store");
        }

        [Test]
        public void Phd2_profile_id_is_the_guider_profile_override_and_null_or_0_means_automatic() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);
            var baseline = store.GetPhd2Settings();

            store.PutPhd2Settings(baseline with { Phd2ProfileId = 7 });
            Assert.That(svc.ActiveProfile.GuiderSettings.PHD2ProfileId, Is.EqualTo(7), "a picked guider profile pins it");

            store.PutPhd2Settings(baseline with { Phd2ProfileId = null });
            Assert.That(svc.ActiveProfile.GuiderSettings.PHD2ProfileId, Is.Null, "Automatic = the guider profile named after the Ara profile");

            store.PutPhd2Settings(baseline with { Phd2ProfileId = 0 });
            Assert.That(svc.ActiveProfile.GuiderSettings.PHD2ProfileId, Is.Null, "0 is not a guider profile id");
        }

        [Test]
        public void Phd2_section_maps_onto_GuiderSettings() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutPhd2Settings(new Phd2SettingsDto(
                Host: "astro-pi.local", Port: 4400, Phd2Profile: "main",
                DitherEnabled: true, DitherEveryNFrames: 3, DitherMainPx: 4.5,
                SettleArcsec: 1.25, SettleTimeSec: 9, SettleTimeoutSec: 77,
                GuideFocalLength: 250, GuidePixelSize: 2.9, RaAggressiveness: 0.8,
                DecAggressiveness: 0.65, MinimumMove: 0.2, DecGuideMode: "north",
                GuideExposureMs: 500, GuideCameraGain: 35));

            var guider = svc.ActiveProfile.GuiderSettings;
            Assert.That(guider.GuideCameraGain, Is.EqualTo(35));
            Assert.That(guider.PHD2ServerHost, Is.EqualTo("astro-pi.local"));
            Assert.That(guider.PHD2ServerPort, Is.EqualTo(4400));
            Assert.That(guider.DitherMainPx, Is.EqualTo(4.5));
            Assert.That(guider.SettleArcsec, Is.EqualTo(1.25));
            Assert.That(guider.SettleTime, Is.EqualTo(9));
            Assert.That(guider.SettleTimeout, Is.EqualTo(77));
            // §63.5 guider-engine config.
            Assert.That(guider.GuideFocalLength, Is.EqualTo(250));
            Assert.That(guider.GuidePixelSize, Is.EqualTo(2.9));
            Assert.That(guider.RAAggressiveness, Is.EqualTo(0.8));
            Assert.That(guider.DecAggressiveness, Is.EqualTo(0.65));
            Assert.That(guider.MinimumMove, Is.EqualTo(0.2));
            Assert.That(guider.DecMinimumMove, Is.EqualTo(0.2), "#1156 — no Dec value in the DTO: Dec follows RA, as before the split");

            // #1156 — an explicit Dec value is its own thing (and floored at 0 like RA).
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecMinimumMove = 0.35 });
            Assert.That(svc.ActiveProfile.GuiderSettings.DecMinimumMove, Is.EqualTo(0.35));
            Assert.That(svc.ActiveProfile.GuiderSettings.MinimumMove, Is.EqualTo(0.2), "RA is untouched by the Dec value");
            store.PutPhd2Settings(store.GetPhd2Settings() with { DecMinimumMove = -2.0 });
            Assert.That(svc.ActiveProfile.GuiderSettings.DecMinimumMove, Is.EqualTo(0.0));
            Assert.That(guider.GuideExposureMs, Is.EqualTo(500));
            Assert.That(guider.DecGuideMode, Is.EqualTo("north"));
        }

        [Test]
        public void Phd2_section_maps_the_guide_train_and_keeps_the_rotator_only_on_an_oag() {
            // §63.19 — the push reads IGuiderSettings, so the store → profile hop must carry the setup type
            // and apply the rotator rule: PHD2 turns its calibration by the rotator it is given, which is
            // only right when the guide camera turns with it (OAG). Without this mapping an OAG's rotator
            // would never reach the guider (setup type stuck at the guide-scope default → "None" pushed),
            // and a guide-scope profile written before the rule would keep steering by the imaging CAA.
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);
            const string Rotator = "Alpaca Rotator [localhost:6800/0]";
            var dto = new Phd2SettingsDto(
                Host: "localhost", Port: 4400, Phd2Profile: "main",
                DitherEnabled: true, DitherEveryNFrames: 1, DitherMainPx: 5.0,
                SettleArcsec: 1.5, SettleTimeSec: 10, SettleTimeoutSec: 60,
                GuiderCamera: "Alpaca Camera [localhost:6800/1]", GuiderRotator: Rotator);

            store.PutPhd2Settings(dto with { GuiderSetupType = "oag" });
            var guider = svc.ActiveProfile.GuiderSettings;
            Assert.That(guider.GuiderSetupType, Is.EqualTo(GuiderSettings.OagSetupType));
            Assert.That(guider.GuiderRotator, Is.EqualTo(Rotator), "an off-axis guider keeps its rotator");

            store.PutPhd2Settings(dto with { GuiderSetupType = "guide_scope" });
            guider = svc.ActiveProfile.GuiderSettings;
            Assert.That(guider.GuiderSetupType, Is.EqualTo(GuiderSettings.GuideScopeSetupType));
            Assert.That(guider.GuiderRotator, Is.EqualTo(string.Empty), "a separate guide scope never carries a rotator");

            // A junk token (hand-edited profile.json) reads as a guide scope, rotator included.
            store.PutPhd2Settings(dto with { GuiderSetupType = "banana" });
            Assert.That(svc.ActiveProfile.GuiderSettings.GuiderSetupType, Is.EqualTo(GuiderSettings.GuideScopeSetupType));
            Assert.That(svc.ActiveProfile.GuiderSettings.GuiderRotator, Is.EqualTo(string.Empty));
        }

        [Test]
        public void Phd2_section_maps_the_guide_camera_alpaca_unique_id_trimmed() {
            // #1308 — the pin the push re-resolves against; a dropped or misspelled mapping would leave
            // it "" and silently skip the identity check.
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);
            store.PutPhd2Settings(new Phd2SettingsDto(
                Host: "h", Port: 4400, Phd2Profile: "p", DitherEnabled: false, DitherEveryNFrames: 1,
                DitherMainPx: 1, SettleArcsec: 1, SettleTimeSec: 1, SettleTimeoutSec: 1,
                GuiderCamera: "Alpaca Camera [127.0.0.1:6800/1]", GuiderCameraAlpacaUniqueId: " ZWO_0 "));
            Assert.That(svc.ActiveProfile.GuiderSettings.GuiderCameraAlpacaUniqueId, Is.EqualTo("ZWO_0"));
            Assert.That(JsonSerializer.Deserialize("{\"host\":\"h\",\"port\":1,\"phd2_profile\":\"p\"}",
                AraJsonSerializerContext.Default.Phd2SettingsDto)!.GuiderCameraAlpacaUniqueId, Is.EqualTo(""), "a pre-#1308 profile reads as unset");
        }

        [Test]
        public void Phd2_section_normalizes_out_of_range_guider_engine_values() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutPhd2Settings(new Phd2SettingsDto(
                Host: "x", Port: 4400, Phd2Profile: "main",
                DitherEnabled: true, DitherEveryNFrames: 1, DitherMainPx: 5,
                SettleArcsec: 1.5, SettleTimeSec: 10, SettleTimeoutSec: 60,
                GuideFocalLength: -250, GuidePixelSize: -2.9,    // negative
                RaAggressiveness: 1.5, DecAggressiveness: -0.2,  // out of [0,1]
                MinimumMove: -1.0,                               // negative
                DecGuideMode: "SIDEWAYS",                         // not in the known set
                GuideExposureMs: -500,                            // negative
                GuideCameraGain: 180));                           // above the daemon's 0..100

            var guider = svc.ActiveProfile.GuiderSettings;
            Assert.That(guider.GuideFocalLength, Is.EqualTo(0));     // floored at 0
            Assert.That(guider.GuidePixelSize, Is.EqualTo(0.0));     // floored at 0
            Assert.That(guider.RAAggressiveness, Is.EqualTo(1.0));   // clamped high
            Assert.That(guider.DecAggressiveness, Is.EqualTo(0.0));  // clamped low
            Assert.That(guider.MinimumMove, Is.EqualTo(0.0));        // floored at 0
            Assert.That(guider.DecMinimumMove, Is.EqualTo(0.0));     // #1156 — follows the floored RA value
            Assert.That(guider.DecGuideMode, Is.EqualTo("auto"));    // unknown → auto
            Assert.That(guider.GuideExposureMs, Is.EqualTo(0));      // floored at 0 (= unset)
            Assert.That(guider.GuideCameraGain, Is.EqualTo(100));    // clamped to 0..100
        }

        [Test]
        public void Phd2Settings_deserializes_pre_63_5_json_to_guider_engine_defaults() {
            // An existing profile.json Phd2 section written before §63.5 — none of the guider-engine keys.
            // The DTO's optional ctor defaults must fill them (not null / 0.0), so an upgrade doesn't leave
            // aggressiveness at 0 ("never correct") or DecGuideMode null.
            const string oldJson = """
                {"host":"astro-pi.local","port":4400,"phd2_profile":"Default","dither_enabled":true,
                 "dither_every_n_frames":1,"dither_pixels":5,"settle_pixels":1.5,"settle_time_sec":10,
                 "settle_timeout_sec":60,"force_calibration_each_session":false}
                """;

            var dto = JsonSerializer.Deserialize(oldJson, AraJsonSerializerContext.Default.Phd2SettingsDto);

            Assert.That(dto, Is.Not.Null);
            Assert.That(dto!.Host, Is.EqualTo("astro-pi.local")); // existing keys still bind
            Assert.That(dto.DecGuideMode, Is.EqualTo("auto"));
            Assert.That(dto.RaAggressiveness, Is.EqualTo(0.7));
            Assert.That(dto.DecAggressiveness, Is.EqualTo(1.0), "Resist Switch, the guider's default Dec algorithm");
            Assert.That(dto.MinimumMove, Is.EqualTo(0.15));
            Assert.That(dto.GuideFocalLength, Is.EqualTo(0));
            Assert.That(dto.GuidePixelSize, Is.EqualTo(0));
            Assert.That(dto.GuideCameraGain, Is.EqualTo(50), "an existing profile gets Ara's gain, not the guider's 95%");
            // The old pixel keys (dither_pixels, settle_pixels) and the retired force_calibration_each_session are
            // ignored; the new unit fields read 0 and the hydrated profile falls back to the defaults.
            var profile = new HeadlessProfileService().ActiveProfile;
            ProfileStoreMapper.ApplyPhd2(dto, profile);
            Assert.That(profile.GuiderSettings.DitherMainPx, Is.EqualTo(5.0));
            Assert.That(profile.GuiderSettings.SettleArcsec, Is.EqualTo(1.5));
        }

        [Test]
        public void A_phd2_section_from_before_the_new_units_heals_to_the_defaults_the_daemon_uses() {
            // The stored section, not only the hydrated profile: GET /profile/phd2, the Guider settings page and a
            // profile share all read the healed snapshot, so an upgrade must not show "Dither 0" and "Settle 0″"
            // while the daemon dithers 5 main-camera pixels and settles at 1.5″.
            const string oldJson = """
                {"host":"astro-pi.local","port":4400,"phd2_profile":"Default","dither_enabled":true,
                 "dither_every_n_frames":1,"dither_pixels":5,"settle_pixels":1.5,"settle_time_sec":10,
                 "settle_timeout_sec":60,"force_calibration_each_session":false}
                """;
            var read = JsonSerializer.Deserialize(oldJson, AraJsonSerializerContext.Default.Phd2SettingsDto)!;

            var healed = ProfileSnapshotNormalizer.Normalize(ProfileSnapshotNormalizer.Defaults with { Phd2 = read });

            Assert.That(healed.Phd2.DitherMainPx, Is.EqualTo(GuidingUnits.DefaultDitherMainPx));
            Assert.That(healed.Phd2.SettleArcsec, Is.EqualTo(GuidingUnits.DefaultSettleArcsec));
            Assert.That(healed.Phd2.Host, Is.EqualTo("astro-pi.local"), "the heal leaves the stored values alone");
        }

        [Test]
        public void A_set_dither_and_settle_tolerance_are_not_healed() {
            var stored = ProfileSnapshotNormalizer.Defaults with {
                Phd2 = ProfileSnapshotNormalizer.Defaults.Phd2 with { DitherMainPx = 12.5, SettleArcsec = 0.8 },
            };

            var healed = ProfileSnapshotNormalizer.Normalize(stored);

            Assert.That(healed.Phd2.DitherMainPx, Is.EqualTo(12.5));
            Assert.That(healed.Phd2.SettleArcsec, Is.EqualTo(0.8));
        }

        [Test]
        public void Autofocus_section_maps_onto_FocuserSettings() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutAutofocusSettings(new AutofocusSettingsDto(
                Method: "hfr_v_curve", Steps: 7, StepSize: 55, ExposureSeconds: 4, Binning: 2,
                AfFilter: "L", RunAfterFilterChange: true, TriggerTempDeltaC: 1.5,
                TriggerHfrDriftPct: 10, EveryNHours: 2, AbortSequenceOnAfFailure: false,
                RestorePositionOnFailure: true));

            var focuser = svc.ActiveProfile.FocuserSettings;
            Assert.That(focuser.AutoFocusStepSize, Is.EqualTo(55));
            Assert.That(focuser.AutoFocusInitialOffsetSteps, Is.EqualTo(7));
            Assert.That(focuser.AutoFocusExposureTime, Is.EqualTo(4));
            Assert.That(focuser.AutoFocusBinning, Is.EqualTo((short)2));
        }

        [Test]
        public void Storage_section_maps_onto_ImageFileSettings() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutStorageSettings(new StorageSettingsDto(
                SaveDirectory: "/data/frames", FileFormat: "xisf", Compression: "off",
                FilenameTemplate: "$$DATETIME$$_$$FILTER$$"));

            var imageFile = svc.ActiveProfile.ImageFileSettings;
            Assert.That(imageFile.FilePath, Is.EqualTo("/data/frames"));
            Assert.That(imageFile.FilePattern, Is.EqualTo("$$DATETIME$$_$$FILTER$$"));
            Assert.That(imageFile.FileType, Is.EqualTo(FileType.XISF));
        }

        [Test]
        public void PlateSolve_section_maps_with_arcsec_to_arcmin_threshold() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutPlateSolveSettings(new PlateSolveSettingsDto(
                Engine: "astap", PathOrEndpoint: "/usr/bin/astap", IndexDownloadPath: "/data/astap",
                SearchRadiusDeg: 15, DownsampleFactor: 2, TimeoutSeconds: 90,
                UseBlindFallback: true, CenterAfterSlew: true, SyncToCoordinates: true,
                MaxIterations: 4, ConvergenceToleranceArcsec: 90.0));

            var plateSolve = svc.ActiveProfile.PlateSolveSettings;
            Assert.That(plateSolve.SearchRadius, Is.EqualTo(15));
            Assert.That(plateSolve.DownSampleFactor, Is.EqualTo(2));
            Assert.That(plateSolve.NumberOfAttempts, Is.EqualTo(4));
            Assert.That(plateSolve.Sync, Is.True);
            Assert.That(plateSolve.SlewToTarget, Is.True);
            Assert.That(plateSolve.Threshold, Is.EqualTo(1.5), "90 arcsec = 1.5 arcmin");
        }

        [Test]
        public void SafetyPolicies_meridian_fields_map_onto_MeridianFlipSettings() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutSafetyPolicies(new SafetyPoliciesDto(
                OnUnsafe: "pause_and_park", AutoResumeWhenSafe: true, ResumeDelayMin: 10,
                MeridianFlipAuto: true, MeridianPauseMin: 6, MeridianRecenter: true,
                MeridianRecalGuider: false, OnAltitudeLimit: "skip_target",
                ParkIfNoMoreTargets: true, OnGuiderLost: "pause", GuiderRetryTimeoutSec: 120,
                SkipTargetIfRecoveryFails: true));

            var meridian = svc.ActiveProfile.MeridianFlipSettings;
            Assert.That(meridian.PauseTimeBeforeMeridian, Is.EqualTo(6));
            Assert.That(meridian.Recenter, Is.True);
        }

        [Test]
        public void Optics_default_is_the_unset_zero_values_InMemory() {
            var store = new InMemoryProfileStore();

            var optics = store.GetOpticsSettings();

            // 0 = "not yet configured"; ReducerFactor 1.0 so it's never a zero multiplier.
            Assert.That(optics.FocalLengthMm, Is.EqualTo(0));
            Assert.That(optics.ReducerFactor, Is.EqualTo(1.0));
            Assert.That(optics.SensorWidthPx, Is.EqualTo(0));
            Assert.That(optics.SensorHeightPx, Is.EqualTo(0));
            Assert.That(optics.PixelSizeUm, Is.EqualTo(0));
        }

        [Test]
        public void Optics_round_trips_through_InMemoryProfileStore() {
            var store = new InMemoryProfileStore();

            var put = new OpticsSettingsDto(
                FocalLengthMm: 530, ReducerFactor: 0.8,
                SensorWidthPx: 6248, SensorHeightPx: 4176, PixelSizeUm: 3.76);
            store.PutOpticsSettings(put);

            Assert.That(store.GetOpticsSettings(), Is.EqualTo(put));
        }

        [Test]
        public void Optics_round_trips_and_persists_through_FileProfileStore() {
            var dir = Path.Combine(Path.GetTempPath(), "openastroara-optics-test-" + Path.GetRandomFileName());
            try {
                var put = new OpticsSettingsDto(
                    FocalLengthMm: 2000, ReducerFactor: 2.0,
                    SensorWidthPx: 9576, SensorHeightPx: 6388, PixelSizeUm: 3.76);

                var store = new FileProfileStore(dir);
                // Default before any Put is the unset-zero / 1.0 reducer state.
                var def = store.GetOpticsSettings();
                Assert.That(def.FocalLengthMm, Is.EqualTo(0));
                Assert.That(def.ReducerFactor, Is.EqualTo(1.0));

                store.PutOpticsSettings(put);
                Assert.That(store.GetOpticsSettings(), Is.EqualTo(put));

                // A fresh store over the same dir reads the persisted value back.
                var reopened = new FileProfileStore(dir);
                Assert.That(reopened.GetOpticsSettings(), Is.EqualTo(put));
            } finally {
                if (Directory.Exists(dir)) {
                    Directory.Delete(dir, recursive: true);
                }
            }
        }

        [Test]
        public void Optics_missing_from_an_older_profile_backfills_to_default() {
            var dir = Path.Combine(Path.GetTempPath(), "openastroara-optics-bf-" + Path.GetRandomFileName());
            try {
                // Simulate a profile.json written before §36 optics existed: take a
                // full snapshot's JSON and strip the "optics" key.
                _ = new FileProfileStore(dir); // writes defaults (incl. optics)
                var path = Path.Combine(dir, "profile.json");
                var root = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path))!.AsObject();
                root.Remove("optics");
                File.WriteAllText(path, root.ToJsonString());

                // Reopen: optics must back-fill to the default, not deserialize to
                // null (which would surface as a null GET body on upgrade).
                var store = new FileProfileStore(dir);
                var optics = store.GetOpticsSettings();
                Assert.That(optics, Is.Not.Null);
                Assert.That(optics.ReducerFactor, Is.EqualTo(1.0));
                Assert.That(optics.FocalLengthMm, Is.EqualTo(0));
            } finally {
                if (Directory.Exists(dir)) {
                    Directory.Delete(dir, recursive: true);
                }
            }
        }

        [Test]
        public void MapFileType_falls_back_to_FITS_for_fits_variants() {
            Assert.That(ProfileStoreMapper.MapFileType("xisf"), Is.EqualTo(FileType.XISF));
            Assert.That(ProfileStoreMapper.MapFileType("XISF"), Is.EqualTo(FileType.XISF));
            Assert.That(ProfileStoreMapper.MapFileType("fits"), Is.EqualTo(FileType.FITS));
            Assert.That(ProfileStoreMapper.MapFileType("fits_rice"), Is.EqualTo(FileType.FITS));
            Assert.That(ProfileStoreMapper.MapFileType("fits_gzip"), Is.EqualTo(FileType.FITS));
        }

        [Test]
        public void ClampToShort_bounds_out_of_range_values() {
            Assert.That(ProfileStoreMapper.ClampToShort(2), Is.EqualTo((short)2));
            Assert.That(ProfileStoreMapper.ClampToShort(int.MaxValue), Is.EqualTo(short.MaxValue));
            Assert.That(ProfileStoreMapper.ClampToShort(int.MinValue), Is.EqualTo(short.MinValue));
        }
    }
}
