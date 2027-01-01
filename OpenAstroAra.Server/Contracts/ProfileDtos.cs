#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts;

/// <summary>
/// §37 profile-section DTOs. Phase 12h.6a wires the first section
/// (imaging-defaults) end-to-end (server-side store + endpoints); other
/// sections follow in 12h.6b-N, one per WILMA settings panel.
///
/// Mirrors the WILMA client's <c>ImagingDefaults</c> model
/// (<c>lib/state/settings/imaging_defaults_state.dart</c>) field-for-field.
/// The §69 default-is-no-tooltip principle on the client side determined
/// which fields exist; the server stores whatever the client sends.
/// </summary>
public sealed record ImagingDefaultsDto(
    int ExposureSeconds,
    int Gain,
    int Offset,
    int Bin,
    string FrameKind,
    double CoolerTargetC,
    double CoolerRampCPerMin,
    bool WarmupAtSessionEnd);

/// <summary>
/// §29 storage settings (save directory + file format + compression +
/// filename template). `FileFormat` is `fits` or `xisf`; `Compression` is
/// `off` or `zstd` — lossless Zstandard with byte shuffling, applied only to
/// XISF (FITS is always written uncompressed: PixInsight cannot open
/// tile-compressed FITS). #1148: the retired `fits_rice`/`fits_gzip` formats
/// are read as `fits` and the legacy `rice`/`gzip` compression values as
/// `zstd` (see <see cref="Services.StorageFormatTokens"/>). Both are strings
/// on the wire (matches the §60.6 enum-as-string convention used everywhere
/// else); the client maps them back to its `StorageFileFormat` +
/// `StorageCompression` enums.
/// </summary>
public sealed record StorageSettingsDto(
    string SaveDirectory,
    string FileFormat,
    string Compression,
    string FilenameTemplate,
    // §29 disk-space monitor thresholds (whole GiB of free space on the save volume). Optional ctor defaults
    // so a profile.json written before these fields existed still deserializes (System.Text.Json source-gen
    // uses the default for a missing key). The monitor reads these live; DiskSpaceMonitor falls back to its own
    // 10/2 defaults if a stored pair is non-positive or inverted.
    int MinFreeDiskWarnGb = 10,
    int MinFreeDiskCriticalGb = 2,
    // §43-2b — how many backup snapshots to keep under {profileDir}/backups/. After every successful
    // create, older snapshots beyond this count are pruned (zip + manifest, oldest first). 0 = keep
    // everything (the pre-retention behaviour). Optional ctor default so older profile.json files
    // still deserialize.
    int BackupRetentionCount = 20,
    // §42.5 — how many days of fault-log rows (the faults table) the daemon keeps. FaultLogRetentionService
    // deletes rows detected before now − days two minutes after start, then once a day. 0 = keep everything (#1145).
    // Optional ctor default so older profile.json files still deserialize.
    int FaultLogRetentionDays = 90);

/// <summary>
/// §54 notifications settings — channel toggles + per-channel tokens +
/// trigger toggles. Token fields are stored as plain strings here for
/// v0.0.1 simplicity; Phase 14 hardening will swap to either a
/// secret-ref by name (read from systemd-creds or similar) or
/// at-rest encryption per §40.
/// </summary>
public sealed record NotificationsSettingsDto(
    bool InAppBanner,
    bool OsDesktop,
    bool SoundAlert,
    string PushoverToken,
    string TelegramBotToken,
    bool OnSequenceComplete,
    bool OnSequencePaused,
    bool OnCriticalDiagnostic,
    bool OnSafetyEvent,
    bool OnAutofocusFailed,
    bool OnPlateSolveFailed,
    bool OnDiskSpaceLow,
    // §54 push channels (v0.1.0 fence lifted 2026-07-06) — both services need TWO values:
    // Pushover an application token (PushoverToken above) + the USER key; Telegram a bot token
    // (TelegramBotToken above) + the CHAT id. A channel sends only when both of its values are
    // non-empty. Optional ctor defaults keep an older profile.json deserializing.
    string PushoverUserKey = "",
    string TelegramChatId = "");

/// <summary>
/// §37.12 site preferences — location + horizon + observing conditions.
/// `TwilightDefinition` is one of `civil`/`nautical`/`astronomical` on the
/// wire (snake_case lower for enums per §60.6).
/// </summary>
public sealed record SiteSettingsDto(
    string SiteName,
    double LatitudeDeg,
    double LongitudeDeg,
    double ElevationM,
    string TimeZone,
    bool UseCustomHorizon,
    double DefaultHorizonAltitudeDeg,
    int BortleClass,
    double TypicalSeeingArcsec,
    string TwilightDefinition,
    // §37.5 screen 16 — whole-run ceiling in minutes (0 = no limit, the playbook
    // default; the ctor default keeps an older profile.json deserializing). The
    // sequencer's runtime-cap watchdog stops a run gracefully once it has been
    // running this long — enforcement-first: the field ships with that consumer.
    int MaxSequenceRuntimeMin = 0,
    // §37.5 screen 16 — the ADVISORY altitude (playbook default 30°; 0 disables).
    // Distinct from DefaultHorizonAltitudeDeg (the hard floor): targets below the
    // hard floor are excluded, targets that never CLEAR this soft mark are still
    // listed but Tonight's Sky tags them so soft, low-elevation detail is an
    // informed choice, not a surprise. Advisory-only — never a score input.
    double SoftWarningAltitudeDeg = 30,
    // §29.2 — what goes in the FITS OBSERVER header. Optional ctor default
    // keeps older profile.json deserializing.
    string ObserverName = "",
    // Measured sky brightness in mag/arcsec² (an SQM meter reading or a
    // lightpollutionmap value). 0 = not measured — planning derives the sky
    // from BortleClass instead. When set (~16–22.2 for real skies) it
    // overrides the coarse Bortle lookup in the client's exposure math.
    double SqmMagPerArcsec2 = 0,
    // #1565 — the mount sits on a permanent pier and stays polar aligned, so Simple Mode's Night Setup skips polar
    // alignment. Ctor default false keeps an older profile.json deserializing. Read by the client's Simple Mode switch.
    bool PermanentPier = false);

/// <summary>§36 custom terrain horizon — one skyline vertex: the sky altitude at an
/// azimuth (compass degrees, 0 = north, clockwise). The profile stores the user's
/// measured skyline; consumers interpolate between vertices (wrapping 360→0).</summary>
public sealed record CustomHorizonPointDto(double AzimuthDeg, double AltitudeDeg);

/// <summary>§36 custom terrain horizon profile. Empty <see cref="Points"/> = none
/// entered — consumers fall back to the flat
/// <see cref="SiteSettingsDto.DefaultHorizonAltitudeDeg"/> even when
/// <see cref="SiteSettingsDto.UseCustomHorizon"/> is on (and flag it, see
/// HorizonDto.CustomHorizonIgnored). Points are stored sorted by azimuth; the PUT
/// endpoint sorts and validates. Location-revealing terrain data: stripped on
/// §70 profile share like the site coordinates.</summary>
public sealed record CustomHorizonDto(IReadOnlyList<CustomHorizonPointDto> Points);

/// <summary>§30.7.4 — one calibration-validity record: whether the artifact is currently
/// trusted and when it was last (re)built. Daemon-owned derived state, not a user setting;
/// <c>Valid=false</c> with a null timestamp is "never built".</summary>
public sealed record GuiderCalibrationEntryDto(
    bool Valid = false,
    DateTimeOffset? LastBuiltAt = null);

/// <summary>#2361 — how the main camera stood on the sky in a plate solve: its position angle (from north through east),
/// the declination of the picture and whether the picture was mirrored. An off-axis guider turns with this camera.
/// Daemon-owned derived state.</summary>
public sealed record CameraAngleDto(double PositionAngleDeg, double DecDeg, bool Mirrored);

/// <summary>The Checklist's Guiding step: when a guider calibration or a Guiding Assistant run was made, on which
/// guide rig (guide camera, guide optics, guider mount: <c>GuidingRigKey</c>), where the mount pointed (Dec) and,
/// for an off-axis guider, the rotator's angle then. <c>CameraAngle</c>: the last camera angle known when the guider
/// calibrated (#2361); null = none was known, a later look did not match, or an older server wrote the record.
/// <c>UnderWrongPierSide</c>: the mount's driver named the wrong pier side when the guider calibrated, so the guider stored the
/// calibration under that side (#2355); null = not known. Daemon-owned derived state.
/// <para>A Guiding Assistant record of 10 minutes or more also keeps the drift-based polar error the guider measured
/// (<c>DriftPolarErrorArcmin</c>, a lower bound when <c>DriftPolarLowerBound</c>), how long it sampled
/// (<c>DriftSeconds</c>), when (<c>DriftAtUtc</c>) and at which Dec; a shorter run keeps the last long run's.</para></summary>
public sealed record GuidingTuneRecordDto(
    DateTimeOffset AtUtc,
    string RigKey,
    double? DecDeg = null,
    double? RotatorDeg = null,
    double? DriftPolarErrorArcmin = null,
    bool? DriftPolarLowerBound = null,
    double? DriftSeconds = null,
    DateTimeOffset? DriftAtUtc = null,
    double? DriftDecDeg = null,
    CameraAngleDto? CameraAngle = null,
    bool? UnderWrongPierSide = null);

/// <summary>§30.7.4 calibration-state block, guider slice (e-4b-2): the §63.6 dark-library and
/// defect-map builds stamp their entry on completion, so "when did I last build darks for this
/// rig?" is answerable from the profile instead of the guider daemon's filesystem. Future §30.7
/// subsystems (smart_focus, backlash, phd2_cal, …) extend this record; the §63.7
/// equipment-change invalidation flips <c>Valid</c> back to false.</summary>
/// <para>The Checklist's Guiding step adds two records: the night's guider calibration and the last
/// Guiding Assistant run, each with the guide rig it was made on (<see cref="GuidingTuneRecordDto.RigKey"/>).
/// Null = none yet. A new guide camera or mount drops both.</para>
/// <para><c>GuideDarks</c>: the guide darks Ara built per binning (<see cref="GuideDarksRecordDto"/>); null = none.</para>
/// <para><c>CameraAngle</c>: how the main camera stood at the last look, kept for an off-axis guider only (#2361). When it
/// differs from the angle in <c>GuiderCalibration</c>, the camera turned after the guider calibrated.</para>
/// <para><c>GuideScopeCap</c>: the cap a person put on for the guide darks, until the guide camera sees light (#2438).</para>
public sealed record CalibrationStateDto(
    GuiderCalibrationEntryDto DarkLibrary,
    GuiderCalibrationEntryDto DefectMap,
    GuidingTuneRecordDto? GuiderCalibration = null,
    GuidingTuneRecordDto? GuidingAssistant = null,
    GuideDarksRecordDto? GuideDarks = null,
    CameraAngleDto? CameraAngle = null,
    GuideScopeCapDto? GuideScopeCap = null) {

    /// <summary>The never-calibrated default (both entries invalid, no timestamps).</summary>
    public static CalibrationStateDto Empty { get; } = new(new GuiderCalibrationEntryDto(), new GuiderCalibrationEntryDto());
}

/// <summary>#2438 — the cap a person put on the guide scope for the guide darks, and what a covered frame looked like then:
/// its size and the level of a 0.5 s and a 4 s exposure, with the noise of one pixel (ADU). A <c>Width</c> of 0 means that this
/// is not known. <c>SaidOff</c>: the person said that the cap is off, and the guide camera saw no light yet.</summary>
public sealed record GuideScopeCapDto(
    DateTimeOffset PutOnUtc,
    string? CameraKey,
    int Gain,
    int Width = 0,
    int Height = 0,
    int ShortLevel = 0,
    int LongLevel = 0,
    double Noise = 0,
    bool SaidOff = false);

/// <summary>#1267 item 5 — one target the user prepared: typed by coordinates or resolved by name, with the
/// J2000 position, the names it answers to and where it came from (<c>typed</c>, <c>index</c>, <c>cache</c>,
/// <c>simbad</c>). Kept in the profile so a target prepared at home is on the list at the dark site.</summary>
public sealed record SavedTargetDto(
    string Name,
    IReadOnlyList<string> Aliases,
    double RaDeg,
    double DecDeg,
    string Source,
    DateTimeOffset SavedUtc,
    bool TypedAsJNow = false);

/// <summary>#1267 item 5 — the profile's recent and saved targets, newest first. Client-authored: the client
/// replaces the whole list (<c>PUT /profile/saved-targets</c>); the daemon validates and caps it.</summary>
public sealed record SavedTargetsDto(IReadOnlyList<SavedTargetDto> Targets) {

    /// <summary>Nothing saved.</summary>
    public static SavedTargetsDto Empty { get; } = new([]);
}

/// <summary>#1362 — one Alpaca device the profile last saw in a gear slot: its <c>UniqueID</c> and name
/// from the server's <c>configureddevices</c>, and when it was last observed. Daemon-owned, written by the
/// connect-time reconcile; the client never writes it.</summary>
public sealed record DeviceIdentityDto(
    string UniqueId,
    string Name,
    DateTimeOffset SeenUtc);

/// <summary>#1362 equipment-identity block: the last-seen Alpaca identity per gear slot, keyed by the slot
/// token (<c>camera</c>, <c>guidecamera</c>, <c>telescope</c>, <c>focuser</c>, <c>filterwheel</c>,
/// <c>rotator</c>, …). A connect whose <c>UniqueID</c> differs from the stored one is a gear change: the
/// user is told in the inbox and the derived calibrations that depended on the old device are cleared.</summary>
public sealed record EquipmentIdentityDto(IReadOnlyDictionary<string, DeviceIdentityDto> Devices) {

    /// <summary>Nothing observed yet.</summary>
    public static EquipmentIdentityDto Empty { get; } = new(new Dictionary<string, DeviceIdentityDto>());
}

/// <summary>
/// §29.2 filenames settings — date-token separator + dark/bias
/// compression toggle. (The main filename template + format live in
/// <see cref="StorageSettingsDto"/>; this section covers what the storage
/// panel doesn't.) `DateSeparator` is `forward_slash`/`underscore`/`dash`
/// on the wire (snake_case for compound names per §60.6).
/// `CompressDarksAndBias` (#1148): with XISF and compression off, dark and
/// bias frames are still written Zstandard-compressed; it has no effect on
/// FITS, which is always uncompressed.
/// </summary>
public sealed record FilenamesSettingsDto(
    string DateSeparator,
    bool CompressDarksAndBias,
    // §29.2 — which optional FITS header groups get written. All default on
    // (a rich header is the right default); each is a deliberate off-switch,
    // most notably Site: coordinates in a shared frame reveal where you live.
    // Optional ctor defaults keep older profile.json deserializing.
    bool HeaderSite = true,
    bool HeaderOptics = true,
    bool HeaderTemperature = true,
    bool HeaderWeather = true,
    bool HeaderIdentity = true,
    // Sun/moon altitude + moon phase. Its own switch (not part of Site)
    // because the numbers are DERIVED from the site coordinates — celestial
    // geometry at a timestamp constrains where a frame was taken, so turning
    // Site off for privacy should be able to silence this too.
    bool HeaderEphemeris = true);

/// <summary>
/// §35 safety policies — unsafe-weather + meridian-flip + altitude-limit
/// + guider-lost reaction config. All enum values are snake_case strings
/// on the wire (e.g. <c>pause_and_park</c>, <c>skip_target</c>).
/// </summary>
public sealed record SafetyPoliciesDto(
    string OnUnsafe,
    bool AutoResumeWhenSafe,
    int ResumeDelayMin,
    bool MeridianFlipAuto,
    int MeridianPauseMin,
    bool MeridianRecenter,
    bool MeridianRecalGuider,
    // Unused (#1589): no daemon code reads it, and the client no longer shows it. It stays on the
    // wire so older clients and profile files keep round-tripping; it is to be removed later.
    string OnAltitudeLimit,
    bool ParkIfNoMoreTargets,
    string OnGuiderLost,
    int GuiderRetryTimeoutSec,
    bool SkipTargetIfRecoveryFails,
    // §29 — action when the §29 disk-space monitor hits the critical threshold: "warn" (default — the diagnostic
    // + notification only), "pause" (#1185 — suspend any running sequence and refuse new frames until space is
    // freed and the run resumed) or "abort" (halt any running sequence).
    // Optional ctor default so a profile.json predating this field still deserializes.
    string OnDiskSpaceCritical = "warn",
    // §58.9 unattended flip safety — the pre-flip flight check (endpoint-altitude / mount-health /
    // required-equipment gates) + the in-slew watchdog (stall / timeout / pier-side-unchanged hard
    // fail). Default ON: the layers protect a sleeping user and cost nothing when everything is
    // healthy. A rig whose driver misreports pier side turns MeridianUseSideOfPier off instead and
    // keeps these on. Optional ctor defaults keep an older profile.json deserializing.
    // §48.2 — the sequence-start "capture calibration tonight?" behaviour:
    // "ask" (default — WILMA prompts each run) | "panel_at_end" | "sky_at_twilight"
    // | "never". Optional ctor default keeps an older profile.json deserializing.
    string CalibrationCaptureDefault = "ask",
    bool FlipSafetyEnabled = true,
    // §58.9 — the expected flip-slew duration (seconds). Alpaca has no slew-duration estimate API,
    // so this profile figure stands in for the spec's "mount estimate": the Layer-2 watchdog's hard
    // timeout is min(3 × this, 5 minutes).
    int ExpectedFlipSlewSeconds = 90,
    // §58.8 — the first-flip confirmation safety net: false (a fresh profile / a changed rig)
    // means EVERY flip announces itself with a critical notification and a 60 s
    // proceed-on-timeout window instead of flipping silently — the one failure mode that
    // actually breaks gear is a new profile with a wrong pause value flipping the OTA into
    // the tripod. #1589: set true only by the user (POST /safety/first-flip/confirm), after a
    // flip ran to the end and was recorded in FirstFlipCompletedUtc; until then every flip
    // announces. Reset to false when the optics train changes (the ARA equivalent of the
    // spec's "equipment change in the profile" — see FileProfileStore.PutOpticsSettings).
    bool FirstFlipConfirmed = false,
    // §58.10 — bump equipment-impacting notification severities one level (Warning→Error,
    // Error→Critical) while the site sits in astronomical darkness, so the §35.5 alarm
    // behaviour engages earlier for a sleeping user. Default ON per the spec's unattended
    // posture; see UnattendedSeverity.
    bool UnattendedEscalation = true,
    // §58.12 — when a run suspends awaiting the user (PausedAwaitingUser) and nobody responds
    // within the wait window, gracefully shut the rig down (stop guider → park → disconnect →
    // warm cooler → disconnect camera; see UnattendedShutdownService). Default ON: the spec
    // allows disabling but flags it as not recommended.
    bool UnattendedShutdownEnabled = true,
    // §58.12 — the unattended wait before the shutdown executes. New profiles get 30 min, long
    // enough for a user who stepped outside to come back (10 was too short, #1712); a stored
    // profile keeps its own value; 5 suits battery rigs.
    int UnattendedShutdownWaitMinutes = 30,
    // §35.1 — granular weather-threshold triggers over the connected ObservingConditions
    // device. Default OFF: a rig that upgrades must not surprise-park because its weather
    // station reads breezy. When enabled, a breached threshold makes conditions UNSAFE and
    // the single on_unsafe policy above reacts — thresholds decide WHEN, on_unsafe decides
    // WHAT (per-trigger actions deferred; see PORT_DECISIONS 2026-07-07). Null-tolerant:
    // a sensor the device doesn't report skips its check. Optional ctor defaults keep an
    // older profile.json deserializing.
    bool WeatherTriggersEnabled = false,
    // Sustained wind OR gust above this (km/h) is a breach.
    int MaxWindKmh = 36,
    // Relative humidity above this (%) is a breach.
    int MaxHumidityPct = 85,
    // Ambient-minus-dew-point below this (°C) is a breach — optics are about
    // to fog. Needs both temperature and dew point from the device.
    double MinDewDeltaC = 2.0,
    // §48.7 flat_panel — the auto-exposure flat set the §39.5 generator emits
    // (FlatPanelFlats leaves read these; enforcement-first, shipped with the §48.3
    // instruction). Optional ctor defaults keep an older profile.json deserializing.
    // Superseded by FlatTargetPercent for panel flats (kept so older profiles and clients round-trip).
    int FlatTargetAdu = 30000,
    // Acceptable deviation from the target, percent.
    double FlatTargetAduTolerancePct = 5,
    // Saved FLAT frames per filter.
    int FlatFramesPerFilter = 30,
    // Append a ParkScope step after the flats the night's run starts on its own (end-of-session
    // auto flats). Off by default: mount motion is opt-in. Flats started from the Calibration
    // dialog ask every time instead.
    bool PostFlatParkMount = false,
    // §48.7 sky_flat — the twilight sky-flat variant the §39.5 generator emits for
    // "sky_at_twilight" (SkyFlats leaves + the WaitForSunAltitude/SlewScopeToAltAz
    // envelope). Optional ctor defaults keep an older profile.json deserializing.
    // Mean-ADU target for the sky probe (dimmer than the panel target — twilight drifts).
    int SkyFlatTargetAdu = 25000,
    // Saved FLAT frames per filter for the sky variant.
    int SkyFlatFramesPerFilter = 20,
    // The flat-friendly sky patch, degrees (east in the morning — away from the rising sun's
    // gradient; §48.9 tracks computing this per-twilight).
    double SkyFlatTargetAzimuth = 90,
    double SkyFlatTargetAltitude = 75,
    // §48.4 bail-outs: stop when the sky reads over this at the minimum exposure…
    double SkyFlatStopAtMaxAdu = 50000,
    // …or under this at the maximum exposure.
    double SkyFlatStopAtMinAdu = 5000,
    // Sun altitude (deg) the sequence waits for before starting sky flats. -9 (mid nautical
    // twilight, sky bright enough to reach the target within the exposure bounds) rather than
    // the playbook prose's astronomical twilight (-18, still dark enough for imaging). The plan
    // reads a value above -1 as -1 (CalibrationSequenceBuilder.MorningWaitSunDeg).
    double SkyFlatSunAltitude = -9,
    // §42.2/§42.3 — equipment-fault reaction policies (FaultPolicyMatrix resolves these into a
    // plan; FaultReactionService executes it). Optional ctor defaults keep an older profile.json
    // deserializing. Master switch for the §42.3 hot-reconnect ladder (0/5/15/30/60 s, five
    // attempts); off = a lost device goes straight to its policy's terminal action.
    bool HotReconnectEnabled = true,
    // Camera lost mid-session: "reconnect_then_pause" (default) | "pause" | "notify_only".
    string OnCameraLost = "reconnect_then_pause",
    // Mount lost: "reconnect_then_abort_park" (default) | "reconnect_then_pause" | "pause"
    // | "notify_only". The give-up park is best-effort — a mount that never reconnected
    // usually can't park either, but trying costs nothing and covers driver-side drops.
    string OnMountLost = "reconnect_then_abort_park",
    // Tracking silently dropped (§42.4 emits the fault; the reaction handles the kind from
    // day one): "reenable_then_pause" (default) | "pause" | "notify_only".
    string OnTrackingLost = "reenable_then_pause",
    // §42.4 — value-based ISwitch read-back tolerance, percent of the port's min/max range
    // (a boolean port's range is 1, so 5% catches a commanded-ON/read-OFF flip). A written
    // port whose read-back stays outside this band past the settle window publishes a
    // value_mismatch fault. Optional ctor default keeps an older profile.json deserializing.
    double SwitchValueTolerancePct = 5.0,
    // §58.4 step 3 / §58.6 (#1138) — re-focus after the flip: "always" | "if_temp_drifted" (default:
    // only when the focuser temperature moved more than the threshold since the session's last
    // autofocus, or there was none) | "never". Optional so an older profile.json keeps deserializing.
    string MeridianRefocus = "if_temp_drifted",
    double MeridianRefocusTempThresholdC = 2.0,
    // §58.4 step 4 / §58.6 — how guiding comes back after the flip: "auto_restore" (default — the
    // guider's own restore with the reverse-Dec flag, ~30 s) | "full" (a full recalibration, 5–10 min)
    // | "skip" (do not resume guiding). Supersedes the MeridianRecalGuider bool, which stays for the
    // wire's sake (true ≡ not "skip"). NULL (a profile.json or a client from before this field) keeps
    // the pre-field behaviour exactly: guiding is restored when a guider is connected, and the bool
    // alone says whether the flight check requires one — so a rig that had switched the
    // re-calibration off keeps flipping without a guider (review of #1320).
    string? MeridianGuiderRecal = null,
    // §58.10 — an explicit unattended window, site-local "HH:mm" start and end (wrapping past
    // midnight), for a schedule the sun does not describe (a remote observatory in another time
    // zone, a daytime-sleeping operator). Both null/blank (default) = computed from the sun
    // (astronomical darkness, see UnattendedSeverity).
    string? UnattendedWindowStart = null,
    string? UnattendedWindowEnd = null,
    // Panel flats aim for this share of the camera's own full scale (its MaxADU, so 12-, 14- and
    // 16-bit cameras all land mid-range), measured as the median of the frame's central area.
    double FlatTargetPercent = 50,
    // #2044 — the automatic flip's window after the meridian, NINA's MinutesAfterMeridian (the earliest flip) and
    // MaxMinutesAfterMeridian (the latest). The mount does not track through the meridian in between: MeridianPauseMin
    // (never 0 since #1589) stops it before the meridian, and the flip slew goes MinutesAfterMeridian past it
    // (MeridianFlipTrigger.FlipWindow). The defaults are NINA's, so an older profile keeps flipping as it did.
    int MinutesAfterMeridian = 5,
    int MaxMinutesAfterMeridian = 10,
    // #2044 — with the flip off: the minutes before the meridian at which MeridianStopWatch stops tracking and
    // pauses the run. Null (or 0) = off: the mount tracks through the meridian.
    int? StopBeforeMeridianMin = null,
    // §58.8 (#1589) — the profile's last meridian flip that ran to the end while the profile was
    // not confirmed: when it completed (UTC) and whether the mount reported a pier-side change
    // (false = the mount reported an unknown pier side, the same one with flip safety off, or
    // MeridianUseSideOfPier is off; with flip safety on and the pier side in use, one
    // that stayed the same fails the flip and records nothing). Daemon-owned like FirstFlipConfirmed: only the flip executor writes them,
    // POST /safety/first-flip/confirm needs them, and re-arm, a share and an optics change clear
    // them. Optional ctor defaults keep an older profile.json deserializing.
    DateTimeOffset? FirstFlipCompletedUtc = null,
    bool FirstFlipPierSideChanged = false,
    // #1589 — the clearance limit: the highest altitude (degrees) this rig may point at before the
    // camera, rotator or tube can reach the pier or tripod. Off by default (D9): a profile that
    // upgrades keeps its old behaviour. On: a GoTo (REST, sequence, Center, the meridian flip) to a
    // target at or above it is refused, and MountClearanceWatch stops guiding and tracking and pauses
    // the run when the mount tracks up to it. One value per profile: it does not follow the rotator
    // angle. Optional ctor defaults keep an older profile.json deserializing.
    bool ClearanceLimitEnabled = false,
    double ClearanceMaxAltitudeDeg = 80,
    // #1589 — NINA's "Use Telescope Side Of Pier" (IMeridianFlipSettings.UseSideOfPier). On (default,
    // and what a profile.json or a PUT without the key reads): the flip trigger trusts the pier side
    // the mount reports, so it skips a flip the mount says is already done and the flip checks the
    // side changed. Off, for a mount whose driver reports the wrong side or derives it from the hour
    // angle: the flip goes by time alone and the reported side is not compared.
    bool MeridianUseSideOfPier = true);

/// <summary>
/// §37.11 autofocus settings — method + sweep params + filter/runtime
/// policies + abort behavior. `Method` is `hfr_v_curve`/
/// `brightest_star_hfr`/`fwhm` on the wire.
/// </summary>
public sealed record AutofocusSettingsDto(
    string Method,
    int Steps,
    int StepSize,
    int ExposureSeconds,
    int Binning,
    string AfFilter,
    bool RunAfterFilterChange,
    double TriggerTempDeltaC,
    double TriggerHfrDriftPct,
    int EveryNHours,
    bool AbortSequenceOnAfFailure,
    bool RestorePositionOnFailure,
    // §59.4/§59.13 — the optical design (`refractor`/`sct`/`mak`/`rc`/`newtonian`/`other`), declared once
    // in the wizard; Smart Focus picks its magnitude key + side-classifier features from it. Trailing
    // default so a pre-§59.4 profile.json deserializes; `other` = assume nothing (pre-§59.4 behavior),
    // and consumers parse via FocusFeatureProfile.Parse (unknown wire values also read as `other`).
    string TelescopeType = "other",
    // §59.8 — size the sweep automatically: from the V half-width the last sweep measured, else half the CFZ
    // when the focuser reports µm/step, else `StepSize` as the wide first sweep. Off = `StepSize` as typed.
    // Trailing default so a pre-existing profile.json reads as auto (the agreed default).
    bool StepSizeAuto = true,
    // #1541 — the focuser's backlash in/out (steps), from the setup wizard. The focuser service adds the one for the
    // new direction to a move that reverses the last one (NINA's Absolute method); 0 = no compensation. A backlash the sweep measured wins.
    int BacklashInSteps = 0,
    int BacklashOutSteps = 0);

/// <summary>
/// §37.10 plate solving settings — engine + search/timeout knobs +
/// centering policy + convergence loop bounds. `Engine` is `astap`/
/// `astrometry_net`/`platesolve2` on the wire.
/// </summary>
public sealed record PlateSolveSettingsDto(
    string Engine,
    string PathOrEndpoint,
    string IndexDownloadPath,
    double SearchRadiusDeg,
    int DownsampleFactor,
    int TimeoutSeconds,
    bool UseBlindFallback,
    bool CenterAfterSlew,
    bool SyncToCoordinates,
    int MaxIterations,
    double ConvergenceToleranceArcsec,
    // #1589 — seconds to wait before trying a failed solve again (NINA's "reattempt delay", which it keeps in
    // minutes and defaults to 2). 0 = try again at once. Null only on the way in: a PUT from an older app that
    // has no such key keeps the stored wait, and an older profile.json heals to 0. GET always serves a number.
    int? RetryDelaySec = null);

/// <summary>
/// §51 diagnostics-mode picker. Single-enum section; wrapped in a DTO
/// for symmetry with other profile sections + to leave room for future
/// per-severity threshold knobs without breaking the wire shape.
/// `Mode` is `notify_only`/`pause_on_critical`/`abort_on_critical`.
/// </summary>
public sealed record DiagnosticsModeDto(string Mode);

/// <summary>
/// §63 PHD2 / guider settings — connection (host/port/profile) +
/// dithering knobs. The §35 meridian-
/// flip re-cal-guider toggle lives in <see cref="SafetyPoliciesDto"/>
/// (crosses §35/§63 boundary, belongs with the rest of meridian
/// behavior).
/// </summary>
public sealed record Phd2SettingsDto(
    string Host,
    int Port,
    string Phd2Profile,
    bool DitherEnabled,
    int DitherEveryNFrames,
    // The dither size in MAIN-camera pixels (what moves between frames, as PHD2 counts it); the daemon turns it
    // into guide-camera pixels with both image scales when it dithers (GuidingUnits.DitherGuidePx).
    double DitherMainPx,
    // The settle tolerance in arc-seconds; a dither widens it to twice the recent guiding RMS, at most 4″, and
    // turns it into guide-camera pixels with the guide image scale (GuidingUnits.SettleGuidePx).
    double SettleArcsec,
    int SettleTimeSec,
    int SettleTimeoutSec,
    // §63.5 guider-engine config — pushed to the guider daemon on connect (guider-e-2). These carry default
    // values so an existing profile.json written before this field set deserializes to the correct PHD2
    // defaults (System.Text.Json uses an optional ctor parameter's default for a missing key) rather than
    // null / 0.0 — otherwise an upgrade would leave aggressiveness at 0 ("never correct") and DecGuideMode null.
    int GuideFocalLength = 0,
    double GuidePixelSize = 0,
    // PHD2's defaults for its default algorithms: RA Hysteresis 0.7, Dec Resist Switch 1.0 (GuidingUnits).
    double RaAggressiveness = 0.7,
    double DecAggressiveness = 1.0,
    double MinimumMove = 0.15,
    string DecGuideMode = "auto",
    // §63.17 guider equipment selection — pushed to the daemon inside the §63.5 disconnected window
    // (set_selected_* / set_alpaca_server are blocked while equipment is connected). Values are the daemon's
    // own choice strings, verbatim from GET /equipment/guider/choices; "" / 0 = unset (not pushed, the daemon
    // keeps its own selection). Optional ctor defaults keep a pre-§63.17 profile.json deserializing.
    string GuiderCamera = "",
    string GuiderCameraId = "",
    // #1308 — the Alpaca UniqueID behind an "Alpaca Camera [host:port/N]" pick ("" = unset); the push
    // re-resolves N from it so an AlpacaBridge renumber cannot hand the guider the imaging camera.
    string GuiderCameraAlpacaUniqueId = "",
    string GuiderMount = "",
    string GuiderAuxMount = "",
    string GuiderRotator = "",
    string GuiderAlpacaHost = "",
    int GuiderAlpacaPort = 0,
    // §63.19 guide setup type: "guide_scope" (user enters the guide scope's focal length + guide-camera
    // pixel size) or "oag" (off-axis guider — the guide focal length is DERIVED client-side from the main
    // optics: focal_length_mm × reducer_factor, per the planning-compute-lives-in-client rule; the server
    // just round-trips the choice and the derived guide_focal_length it receives). Default guide_scope
    // matches the historical behavior of the manual field.
    string GuiderSetupType = "guide_scope",
    // §76.2 — the user's guide exposure RANGE (ms): one choice with two consumers — the dark-library
    // build covers exactly this range and guiding stays within it, so they can never disagree. Persisted
    // here (not just passed to a build) so a later rebuild covers the same range. Defaults match the
    // guider daemon's own (1.0–6.0 s); optional ctor params keep a pre-§76 profile.json deserializing.
    int GuideExposureMinMs = 1000,
    int GuideExposureMaxMs = 6000,
    // The guide exposure itself (ms), pushed with PHD2's runtime-safe set_exposure; 0 = unset (the
    // guider keeps its own). Set from Imaging → Guiding → Tune Guiding; optional so older profiles load.
    int GuideExposureMs = 0,
    // #1156 — Dec minimum move, px. Null = "same as minimum_move" so a profile.json written before the
    // split keeps guiding exactly as it did; the client always sends both.
    double? DecMinimumMove = null,
    // Guide camera gain, percent of the camera's range (0..100), pushed with the guider's set_camera_gain.
    // Defaults to 50: the guider's own 95% buries stars in read noise on a fresh install.
    int GuideCameraGain = 50,
    // The guider profile to select on connect, by the daemon's profile id (from the guider state's
    // Profiles list). Null = Automatic: the guider profile named after the Ara profile (§63.4).
    int? Phd2ProfileId = null,
    // #2518 — who set dec_guide_mode (SettingSetBy). Kept by the daemon: what a client sends here is ignored.
    // Null = not known: a profile from before it was kept, or one from a share. It counts as a person's.
    string? DecGuideModeSetBy = null);

/// <summary>#2518 — who set a guider setting that Ara may also set itself, so that Ara takes back only its own choice.</summary>
public static class SettingSetBy {
    public const string Ara = "ara";
    public const string Person = "person";

    /// <summary>Who set the value after a client's save: the person when the save changed it, else who it was. Pure.</summary>
    public static string? AfterSave<T>(T before, T saved, string? setBy) =>
        EqualityComparer<T>.Default.Equals(before, saved) ? setBy : Person;

    /// <summary>Who set the value after the Guiding Assistant's results were applied: Ara, also when a person pressed Apply, for
    /// they come from a measurement. One that a person had set to the same stays the person's. Pure.</summary>
    public static string? AfterApply<T>(T before, T applied, string? setBy) =>
        setBy == Person && EqualityComparer<T>.Default.Equals(before, applied) ? Person : Ara;
}

/// <summary>
/// §45.12 polar-alignment settings — the routine's knobs. Every field carries its playbook default
/// so a profile.json written before this section deserializes to the documented behavior.
/// <c>Binning</c> 0 = auto (§45.4: the tier for the guide camera's frame size, see
/// <see cref="OpenAstroAra.Server.Services.PolarAlignBinning"/>), 1–4 = the user's override.
/// <c>TargetToleranceArcmin</c> gates the client's [Done] button (the server reports errors
/// regardless); <c>TurnSpreadDeg</c> is the total RA spread of a measurement's points (the align measurement's and the
/// verify measurement's alike): two RA turns of half of it each, or three of a third for a check of four points; <c>CoarseExposureSeconds</c> the main-camera exposure (every measurement with
/// <c>Camera</c> = <c>main</c>);
/// <c>Camera</c> the camera of the measurement and its live loop (<see cref="PolarAlignCameras"/>, #2082);
/// <c>FramesPerPoint</c> the frames averaged at each point of a measurement (1–5, #2082);
/// <c>EastDirection</c> the way a run's RA turns go (null = by hemisphere, <see cref="PolarAlignEastDirection"/>);
/// <c>LoopCadenceMs</c> is the live loop's target period (capture+solve time is inside it).
/// <c>LoopMode</c> is <c>"loop"</c> (re-shoot continuously) or <c>"single"</c> (the adjust phase
/// waits for <c>POST /equipment/polaralign/capture</c> before each frame). The live loop re-reads
/// these settings before every frame, so exposure and mode changes apply mid-run.
/// </summary>
public sealed record PolarAlignSettingsDto(
    double ExposureSeconds = 1.0,
    int Binning = 0,
    double TargetToleranceArcmin = 1.0,
    // 60°: the total RA spread of a measurement's points, two turns of 30° (or three of 20° for a check of four) (NINA's
    // Three Point Polar Alignment spreads 20° in all; a wider spread fits the axis about nine times more surely).
    // Clamped to 20–90°, and cut further when a turn that wide could lift the counterweight above level.
    double TurnSpreadDeg = 60.0,
    int LoopCadenceMs = 1000,
    double SettleSeconds = 2.0,
    string LoopMode = PolarAlignLoopModes.Loop,
    // The main-camera exposure, for a profile whose Camera is main (the pole field is sparse; longer than a guide frame).
    double CoarseExposureSeconds = 3.0,
    // #1971: with a Polar Aligner on the rig, the live stages move its motors after each
    // measurement. Off = the person turns the bolts, as on a rig without one.
    bool PolarAlignerAuto = true,
    // #2082: the camera of the measurement and its live loop (PolarAlignCameras): the guide camera (the default), or the
    // main camera with its own solver at CoarseExposureSeconds. The verify measurement uses it too.
    string Camera = PolarAlignCameras.Guide,
    // #2082: frames per point of a measurement, the mount still, averaged as unit vectors (their rms scatter is logged).
    // A point scattered over 3″ is retaken once; still over, the result is flagged noisy. Clamped to 1–5.
    int FramesPerPoint = 3,
    // The way a run's two RA turns go (NINA's EastDirection): true = a positive motor rate (east by ASCOM's convention),
    // false = a negative one (west), null = by the site's hemisphere (east in the north, west in the south).
    bool? EastDirection = null,
    // Where a run starts (PolarAlignStartModes): "home" (the mount's Home, tube at the pole) or "here" (wherever the
    // user pointed it, for a site with no view of the pole). The last start's choice; a start that names none uses it.
    string StartMode = PolarAlignStartModes.Home);

/// <summary>
/// #1364 — the guider's settings beyond Tune Guiding (profile section <c>guider_advanced</c>, endpoint
/// <c>/api/v1/profile/guider-advanced</c>). Every field is optional: null leaves the guider's own value, so
/// a profile never overwrites a setting it did not set. Kept apart from the PHD2 block so a client that
/// PUTs that block without these fields cannot wipe them. Units are the guider's: ms, px, plain SNR;
/// <c>NoiseReduction</c> is "None" | "2x2 Mean" | "3x3 Median"; algorithms are names from
/// <c>ra_algorithms</c> / <c>dec_algorithms</c> of <c>GET /equipment/guider/advanced</c>. Multi-star is on when null (#1592) and reaches a connected guider through POST /equipment/guider/multi-star/apply (the guider takes
/// it only with its equipment disconnected, so it is refused while guiding); everything else applies on Apply, while guiding.
/// </summary>
public sealed record GuiderAdvancedSettingsDto(
    bool? MultiStarEnabled = null,
    bool? FastRecenter = null,
    bool? TolerateJumps = null,
    double? TolerateJumpsThresholdPx = null,
    double? MinStarHfd = null,
    double? MaxStarHfd = null,
    double? MinStarSnr = null,
    bool? MassChangeThresholdEnabled = null,
    double? MassChangeThreshold = null,
    int? SearchRegionPx = null,
    int? AutoExposureMinMs = null,
    int? AutoExposureMaxMs = null,
    double? AutoExposureTargetSnr = null,
    string? NoiseReduction = null,
    bool? UseSubframes = null,
    int? MaxRaDurationMs = null,
    int? MaxDecDurationMs = null,
    bool? BacklashEnabled = null,
    int? BacklashPulseMs = null,
    int? BacklashFloorMs = null,
    int? BacklashCeilingMs = null,
    bool? AssumeOrthogonal = null,
    bool? StopGuidingWhenSlewing = null,
    bool? CalFlipRequiresDecFlip = null,
    bool? VariableDelayEnabled = null,
    double? VariableDelayShortS = null,
    double? VariableDelayLongS = null,
    double? DitherScaleFactor = null,
    bool? DitherRaOnly = null,
    string? RaAlgorithm = null,
    string? DecAlgorithm = null,
    // Ara's own, never sent to the guider: the guide camera shows strong fixed-pattern noise, so the Guiding step
    // keeps dithering in both axes (RA-only dither would let the pattern stack up) even with a one-way Dec mode.
    bool? GuideCameraFixedPatternNoise = null,
    // "Ara tunes guiding": between frames Ara may nudge aggressiveness and the guide exposure (GuidingSelfTuner).
    // Ara's own setting, never sent to the guider. Null = on (the default); false turns it off.
    bool? AraTunesGuiding = null,
    // #2518 — who set dither_ra_only, as dec_guide_mode_set_by in the PHD2 block.
    string? DitherRaOnlySetBy = null);

/// <summary>#1264 — Imaging → Unguided (profile section <c>unguided</c>): the knobs behind the
/// Tracking Probe, the Unguided Exposure Guard and Center After Drift on a rig without a guider.
/// The client builds those sequence nodes from this section; the daemon reads
/// <see cref="PriorToleranceBasis"/> when it turns the mount's spec sheet into a prior. Constructor
/// defaults ARE the shipped behaviour, so a profile.json predating the section is unchanged.</summary>
/// <param name="GuardEnabled">Attach the Unguided Exposure Guard to each imaging loop.</param>
/// <param name="EccentricityTolerance">A light is "trailed" above this median eccentricity (probe pass rule and guard step-down).</param>
/// <param name="GoodEccentricity">A light is "round" at or under this (guard step-up).</param>
/// <param name="StepDownAfter">Consecutive trailed lights before the guard steps the exposure down a rung.</param>
/// <param name="StepUpAfter">Consecutive round lights before the guard steps back up.</param>
/// <param name="ProbeRungsSeconds">The probe's ladder (ascending, before the planned-sub / 2 × prior cap).</param>
/// <param name="RecentreDriftArcmin">Center After Drift re-centres once the field has drifted past this.</param>
/// <param name="RecentreSolveEveryN">Center After Drift plate-solves every Nth saved light.</param>
/// <param name="PriorToleranceBasis"><c>max</c> (1 px or half the seeing, whichever is larger), <c>pixel</c>, or <c>seeing</c>: the trailing tolerance the spec-sheet prior is built on.</param>
public sealed record UnguidedSettingsDto(
    bool GuardEnabled = true,
    double EccentricityTolerance = 0.5,
    double GoodEccentricity = 0.3,
    int StepDownAfter = 2,
    int StepUpAfter = 10,
    IReadOnlyList<double>? ProbeRungsSeconds = null,
    double RecentreDriftArcmin = 10,
    int RecentreSolveEveryN = 1,
    string PriorToleranceBasis = UnguidedPriorToleranceBases.Max) {
    /// <summary>The ladder, or the daemon's default (10/30/60/120 s) when the section carries none.</summary>
    public IReadOnlyList<double> EffectiveProbeRungsSeconds =>
        ProbeRungsSeconds is { Count: > 0 } ? ProbeRungsSeconds : DefaultProbeRungsSeconds;

    public static readonly IReadOnlyList<double> DefaultProbeRungsSeconds = [10, 30, 60, 120];
}

/// <summary>#1264 — <see cref="UnguidedSettingsDto.PriorToleranceBasis"/> values.</summary>
public static class UnguidedPriorToleranceBases {
    public const string Max = "max";
    public const string Pixel = "pixel";
    public const string Seeing = "seeing";
    public static bool IsValid(string? v) => v is Max or Pixel or Seeing;
}

/// <summary>#2082 — the camera a polar-align measurement uses (<see cref="PolarAlignSettingsDto.Camera"/>).</summary>
public static class PolarAlignCameras {
    /// <summary>The guide camera, through the guider's single-frame capture and the guide optics (the default).</summary>
    public const string Guide = "guide";
    /// <summary>The main camera with its own solver and optics, at <see cref="PolarAlignSettingsDto.CoarseExposureSeconds"/>.</summary>
    public const string Main = "main";
    public static bool IsValid(string? camera) => camera is Guide or Main;
}

/// <summary><see cref="PolarAlignSettingsDto.StartMode"/>: where a polar-align run starts.</summary>
public static class PolarAlignStartModes {
    /// <summary>From the mount's Home position (tube at the pole, counterweight down): the default.</summary>
    public const string Home = "home";
    /// <summary>From wherever the user pointed the mount at clear sky (NINA's three-point method from any spot): for a
    /// site with no view of the pole. The run never goes Home; it turns back the way it came.</summary>
    public const string Here = "here";
    public static bool IsValid(string? mode) => mode is Home or Here;
}

/// <summary><see cref="PolarAlignSettingsDto.EastDirection"/>: the way a run's RA turns go.</summary>
public static class PolarAlignEastDirection {
    /// <summary>The sign of the RA motor rate a run's turns use: +1 (east by ASCOM's convention) or −1 (west) for
    /// <paramref name="eastDirection"/>; null is the hemisphere's default, east in the north and west in the south
    /// (NINA's).</summary>
    public static double Sign(bool? eastDirection, double latitudeDeg) =>
        (eastDirection ?? latitudeDeg >= 0) ? 1.0 : -1.0;
}

/// <summary>§45 live-adjust capture modes (<see cref="PolarAlignSettingsDto.LoopMode"/>).</summary>
public static class PolarAlignLoopModes {
    public const string Loop = "loop";
    public const string SingleFrame = "single";
}

/// <summary>
/// §36 imaging-train optics + sensor geometry — the inputs the Planning
/// tab's Frame mode needs to draw the field-of-view box. The framing math
/// is: pixel scale = 206.265 × <c>PixelSizeUm</c> ÷ (<c>FocalLengthMm</c> ×
/// <c>ReducerFactor</c>); FOV = sensor_px × pixel scale.
/// <c>ReducerFactor</c> is 1.0 for none, 0.8 for a 0.8× reducer, 2.0 for a
/// 2× barlow. Sensor dimensions are cached here on first camera connect
/// (PORT_DECISIONS §36/§25.5) so framing works with the camera
/// disconnected/offline; the user can override in Settings. The
/// on-first-connect auto-population is <c>CameraService.MaybeAutoPopulateOptics</c>
/// (sensor fields) and <c>TelescopeService.MaybeAutoPopulateOptics</c> (focal length, aperture).
/// <para>NEXTGEN §4 — <c>ApertureMm</c> (objective diameter) feeds the Optimal-Sub
/// sky-flux term (aperture area); it is telescope-owned like focal length, so camera
/// auto-population never touches it. 0 = unset (optional ctor default keeps a
/// profile.json predating this field deserializing; exposure advice is simply
/// unavailable until it's set).</para>
/// </summary>
public sealed record OpticsSettingsDto(
    double FocalLengthMm,
    double ReducerFactor,
    int SensorWidthPx,
    int SensorHeightPx,
    double PixelSizeUm,
    double ApertureMm = 0,
    // §29.2 — what goes in the FITS TELESCOP header ("RedCat 51"). Optional
    // ctor default keeps older profile.json deserializing.
    string TelescopeName = "");

/// <summary>
/// NEXTGEN §3/§4 — camera electronics for exposure planning. Per-camera, per-mode
/// values: full well differs across cameras sharing a sensor (ASI2600 ≈ 50 ke⁻ vs
/// ToupTek 2600 up to 100 ke⁻ in High Full Well mode — same IMX571), so these are
/// auto-captured from the connected camera where ASCOM exposes them
/// (<c>FullWellCapacity</c>, <c>ElectronsPerADU</c>, <c>Gain</c>, <c>SensorName</c> —
/// all reported for the CURRENT readout mode; reconnecting in HFW mode re-captures
/// the bigger well automatically). Read noise is NOT in standard ASCOM and is always
/// user-entered (manufacturer gain chart / SharpCap sensor analysis), as is the QE
/// peak. 0 / −1 / "" mean unset → planning falls back to the Tier-0 generic-CMOS
/// defaults in <c>OptimalSubCalculator</c> and says so via <c>assumed_defaults</c>.
/// <c>AutoCaptured</c> records provenance of the ASCOM-sourced fields (display-only).
/// </summary>
/// <summary>§37.4/§46.2 — the filter-wheel SLOT LABELS used for offline sequence
/// authoring (the §38 editor's SwitchFilter picker sources its dropdown from these)
/// and as the seed for the planning filter set. Slot-indexed (index 0 = slot 1);
/// an empty string marks an unused slot; labels are trimmed on write. Distinct from
/// BOTH the connected wheel's driver-reported names (authoritative while a wheel is
/// connected — the Settings panel hides this list then) and the NEXTGEN planning
/// <see cref="FilterSetDto"/> (kind + bandwidth, matched by name).</summary>
public sealed record FilterWheelLabelsDto(System.Collections.Generic.IReadOnlyList<string> Labels) {
    /// <summary>The §46.2 reference-wheel default set (8 slots) — mirrors the
    /// client's pre-round-trip in-memory default so first hydration is a no-op
    /// visual change.</summary>
    public static FilterWheelLabelsDto Default { get; } =
        new(["L", "R", "G", "B", "Hα", "OIII", "SII", ""]);
}

/// <summary>#1075 — filter-wheel behaviour policy. <c>HomeOnFirstConnect</c>: whether the daemon
/// parks the wheel on slot 0 (conventionally L) the first time it connects after the daemon
/// starts (#1066). Off = the wheel is left exactly where the driver reports it.</summary>
public sealed record FilterWheelPolicyDto(
    bool HomeOnFirstConnect = true,
    // #1667 — on a filter change, move the focuser by the difference between the two filters' offsets.
    bool UseFilterWheelOffsets = false) {
    public static FilterWheelPolicyDto Default { get; } = new();
}

/// <summary>#1675 — the focus offset saved for a filter wheel slot by the offset calibration's Save, in focuser
/// steps. On wheel connect it wins over the driver's offset for that slot; a slot without one keeps the driver's.</summary>
public sealed record FilterFocusOffsetDto(int Position, int Offset);

/// <summary>#1675 — the saved per-slot focus offsets. Empty = none saved.</summary>
public sealed record FilterFocusOffsetsDto(System.Collections.Generic.IReadOnlyList<FilterFocusOffsetDto> Offsets) {
    public static FilterFocusOffsetsDto Empty { get; } = new([]);
}

/// <summary>#1700 — the switch port that runs the camera's cooling fan: the switch's Alpaca
/// <c>UniqueId</c> and the port's id. Alpaca has no fan capability, so the user designates it. Both
/// null = no designation, no fan interlock.</summary>
public sealed record CoolingFanDto(string? DeviceId = null, int? PortId = null) {
    public static CoolingFanDto None { get; } = new();
}

/// <summary>#1689 — the active profile's dome: where the scope sits in the dome, how close the slit has
/// to be, and whether the dome follows the mount. Distances are mm, angles degrees. MountType is
/// <c>equatorial</c> or <c>fork_on_wedge</c> (an alt-az fork has no German-mount offsets).</summary>
public sealed record DomeSettingsDto(
    bool FollowMount = false,
    double DomeRadiusMm = 0,
    double ScopePositionNorthSouthMm = 0,
    double ScopePositionEastWestMm = 0,
    double ScopePositionUpDownMm = 0,
    string MountType = "equatorial",
    double GemAxisMm = 0,
    double LateralAxisMm = 0,
    double DecOffsetHorizontalMm = 0,
    double AzimuthToleranceDegrees = 2.0,
    bool SynchronizeDuringMountSlew = false,
    int DomeSyncTimeoutSeconds = 120) {
    public static DomeSettingsDto Default { get; } = new();
}

/// <summary>What the setup wizard asks about the rig that no other section holds. Every field is optional: null = not
/// set, and Ara does what it did before the field existed. A section of its own, so an app that does not know it never
/// writes it.</summary>
/// <param name="SlewSettleSeconds">The wait after a slew before the next frame, 0 to 120 whole seconds. Null = Ara's own
/// default (5). A meridian flip has its own wait.</param>
/// <param name="RotatorMinAngleDeg">The lowest mechanical angle the rotator may turn to, -360 to 360. The allowed arc runs
/// upward from here to <paramref name="RotatorMaxAngleDeg"/> (-170 to 170, 350 to 10) and leaves out at least 2 degrees.
/// Both set or both null; null = no limits.</param>
/// <param name="RotatorMaxAngleDeg">The highest mechanical angle the rotator may turn to.</param>
/// <param name="AlpacaBridgeAddress">Where AlpacaBridge is when a search does not find it: <c>host</c> or
/// <c>host:port</c> (port 6800 when left out). Null = search only.</param>
public sealed record RigSetupDto(
    int? SlewSettleSeconds = null,
    double? RotatorMinAngleDeg = null,
    double? RotatorMaxAngleDeg = null,
    string? AlpacaBridgeAddress = null) {
    public static RigSetupDto Default { get; } = new();
}

public sealed record CameraElectronicsDto(
    string SensorName = "",
    double ReadNoiseE = 0,
    double FullWellE = 0,
    double ElectronsPerAdu = 0,
    int Gain = -1,
    double QuantumEfficiencyPeak = 0,
    bool AutoCaptured = false);

/// <summary>
/// NEXTGEN §1/§4 — one filter in the user's planning filter set. Deliberately separate
/// from the equipment <c>FilterInfo</c> (NINA-shaped, no bandwidth, must round-trip
/// imports untouched); matched to sequences by <c>Name</c> (case-insensitive).
/// <c>BandwidthNm</c> 0 → the kind's default effective bandwidth
/// (<c>OptimalSubCalculator.DefaultBandwidthNm</c>). Dual/tri-band kinds use the
/// per-pixel single-line width (each OSC Bayer channel sees only the line that lands
/// in it) — the conservative choice for the read-noise floor.
/// </summary>
public sealed record PlanningFilterDto(
    string Name,
    FilterKind Kind,
    double BandwidthNm = 0);

/// <summary>NEXTGEN §1/§4 — the user's declared planning filter set (captured at setup,
/// NOT read from the connected wheel at plan time — planning runs offline).</summary>
public sealed record FilterSetDto(IReadOnlyList<PlanningFilterDto> Filters);

/// <summary>Planning filter kind. Broadband: <see cref="L"/>/<see cref="R"/>/<see cref="G"/>/
/// <see cref="B"/> mono, <see cref="Osc"/> (one-shot color / DSLR, no filter). Narrowband:
/// <see cref="Ha"/>/<see cref="Oiii"/>/<see cref="Sii"/> mono line filters. <see cref="Duo"/>/
/// <see cref="Tri"/> = OSC dual/tri-band (L-eXtreme, L-eNhance …). Serialized all-lowercase
/// per §60.6 (<c>l</c>/<c>r</c>/<c>g</c>/<c>b</c>/<c>osc</c>/<c>ha</c>/<c>oiii</c>/<c>sii</c>/
/// <c>duo</c>/<c>tri</c>).</summary>
public enum FilterKind {
    L,
    R,
    G,
    B,
    Osc,
    Ha,
    Oiii,
    Sii,
    Duo,
    Tri,
}

/// <summary>
/// §52.1 connection-lifecycle defaults — which equipment device types
/// auto-connect when the daemon boots. One bool per device type. Wire
/// shape uses snake_case for compound names: `filter_wheel`,
/// `flat_panel`, `safety_monitor`.
/// </summary>
public sealed record EquipmentConnectionDto(
    bool Camera,
    bool Mount,
    bool Focuser,
    bool FilterWheel,
    bool Rotator,
    bool Guider,
    bool FlatPanel,
    bool Dome,
    bool Weather,
    bool SafetyMonitor,
    bool Switch = true);

/// <summary>
/// §65.2 stretch defaults per profile. <c>LightDefault</c> is the
/// stretch palette ID applied to Light frames when the request doesn't
/// override; calibration frames (Dark/Bias/Flat) always render `linear`
/// regardless. <c>ManualDefaultParams</c> seeds the §40.5 frame-viewer
/// sliders. <c>AsinhDefaultBeta</c> is the Lupton β when `asinh` is
/// selected without a request-time override. <c>LinearClipPercentilesLow</c>
/// + <c>High</c> are the §65.1 black/white-point clipping percentiles
/// applied by the `linear` algorithm (defaults 0.5% / 99.5%).
/// </summary>
public sealed record StretchDefaultsDto(
    string LightDefault,
    StretchManualDefaultsDto ManualDefaultParams,
    double AsinhDefaultBeta,
    double LinearClipPercentilesLow,
    double LinearClipPercentilesHigh);

public sealed record StretchManualDefaultsDto(
    double Blackpoint,
    double Midpoint,
    double Whitepoint);