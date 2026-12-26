#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Service-level health of the sibling <c>openastro-guider</c> systemd unit, as reported by
/// <c>systemctl is-active</c>. <see cref="Unknown"/> means we couldn't ask systemd at all — the
/// daemon host isn't a systemd box (e.g. the macOS dev machine), so the guider can't be supervised.
/// </summary>
public enum GuiderProcessStatus {
    /// <summary>Unit is running (`active`).</summary>
    Active,
    /// <summary>systemd is (re)starting the unit (`activating`/`reloading`) — back off and re-poll.</summary>
    Activating,
    /// <summary>systemd gave up (`failed`) — won't auto-restart without a nudge.</summary>
    Failed,
    /// <summary>Unit is stopped (`inactive`/`deactivating`).</summary>
    Inactive,
    /// <summary>No systemd available (no `systemctl` on PATH) — cannot supervise.</summary>
    Unknown,
}

/// <summary>Why systemd did not start or restart the guider unit.</summary>
public enum GuiderUnitRefusal {
    /// <summary>It did, or it had not answered yet when we stopped waiting.</summary>
    None,
    /// <summary>polkit or systemd does not let Ara do it.</summary>
    NotAllowed,
    /// <summary>Any other error: the unit does not exist, its start failed, systemd is not reachable.</summary>
    Failed,
}

/// <summary>What <c>systemctl start|restart</c> of the guider unit came to. The default value is "not refused".</summary>
/// <param name="Refusal">Why it was not done.</param>
/// <param name="Detail">systemctl's own words, null when it was not refused.</param>
public readonly record struct GuiderUnitAnswer(GuiderUnitRefusal Refusal = GuiderUnitRefusal.None, string? Detail = null) {

    /// <summary>The sentence that tells the user a restart was refused, or null when it was not.</summary>
    public string? RestartRefusedText => Refusal switch {
        GuiderUnitRefusal.None => null,
        GuiderUnitRefusal.NotAllowed => "Ara was not allowed to restart the guider.",
        _ => "Ara could not restart the guider.",
    };
}

/// <summary>
/// §63.1/§63.3 process supervisor for the guider daemon. ARA does not own the
/// <c>openastro-guider</c> systemd unit (the <c>openastro-guider</c> .deb ships it), but it can read
/// its service-level health and request a restart — the seam the §63.3 crash-recovery decision tree
/// drives. This is the only place that shells out to <c>systemctl</c>.
/// </summary>
public interface IGuiderProcessSupervisor {
    /// <summary>Read the guider unit's current systemd state. Never throws; returns
    /// <see cref="GuiderProcessStatus.Unknown"/> when systemd isn't reachable.</summary>
    Task<GuiderProcessStatus> QueryStatusAsync(CancellationToken ct);

    /// <summary><c>systemctl restart</c> of the guider unit. Waits a few seconds for systemd's answer; an
    /// answer that does not come in time counts as "not refused", so a hung systemctl never holds the
    /// caller. No-op ("not refused") when systemd isn't available. Throws only when <paramref name="ct"/>
    /// is cancelled, which ends the wait and not the restart.</summary>
    Task<GuiderUnitAnswer> RequestRestartAsync(CancellationToken ct);

    /// <summary><c>systemctl start</c> of the guider unit (idempotent if already running), with the same
    /// bounds as <see cref="RequestRestartAsync"/>. Used on connect to bring an inactive guider service up
    /// before connecting.</summary>
    Task<GuiderUnitAnswer> RequestStartAsync(CancellationToken ct);
}

/// <summary>
/// <c>systemctl</c>-backed <see cref="IGuiderProcessSupervisor"/>, meant for the rig. Where
/// <c>systemctl</c> is missing (macOS dev) every call is a no-op (<see cref="GuiderProcessStatus.Unknown"/>
/// / not refused). Where it exists but the unit does not (a Linux dev box or CI runner) the calls
/// really run: is-active reads <c>inactive</c>, and start/restart reach polkit. Every call passes
/// <see cref="Systemctl.NoAskPassword"/>, so such a host refuses the start instead of popping a
/// password dialog; test hosts replace this class with a fake (<c>TestHostSeams</c>).
/// </summary>
public sealed partial class SystemctlGuiderProcessSupervisor : IGuiderProcessSupervisor {

    // The guider daemon's systemd unit. The openastro-guider .deb ships debian/openastro-guider.service
    // (verified on a Pi: `systemctl list-units` shows openastro-guider.service and nothing named
    // openastro-phd2 — the old lineage name this constant carried made every is-active read Unknown
    // and every start/restart a silent no-op, #1093).
    internal const string Unit = "openastro-guider";

    // How long a caller waits for the answer to a start or restart. The guider's unit is Type=simple, so a
    // start answers at once; a restart of a hung guider answers only after systemd's stop timeout (90 s).
    internal static readonly TimeSpan DefaultAnswerTimeout = TimeSpan.FromSeconds(5);

    // systemctl's exit status for "insufficient privileges". A refusal that says interactive
    // authentication is required ends with a plain 1 (seen with systemd 257), so the text counts too.
    private const int ExitNoPermission = 4;

    private readonly ILogger<SystemctlGuiderProcessSupervisor> _logger;
    // The process seams: run `systemctl <args>` to its end for its exit code and error text, and run
    // `systemctl <args>` for its stdout (null when no process started). Tests record the argv here instead
    // of reaching systemd.
    private readonly Func<string[], Task<(int ExitCode, string Error)>> _run;
    private readonly Func<string[], CancellationToken, Task<string?>> _readStdout;
    private readonly TimeSpan _answerTimeout;

    private readonly HostGoingDown? _goingDown;

    public SystemctlGuiderProcessSupervisor(ILogger<SystemctlGuiderProcessSupervisor> logger, HostGoingDown? goingDown = null)
        : this(logger, RunSystemctlAsync, ReadSystemctlStdoutAsync, goingDown) {
    }

    internal SystemctlGuiderProcessSupervisor(ILogger<SystemctlGuiderProcessSupervisor> logger,
            Func<string[], Task<(int ExitCode, string Error)>> run, Func<string[], CancellationToken, Task<string?>> readStdout,
            HostGoingDown? goingDown = null, TimeSpan? answerTimeout = null) {
        _goingDown = goingDown;
        _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        _run = run ?? throw new ArgumentNullException(nameof(run));
        _answerTimeout = answerTimeout ?? DefaultAnswerTimeout;
        _readStdout = readStdout ?? throw new ArgumentNullException(nameof(readStdout));
    }

    public async Task<GuiderProcessStatus> QueryStatusAsync(CancellationToken ct) {
        // `systemctl is-active <unit>` prints the state word to stdout even when it exits non-zero
        // (e.g. exit 3 + "inactive"), so we classify on stdout, not the exit code.
        var state = await RunIsActiveAsync(ct).ConfigureAwait(false);
        if (state is null) {
            return GuiderProcessStatus.Unknown;
        }
        // Ordinal compares — never CultureInfo (the AOT container runs globalization-invariant, §27).
        return state.Trim() switch {
            "active" => GuiderProcessStatus.Active,
            "activating" or "reloading" => GuiderProcessStatus.Activating,
            "failed" => GuiderProcessStatus.Failed,
            "inactive" or "deactivating" => GuiderProcessStatus.Inactive,
            _ => GuiderProcessStatus.Unknown,
        };
    }

    public Task<GuiderUnitAnswer> RequestRestartAsync(CancellationToken ct) => RequestAsync("restart", ct);

    public Task<GuiderUnitAnswer> RequestStartAsync(CancellationToken ct) => RequestAsync("start", ct);

    private async Task<GuiderUnitAnswer> RequestAsync(string verb, CancellationToken ct) {
        if (_goingDown?.IsGoingDown == true) {
            return default; // systemd is stopping the unit with the host
        }
        // Runs to its end even when nobody waits for it any more, so a late refusal is still logged.
        var answer = RunVerbAsync(verb);
        try {
            return await answer.WaitAsync(_answerTimeout, ct).ConfigureAwait(false);
        } catch (TimeoutException) {
            LogVerbUnanswered(verb, _answerTimeout.TotalSeconds);
            return default;
        }
    }

    // Never throws.
    private async Task<GuiderUnitAnswer> RunVerbAsync(string verb) {
        // `systemctl --no-ask-password <verb> <unit>`. systemctl asks systemd over
        // D-Bus, and polkit authorises the openastroara user for start/restart of exactly this unit via
        // the rule ARA's .deb ships (packaging/debian/usr/share/polkit-1/rules.d/50-openastroara-guider.rules).
        // NOT sudo: the unit runs with NoNewPrivileges=true, which makes every setuid binary fail
        // ("no new privileges flag is set") — verified on a Pi. D-Bus authorisation is unaffected.
        try {
            var run = _run([Systemctl.NoAskPassword, verb, Unit]);
            LogVerbRequested(verb);
            var (exitCode, error) = await run.ConfigureAwait(false);
            if (exitCode == 0) {
                return default;
            }
            // The first line says what went wrong, the ones after it where to read more.
            var said = error.Split('\n', 2, StringSplitOptions.TrimEntries)[0];
            var detail = said.Length > 0 ? said : $"systemctl {verb} ended with exit code {exitCode}";
            LogVerbRefused(verb, exitCode, detail);
            return new GuiderUnitAnswer(IsNotAllowed(exitCode, detail) ? GuiderUnitRefusal.NotAllowed : GuiderUnitRefusal.Failed, detail);
        } catch (Exception ex) when (ex is Win32Exception or InvalidOperationException
                                         or PlatformNotSupportedException or IOException) {
            // No systemctl on PATH (non-Linux dev) — nothing useful to do.
            LogSystemctlUnavailable(ex);
            return default;
        }
    }

    private static bool IsNotAllowed(int exitCode, string detail) =>
        exitCode == ExitNoPermission
        || detail.Contains("access denied", StringComparison.OrdinalIgnoreCase)
        || detail.Contains("authentication required", StringComparison.OrdinalIgnoreCase);

    private async Task<string?> RunIsActiveAsync(CancellationToken ct) {
        try {
            return await _readStdout([Systemctl.NoAskPassword, "is-active", Unit], ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is Win32Exception or InvalidOperationException
                                         or PlatformNotSupportedException or IOException) {
            LogSystemctlUnavailable(ex);
            return null;
        }
    }

    private static ProcessStartInfo SystemctlStartInfo(string[] args) {
        var psi = new ProcessStartInfo("systemctl") {
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        foreach (var arg in args) {
            psi.ArgumentList.Add(arg);
        }
        return psi;
    }

    private static Task<(int ExitCode, string Error)> RunSystemctlAsync(string[] args) => RunForAnswerAsync(SystemctlStartInfo(args));

    // Not async itself: a missing systemctl throws here, before the request is logged as made.
    internal static Task<(int ExitCode, string Error)> RunForAnswerAsync(ProcessStartInfo psi) {
        psi.RedirectStandardError = true;
        return ReadAnswerAsync(Process.Start(psi) ?? throw new InvalidOperationException("systemctl did not start"));
    }

    // No token: a caller that stops waiting does not end the restart.
    private static async Task<(int ExitCode, string Error)> ReadAnswerAsync(Process process) {
        using (process) {
            // Read stderr to completion before waiting so a full pipe can't deadlock the exit.
            var error = await process.StandardError.ReadToEndAsync(CancellationToken.None).ConfigureAwait(false);
            await process.WaitForExitAsync(CancellationToken.None).ConfigureAwait(false);
            return (process.ExitCode, error);
        }
    }

    private static async Task<string?> ReadSystemctlStdoutAsync(string[] args, CancellationToken ct) {
        var psi = SystemctlStartInfo(args);
        psi.RedirectStandardOutput = true;
        // Deliberately NOT redirecting stderr: we never read it, and a redirected-but-unread
        // stderr pipe would deadlock WaitForExit if systemctl writes enough to it (e.g. a
        // "Failed to connect to bus" error). Errors surface via the caller's exception filter / a
        // non-"active" stdout instead; stderr just inherits the daemon's.
        using var process = Process.Start(psi);
        if (process is null) {
            return null;
        }
        // Read stdout to completion before waiting so a full pipe can't deadlock the exit.
        var stdout = await process.StandardOutput.ReadToEndAsync(ct).ConfigureAwait(false);
        await process.WaitForExitAsync(ct).ConfigureAwait(false);
        return stdout;
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Requested systemctl {Verb} of the guider unit")]
    partial void LogVerbRequested(string verb);

    [LoggerMessage(Level = LogLevel.Warning, Message = "systemctl {Verb} of the guider unit was refused (exit {ExitCode}): {Detail}")]
    partial void LogVerbRefused(string verb, int exitCode, string detail);

    [LoggerMessage(Level = LogLevel.Information, Message = "systemctl {Verb} of the guider unit has not answered after {Seconds} s; going on without it")]
    partial void LogVerbUnanswered(string verb, double seconds);

    [LoggerMessage(Level = LogLevel.Debug, Message = "systemctl unavailable — guider process supervision is a no-op on this host")]
    partial void LogSystemctlUnavailable(Exception ex);
}