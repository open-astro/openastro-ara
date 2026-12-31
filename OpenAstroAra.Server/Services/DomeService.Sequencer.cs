#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Server.Services;

/// <summary>What the dome says that it can do; null = it has not said. Read once per connection, and again while one is null.</summary>
internal readonly record struct DomeCaps(
    bool? CanSetShutter, bool? CanSetAzimuth, bool? CanSyncAzimuth, bool? CanPark, bool? CanFindHome,
    // §25.5.5 — gates the "set park position" control (distinct from CanPark: a dome can be
    // parkable at a factory position without accepting a new one).
    bool? CanSetPark) {
    public bool AllSaid => CanSetShutter is not null && CanSetAzimuth is not null && CanSyncAzimuth is not null
        && CanPark is not null && CanFindHome is not null && CanSetPark is not null;
}

/// <summary>
/// The dome as the Sequencer's <see cref="IDomeRole"/>, the daemon's <see cref="IDomePort"/> and centering's
/// <see cref="IPlateSolveDome"/> (#1545, ADR 0023): the one singleton that serves the REST interface too.
/// A command drives the device and comes back when the dome says that it is done, after a bounded wait. Following the
/// mount goes through the <see cref="DomeFollower"/> that the composition root attaches (#1689).
/// </summary>
public sealed partial class DomeService : IDomePort, IPlateSolveDome {

    bool IPlateSolveDome.CanTurn => GetReading() is { Connected: true, CanSetAzimuth: true };

    // ADR 0011 rule 5: the dome commands' timeout values and terminal condition. Hard timeout = wall-clock
    // ceiling for the blocking call only (the settle wait adds at most 1,800 x 100 ms = 180s, so ~8min
    // worst case for a physical dome). The motion flag is required: an unreadable read keeps polling.
    internal static readonly DeviceCommandPolicy DomePolicy = new(Contracts.DeviceType.Dome,
        HardTimeout: TimeSpan.FromMinutes(5), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 1800);

    // Test seam: millisecond timeouts. Production keeps DomePolicy.
    internal DeviceCommandPolicy CommandPolicy { get; init; } = DomePolicy;
    private DeviceCommand? _command;
    private DeviceCommand Command => _command ??= new DeviceCommand(CommandPolicy, _faults, _logger);

    // Sanity bound on the post-slew azimuth, paired with the authoritative !Slewing signal. Generous
    // (5°) on purpose: physical domes settle within their own 1–5° positioning accuracy, so a tighter
    // window would let a *completed* slew (Slewing==false) get vetoed and time out. It still guards
    // against a premature exit where Slewing hasn't yet asserted and the dome is at its old heading.
    private const double AzimuthToleranceDeg = 5.0;

    // Both are served from the §32.4 cache: no blocking HTTP on the sequence thread.
    public DomeReading GetReading() {
        lock (_gate) {
            return _lifecycle.Live is null ? default : new DomeReading(true, _shutter, _domeCaps?.CanSetAzimuth, _domeCaps?.CanFindHome);
        }
    }

    public DomeStatus GetStatus() {
        lock (_gate) {
            var state = _lifecycle.IsDisposed ? EquipmentConnectionState.Error : _lifecycle.State;
            return state != EquipmentConnectionState.Connected ? new DomeStatus(state)
                : new DomeStatus(state, _lifecycle.Device?.Name ?? string.Empty, _shutter, _domeCaps?.CanSetShutter, _domeCaps?.CanSetAzimuth,
                    _runtime.AzimuthDeg, _slewing);
        }
    }

    // Anything the driver answers that is no shutter state is not known.
    private static DomeShutter MapShutter(AscomShutter s) => s switch {
        AscomShutter.Open => DomeShutter.Open,
        AscomShutter.Closed => DomeShutter.Closed,
        AscomShutter.Opening => DomeShutter.Opening,
        AscomShutter.Closing => DomeShutter.Closing,
        AscomShutter.Error => DomeShutter.Error,
        _ => DomeShutter.Unknown,
    };

    public Task OpenShutterAsync(CancellationToken ct) =>
        RunCommandAsync("dome.shutter.open", "The dome shutter was not opened", MoveShutter(DomeShutter.Opening, c => c.OpenShutter()), c => ReadShutter(c) == AscomShutter.Open, ct,
            caps => caps.CanSetShutter, "it says that it cannot move a shutter", DomeShutter.Open);

    // No look at CanSetShutter: see the role.
    public Task CloseShutterAsync(CancellationToken ct) =>
        RunCommandAsync("dome.shutter.close", "The dome shutter was not closed", MoveShutter(DomeShutter.Closing, c => c.CloseShutter()), c => ReadShutter(c) == AscomShutter.Closed, ct,
            shutterWhenDone: DomeShutter.Closed);

    public Task ParkAsync(CancellationToken ct) {
        StopFollowing("the dome was parked");
        return RunCommandAsync("dome.park", "The dome was not parked", Turn(c => c.Park()), c => ReadAtPark(c) && !ReadSlewing(c), ct,
            caps => caps.CanPark, "it says that it cannot park");
    }

    public Task FindHomeAsync(CancellationToken ct) {
        StopFollowing("the dome was sent home");
        return RunCommandAsync("dome.findhome", "The dome did not go to its home position", Turn(c => c.FindHome()), c => ReadAtHome(c) && !ReadSlewing(c), ct,
            caps => caps.CanFindHome, "it says that it cannot find it");
    }

    public Task SlewToAzimuthAsync(double azimuthDeg, CancellationToken ct) {
        StopFollowing("the dome was turned by hand");
        return FollowSlewAsync(azimuthDeg, ct);
    }

    // The slew itself, without the stop-following side effect: the follower's own moves and a one-off sync use it.
    internal Task FollowSlewAsync(double degrees, CancellationToken ct) {
        var target = NormalizeAzimuth(degrees);
        return RunCommandAsync("dome.slew", FormattableString.Invariant($"The dome did not turn to {degrees:0.#}°"),
            Turn(c => c.SlewToAzimuth(target)), c => !ReadSlewing(c) && AzimuthReached(c, target), ct, caps => caps.CanSetAzimuth, "it says that it cannot turn to an azimuth");
    }

    private const string NotFollowing = "The dome could not start to follow the mount";

    public async Task EnableFollowingAsync(CancellationToken ct) {
        var dome = GetReading();
        if (!dome.Connected) {
            throw Refused(EquipmentRefusalCause.NotConnected, NotFollowing, NotConnectedReason);
        }
        if (_follower is not { } follower) {
            throw Refused(EquipmentRefusalCause.NotSupported, NotFollowing, "following the mount is not available");
        }
        if (dome.CanSetAzimuth == false) {
            throw Refused(EquipmentRefusalCause.NotSupported, NotFollowing, "it says that it cannot turn to an azimuth");
        }
        try {
            await follower.Start().ConfigureAwait(false);
        } catch (InvalidOperationException ex) {
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotKnown, $"{NotFollowing}. {ex.Message}"); // the geometry is not set
        }
    }

    public Task DisableFollowingAsync(CancellationToken ct) {
        StopFollowing("turned off");
        return Task.CompletedTask;
    }

    private const string NotConnectedReason = "the dome is not connected";

    private static EquipmentRefusedException Refused(EquipmentRefusalCause cause, string what, string why) => new(cause, $"{what}: {why}.");

    /// <param name="notDone">The start of a refusal: what did not happen.</param>
    /// <param name="can">The ability the command needs. Only a clear "no" refuses: a dome that has not said it is asked.</param>
    /// <param name="cannot">The reason of that refusal.</param>
    /// <param name="shutterWhenDone">See <see cref="ReportDone"/>.</param>
    private async Task RunCommandAsync(string op, string notDone, Action<IDomeDevice> action, Func<IDomeDevice, bool> isDone, CancellationToken ct,
            Func<DomeCaps, bool?>? can = null, string cannot = "", DomeShutter shutterWhenDone = DomeShutter.Unknown) {
        IDomeDevice? client;
        DomeCaps? caps;
        lock (_gate) {
            (client, caps) = (_lifecycle.Live, _domeCaps);
        }
        if (client is null) {
            throw Refused(EquipmentRefusalCause.NotConnected, notDone, NotConnectedReason);
        }
        if (caps is { } said && can?.Invoke(said) == false) {
            throw Refused(EquipmentRefusalCause.NotSupported, notDone, cannot);
        }
        await Command.RunAsync(new DeviceCommandRequest(op,
            Call: () => Send(client, action),
            IsLive: () => _lifecycle.IsLive(client),
            CurrentDevice: () => _lifecycle.DeviceIfCurrent(client),
            Terminal: () => ReadCondition(client, isDone),
            Polled: _lifecycle.Refresh), ct).ConfigureAwait(false);
        ReportDone(client, shutterWhenDone);
    }

    // A command is done: how the dome stands, read directly and shown from now on, because the plan looks at once. A
    // refresh cannot do it, as one from before may be under way. The shutter and the rotation are independent, so another
    // command can come during this read: then it is read again. The command was seen to be done, so a shutter read that
    // fails now does not undo that: it counts as shutterWhenDone.
    private void ReportDone(IDomeDevice client, DomeShutter shutterWhenDone) {
        while (_lifecycle.IsLive(client)) {
            int changes;
            lock (_gate) {
                changes = _changes;
            }
            var read = ReadRuntime(client, out _, shutterWhenDone);
            lock (_gate) {
                if (changes == _changes && _lifecycle.IsLive(client)) {
                    _changes++;
                    CommitLocked(read);
                    return;
                }
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-poll predicate boundary: a transient/unsupported device read throws; report null ('unknown') so the wait keeps polling rather than faulting. CA1031's log-and-recover boundary applies.")]
    private static bool? ReadCondition(IDomeDevice client, Func<IDomeDevice, bool> isDone) {
        try {
            return isDone(client);
        } catch (Exception) {
            return null;
        }
    }

    // Guarded per-field reads used by the terminal-condition predicates (each may throw on an
    // unsupported/transient property; the predicate treats a throw as not-yet-done via ReadCondition).
    private static AscomShutter ReadShutter(IDomeDevice c) => c.ShutterStatus;
    private static bool ReadAtPark(IDomeDevice c) => c.AtPark;
    private static bool ReadAtHome(IDomeDevice c) => c.AtHome;
    private static bool ReadSlewing(IDomeDevice c) => c.Slewing;
    private static bool AzimuthReached(IDomeDevice c, double target) => RotatorDriftWatch.AngularDistanceDeg(c.Azimuth, target) < AzimuthToleranceDeg;

    private static double NormalizeAzimuth(double deg) {
        var a = deg % 360.0;
        return a < 0 ? a + 360.0 : a;
    }
}
