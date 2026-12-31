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
using OpenAstroAra.Sequencer.Connections;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What Emergency Stop did with the dome (#2500).</summary>
/// <param name="Stopped">The dome took the stop.</param>
/// <param name="ShutterCloses">Its shutter goes on closing, or closes again after the stop.</param>
/// <param name="Failed">The failed steps, as the result names them. Null = none.</param>
/// <param name="Closed">Set when Ara sent the close again: true once the shutter reads closed, or somebody gave it another
/// command since; false when it did not report in time that it is closed.</param>
public readonly record struct DomeEmergencyStop(bool Stopped = false, bool ShutterCloses = false, IReadOnlyList<string>? Failed = null, Task<bool>? Closed = null) {
    public const string StopFailed = "stop_dome";
    public const string CloseFailed = "close_dome_shutter";
    public const string ShutterNotKnown = "read_dome_shutter";
    public const string RoofLeftOpen = "roof_left_open";
}

/// <summary>
/// #2500 — the dome's part of Emergency Stop. A dome that turns and a shutter that opens stop. A shutter, or a roof, that
/// closes finishes, so that the gear is not left open to the rain. ASCOM has one stop for both (<c>AbortSlew</c>), so the
/// shutter is read right before it. When the dome turns while its shutter closes, both are stopped and the close is sent
/// again at once: the only case in which Ara sends one here. No other move is ever sent.
/// A roof (a dome that cannot turn) comes down over the mount, so a closing one finishes only when the mount reads parked;
/// else it stops, and stays open until a person closes it.
/// </summary>
public sealed partial class DomeService {

    // A read that takes longer counts as no answer. With the two waits below it all ends within Emergency Stop's 10 s, but for
    // a driver that is slow at every read: then the stop is named as failed, although it may have worked.
    internal TimeSpan StopReadLimit { get; init; } = TimeSpan.FromSeconds(1.5);
    // How long the azimuth is watched, to tell a dome that turns from one whose shutter alone moves.
    internal TimeSpan AzimuthWatch { get; init; } = TimeSpan.FromSeconds(2.5);
    internal TimeSpan CloseBeginsLimit { get; init; } = TimeSpan.FromSeconds(2);
    internal TimeSpan StopPollInterval { get; init; } = TimeSpan.FromMilliseconds(250);
    internal TimeSpan ShutterClosesLimit { get; init; } = TimeSpan.FromMinutes(5);
    // A driver can report the old state for a moment after a command: for this long the command counts more.
    internal TimeSpan OrderCountsFor { get; init; } = TimeSpan.FromSeconds(5);
    private const double AzimuthNoiseDeg = 0.5;

    // Guarded by the gate. The last shutter state the dome said, and what Ara last told the dome and the shutter to do.
    private DomeShutter _lastShutter;
    private MoveOrder? _turnOrder;
    private MoveOrder? _shutterOrder;
    private Task _emergencyStop = Task.CompletedTask;

    /// <param name="toward">Opening or Closing; null = the dome turns.</param>
    private sealed class MoveOrder(DomeShutter? toward) {
        public DomeShutter? Toward { get; } = toward;
        public long? ReturnedAt { get; set; } // null: the call is not back yet
    }

    private Action<IDomeDevice> Turn(Action<IDomeDevice> move) => client => SendMove(client, new MoveOrder(null), move);
    private Action<IDomeDevice> MoveShutter(DomeShutter toward, Action<IDomeDevice> move) => client => SendMove(client, new MoveOrder(toward), move);

    private void SendMove(IDomeDevice client, MoveOrder order, Action<IDomeDevice> move) {
        lock (_gate) {
            if (order.Toward is null) {
                _turnOrder = order;
            } else {
                _shutterOrder = order;
            }
        }
        try {
            move(client);
        } catch {
            lock (_gate) {
                _turnOrder = ReferenceEquals(_turnOrder, order) ? null : _turnOrder;
                _shutterOrder = ReferenceEquals(_shutterOrder, order) ? null : _shutterOrder;
            }
            throw;
        }
        lock (_gate) {
            order.ReturnedAt = Stopwatch.GetTimestamp();
        }
    }

    private bool Counts(MoveOrder? order) => order is not null && (order.ReturnedAt is not { } at || Stopwatch.GetElapsedTime(at) < OrderCountsFor);

    private void ForgetOrders() {
        lock (_gate) {
            (_turnOrder, _shutterOrder) = (null, null);
        }
    }

    public Task<DomeEmergencyStop> StopForEmergencyAsync(Func<Task<bool?>> mountParked) {
        lock (_gate) {
            // One after the other: the stop of a second one must not land behind the close of the first.
            var stop = AfterAsync(_emergencyStop, mountParked);
            _emergencyStop = stop;
            return stop;
        }
    }

    private async Task<DomeEmergencyStop> AfterAsync(Task before, Func<Task<bool?>> mountParked) {
        await before.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing | ConfigureAwaitOptions.ForceYielding);
        return await StopNowAsync(mountParked).ConfigureAwait(false);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Emergency stop: the stop may have reached the dome although its call failed, so a shutter that was closing still has to get its close; the failure is logged and named in the result.")]
    private async Task<DomeEmergencyStop> StopNowAsync(Func<Task<bool?>> mountParked) {
        IDomeDevice? client;
        bool? canTurn;
        lock (_gate) {
            client = _lifecycle.Live;
            canTurn = _domeCaps?.CanSetAzimuth;
        }
        if (client is null) {
            return default;
        }
        var slewing = await WithinAsync(() => ReadSlewingNow(client), null).ConfigureAwait(false);
        bool turnOrdered;
        lock (_gate) {
            turnOrdered = Counts(_turnOrder);
        }
        bool? turns = turnOrdered ? true : slewing;
        var shutter = await ReadShutterForStopAsync(client).ConfigureAwait(false);
        var roofCloses = shutter == DomeShutter.Closing
            && (canTurn == false || (canTurn is null && await WithinAsync(() => IsRoofNow(client), false).ConfigureAwait(false)));
        if (roofCloses) {
            if (await ParkedAsync(mountParked).ConfigureAwait(false)) {
                LogShutterFinishes(false);
                return new DomeEmergencyStop(ShutterCloses: true);
            }
        } else if (shutter == DomeShutter.Closing && turns != false && !turnOrdered) {
            // ASCOM: Slewing is true while ANY part of the dome moves, so a closing shutter alone sets it too. A dome just told to
            // turn is not watched: a heavy one may stand still for longer than the watch, and turn on after it.
            turns = await AzimuthMovesAsync(client).ConfigureAwait(false);
            shutter = await ReadShutterForStopAsync(client).ConfigureAwait(false);
        }
        if (!roofCloses && shutter == DomeShutter.Closing && turns != true) {
            LogShutterFinishes(turns is null);
            return new DomeEmergencyStop(ShutterCloses: true, Failed: turns is null ? [DomeEmergencyStop.StopFailed] : null);
        }
        var failed = new List<string>();
        if (shutter is DomeShutter.Unknown or DomeShutter.Error) {
            failed.Add(DomeEmergencyStop.ShutterNotKnown);
        }
        if (!roofCloses && turns == false && shutter is not (DomeShutter.Opening or DomeShutter.Unknown)) {
            return new DomeEmergencyStop(Failed: failed); // nothing moves
        }
        var stopped = false;
        try {
            await OnOwnThread(() => { Send(client, c => c.AbortSlew()); return true; }).ConfigureAwait(false);
            stopped = true;
            ForgetOrders();
        } catch (Exception ex) {
            LogControlFailed(ex, "dome.emergency_stop");
            failed.Add(DomeEmergencyStop.StopFailed);
        }
        Task<bool>? closed = null;
        if (roofCloses) {
            // Not when it arrived before the stop did.
            if (stopped && await WithinAsync(() => ReadShutterState(client, DomeShutter.Unknown), DomeShutter.Unknown).ConfigureAwait(false) != DomeShutter.Closed) {
                failed.Add(DomeEmergencyStop.RoofLeftOpen);
            }
        } else if (shutter == DomeShutter.Closing) {
            closed = await CloseAgainAsync(client).ConfigureAwait(false);
            if (closed is null) {
                failed.Add(DomeEmergencyStop.CloseFailed);
            }
        }
        _lifecycle.RequestRefresh();
        return new DomeEmergencyStop(stopped, ShutterCloses: closed is not null, failed, closed);
    }

    // For a dome that has not said yet whether it can turn, as right after the connect.
    private static bool IsRoofNow(IDomeDevice client) => ReadCap(() => client.CanSetAzimuth) == false || !ReadAzimuthNow(client).HasOne;

    // Only a clear yes in time: a mount that nobody can ask may stand in the way of the roof.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A mount that cannot be asked counts as not parked. CA1031's log-and-recover boundary applies.")]
    private async Task<bool> ParkedAsync(Func<Task<bool?>> mountParked) {
        try {
            return await mountParked().WaitAsync(StopReadLimit).ConfigureAwait(false) == true;
        } catch (Exception) {
            return false;
        }
    }

    // The shutter as it is now, else its last known state. What Ara has just told it to do counts more than an old state.
    private async Task<DomeShutter> ReadShutterForStopAsync(IDomeDevice client) {
        var shutter = await WithinAsync(() => ReadShutterState(client, DomeShutter.Unknown), DomeShutter.Unknown).ConfigureAwait(false);
        lock (_gate) {
            var arrived = (_shutterOrder?.Toward, shutter) is (DomeShutter.Opening, DomeShutter.Open) or (DomeShutter.Closing, DomeShutter.Closed);
            return !arrived && Counts(_shutterOrder) ? _shutterOrder!.Toward!.Value
                : shutter != DomeShutter.Unknown ? shutter
                : _lastShutter;
        }
    }

    // Null: the dome does not say where it stands.
    private async Task<bool?> AzimuthMovesAsync(IDomeDevice client) {
        var began = Stopwatch.GetTimestamp();
        (double Azimuth, TimeSpan At)? first = null;
        var last = TimeSpan.Zero;
        while (true) {
            var (known, azimuth) = await WithinAsync(() => ReadAzimuthNow(client), (true, null)).ConfigureAwait(false);
            if (!known) {
                return false; // a roof, or a dome without an azimuth
            }
            var now = Stopwatch.GetElapsedTime(began);
            if (azimuth is { } at) {
                first ??= (at, now);
                last = now;
                if (RotatorDriftWatch.AngularDistanceDeg(first.Value.Azimuth, at) >= AzimuthNoiseDeg) {
                    return true;
                }
            }
            if (now >= AzimuthWatch) {
                return first is { } from && last - from.At >= AzimuthWatch / 2 ? false : null;
            }
            await Task.Delay(StopPollInterval).ConfigureAwait(false);
        }
    }

    // Null: the close failed, or the shutter does not say soon after it that it closes.
    private async Task<Task<bool>?> CloseAgainAsync(IDomeDevice client) {
        var order = new MoveOrder(DomeShutter.Closing);
        lock (_gate) {
            _shutterOrder = order; // before the call starts: ClosesInTimeAsync looks for it
        }
        var call = OnOwnThread(() => { Send(client, c => SendMove(c, order, d => d.CloseShutter())); return true; });
        _ = call.ContinueWith(t => LogControlFailed(t.Exception!.GetBaseException(), "dome.shutter.close again"),
            CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
        var began = Stopwatch.GetTimestamp();
        while (!call.IsFaulted) {
            // Some drivers come back from CloseShutter only when it is closed, so the call is not waited for.
            if (await WithinAsync(() => ReadShutterState(client, DomeShutter.Unknown), DomeShutter.Unknown).ConfigureAwait(false) is DomeShutter.Closing or DomeShutter.Closed
                && !call.IsFaulted) {
                return ClosesInTimeAsync(client, order, call);
            }
            if (Stopwatch.GetElapsedTime(began) >= CloseBeginsLimit) {
                break;
            }
            await Task.Delay(StopPollInterval).ConfigureAwait(false);
        }
        return null;
    }

    private async Task<bool> ClosesInTimeAsync(IDomeDevice client, MoveOrder order, Task call) {
        var began = Stopwatch.GetTimestamp();
        while (_lifecycle.IsLive(client) && Stopwatch.GetElapsedTime(began) < ShutterClosesLimit && !call.IsFaulted) {
            if (await WithinAsync(() => ReadShutterState(client, DomeShutter.Unknown), DomeShutter.Unknown).ConfigureAwait(false) == DomeShutter.Closed) {
                return true;
            }
            lock (_gate) {
                if (_lifecycle.IsLive(client) && !call.IsFaulted && !ReferenceEquals(_shutterOrder, order)) {
                    return true; // another command since: whoever gave it sees to the shutter
                }
            }
            await Task.Delay(StopPollInterval).ConfigureAwait(false);
        }
        return false;
    }

    // Its own thread, not one of the pool: a driver that does not answer keeps it.
    private static Task<T> OnOwnThread<T>(Func<T> call) =>
        Task.Factory.StartNew(call, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);

    // The reads catch their own errors, so a read that is let go here ends without one.
    private async Task<T> WithinAsync<T>(Func<T> read, T noAnswer) {
        var reading = OnOwnThread(read);
        await ((Task)reading).WaitAsync(StopReadLimit).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        return reading.IsCompletedSuccessfully ? await reading.ConfigureAwait(false) : noAnswer;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read that fails is 'not known' (null). CA1031's log-and-recover boundary applies.")]
    private static bool? ReadSlewingNow(IDomeDevice client) {
        try {
            return client.Slewing;
        } catch (ASCOM.NotImplementedException) {
            return false; // as in ReadRuntime
        } catch (Exception) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read that fails is 'not known' (null). CA1031's log-and-recover boundary applies.")]
    private static (bool HasOne, double? Azimuth) ReadAzimuthNow(IDomeDevice client) {
        try {
            return (true, client.Azimuth is var azimuth && double.IsFinite(azimuth) ? azimuth : null);
        } catch (ASCOM.NotImplementedException) {
            return (false, null);
        } catch (Exception) {
            return (true, null);
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "#2500 emergency stop: the dome shutter closes and may finish, so no stop was sent (turn not known: {TurnNotKnown})")]
    private partial void LogShutterFinishes(bool turnNotKnown);
}
