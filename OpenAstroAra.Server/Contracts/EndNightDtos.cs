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

// #1901 — End Night: one daemon action that puts the rig to bed (design/API_CONTRACT.md, "End Night").
// States and step ids travel as lowercase tokens, in the constants below.

/// <summary>POST /api/v1/end-night body. The body is optional; a bare POST sends the mount Home, parks it and shuts the
/// host down. <paramref name="Mount"/> is what the person chose for the mount (<see cref="EndNightMountChoices"/>): the
/// mount then makes no other move, tracking has to be confirmed off, and the action stops early (state
/// <c>stopped</c>, the host stays on) when it cannot be or the chosen move fails. <paramref name="RestartHost"/> restarts
/// the host in place of shutting it down; <paramref name="ShutDownHost"/> is then not read.</summary>
public sealed record EndNightStartRequestDto(bool ShutDownHost = true, string? Mount = null, bool RestartHost = false);

/// <summary>One step of the action: its token, where it stands and a sentence for the progress view.</summary>
public sealed record EndNightStepDto(string Id, string State, string? Detail);

/// <summary>GET /api/v1/end-night/status, and the answer to start and cancel. <c>state</c> is idle (nothing ran since
/// the daemon started), running, complete, cancelled or stopped (it ended early because the mount was not at rest).
/// <c>cancellable</c> is false once the host poweroff or restart has started and while nothing runs. The finished action
/// stays readable until the next start. <c>mount</c> is the choice of the start request, null when it made none.
/// <c>host_actions</c> is what this host can do at the end (<see cref="EndNightHostActions"/>); a daemon whose answer
/// lacks the field does not know <c>mount</c> either and would send the mount Home and park it.
/// <c>warm_minutes_left</c> is about how long the camera's warm-up still takes at most; null while none runs.</summary>
public sealed record EndNightStatusDto(
    string State,
    Guid? RunId,
    bool ShutDownHost,
    bool Cancellable,
    bool CancelRequested,
    DateTimeOffset? StartedUtc,
    DateTimeOffset? EndedUtc,
    IReadOnlyList<EndNightStepDto> Steps,
    string? Mount,
    bool RestartHost,
    IReadOnlyList<string> HostActions,
    int? WarmMinutesLeft = null);

/// <summary>The <c>mount</c> tokens of the start request.</summary>
public static class EndNightMountChoices {
    /// <summary>The mount makes no move; its tracking goes off.</summary>
    public const string Leave = "leave";
    public const string Home = "home";
    public const string Park = "park";

    public static readonly IReadOnlyList<string> All = [Leave, Home, Park];
}

/// <summary>The <c>host_actions</c> tokens: a host offers one when the package's root-owned helper for it is installed
/// (ADR 0017).</summary>
public static class EndNightHostActions {
    public const string ShutDown = "shut_down";
    public const string Restart = "restart";
}

/// <summary>The <c>end_night.state</c> tokens.</summary>
public static class EndNightStates {
    public const string Idle = "idle";
    public const string Running = "running";
    public const string Complete = "complete";
    public const string Cancelled = "cancelled";
    /// <summary>It ended early by itself: a chosen mount move failed or tracking was not confirmed off. The host stays on.</summary>
    public const string Stopped = "stopped";
}

/// <summary>The <c>end_night.step</c> tokens.</summary>
public static class EndNightStepIds {
    public const string AbortRun = "abort_run";
    public const string StopGuiding = "stop_guiding";
    public const string FindHome = "find_home";
    public const string ParkMount = "park_mount";
    public const string DisconnectDevices = "disconnect_devices";
    public const string WarmCooler = "warm_cooler";
    public const string DisconnectCamera = "disconnect_camera";
    public const string Notify = "notify";
    public const string HostPoweroff = "host_poweroff";
    /// <summary>Only with a <c>mount</c> choice: tracking off, read back from the mount.</summary>
    public const string StopTracking = "stop_tracking";
    /// <summary>In place of <see cref="HostPoweroff"/> when the host restarts.</summary>
    public const string HostRestart = "host_restart";

    /// <summary>The steps of a bare start, in the order they run.</summary>
    public static readonly IReadOnlyList<string> All = For(null, restartHost: false);

    /// <summary>The steps of one action, in the order they run.</summary>
    public static IReadOnlyList<string> For(string? mount, bool restartHost) => [
        AbortRun, StopGuiding,
        .. mount switch {
            null => (string[])[FindHome, ParkMount],
            EndNightMountChoices.Home => [FindHome, StopTracking],
            EndNightMountChoices.Park => [ParkMount, StopTracking],
            _ => [StopTracking],
        },
        DisconnectDevices, WarmCooler, DisconnectCamera, Notify, restartHost ? HostRestart : HostPoweroff,
    ];
}

/// <summary>The <c>end_night.step_state</c> tokens.</summary>
public static class EndNightStepStates {
    public const string Pending = "pending";
    public const string Running = "running";
    public const string Done = "done";
    public const string Skipped = "skipped";
    public const string Failed = "failed";
}