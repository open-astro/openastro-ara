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

// ────────────────────────────────────────────────────────────────────────────
// PORT_PLAYBOOK.md §10.9 + §60.4 (server state snapshot) + §34.7 (lifecycle)
//
// /api/v1/server/state returns enough to hydrate a fresh WILMA client from
// cold without making N additional REST calls. The shape is intentionally
// chunky: it returns the union of all current top-level state in one round
// trip, then the WS resume protocol takes over for live updates.
// ────────────────────────────────────────────────────────────────────────────

/// <summary>§66.7 / #1175 — GET /api/v1/server/internal-state: the daemon's live process,
/// GC, thread-pool, WebSocket and host figures for the System panel of Simple's Preview.
/// Sampled on read; <c>cpu_percent</c> is the share of one core's wall time consumed since
/// the previous read (null on the first read after boot).</summary>
public sealed record ServerInternalStateDto(
    DateTimeOffset CapturedUtc,
    double UptimeSeconds,
    ProcessStateDto Process,
    WsStateDto WebSockets,
    HostStateDto Host);

public sealed record ProcessStateDto(
    long WorkingSetBytes,
    long ManagedHeapBytes,
    long HeapCommittedBytes,
    int Gen0Collections,
    int Gen1Collections,
    int Gen2Collections,
    double GcPauseTotalMs,
    double? CpuPercent,
    int ThreadCount,
    int ThreadPoolBusyWorkers,
    long ThreadPoolPendingWorkItems);

public sealed record WsStateDto(int OpenConnections, int MaxConnections);

public sealed record HostStateDto(
    int ProcessorCount,
    double? LoadAverage1Min,
    string OsDescription,
    string Architecture,
    string RuntimeVersion);

/// <summary>GET /api/v1/server/busy — may this computer be updated now? <c>reason</c> is null when <c>busy</c> is false, else
/// one of <c>RigBusyReasons</c>: <c>plan</c> | <c>exposure</c> | <c>guiding</c> | <c>calibration</c> | <c>polar-align</c> |
/// <c>slew</c> | <c>tracking</c> | <c>other</c>. AlpacaBridge's update helper is a shell script that goes on only when the body
/// holds the exact text <c>"busy":false</c>: do not rename, reorder or indent it.</summary>
public sealed record ServerBusyDto(bool Busy, string? Reason);

/// <summary>Full server state snapshot per §60.4. Returned by /api/v1/server/state.</summary>
public sealed record ServerStateDto(
    string ServerUuid,
    string Nickname,
    string Version,
    string ApiVersion,
    string Tier,
    DateTimeOffset CurrentUtc,
    string? CurrentProfileId,
    PendingRestartDto? PendingRestart,
    string WsResumeToken,
    long WsEventCursor,
    System.Text.Json.JsonElement EquipmentStates,
    System.Text.Json.JsonElement ActiveSequenceRun,
    System.Text.Json.JsonElement DiagnosticsHealth,
    System.Text.Json.JsonElement NotificationsSummary);

/// <summary>Pending restart envelope (§34.7 / §30.8).</summary>
public sealed record PendingRestartDto(
    string Reason,
    DateTimeOffset RequestedUtc,
    DateTimeOffset? PlannedAtUtc,
    bool RestartOnIdle);

/// <summary>202 body of POST /api/v1/server/restart-on-idle (#1951): <c>status</c> is <c>queued</c> while something
/// on the rig holds the restart and <c>restarting</c> when the 2 s notice starts at once.</summary>
public sealed record RestartOnIdleAcceptedDto(
    Guid OperationId,
    string OperationType,
    DateTimeOffset AcceptedUtc,
    string? IdempotencyKey,
    string Status) {
    public static RestartOnIdleAcceptedDto From(OperationAcceptedDto a, bool queued) =>
        new(a.OperationId, a.OperationType, a.AcceptedUtc, a.IdempotencyKey, queued ? "queued" : "restarting");
}

/// <summary>GET /api/v1/server/versions per §33.2.1.</summary>
public sealed record ApiVersionsDto(
    string DaemonVersion,
    string DaemonGitSha,
    string DotnetVersion,
    string OsRelease,
    string OsArch,
    string AlpacaSdkVersion,
    string Phd2ProtocolVersion,
    IReadOnlyList<ApiSurfaceVersionDto> ApiSurfaces,
    // Every other version on the rig (Simple Mode's Settings › Rig, the About panel); each null or empty
    // when it can't be read: the board from the device tree, OpenAstro Guider from its version handshake,
    // each Alpaca server in use (AlpacaBridge) from its management description, ASTAP from its banner.
    string? BoardModel = null,
    string? GuiderVersion = null,
    IReadOnlyList<AlpacaServerVersionDto>? AlpacaServers = null,
    string? AstapVersion = null);

/// <summary>One Alpaca server the rig's devices are on, from <c>GET /management/v1/description</c>;
/// name, maker and version are null when it didn't answer.</summary>
public sealed record AlpacaServerVersionDto(
    string Host,
    int Port,
    string? ServerName,
    string? Manufacturer,
    string? Version);

public sealed record ApiSurfaceVersionDto(
    string Name,
    string Version,
    bool IsDeprecated,
    DateTimeOffset? SunsetUtc);

/// <summary>GET /api/v1/server/info — lightweight identity (already exists at Phase 4).
/// <c>server_uuid_saved</c> says the id is the same after a restart; an older daemon does not send it.
/// <c>safety_loops</c> says that plans run Loop While Safe and Loop While Unsafe; an older daemon does not send it, and leaves
/// out the block of such a loop. <c>camera_turns</c> says that plans wait for a person to turn the camera when there is no
/// rotator (#2344); an older daemon does not send it, and images at any angle.</summary>
public sealed record ServerInfoDto(
    string ServerUuid,
    bool ServerUuidSaved,
    string Nickname,
    string Version,
    string Api,
    string MdnsService,
    string Tier,
    bool SafetyLoops,
    bool CameraTurns);

/// <summary>GET /api/v1/server/release-notes (§54).</summary>
public sealed record ReleaseNotesDto(
    string Version,
    DateTimeOffset ReleasedUtc,
    string MarkdownBody,
    IReadOnlyList<string> BreakingChanges,
    Uri? UpgradeGuideUrl);

// ─── Log endpoints (§29.9, §10.9 row 3) ─────────────────────────────────────

/// <summary>POST /api/v1/server/logs/tail body.</summary>
public sealed record LogTailRequestDto(
    int? MaxLines,
    string? MinLevel,
    string? ContainsSubstring,
    // §29.9 cursor (#1185): only entries strictly older than this instant, newest-first. A client
    // pages back by passing the timestamp of the oldest entry it holds; null = the newest page.
    // Optional default keeps the three-argument wire shape and constructor calls valid.
    DateTimeOffset? Before = null);

/// <summary>One structured log entry returned by tail.</summary>
public sealed record LogEntryDto(
    DateTimeOffset Timestamp,
    string Level,
    string Source,
    string Message,
    System.Text.Json.JsonElement? Properties);
/// <summary>
/// §35.3 — what the emergency stop actually did, rung by rung. Booleans are
/// honest: false means the rung failed or the device wasn't available, not
/// "skipped". <see cref="AlreadyInProgress"/> reports a second trigger that
/// arrived while a stop was mid-flight (ignored — the first pass covers it).
/// </summary>
public sealed record EmergencyStopResultDto(
    bool AlreadyInProgress,
    int RunsAborted,
    bool ExposureAborted,
    bool GuidingStopped,
    bool MountStopped,
    bool FlatPanelLightOff,
    // Rungs that were ATTEMPTED and faulted (tokens: abort_runs,
    // halt_rotator, halt_focuser, halt_flat_cover, abort_exposure, stop_guide_focus, stop_bahtinov, cancel_autofocus,
    // stop_polar_align, stop_centering, stop_end_night, stop_guiding_step, stop_filter_offset_calibration, stop_rotation_assist,
    // stop_live_view, stop_storage_copy, stop_polar_aligner, stop_guiding, stop_mount, stop_dome, close_dome_shutter,
    // read_dome_shutter (it may be open: the dome does not say), roof_left_open (a closing roof was stopped, because the
    // mount is not known to be parked), flat_panel_light_off, cooler_off). A device
    // that isn't connected at all reads false above but is NOT listed here —
    // a rig without a flat panel is not a failure.
    System.Collections.Generic.IReadOnlyList<string> FailedRungs,
    // The camera's cooler was on and was switched off.
    bool CoolerOff = false,
    // #2500 — the dome took the stop: it turned, its shutter opened, or its roof closed over a mount that is not parked.
    bool DomeStopped = false,
    // The dome's shutter, or the roof, goes on closing (a closing one is not stopped, but for a roof over a mount that is not parked), or closes again after the stop.
    bool DomeShutterCloses = false,
    // #2500 — the focuser moved, or the flat panel's cover did, and took the stop.
    bool FocuserStopped = false,
    bool FlatCoverStopped = false);
