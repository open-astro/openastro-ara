#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §52.1 connection-lifecycle: on daemon boot, re-establish each device the user
/// had connected (remembered in <see cref="IEquipmentSelectionStore"/>) whose
/// profile auto-connect-on-boot bool is set. This is the daemon-side half of the
/// "Auto-connect on boot" setting — without it the bool is recorded but nothing
/// acts on it, so after a restart capture fails with "camera is not connected"
/// until the user reconnects by hand.
///
/// <para>#1901 — a device that does not answer the first try is waited for: after a restart of the computer a mount
/// that joins its Wi-Fi comes up to two minutes later, and the bridge had stopped looking by then. Each waits by
/// itself, so none holds up another, with one try at a time and <see cref="PauseBeforeNextTry"/> between two. The wait
/// ends when the device connects, when somebody decides about it (<see cref="IBootConnect"/>), when its toggle goes
/// off or its record is removed, and with the daemon. It stands still while End Night runs or the host goes down.
/// It only connects: nothing here moves, unparks or homes the mount or turns tracking on.</para>
///
/// <para>Best-effort and fully isolated per device: a single device failing (bridge
/// down, hardware unplugged, driver error) never blocks the others and never faults
/// startup. It only attempts devices that were actually connected before, so it
/// won't poke at hardware the user doesn't have.</para>
/// </summary>
public sealed partial class EquipmentAutoConnectService : BackgroundService {

    // Let the host finish wiring and Kestrel come up before reaching out to the
    // bridge — auto-connect is background work, not part of readiness.
    internal static readonly TimeSpan StartupDelay = TimeSpan.FromSeconds(2);

    // Deadline for finding where a remembered device is served now. It does network I/O and can stall on a silent
    // bridge; past it the saved address is dialled as it is.
    private static readonly TimeSpan LocateTimeout = TimeSpan.FromSeconds(30);

    // How often a wait looks at its device and its toggle (both read from memory).
    internal static readonly TimeSpan LookInterval = TimeSpan.FromSeconds(1);

    // The guider is not an Alpaca device (PHD2 over JSON-RPC), so it never appears in the remembered-selection
    // store; the active profile's phd2 host/port says where it is (which may be a remote SBC).
    private static readonly DiscoveredDeviceDto Guider = new("PHD2_Single", "PHD2", DeviceType.Guider,
        HostName: "", IpAddress: "", IpPort: 0, AlpacaDeviceNumber: 0, UseHttps: false);

    private readonly IServiceProvider _services;
    private readonly ILogger<EquipmentAutoConnectService> _logger;
    private readonly TimeProvider _time;

    public EquipmentAutoConnectService(IServiceProvider services, ILogger<EquipmentAutoConnectService> logger, TimeProvider? time = null) {
        _services = services;
        _logger = logger;
        _time = time ?? TimeProvider.System;
    }

    /// <summary>The pause between a failed try and the next. Short while a rig that was just switched on comes up, then
    /// slower: a bridge's search takes up to 40 s, and one for a Bluetooth device that is off disturbs the radio that
    /// carries the rig's Wi-Fi.</summary>
    internal static TimeSpan PauseBeforeNextTry(TimeSpan waited) =>
        waited < TimeSpan.FromMinutes(5) ? TimeSpan.FromSeconds(10)
        : waited < TimeSpan.FromMinutes(30) ? TimeSpan.FromMinutes(1)
        : TimeSpan.FromMinutes(5);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken) {
        try {
            await Task.Delay(StartupDelay, _time, stoppingToken).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            return; // daemon shutting down before we started — nothing to do
        }

        List<DiscoveredDeviceDto> devices;
        bool guider;
        try {
            // One entry per single-instance type plus each remembered switch.
            devices = [.. await _services.GetRequiredService<IEquipmentSelectionStore>().GetAllAsync(stoppingToken).ConfigureAwait(false)];
            devices.RemoveAll(d => !ToggleOn(d.Type));
            guider = ToggleOn(DeviceType.Guider);
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) {
            return; // clean shutdown during the read — not a failure worth logging
        }
#pragma warning disable CA1031 // never let a read failure fault startup
        catch (Exception ex) {
            LogReadFailed(ex);
            return;
        }
#pragma warning restore CA1031

        // A switch can be remembered at two addresses; it is one device, so one wait, which looks at both in turn.
        devices = [.. devices.DistinctBy(d => (d.Type.Canonical(), d.UniqueId))];
        var firstTries = devices.Select(d => FirstTryAsync(d, stoppingToken)).ToList();
        var waits = devices.Zip(firstTries, (d, boot) => WaitForDeviceAsync(d, boot, stoppingToken)).ToList();
        if (guider) {
            // After the others went out: its camera check reads the main camera the daemon holds.
            await Task.WhenAll(firstTries).ConfigureAwait(false);
            waits.Add(WaitForDeviceAsync(Guider, FirstTryAsync(Guider, stoppingToken), stoppingToken));
        }
        await Task.WhenAll(waits).ConfigureAwait(false);
    }

    // Null when there is nothing to wait for. Never throws.
    private async Task<IBootConnect?> FirstTryAsync(DiscoveredDeviceDto device, CancellationToken ct) {
        try {
            LogReconnecting(device.Type, device.Name);
            var reconnector = _services.GetRequiredService<IEquipmentReconnector>();
            if (reconnector.BootConnectFor(device) is { } boot) {
                var target = await LocateAsync(device, ct).ConfigureAwait(false);
                while (RigGoesToBed()) {
                    await Task.Delay(LookInterval, _time, ct).ConfigureAwait(false);
                }
                // The lookup can take a while: what the person did meanwhile counts.
                return (await RecordsAsync(device, ct).ConfigureAwait(false)).Count > 0 && boot.TryBootConnect(target) ? boot : null;
            }
            // The manual filter wheel: the plain connect, which is done at once.
            if (reconnector.ResolveConnect(device.Type, device, ct) is { } connect) {
                await connect().ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            // daemon shutting down
        }
#pragma warning disable CA1031 // one device's failure must not abort the others or startup
        catch (Exception ex) {
            LogConnectFailed(ex, device.Type, device.Name);
        }
#pragma warning restore CA1031
        return null;
    }

    // One device, from its first try until it is connected or no longer ours. Never throws.
    private async Task WaitForDeviceAsync(DiscoveredDeviceDto device, Task<IBootConnect?> firstTry, CancellationToken ct) {
        if (await firstTry.ConfigureAwait(false) is not { } boot) {
            return;
        }
        try {
            await KeepTryingAsync(boot, device, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            // daemon shutting down
        }
#pragma warning disable CA1031 // one device's failure must not abort the others or the daemon
        catch (Exception ex) {
            boot.StopBootWait();
            LogConnectFailed(ex, device.Type, device.Name);
        }
#pragma warning restore CA1031
    }

    private async Task KeepTryingAsync(IBootConnect boot, DiscoveredDeviceDto device, CancellationToken ct) {
        var started = _time.GetTimestamp();
        long? failedAt = null;
        var tries = 1;
        while (true) {
            await Task.Delay(LookInterval, _time, ct).ConfigureAwait(false);
            if (boot.BootWaitState is not { } state) {
                return; // connected, or somebody decided about the device
            }
            var trying = state == EquipmentConnectionState.Connecting; // never a second try beside it
            failedAt = trying ? null : failedAt ?? _time.GetTimestamp();
            var due = failedAt is { } since && !RigGoesToBed()
                && _time.GetElapsedTime(since) >= PauseBeforeNextTry(_time.GetElapsedTime(started));
            // The records are a file: read while a try runs, so that a removed device is not connected, and before the next.
            var records = trying || due ? await RecordsAsync(device, ct).ConfigureAwait(false) : null;
            if (!ToggleOn(device.Type) || records is { Count: 0 }) {
                boot.StopBootWait();
                LogWaitStopped(device.Type, device.Name);
                return;
            }
            if (!due) {
                continue;
            }
            var target = await LocateAsync(records![tries % records.Count], ct).ConfigureAwait(false);
            // That can take a while: ask again before the connect goes out.
            if ((await RecordsAsync(device, ct).ConfigureAwait(false)).Count > 0 && !RigGoesToBed()) {
                boot.TryBootConnect(target);
                tries++;
                failedAt = null;
            }
        }
    }

    private bool RigGoesToBed() =>
        _services.GetService<HostGoingDown>()?.IsGoingDown == true
        || _services.GetService<RigOccupancy>()?.Holders().Contains(RigOccupancy.EndNight) == true;

    private bool ToggleOn(DeviceType type) {
        var conn = _services.GetRequiredService<IProfileStore>().GetEquipmentConnection();
        return type == DeviceType.Guider ? conn.Guider : AutoConnectEnabled(conn, type);
    }

    // The device's records as the store has them now (an earlier try can have found it at a new address). None once the
    // person removed it or switched its toggle off: then nobody asks for the connect any more.
    private async Task<IReadOnlyList<DiscoveredDeviceDto>> RecordsAsync(DiscoveredDeviceDto device, CancellationToken ct) =>
        !ToggleOn(device.Type) ? []
        : device.Type == DeviceType.Guider ? [device]
        : [.. (await _services.GetRequiredService<IEquipmentSelectionStore>().GetAllAsync(ct).ConfigureAwait(false))
            .Where(d => d.Type.Canonical() == device.Type.Canonical() && d.UniqueId == device.UniqueId)];

    private async Task<DiscoveredDeviceDto> LocateAsync(DiscoveredDeviceDto device, CancellationToken ct) {
        try {
            return await _services.GetRequiredService<IEquipmentReconnector>().LocateAsync(device, ct).WaitAsync(LocateTimeout, _time, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        }
#pragma warning disable CA1031 // not found is no failure: the saved address may answer
        catch (Exception ex) {
            LogLocateFailed(device.Type, device.Name, ex.Message);
            return device;
        }
#pragma warning restore CA1031
    }

    /// <summary>The profile auto-connect bool for a remembered Alpaca device's type; the guider's is read in <see cref="ToggleOn"/>.</summary>
    internal static bool AutoConnectEnabled(EquipmentConnectionDto conn, DeviceType type) => type switch {
        DeviceType.Camera => conn.Camera,
        DeviceType.Telescope => conn.Mount,
        DeviceType.Focuser => conn.Focuser,
        DeviceType.FilterWheel => conn.FilterWheel,
        DeviceType.Rotator => conn.Rotator,
        DeviceType.Dome => conn.Dome,
        DeviceType.SafetyMonitor => conn.SafetyMonitor,
        DeviceType.ObservingConditions => conn.Weather,
        DeviceType.FlatDevice or DeviceType.CoverCalibrator => conn.FlatPanel,
        DeviceType.Switch => conn.Switch,
        _ => false,
    };

    [LoggerMessage(Level = LogLevel.Information,
        Message = "Auto-connecting {DeviceType} '{DeviceName}' on boot (§52.1).")]
    private partial void LogReconnecting(DeviceType deviceType, string deviceName);

    [LoggerMessage(Level = LogLevel.Warning,
        Message = "Auto-connect of {DeviceType} '{DeviceName}' failed; it can be connected manually.")]
    private partial void LogConnectFailed(Exception ex, DeviceType deviceType, string deviceName);

    [LoggerMessage(Level = LogLevel.Information,
        Message = "No longer waiting for {DeviceType} '{DeviceName}': its connect-on-boot toggle is off, or it was removed.")]
    private partial void LogWaitStopped(DeviceType deviceType, string deviceName);

    [LoggerMessage(Level = LogLevel.Information,
        Message = "Could not look up where {DeviceType} '{DeviceName}' is served now ({Reason}); its saved address is used.")]
    private partial void LogLocateFailed(DeviceType deviceType, string deviceName, string reason);

    [LoggerMessage(Level = LogLevel.Warning,
        Message = "Auto-connect-on-boot could not read its inputs; skipping (devices can be connected manually).")]
    private partial void LogReadFailed(Exception ex);
}
