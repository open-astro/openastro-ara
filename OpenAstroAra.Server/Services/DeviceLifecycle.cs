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
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What the daemon last heard about a device's connection (#1539). Fault reaction reads it
/// before it touches hardware: a device the user disconnected is not reconnected behind their back.</summary>
public enum DesiredConnection {
    /// <summary>The user (or auto-connect on the user's behalf) asked for the device to be connected.</summary>
    ConnectedByUser,

    /// <summary>The user disconnected the device. Recovery leaves it alone.</summary>
    DisconnectedByUser,

    /// <summary>The device was lost (§42.3 trip) while the user wanted it connected. Recovery may reconnect it.</summary>
    Faulted,
}

/// <summary>#1539 — a device service whose lifecycle records the desired connection state, so the
/// §42.3 ladder can ask it instead of inferring a user disconnect from the observed state.</summary>
public interface IRecoverableDevice {
    /// <summary>Null while no device is selected.</summary>
    DesiredConnection? DesiredConnection { get; }

    /// <summary>The ladder's connect: dispatches like <c>ConnectAsync</c>, but refuses (false) when
    /// the user has disconnected the device. The check and the dispatch are one step under the
    /// device's gate, so a user disconnect cannot land between them. Unlike <c>ConnectAsync</c>, a device
    /// already Connected with no clean read since its connect is reconnected, not left as the no-op.</summary>
    bool TryRecover(DiscoveredDeviceDto device);

    /// <summary>#1246 — recovered, not just Connected: true once a refresh tick since the current connect
    /// read the device cleanly (ADR 0011 rule 2). A bridge that stays latched after a reconnect answers
    /// Connected while every read fails, and must walk the next rung rather than resume the run.
    /// False while the device is not Connected (Switch: true while none of its switches is connected);
    /// both callers ask it only once the state reads Connected.</summary>
    bool IsCleanlyConnected { get; }
}

/// <summary>#1901 — the connect on boot of one device, which waits for a device that does not answer yet. The wait is
/// over once the device connected, or as soon as somebody else decides about it: a connect, a disconnect or another
/// device. <see cref="EquipmentAutoConnectService"/> paces the tries; a lost device is the §42.3 ladder's, never this.</summary>
public interface IBootConnect {
    /// <summary>One try, dispatched like <c>ConnectAsync</c>. False, with nothing sent, when somebody decided about
    /// the device before the first try or since the last one.</summary>
    bool TryBootConnect(DiscoveredDeviceDto device);

    /// <summary>The connection state while the wait lasts; null once it is over.</summary>
    EquipmentConnectionState? BootWaitState { get; }

    /// <summary>Ends the wait like a disconnect: a try under way connects nothing any more. Does nothing once the wait is over.</summary>
    void StopBootWait();
}

/// <summary>The <see cref="IBootConnect"/> that serves a device; null when its connect has nothing to wait for (the manual wheel).</summary>
public interface IBootConnectSource {
    IBootConnect? BootConnectFor(DiscoveredDeviceDto device);
}

/// <summary>What a device class hands its <see cref="DeviceLifecycle{TDevice}"/> per refresh tick
/// (ADR 0011). <paramref name="EssentialReadError"/> is the essential read's failure (null when it
/// worked or the driver does not implement it); <paramref name="CommitLocked"/> stores the read
/// under the gate, and runs only while the read device is still the live one;
/// <paramref name="AfterCommit"/> runs off the gate once the commit happened.</summary>
internal readonly record struct DeviceRead(string? EssentialReadError, Action CommitLocked, Action? AfterCommit = null);

/// <summary>
/// ADR 0011 — a device's lifecycle in one module: connect (generation supersede), disconnect,
/// forget, the §32.4 refresh loop, the §42.3 connection probe and trip, the second-channel read
/// health, the #1246 clean-read gate, the #1539 desired connection state and the §60.9 state
/// publish. A device class holds one, and supplies its device adapter factory, its runtime read
/// (naming the essential read) and its failed-read threshold.
///
/// <see cref="Gate"/> is the one lock for the lifecycle and for the device class's own session
/// state (runtime cache, capabilities): the class takes it when it needs its fields and the
/// connection state in one critical section. Monitor is reentrant, so the properties below may be
/// read inside it.
/// </summary>
internal sealed class DeviceLifecycle<TDevice> : IBootConnect, IDisposable where TDevice : class, IDeviceAdapter {

    internal static readonly TimeSpan DefaultRefreshInterval = TimeSpan.FromSeconds(2);

    private readonly object _owner;
    private readonly DeviceType _type;
    private readonly string _noun;
    private readonly Func<DiscoveredDeviceDto, TDevice> _createDevice;
    private readonly Func<TDevice, DeviceRead> _read;
    private readonly Action _resetSessionLocked;
    private readonly Func<TDevice, Action>? _prepareSession;
    private readonly Action? _onConnected;
    private readonly bool _failedReadTrips;
    private readonly Func<bool>? _skipTick;
    private readonly Func<bool>? _stopOnTeardown;
    private readonly Action? _letGoLocked;
    private readonly Action<TDevice>? _teardownStop;
    private readonly ILogger _logger;
    private readonly EquipmentEventPublisher? _events;
    private readonly IEquipmentFaultSink? _faults;
    private readonly DeviceConnectionProbe _probe = new();
    private readonly DeviceHealthWatch _health;
    private readonly Timer _refreshTimer;
    private TDevice? _client;
    private DiscoveredDeviceDto? _device;
    private EquipmentConnectionState _state = EquipmentConnectionState.Disconnected;
    private EquipmentConnectionState _toldState = EquipmentConnectionState.Disconnected; // what State last answered to clients
    private DesiredConnection? _desired;
    private bool _bootWait;       // #1901 — the boot connect owns the device until it connects or somebody decides
    private bool _bootTryFailed;  // ... and a try has failed since
    private long _bootTry;        // the generation of the last boot try
    private DiscoveredDeviceDto? _connectAfterTry; // somebody pressed Connect during that try: sent if it fails
    private DateTimeOffset _lastTransition = DateTimeOffset.UtcNow;
    private bool _cleanReadSinceConnect;
    private readonly object _refreshGate = new();
    private bool _refreshing;
    private bool _refreshRequested;
    private long _connectGeneration;
    private bool _disposed;

    /// <param name="owner">The device class, named by <see cref="ObjectDisposedException"/>.</param>
    /// <param name="noun">The device in messages and operation types ("rotator").</param>
    /// <param name="read">The runtime read, off the gate, on a device that answered its probe.</param>
    /// <param name="resetSessionLocked">Clears the class's session state; called under the gate on
    /// adopt, disconnect and trip.</param>
    /// <param name="failedReadThreshold">Consecutive failed essential reads that make the device degraded,
    /// once they also lasted as long as that many regular ticks (<see cref="DeviceHealthWatch.RefreshPeriod"/>).</param>
    /// <param name="prepareSession">Optional read-once work (capabilities), off the gate after the connect;
    /// the action it returns runs under the gate on adopt, before the device reads Connected.</param>
    /// <param name="onConnected">Optional, runs off the gate once a connect adopted and its seed read
    /// finished, while the device still reads Connected (Switch: the late cooling-fan catch-up).</param>
    /// <param name="skipTick">Optional: true makes a refresh tick do nothing (no probe, no read). The Camera waits out
    /// its blocking image download this way, since a serializing Alpaca bridge queues every request behind it.</param>
    /// <param name="stopOnTeardown">Optional: false makes a teardown skip <see cref="IDeviceAdapter.Stop"/>. The Camera
    /// aborts its exposure only while a capture is in flight (ZWO and QHY drivers throw from AbortExposure when idle).</param>
    /// <param name="letGoLocked">Optional, under the gate: a person lets go of the device (a disconnect, or a removal that goes
    /// ahead), before its teardown.</param>
    /// <param name="teardownStop">Optional: what a teardown calls in place of <see cref="IDeviceAdapter.Stop"/>. A throw is ignored
    /// like one of that.</param>
    /// <param name="clock">Times the failed reads (monotonic); tests hand in their own.</param>
    /// <param name="failedReadTrips">A failed essential read or a failed connection probe is a lost connection:
    /// the device goes to Error with a Disconnected fault on that read or probe, instead of a degraded episode
    /// or a lost streak after their thresholds (SafetyMonitor, ADR 0011 rule 3: a dead monitor is never read as safe).</param>
    public DeviceLifecycle(object owner, DeviceType type, string noun,
            Func<DiscoveredDeviceDto, TDevice> createDevice, Func<TDevice, DeviceRead> read,
            Action resetSessionLocked, int failedReadThreshold, ILogger logger,
            EquipmentEventPublisher? events, IEquipmentFaultSink? faults,
            Func<TDevice, Action>? prepareSession = null, Action? onConnected = null, bool failedReadTrips = false,
            Func<bool>? skipTick = null, Func<bool>? stopOnTeardown = null, TimeProvider? clock = null,
            Action? letGoLocked = null, Action<TDevice>? teardownStop = null) {
        _skipTick = skipTick;
        _stopOnTeardown = stopOnTeardown;
        _letGoLocked = letGoLocked;
        _teardownStop = teardownStop;
        _owner = owner;
        _type = type;
        _noun = noun;
        _createDevice = createDevice;
        _read = read;
        _resetSessionLocked = resetSessionLocked;
        _prepareSession = prepareSession;
        _onConnected = onConnected;
        _failedReadTrips = failedReadTrips;
        _logger = logger;
        _events = events;
        _faults = faults;
        _health = new DeviceHealthWatch(type, faults, failedReadThreshold, clock) { RefreshPeriod = DefaultRefreshInterval };
        _refreshTimer = new Timer(_ => Refresh(), state: null, DefaultRefreshInterval, DefaultRefreshInterval);
    }

    public object Gate { get; } = new();

    // #1265 — bench-test knob: a fixture that needs "several ticks" waits milliseconds.
    public TimeSpan RefreshPeriod {
        set {
            _health.RefreshPeriod = value;
            _refreshTimer.Change(value, value);
        }
    }

    public bool IsDisposed { get { lock (Gate) { return _disposed; } } }

    public DiscoveredDeviceDto? Device { get { lock (Gate) { return _device; } } }

    // #1127 — the record the card names; the reconnector falls back to it.
    public DiscoveredDeviceDto? RetainedDevice { get { lock (Gate) { return _disposed ? null : _device; } } }

    /// <summary>The connection state, as clients hear it. #1901 — a wait after a boot is one Error from its first failed try
    /// to its end: an app that does not know the wait would show its "did not connect" again at every try.</summary>
    public EquipmentConnectionState State { get { lock (Gate) { return IsWaitingForDevice ? EquipmentConnectionState.Error : _state; } } }

    /// <summary>A plan can wait for the device: it is connected, being connected or was lost. False when nobody connected it, when
    /// the person disconnected it, and once disposed.</summary>
    public bool MayComeBack { get { lock (Gate) { return !_disposed && State != EquipmentConnectionState.Disconnected; } } }

    /// <summary>#1901 — the device did not answer the connect on boot and Ara keeps trying.</summary>
    public bool IsWaitingForDevice { get { lock (Gate) { return _bootWait && _bootTryFailed; } } }

    /// <summary>When the connection state last changed (the SafetyMonitor DTO reports it).</summary>
    public DateTimeOffset LastTransition { get { lock (Gate) { return _lastTransition; } } }

    public DesiredConnection? Desired { get { lock (Gate) { return _device is null ? null : _desired; } } }

    /// <summary>#1246 — true once a refresh tick since the current connect read the essential read cleanly.</summary>
    public bool HasCleanReadSinceConnect {
        get { lock (Gate) { return _state == EquipmentConnectionState.Connected && _cleanReadSinceConnect; } }
    }

    /// <summary>The live device while connected and not disposed, else null.</summary>
    public TDevice? Live {
        get { lock (Gate) { return !_disposed && _state == EquipmentConnectionState.Connected ? _client : null; } }
    }

    /// <summary>The live device, or null when not connected. Throws once disposed.</summary>
    public TDevice? ConnectedDevice() {
        lock (Gate) {
            ObjectDisposedException.ThrowIf(_disposed, _owner);
            return _state == EquipmentConnectionState.Connected ? _client : null;
        }
    }

    /// <summary>True while <paramref name="device"/> is the connected session's device.</summary>
    public bool IsLive(TDevice device) {
        lock (Gate) {
            return !_disposed && _state == EquipmentConnectionState.Connected && ReferenceEquals(_client, device);
        }
    }

    /// <summary>True while <paramref name="device"/> is the held device (connected or tripped):
    /// work started on a superseded device must not touch the current session.</summary>
    public bool IsCurrent(TDevice device) {
        lock (Gate) {
            return ReferenceEquals(_client, device);
        }
    }

    /// <summary>The selected device record while <paramref name="device"/> is current, else null.</summary>
    public DiscoveredDeviceDto? DeviceIfCurrent(TDevice device) {
        lock (Gate) {
            return ReferenceEquals(_client, device) ? _device : null;
        }
    }

    public Task<OperationAcceptedDto> ConnectAsync(DiscoveredDeviceDto device, string? idempotencyKey) {
        ArgumentNullException.ThrowIfNull(device);
        lock (Gate) {
            ObjectDisposedException.ThrowIf(_disposed, _owner);
            _desired = DesiredConnection.ConnectedByUser;
            _bootWait = false;
            Dispatch(device, recovering: false);
        }
        return Task.FromResult(Accepted($"{_noun}.connect", idempotencyKey));
    }

    public bool TryRecover(DiscoveredDeviceDto device) {
        ArgumentNullException.ThrowIfNull(device);
        lock (Gate) {
            // #1763 — also after Remove: the store may still remember a device the service forgot.
            if (_disposed || _desired == DesiredConnection.DisconnectedByUser) {
                return false;
            }
            _bootWait &= _device?.UniqueId == device.UniqueId;
            _bootTryFailed = false; // the caller waits for this connect, so its state shows
            Dispatch(device, recovering: true);
            return true;
        }
    }

    public bool TryBootConnect(DiscoveredDeviceDto device) {
        ArgumentNullException.ThrowIfNull(device);
        lock (Gate) {
            if (_disposed || (_bootWait ? _device?.UniqueId != device.UniqueId : _desired is not null)) {
                return false;
            }
            if (!_bootWait) {
                _bootWait = true;
                _bootTryFailed = false;
            }
            _desired = DesiredConnection.ConnectedByUser;
            if (_state is not (EquipmentConnectionState.Connecting or EquipmentConnectionState.Connected)) {
                Dispatch(device, recovering: false);
                _bootTry = _connectGeneration;
            }
            return true;
        }
    }

    public EquipmentConnectionState? BootWaitState { get { lock (Gate) { return _bootWait && !_disposed ? _state : null; } } }

    public void StopBootWait() {
        lock (Gate) {
            if (_bootWait && !_disposed) {
                _ = DisconnectAsync(null);
            }
        }
    }

    // Caller holds Gate. A connect to the device already connecting or connected is a no-op, except the
    // ladder's dispatch to a device Connected with no clean read since its connect (#1246, ADR 0011 rule 2):
    // a bridge that answers Connected while its reads fail needs the disconnect/connect pair again.
    private void Dispatch(DiscoveredDeviceDto device, bool recovering) {
        var unreadSession = recovering && _state == EquipmentConnectionState.Connected && !_cleanReadSinceConnect;
        if ((_state == EquipmentConnectionState.Connecting || _state == EquipmentConnectionState.Connected)
            && _device?.UniqueId == device.UniqueId && !unreadSession) {
            if (_state == EquipmentConnectionState.Connecting && _connectGeneration == _bootTry) {
                // #1901 — a boot try's search may have begun before the device was there (a mount that joins the Wi-Fi
                // late), and its failure is no answer to this connect: a new one follows it. Never two side by side.
                _connectAfterTry = device;
            }
            TellState();
            return;
        }
        // #1246 — the old session's Connected=false must reach the device BEFORE the new session's
        // Connected=true (that ordered pair is what clears a latched bridge), so the teardown is handed
        // to the connect task instead of racing beside it.
        var previous = _client;
        _client = null;
        // §60.9 — a lost or failed device is torn down before the replacement's Connecting, so a WS
        // subscriber sees a clean transition (Error → Disconnected → Connecting).
        if (_state == EquipmentConnectionState.Error) {
            SetState(EquipmentConnectionState.Disconnected);
        }
        StartConnect(device, previous);
    }

    // Caller holds Gate.
    private void StartConnect(DiscoveredDeviceDto device, TDevice? previous) {
        _device = device;
        _connectAfterTry = null;
        var generation = ++_connectGeneration;
        SetState(EquipmentConnectionState.Connecting);
        _ = Task.Run(() => ConnectInBackground(device, generation, previous), CancellationToken.None);
    }

    public Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey) {
        TDevice? client;
        lock (Gate) {
            ObjectDisposedException.ThrowIf(_disposed, _owner);
            _connectGeneration++;
            _bootWait = false;
            _letGoLocked?.Invoke();
            client = _client;
            _client = null;
            _health.Reset(); // a standing degraded episode ends with the session (resolved, not left to seed)
            _faults?.LossIsOver(_type, _device?.UniqueId);
            _resetSessionLocked();
            // #1901 — also with no device yet: a boot connect that still looks its device up finds that somebody decided.
            _desired = DesiredConnection.DisconnectedByUser;
            if (_device is not null) {
                SetState(EquipmentConnectionState.Disconnected);
            }
        }
        if (client is not null) {
            _ = Task.Run(() => SafeDisconnectDispose(client), CancellationToken.None);
        }
        return Task.FromResult(Accepted($"{_noun}.disconnect", idempotencyKey));
    }

    public async Task<bool> ForgetAsync() {
        lock (Gate) {
            ObjectDisposedException.ThrowIf(_disposed, _owner);
            if (_device is null) {
                return false;
            }
            ThrowIfLiveLocked();
        }
        // The SAME teardown as a disconnect. An Error reached from Connected (§42.3 trip) still holds
        // a live, adopted client, and the card offers no Disconnect there — so Remove must release
        // the driver itself (#1108 review).
        await DisconnectAsync(null).ConfigureAwait(false);
        lock (Gate) {
            ObjectDisposedException.ThrowIf(_disposed, _owner);
            if (_device is null) {
                return false;
            }
            // A connect that raced in between the two locks is live again — refuse, don't drop.
            ThrowIfLiveLocked();
            var removed = _device;
            _device = null;
            // _desired stays DisconnectedByUser (set by the disconnect above) until the user's next connect (#1763).
            // §60.9 — a second open client drops its card on this instead of waiting for its next poll (#1127).
            _events?.Removed(_type, removed.UniqueId, removed.Name);
            return true;
        }
    }

    private void ThrowIfLiveLocked() {
        if (State is EquipmentConnectionState.Connecting or EquipmentConnectionState.Connected) {
            throw new InvalidOperationException($"the {_noun} is connected — disconnect it before removing it");
        }
    }

    public void Refresh() => Refresh(asked: false);

    private void Refresh(bool asked) {
        lock (_refreshGate) {
            if (_refreshing) {
                _refreshRequested |= asked;
                return;
            }
            _refreshing = true;
        }
        try {
            do {
                RefreshPass();
            } while (AnotherPassAsked());
        } catch {
            lock (_refreshGate) {
                _refreshing = false;
            }
            throw;
        }
    }

    // The last look for a request and the end of the refresh are one step. Between the two a request found the refresh still
    // running, left it the pass, and got none: the device showed the value from before the command until the next tick.
    private bool AnotherPassAsked() {
        lock (_refreshGate) {
            _refreshing = _refreshRequested;
            _refreshRequested = false;
            return _refreshing;
        }
    }

    /// <summary>A refresh now (a command just changed the device): when a tick is already in flight it
    /// makes one more pass after it, so a write that lands mid-tick is not left stale until the next period.</summary>
    public void RequestRefresh() => Refresh(asked: true);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Timer-callback boundary: an unhandled exception in a System.Threading.Timer callback crashes the process. The device class's reads already absorb device failures; this catch-all is a hard backstop so a refresh tick can never fault the daemon. CA1031's log-and-recover boundary applies.")]
    private void RefreshPass() {
        if (_skipTick?.Invoke() == true) {
            return;
        }
        try {
            TDevice? client;
            lock (Gate) {
                if (_disposed || _state != EquipmentConnectionState.Connected) {
                    return;
                }
                client = _client;
            }
            if (client is null) {
                return;
            }
            // §42.3 — the ONE deliberate connection probe per tick. The runtime reads swallow
            // failures (an unsupported property must stay benign), so the probe is the only
            // disconnect-detection source; a consecutive-failure streak trips the device to Error.
            if (!ProbeConnected(client)) {
                if (_failedReadTrips) {
                    // ADR 0011 rule 3 — a failed probe is a failed essential read: no safe verdict outlives it.
                    TripConnectionLost(client, "stopped answering its connection probe");
                } else if (ObserveProbeIfLive(client, probeSucceeded: false) == ProbeVerdict.Lost) {
                    TripConnectionLost(client,
                        $"stopped answering {DeviceConnectionProbe.DefaultLostThreshold} consecutive connection probes");
                }
                return; // the device didn't answer — skip this tick's reads
            }
            ObserveProbeIfLive(client, probeSucceeded: true);
            var read = _read(client);
            var committed = false;
            var tripOnRead = false;
            lock (Gate) {
                if (_state == EquipmentConnectionState.Connected && ReferenceEquals(_client, client)) {
                    read.CommitLocked();
                    tripOnRead = _failedReadTrips && read.EssentialReadError is not null;
                    if (!tripOnRead) {
                        _health.Observe(read.EssentialReadError is null, read.EssentialReadError, _device);
                    }
                    _cleanReadSinceConnect |= read.EssentialReadError is null;
                    committed = true;
                }
            }
            if (tripOnRead) {
                TripConnectionLost(client, $"its essential read failed: {read.EssentialReadError}");
            }
            if (committed) {
                read.AfterCommit?.Invoke();
            }
        } catch (Exception ex) {
            DeviceLifecycleLog.RuntimeReadFailed(_logger, ex, _type);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background connect boundary: building the device and setting Connected can throw arbitrary driver/HTTP/socket exceptions; any escape must surface as the Error state and be contained, never fault the fire-and-forget task or the daemon. CA1031's log-and-recover boundary applies.")]
    [SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope",
        Justification = "Ownership is explicit: on every non-adopt path SafeDisconnectDispose disposes the device; on the adopt path it is stored in _client (local set to null) and disposed later by DisconnectAsync/Dispose.")]
    private void ConnectInBackground(DiscoveredDeviceDto device, long generation, TDevice? previous) {
        TDevice? client = null;
        var adopted = false;
        try {
            if (previous is not null) {
                SafeDisconnectDispose(previous);
            }
            client = _createDevice(device);
            client.Connect();
            var commitPrepared = _prepareSession?.Invoke(client);
            lock (Gate) {
                if (!_disposed && _connectGeneration == generation) {
                    _client = client;
                    _probe.Reset();      // §42.3 — a fresh session starts a fresh streak
                    _health.Reset();
                    _cleanReadSinceConnect = false;
                    _resetSessionLocked(); // don't serve a prior device's runtime
                    commitPrepared?.Invoke();
                    _desired = DesiredConnection.ConnectedByUser;
                    _bootWait = false;
                    SetState(EquipmentConnectionState.Connected);
                    _faults?.LossIsOver(_type, device.UniqueId);
                    adopted = true;
                }
            }
            if (!adopted) {
                SafeDisconnectDispose(client);
                return;
            }
            client = null; // ownership transferred to _client
            Refresh(); // seed runtime through the guarded path
            bool stillConnected;
            lock (Gate) {
                stillConnected = _state == EquipmentConnectionState.Connected;
                if (stillConnected) {
                    // The Connected push went out before this seed read; tell clients the details
                    // are cached so they re-read now.
                    _events?.DetailsReady(_type, _device?.UniqueId, _device?.Name);
                }
            }
            if (stillConnected) {
                var host = AlpacaDeviceAddress.Host(device);
                DeviceLifecycleLog.Connected(_logger, _type, device.Name, host, device.IpPort, device.AlpacaDeviceNumber);
                _onConnected?.Invoke();
            }
        } catch (Exception ex) {
            if (!adopted) {
                if (client is not null) {
                    SafeDisconnectDispose(client);
                }
                var matters = false; // a connect that somebody waits for: the whole failure is logged
                lock (Gate) {
                    if (!_disposed && _connectGeneration == generation) {
                        if (_connectAfterTry is { } asked) {
                            StartConnect(asked, previous: null);
                        } else {
                            matters = !IsWaitingForDevice;
                            _bootTryFailed |= _bootWait;
                            SetState(EquipmentConnectionState.Error);
                        }
                    }
                }
                if (!matters) {
                    DeviceLifecycleLog.TryFailed(_logger, _type, device.Name, ex.Message);
                } else {
                    DeviceLifecycleLog.ConnectFailed(_logger, ex, _type, device.Name);
                }
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort teardown: Stop / Disconnect can throw driver/HTTP exceptions, which must be swallowed so Dispose always runs and cleanup completes. CA1031's log-and-recover boundary applies.")]
    private void SafeDisconnectDispose(TDevice client) {
        try {
            // Interrupt any in-flight motion so a disconnect mid-move fails fast rather than waiting
            // out the full ASCOM timeout.
            if (_stopOnTeardown?.Invoke() != false) {
                if (_teardownStop is { } stop) {
                    stop(client);
                } else {
                    client.Stop();
                }
            }
        } catch (Exception ex) {
            DeviceLifecycleLog.TeardownIgnored(_logger, ex, _type);
        }
        try {
            client.Disconnect();
        } catch (Exception ex) {
            DeviceLifecycleLog.TeardownIgnored(_logger, ex, _type);
        }
        DisposeQuietly(client);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort teardown: ASCOM-backed clients have been known to throw from Dispose(); the throw must be swallowed (and logged) rather than escape into a fire-and-forget Task.Run. CA1031's log-and-recover boundary applies.")]
    private void DisposeQuietly(TDevice client) {
        try {
            client.Dispose();
        } catch (Exception ex) {
            DeviceLifecycleLog.TeardownIgnored(_logger, ex, _type);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The probe's whole job is turning any transport/driver exception into a failed-probe observation. CA1031's log-and-recover boundary applies.")]
    private static bool ProbeConnected(TDevice c) {
        try { return c.Connected; } catch (Exception) { return false; }
    }

    /// <summary>After a command of <paramref name="device"/> failed: one question whether it is still there, off the caller's
    /// thread. No answer within <paramref name="limit"/> is a lost connection now, not after the streak of the next ticks.</summary>
    public async Task TripIfSilentAsync(TDevice device, string reason, TimeSpan limit, CancellationToken ct) {
        bool answers;
        try {
            answers = await Task.Run(() => ProbeConnected(device), CancellationToken.None).WaitAsync(limit, ct).ConfigureAwait(false);
        } catch (TimeoutException) {
            answers = false;
        }
        if (!answers) {
            TripConnectionLost(device, reason);
        }
    }

    // Only a probe of the LIVE client may feed the streak: the blocking probe runs outside the gate,
    // so a concurrent reconnect can have swapped the client (and reset the probe) meanwhile. The
    // liveness check and the Observe are ONE operation; null means the observation was discarded.
    private ProbeVerdict? ObserveProbeIfLive(TDevice client, bool probeSucceeded) {
        lock (Gate) {
            return ReferenceEquals(_client, client) ? _probe.Observe(probeSucceeded) : null;
        }
    }

    /// <summary>§42.3 — declare the device lost: Connected → Error (keeps _device so a reconnect can find
    /// it), desired state Faulted, and publish the §42.2 fault. Re-checks the probed client under the gate:
    /// a reconnect between the read and this trip must never flip the NEW, healthy session to Error.
    /// The fault goes out under the same gate, as a degraded one does: a reconnect needs the gate too, so nobody
    /// hears "lost" after the device is connected again.
    /// <paramref name="reason"/> is the user-facing fault text (the probe, a class's own detector).</summary>
    public bool TripConnectionLost(TDevice probed, string reason) {
        DiscoveredDeviceDto? device;
        lock (Gate) {
            if (_state != EquipmentConnectionState.Connected || !ReferenceEquals(_client, probed)) {
                return false;
            }
            device = _device;
            _desired = DesiredConnection.Faulted;
            SetState(EquipmentConnectionState.Error);
            _probe.Reset();
            _health.Reset();
            _resetSessionLocked();
            _faults?.Publish(new EquipmentFaultEvent(_type, device?.UniqueId, device?.Name,
                EquipmentFaultKind.Disconnected, reason, DateTimeOffset.UtcNow));
        }
        DeviceLifecycleLog.ConnectionLost(_logger, _type, device?.Name ?? "?");
        return true;
    }

    // Caller holds Gate.
    private void SetState(EquipmentConnectionState state) {
        _state = state;
        TellState();
    }

    // Caller holds Gate; the publisher's synchronous part only serializes a small payload and hands off.
    private void TellState() {
        var state = State;
        if (_toldState == state) {
            return;
        }
        _toldState = state;
        _lastTransition = DateTimeOffset.UtcNow;
        _events?.StateChanged(_type, _device?.UniqueId, _device?.Name, state);
    }

    private static OperationAcceptedDto Accepted(string operationType, string? idempotencyKey) =>
        new(OperationId: Guid.NewGuid(),
            OperationType: operationType,
            AcceptedUtc: DateTimeOffset.UtcNow,
            IdempotencyKey: idempotencyKey);

    public void Dispose() {
        TDevice? client;
        lock (Gate) {
            if (_disposed) {
                return;
            }
            _disposed = true;
            client = _client;
            _client = null;
        }
        _refreshTimer.Dispose();
        // Release resources only, not SafeDisconnectDispose: the courtesy Stop/Disconnect are
        // blocking HTTP calls that would hang container shutdown if the device is unreachable.
        if (client is not null) {
            DisposeQuietly(client);
        }
    }
}

internal static partial class DeviceLifecycleLog {
    [LoggerMessage(Level = LogLevel.Information, Message = "{DeviceType} connected: {Name} at {Host}:{Port}/{Device}")]
    public static partial void Connected(ILogger logger, DeviceType deviceType, string name, string host, int port, int device);

    [LoggerMessage(Level = LogLevel.Error, Message = "{DeviceType} connect failed for {Name}")]
    public static partial void ConnectFailed(ILogger logger, Exception ex, DeviceType deviceType, string name);

    [LoggerMessage(Level = LogLevel.Information, Message = "{DeviceType} '{Name}' did not answer this try: {Reason}")]
    public static partial void TryFailed(ILogger logger, DeviceType deviceType, string name, string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "{DeviceType} '{Device}' stopped answering — marked Error (§42.3)")]
    public static partial void ConnectionLost(ILogger logger, DeviceType deviceType, string device);

    [LoggerMessage(Level = LogLevel.Warning, Message = "{DeviceType} runtime read failed")]
    public static partial void RuntimeReadFailed(ILogger logger, Exception ex, DeviceType deviceType);

    [LoggerMessage(Level = LogLevel.Debug, Message = "ignored error while disconnecting {DeviceType} during teardown")]
    public static partial void TeardownIgnored(ILogger logger, Exception ex, DeviceType deviceType);
}
