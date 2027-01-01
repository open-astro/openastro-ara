#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using FluentAssertions;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace OpenAstroAra.Test;

[TestFixture]

[Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
public class FileProfileRepositoryTest {
    private string _dir = null!;
    private FileProfileStore _store = null!;
    private FileProfileRepository _repo = null!;

    [SetUp]
    public void SetUp() {
        _dir = Path.Combine(Path.GetTempPath(), "ara-profiles-" + Path.GetRandomFileName());
        Directory.CreateDirectory(_dir);
        _store = new FileProfileStore(_dir);
        _repo = new FileProfileRepository(_dir, _store);
        // The repository no longer auto-seeds (zero profiles is a first-class
        // state) — create the baseline profile these tests operate on.
        _repo.Create("Default", settings: null, makeActive: true);
    }

    [TearDown]
    public void TearDown() {
        _repo.Dispose();
        try {
            Directory.Delete(_dir, recursive: true);
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            // best-effort temp cleanup
        }
    }

    private void SetLatitude(double lat) {
        var site = _store.GetSiteSettings() with { LatitudeDeg = lat };
        _store.PutSiteSettings(site);
    }

    private double Latitude() => _store.GetSiteSettings().LatitudeDeg;

    [Test]
    public void Zero_byte_profile_file_is_set_aside_and_not_reported_at_the_next_load() {
        // #1947: a power cut can leave {id}.json empty. It must not warn at every start forever.
        var id = Guid.NewGuid();
        var profiles = Path.Combine(_dir, "profiles");
        var path = Path.Combine(profiles, id.ToString("N") + ".json");
        File.WriteAllBytes(path, Array.Empty<byte>());

        var first = new CapturingLogger();
        using (new FileProfileRepository(_dir, _store, first)) { }
        first.Warnings.Should().ContainSingle(w => w.Contains(id.ToString("N")));
        File.Exists(path).Should().BeFalse("the unreadable file is set aside");
        Directory.EnumerateFiles(profiles, id.ToString("N") + ".json.corrupt*").Should().ContainSingle()
            .Which.Should().MatchRegex(@"\.json\.corrupt\.\d+$");

        var second = new CapturingLogger();
        using (new FileProfileRepository(_dir, _store, second)) { }
        second.Warnings.Should().BeEmpty();
    }

    private sealed class CapturingLogger : Microsoft.Extensions.Logging.ILogger<FileProfileRepository> {
        public List<string> Warnings { get; } = new();
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(Microsoft.Extensions.Logging.LogLevel level) => true;
        public void Log<TState>(Microsoft.Extensions.Logging.LogLevel level, Microsoft.Extensions.Logging.EventId id,
            TState state, Exception? ex, Func<TState, Exception?, string> fmt) {
            if (level == Microsoft.Extensions.Logging.LogLevel.Warning) Warnings.Add(fmt(state, ex));
        }
    }

    [Test]
    public void FreshDir_starts_with_zero_profiles_and_no_active_id() {
        // A fresh install must land the user in profile setup, not on an
        // unconfigured auto-seeded profile that can't run a rig.
        var dir = Path.Combine(Path.GetTempPath(), "ara-profiles-" + Path.GetRandomFileName());
        Directory.CreateDirectory(dir);
        try {
            var store = new FileProfileStore(dir);
            using var repo = new FileProfileRepository(dir, store);
            repo.List().Profiles.Should().BeEmpty();
            repo.ActiveId.Should().BeNull();
        } finally {
            try { Directory.Delete(dir, recursive: true); } catch (IOException) { /* best effort */ }
        }
    }

    [Test]
    public void First_create_with_null_settings_captures_the_live_store() {
        // The legacy single-profile migration path: pre-§37 settings live in
        // profile.json (the live store); the first profile the user creates
        // captures them instead of starting from factory defaults.
        var dir = Path.Combine(Path.GetTempPath(), "ara-profiles-" + Path.GetRandomFileName());
        Directory.CreateDirectory(dir);
        try {
            var store = new FileProfileStore(dir);
            store.PutSiteSettings(store.GetSiteSettings() with { LatitudeDeg = 42 });
            using var repo = new FileProfileRepository(dir, store);
            store.PutEquipmentIdentity(new EquipmentIdentityDto(new Dictionary<string, DeviceIdentityDto> {
                ["camera"] = new("ZWO_SN_1", "ZWO ASI533MC Pro", DateTimeOffset.UtcNow),
            }));
            var meta = repo.Create("My Rig", settings: null, makeActive: true);
            repo.ActiveId.Should().Be(meta.Id, "the first profile becomes active");
            repo.GetProfile(meta.Id)!.Settings.Site.LatitudeDeg.Should().Be(42);
            // #1362 — the clone is for a rig whose devices are unknown: no inherited serials, so its first
            // connect is a quiet sighting rather than a swap notice.
            repo.GetProfile(meta.Id)!.Settings.EquipmentIdentity!.Devices.Should().BeEmpty();
        } finally {
            try { Directory.Delete(dir, recursive: true); } catch (IOException) { /* best effort */ }
        }
    }

    [TestCase("AM5_1", "auto")]
    [TestCase("CGX_1", "north")]
    public async Task A_copied_profile_knows_the_mount_its_Dec_values_are_from(string connected, string expected) {
        // #2518 — the CGX's North reached the AM5 through a copy of the profile.
        _store.PutEquipmentIdentity(new EquipmentIdentityDto(new Dictionary<string, DeviceIdentityDto> {
            ["camera"] = new("ZWO_SN_1", "ZWO ASI533MC Pro", DateTimeOffset.UtcNow),
            ["telescope"] = new("CGX_1", "Mount", DateTimeOffset.UtcNow),
        }));
        _store.PutPhd2Settings(_store.GetPhd2Settings() with { DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Person });
        _store.PutGuiderAdvancedSettings(_store.GetGuiderAdvancedSettings() with { BacklashEnabled = true, BacklashPulseMs = 420, DitherRaOnly = true });
        _repo.Create("AM5", settings: null, makeActive: true);
        _store.GetEquipmentIdentity().Devices.Keys.Should().Equal("telescope");
        using var reconciler = new EquipmentIdentityReconciler(_store, Moq.Mock.Of<IAlpacaManagementClient>(), _ => null);

        await reconciler.ObserveAsync(GearSlot.Telescope, new AlpacaConfiguredDevice("Mount", connected), CancellationToken.None);

        _store.GetPhd2Settings().DecGuideMode.Should().Be(expected);
        var advanced = _store.GetGuiderAdvancedSettings();
        (advanced.BacklashEnabled, advanced.DitherRaOnly).Should().Be((expected == "north", expected == "north"));
    }

    [Test]
    public void Create_inactive_keeps_current_active() {
        var before = _repo.ActiveId;
        var meta = _repo.Create("Second", settings: null, makeActive: false);
        _repo.List().Profiles.Should().HaveCount(2);
        _repo.ActiveId.Should().Be(before, "creating with makeActive:false must not switch");
        meta.Name.Should().Be("Second");
    }

    [Test]
    public void A_body_does_not_say_who_set_the_Dec_mode_or_the_dither() {
        _store.PutPhd2Settings(_store.GetPhd2Settings() with { DecGuideMode = "north", DecGuideModeSetBy = SettingSetBy.Ara });
        _store.PutGuiderAdvancedSettings(_store.GetGuiderAdvancedSettings() with { DitherRaOnly = true, DitherRaOnlySetBy = SettingSetBy.Ara });
        var copy = _repo.GetProfile(_repo.Create("Copy", settings: null, makeActive: false).Id)!.Settings;
        copy.Phd2.DecGuideModeSetBy.Should().Be("ara", "the daemon's own copy keeps it");

        var sent = _repo.GetProfile(_repo.Create("Sent", copy, makeActive: false).Id)!.Settings;

        (sent.Phd2.DecGuideMode, sent.Phd2.DecGuideModeSetBy).Should().Be(("north", null));
        (sent.GuiderAdvanced!.DitherRaOnly, sent.GuiderAdvanced.DitherRaOnlySetBy).Should().Be((true, null));
    }

    [Test]
    public void Create_active_switches_and_loads_into_live_store() {
        SetLatitude(10);                       // active profile A now at lat 10
        var b = _repo.Create("B", settings: null, makeActive: true); // clones A (lat 10)
        SetLatitude(20);                       // edit B → lat 20
        _repo.ActiveId.Should().Be(b.Id);
        _repo.GetProfile(b.Id)!.Settings.Site.LatitudeDeg.Should().Be(20);
    }

    [Test]
    public void Select_loads_the_target_profiles_settings_into_the_live_store() {
        SetLatitude(11);                                   // A at 11
        var b = _repo.Create("B", settings: null, makeActive: true);
        SetLatitude(22);                                   // B at 22
        var aId = _repo.List().Profiles.Single(p => p.Id != b.Id).Id;

        _repo.SelectProfile(aId).Should().BeTrue();

        _repo.ActiveId.Should().Be(aId);
        Latitude().Should().Be(11, "selecting A must reload its settings into the live store");
    }

    [Test]
    public void Deleting_a_profile_deletes_its_remembered_devices() {
        var b = _repo.Create("B", settings: null, makeActive: false);
        var file = EquipmentSelectionStore.ProfileFile(Path.Combine(_dir, "profiles"), b.Id);
        File.WriteAllText(file, "{}");

        _repo.Delete(b.Id).Should().Be(ProfileDeleteResult.Deleted);

        File.Exists(file).Should().BeFalse();
    }

    [Test]
    public void Delete_removes_a_non_active_profile_and_404s_an_unknown_id() {
        var activeId = _repo.ActiveId!.Value;
        _repo.Delete(Guid.NewGuid()).Should().Be(ProfileDeleteResult.NotFound);

        var b = _repo.Create("B", settings: null, makeActive: false);
        _repo.Delete(b.Id).Should().Be(ProfileDeleteResult.Deleted);
        _repo.List().Profiles.Should().ContainSingle().Which.Id.Should().Be(activeId);
        _repo.ActiveId.Should().Be(activeId);
    }

    [Test]
    public void Delete_active_falls_back_to_the_newest_remaining_profile() {
        SetLatitude(11);                                   // A at 11
        var b = _repo.Create("B", settings: null, makeActive: true);
        SetLatitude(22);                                   // B (active, newest) at 22
        var aId = _repo.List().Profiles.Single(p => p.Id != b.Id).Id;

        _repo.Delete(b.Id).Should().Be(ProfileDeleteResult.Deleted);

        // Mirrors the boot-time stale-pointer recovery: newest remaining wins,
        // and its settings load into the live store.
        _repo.ActiveId.Should().Be(aId);
        Latitude().Should().Be(11, "the fallback profile's settings must be applied");
        _repo.List().Profiles.Should().ContainSingle().Which.Id.Should().Be(aId);
    }

    [Test]
    public void Delete_last_profile_returns_to_the_zero_profile_state() {
        // Deleting the last profile is "start over": the fresh-install state,
        // where the client routes the user into profile setup — NOT an
        // unconfigured auto-seeded profile.
        SetLatitude(33); // dirty the live store with the doomed profile's settings
        var activeId = _repo.ActiveId!.Value;

        _repo.Delete(activeId).Should().Be(ProfileDeleteResult.Deleted);

        _repo.List().Profiles.Should().BeEmpty();
        _repo.ActiveId.Should().BeNull();
        // The live store is reset to factory defaults: the wizard's upcoming
        // Create(settings: null) captures the live store, and without the reset
        // it would silently inherit the DELETED profile's settings (#855 review).
        Latitude().Should().Be(0, "no ghost settings from the deleted profile");
        var next = _repo.Create("Fresh", settings: null, makeActive: true);
        _repo.GetProfile(next.Id)!.Settings.Site.LatitudeDeg.Should().Be(0);
        _repo.Delete(next.Id); // restore the zero state for the restart half below

        // And the state survives a daemon restart: the active pointer was
        // cleared, and boot doesn't resurrect a profile out of nothing.
        _repo.Dispose();
        var store2 = new FileProfileStore(_dir);
        _repo = new FileProfileRepository(_dir, store2);
        _repo.List().Profiles.Should().BeEmpty();
        _repo.ActiveId.Should().BeNull();
    }

    [Test]
    public void Rename_updates_the_meta() {
        var id = _repo.ActiveId!.Value;
        _repo.Rename(id, "  Backyard  ").Should().BeTrue();
        _repo.List().Profiles.Single(p => p.Id == id).Name.Should().Be("Backyard");
    }

    [Test]
    public void Create_caps_an_overlong_name() {
        var meta = _repo.Create(new string('x', 500), settings: null, makeActive: false);
        meta.Name.Length.Should().BeLessThanOrEqualTo(120);
    }

    [Test]
    public void Load_ignores_foreign_json_files_and_sets_aside_unparseable_ones() {
        var profilesDir = Path.Combine(_dir, "profiles");
        // A non-GUID-named JSON a future feature might drop alongside the profiles.
        File.WriteAllText(Path.Combine(profilesDir, "index.json"), "{\"some\":\"thing\"}");
        // A GUID-named file whose contents don't parse as a StoredProfileDto.
        var badId = Guid.NewGuid().ToString("N");
        var badPath = Path.Combine(profilesDir, badId + ".json");
        File.WriteAllText(badPath, "not json");

        var log = new CapturingLogger();
        using var repo2 = new FileProfileRepository(_dir, _store, log);
        // Only the seeded "Default" profile is recognized; the foreign file is ignored.
        repo2.List().Profiles.Should().ContainSingle().Which.Name.Should().Be("Default");
        File.Exists(Path.Combine(profilesDir, "index.json")).Should().BeTrue();
        // The unparseable GUID-named file is set aside, once.
        File.Exists(badPath).Should().BeFalse();
        Directory.EnumerateFiles(profilesDir, badId + ".json.corrupt*").Should().ContainSingle()
            .Which.Should().MatchRegex(@"\.json\.corrupt\.\d+$");
        log.Warnings.Should().ContainSingle(w => w.Contains(badId));
    }

    [Test]
    public void Corrupt_profile_file_is_reported_once_with_id_original_and_set_aside_path() {
        var id = Guid.NewGuid();
        var path = Path.Combine(_dir, "profiles", id.ToString("N") + ".json");
        File.WriteAllText(path, "not json");

        using var repo2 = new FileProfileRepository(_dir, _store);

        var report = repo2.SetAsideFiles.Should().ContainSingle().Subject;
        report.Id.Should().Be(id);
        report.OriginalPath.Should().Be(path);
        report.SetAsidePath.Should().MatchRegex(@"\.json\.corrupt\.\d+$");
        File.Exists(report.SetAsidePath).Should().BeTrue();

        using var repo3 = new FileProfileRepository(_dir, _store);
        repo3.SetAsideFiles.Should().BeEmpty("the file no longer matches *.json");
    }

    [Test]
    public void Good_profile_files_report_nothing_set_aside() {
        using var repo2 = new FileProfileRepository(_dir, _store);
        repo2.SetAsideFiles.Should().BeEmpty();
    }

    [Test]
    public void Set_aside_that_fails_to_rename_reports_nothing() {
        if (OperatingSystem.IsWindows()) Assert.Ignore("needs a read-only directory (POSIX mode bits)");
        var profiles = Path.Combine(_dir, "profiles");
        var path = Path.Combine(profiles, Guid.NewGuid().ToString("N") + ".json");
        File.WriteAllText(path, "not json");
        var mode = File.GetUnixFileMode(profiles);
        File.SetUnixFileMode(profiles, UnixFileMode.UserRead | UnixFileMode.UserExecute);
        try {
            // Root ignores the mode bits, so the rename would succeed: nothing to prove here.
            try {
                File.WriteAllText(Path.Combine(profiles, "probe"), "x");
                Assert.Ignore("directory permissions are not enforced for this user");
            } catch (UnauthorizedAccessException) { }

            using var repo2 = new FileProfileRepository(_dir, _store);
            repo2.SetAsideFiles.Should().BeEmpty();
            File.Exists(path).Should().BeTrue("the rename failed, the file stays");
        } finally {
            File.SetUnixFileMode(profiles, mode);
        }
    }

    [Test]
    public void Load_ignores_a_file_whose_name_mismatches_its_meta_id() {
        // Create a real profile, then rename its file to a different GUID so the filename
        // no longer matches the stored Meta.Id — Load must skip it (the guard against a
        // foreign file that happens to deserialize).
        var extra = _repo.Create("Extra", settings: null, makeActive: false);
        var profilesDir = Path.Combine(_dir, "profiles");
        File.Move(
            Path.Combine(profilesDir, extra.Id.ToString("N") + ".json"),
            Path.Combine(profilesDir, Guid.NewGuid().ToString("N") + ".json"));

        using var repo2 = new FileProfileRepository(_dir, _store);
        repo2.List().Profiles.Should().ContainSingle().Which.Name.Should().Be("Default");
    }

    [Test]
    public void Live_put_mirrors_into_the_active_profile_file() {
        SetLatitude(33);
        var id = _repo.ActiveId!.Value;
        _repo.GetProfile(id)!.Settings.Site.LatitudeDeg.Should().Be(33);
    }

    [Test]
    public void ReadFile_backfills_null_sections_from_an_older_saved_snapshot() {
        // A profile saved before newer sections existed: its JSON simply lacks
        // those keys, so they deserialize to null. Simulate by rewriting the
        // seeded profile's file with a snapshot that carries ONLY a site section.
        var id = _repo.ActiveId!.Value;
        var path = Path.Combine(_dir, "profiles", id.ToString("N") + ".json");
        File.Exists(path).Should().BeTrue("the seeded profile persists to disk");
        var meta = System.Text.Json.JsonDocument.Parse(File.ReadAllText(path))
            .RootElement.GetProperty("meta").GetRawText();
        File.WriteAllText(path, $$"""
            {
              "meta": {{meta}},
              "settings": {
                "site": { "site_name": "Old Yard", "latitude_deg": 12.5 }
              }
            }
            """);

        var stored = _repo.GetProfile(id)!;

        // The section that WAS present survives...
        stored.Settings.Site.SiteName.Should().Be("Old Yard");
        stored.Settings.Site.LatitudeDeg.Should().Be(12.5);
        // ...and every missing section is back-filled instead of shipping null on
        // the wire (GET /profiles/{id}, profile-share export) or NRE'ing consumers.
        stored.Settings.CameraElectronics.Should().NotBeNull();
        stored.Settings.Optics.Should().NotBeNull();
        stored.Settings.FilterSet.Should().NotBeNull();
        stored.Settings.FilterSet.Filters.Should().NotBeNull();
        stored.Settings.FilterWheelLabels.Should().NotBeNull();
        stored.Settings.Notifications.Should().NotBeNull();
        stored.Settings.SafetyPolicies.Should().NotBeNull();
        stored.Settings.StretchDefaults.Should().NotBeNull();
        stored.Settings.StretchDefaults.ManualDefaultParams.Should().NotBeNull();
        stored.Settings.ImagingDefaults.Should().NotBeNull();
        stored.Settings.Storage.Should().NotBeNull();
        stored.Settings.Filenames.Should().NotBeNull();
        stored.Settings.Autofocus.Should().NotBeNull();
        stored.Settings.PlateSolve.Should().NotBeNull();
        stored.Settings.DiagnosticsMode.Should().NotBeNull();
        stored.Settings.Phd2.Should().NotBeNull();
        stored.Settings.EquipmentConnection.Should().NotBeNull();
    }

    [Test]
    public void ReadFile_backfills_a_snapshot_that_is_entirely_missing() {
        // Pathological hand-edited file: no settings object at all.
        var id = _repo.ActiveId!.Value;
        var path = Path.Combine(_dir, "profiles", id.ToString("N") + ".json");
        var meta = System.Text.Json.JsonDocument.Parse(File.ReadAllText(path))
            .RootElement.GetProperty("meta").GetRawText();
        File.WriteAllText(path, $$"""{ "meta": {{meta}} }""");

        var stored = _repo.GetProfile(id)!;

        stored.Settings.Should().NotBeNull();
        stored.Settings.Site.Should().NotBeNull();
        stored.Settings.CameraElectronics.Should().NotBeNull();
    }

    [Test]
    public void Reopen_restores_the_active_profile_into_the_live_store() {
        var b = _repo.Create("B", settings: null, makeActive: true);
        SetLatitude(77);
        _repo.Dispose();

        // A fresh store+repo over the same dir must come back up on profile B at lat 77.
        var store2 = new FileProfileStore(_dir);
        using var repo2 = new FileProfileRepository(_dir, store2);
        repo2.ActiveId.Should().Be(b.Id);
        store2.GetSiteSettings().LatitudeDeg.Should().Be(77);

        // Re-init the SetUp fields so TearDown disposes the live objects.
        _repo = new FileProfileRepository(_dir, store2);
    }

    [Test]
    public void Permanent_pier_round_trips_through_the_store_and_defaults_false() {
        _store.GetSiteSettings().PermanentPier.Should().BeFalse("off until someone sets it");
        _store.PutSiteSettings(_store.GetSiteSettings() with { PermanentPier = true });
        _repo.Dispose();

        var store2 = new FileProfileStore(_dir);
        using var repo2 = new FileProfileRepository(_dir, store2);
        store2.GetSiteSettings().PermanentPier.Should().BeTrue();
        _repo = new FileProfileRepository(_dir, store2);
    }

    [Test]
    public void A_site_block_written_before_permanent_pier_existed_loads_false() {
        const string old = """
            {"site_name":"Old","latitude_deg":-33.856784,"longitude_deg":151.215297,"elevation_m":42,
             "time_zone":"UTC","use_custom_horizon":false,"default_horizon_altitude_deg":20,"bortle_class":4,
             "typical_seeing_arcsec":2,"twilight_definition":"astronomical"}
            """;
        var site = System.Text.Json.JsonSerializer.Deserialize(old, OpenAstroAra.Server.AraJsonSerializerContext.Default.SiteSettingsDto);
        site!.PermanentPier.Should().BeFalse();
        System.Text.Json.JsonSerializer.Serialize(site with { PermanentPier = true }, OpenAstroAra.Server.AraJsonSerializerContext.Default.SiteSettingsDto)
            .Should().Contain("\"permanent_pier\":true");
    }
}