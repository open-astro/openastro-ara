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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>What a device declares about its commands (ADR 0011, #1808): who a fault is blamed on, the
/// hard wall-clock bound on the blocking call, the settle poll, and whether the motion flag is optional.
/// <see cref="MotionFlagOptional"/> lets <see cref="UnreadableReadsBeforeSettled"/> unreadable reads in a
/// row end the wait; otherwise an unreadable read never counts as done (rule 6).
/// <see cref="PublishFaults"/> false is the opt-out for a command whose failure is not a device fault.</summary>
internal sealed record DeviceCommandPolicy(
    DeviceType Device,
    TimeSpan HardTimeout,
    TimeSpan PollInterval,
    int MaxPolls,
    bool MotionFlagOptional = false,
    int UnreadableReadsBeforeSettled = 0,
    bool PublishFaults = true);

/// <summary>One command. <see cref="Settled"/> runs once the terminal condition is met, and a throw there fails the
/// command. <see cref="FaultWhen"/> says which failures are the device's fault (null: all); a stall reaches it as a
/// <see cref="TimeoutException"/>. <see cref="Description"/> is the sentence start of every message ("rotator move
/// to 90°"). <see cref="Terminal"/> reads the terminal condition (true done, false not yet, null unreadable);
/// null means nothing to wait for. <see cref="Dispatched"/> runs once the call has returned,
/// <see cref="Polled"/> after each settle read. <see cref="IsLive"/> and <see cref="CurrentDevice"/> come
/// from the device's lifecycle: the module never calls the lifecycle itself (rule 7). <see cref="Rests"/>: whether the
/// device stood still at <see cref="Terminal"/>'s last read, also elsewhere; null when Terminal alone says it.</summary>
internal sealed record DeviceCommandRequest(
    string Description,
    Action Call,
    Func<bool> IsLive,
    Func<DiscoveredDeviceDto?> CurrentDevice,
    Func<bool?>? Terminal = null,
    Action? Dispatched = null,
    Action? Polled = null,
    Action? Settled = null,
    Func<Exception, bool>? FaultWhen = null,
    Func<bool>? Rests = null);

/// <summary>What has to stay true while the device moves, whoever still waits for the command: a REST command returns
/// at once and a cancelled run stops waiting, but the device goes on. The device class supplies the reads, the rule, its
/// limits and the stop; the module owns the loop, the verdict, the repeat of a failed stop and the fault.
/// <see cref="IsOver"/>: a newer command, a stop by somebody else, or gone. <see cref="Position"/>: null is unreadable.
/// <see cref="Objection"/>: why the device may not be there, or null. <see cref="HasMoved"/>: whether two
/// positions differ by more than noise. <see cref="Stopping"/> gets the reason before
/// <see cref="Stop"/> is sent, <see cref="Stopped"/> runs after it.</summary>
internal sealed record DeviceCommandWatch(
    Func<bool> IsOver,
    Func<double?> Position,
    Func<double, string?> Objection,
    Func<bool?> IsMoving,
    Func<double, double, bool> HasMoved,
    Func<DiscoveredDeviceDto?> CurrentDevice,
    string UnreadableReason,
    TimeSpan UnreadableLimit,
    TimeSpan Limit,
    Action<string> Stopping,
    Action Stop,
    Action Stopped);

/// <summary>ADR 0011 (#1808) — the command module: the off-thread call, the race against the sequencer
/// token and a hard timeout, the settle poll, the verdict, the fault publish and the abandoned call.
/// A device holds one, built with its <see cref="DeviceCommandPolicy"/>.</summary>
internal sealed partial class DeviceCommand {

    // A watched device is at rest after this many still reads in a row: one may be from before it started.
    private const int StillReads = 3;
    private const int StopAttempts = 3;
    private const int LeftMoveUnreadableReads = 5;
    private static readonly TimeSpan PauseBetweenStops = TimeSpan.FromMilliseconds(200);

    private readonly DeviceCommandPolicy _policy;
    private readonly IEquipmentFaultSink? _faults;
    private readonly ILogger _logger;

    public DeviceCommand(DeviceCommandPolicy policy, IEquipmentFaultSink? faults, ILogger logger) {
        _policy = policy;
        _faults = faults;
        _logger = logger;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Sequencer command boundary: the blocking device call can throw arbitrary driver/HTTP exceptions, and a concurrent Disconnect/Dispose can dispose the device mid-call; genuine sequencer cancellation is rethrown, and any other escape (including a device/HTTP timeout OCE) is logged, published as a §42.4 fault, and rethrown as SequenceEntityFailedException so the instruction's retry/failure machinery engages (§42.2). CA1031's catch-classify-rethrow boundary applies.")]
    public async Task RunAsync(DeviceCommandRequest request, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        // Race the blocking call against BOTH the sequencer token and a wall-clock bound so a hung
        // HTTP call can't pin the sequence thread. The abandoned call is observed so it can't
        // surface as an unobserved task exception.
        var callTask = Task.Run(request.Call, CancellationToken.None);
        try {
            using (var linked = CancellationTokenSource.CreateLinkedTokenSource(ct)) {
                linked.CancelAfter(_policy.HardTimeout);
                var completed = await Task.WhenAny(callTask, Task.Delay(Timeout.Infinite, linked.Token)).ConfigureAwait(false);
                if (completed != callTask) {
                    ObserveQuietly(callTask, request.Description);
                    ct.ThrowIfCancellationRequested();          // sequencer cancel → propagate
                    throw new TimeoutException(                 // wall-clock bound → device fault
                        $"{request.Description} did not complete within {_policy.HardTimeout.TotalSeconds:0}s");
                }
                await linked.CancelAsync().ConfigureAwait(false); // call won the race: cancel the timer so it can't leak
            }
            await callTask.ConfigureAwait(false); // observe the call's result / surface its exception
            request.Dispatched?.Invoke();
            if (request.Terminal is not null && !await WaitSettledAsync(request, ct).ConfigureAwait(false)) {
                // The call returned but the command was never confirmed done (still going after the
                // full bound, or the device dropped/was superseded mid-wait — the publish gate
                // suppresses the fault for the latter, the §42.3 probe owns it).
                var msg = $"{request.Description} was not confirmed settled within the {_policy.MaxPolls * _policy.PollInterval.TotalSeconds:0}s bound";
                Publish(request, new TimeoutException(msg), EquipmentFaultKind.StallTimeout, msg);
                throw new SequenceEntityFailedException(msg);
            }
            if (request.Settled is not null) {
                await Task.Run(request.Settled, CancellationToken.None).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            NoteLeftMove(request, callTask);
            throw; // genuine sequencer cancellation — propagate so the run aborts
        } catch (SequenceEntityFailedException) {
            throw; // already classified + published above
        } catch (TimeoutException ex) {
            LogCommandFailed(ex, request.Description);
            Publish(request, ex, EquipmentFaultKind.StallTimeout, ex.Message);
            throw new SequenceEntityFailedException(ex.Message, ex);
        } catch (Exception ex) {
            LogCommandFailed(ex, request.Description);
            var msg = $"{request.Description} failed: {ex.Message}";
            Publish(request, ex, EquipmentFaultKind.OpError, msg);
            throw new SequenceEntityFailedException(msg, ex);
        }
    }

    // The telescope service notes its own moves: a mount is stopped, not waited for.
    private void NoteLeftMove(DeviceCommandRequest request, Task call) {
        if (_policy.Device != DeviceType.Telescope && LeftMoves.Current is { } left) {
            left.Add(mount: false, LeftMoveOverAsync(request, call).WaitAsync);
        }
    }

    // A canceled command lets go of the device, which goes on. Comes back when the device is at rest or no longer says
    // whether it is, and in any case after the settle bound. No verdict and no fault: nobody waits for the command itself.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A refused call moved nothing, and a device that cannot be read cannot be waited for: both end this wait.")]
    private async Task LeftMoveOverAsync(DeviceCommandRequest request, Task call) {
        try {
            await call.ConfigureAwait(false);
            var (unreadable, still) = (0, 0);
            for (var i = 0; request.Terminal is not null && i < _policy.MaxPolls && unreadable < LeftMoveUnreadableReads; i++) {
                await Task.Delay(_policy.PollInterval).ConfigureAwait(false);
                var done = request.Terminal();
                still = request.Rests?.Invoke() == true ? still + 1 : 0; // elsewhere: somebody has moved it since
                if (done == true || still >= StillReads) {
                    return;
                }
                unreadable = done is null ? unreadable + 1 : 0;
            }
        } catch (Exception ex) {
            LogAbandonedFaulted(ex, request.Description);
        }
    }

    // Polls the terminal condition until done or the bound elapses. Returns false when the command
    // could not be CONFIRMED done: bound exhausted, or the device is gone (disconnected / superseded /
    // disposed — a dropped connection must NOT read as done). An unreadable read never counts as done
    // (rule 6) unless the policy declares the flag optional and N come in a row; a real read resets it.
    private async Task<bool> WaitSettledAsync(DeviceCommandRequest request, CancellationToken ct) {
        var unreadable = 0;
        for (var i = 0; i < _policy.MaxPolls; i++) {
            await Task.Delay(_policy.PollInterval, ct).ConfigureAwait(false);
            if (!request.IsLive()) {
                return false;
            }
            var done = request.Terminal!();
            request.Polled?.Invoke();
            if (done == true) {
                return true;
            }
            if (done is null) {
                if (_policy.MotionFlagOptional && ++unreadable >= _policy.UnreadableReadsBeforeSettled) {
                    return true;
                }
            } else {
                unreadable = 0;
            }
        }
        return false;
    }

    /// <summary>Makes a call that starts a motion, with <paramref name="watch"/> on it from before it starts until the
    /// device is at rest. Returns when the call does: the watch does not need anybody to wait.</summary>
    public void CallWatched(Action call, DeviceCommandWatch watch) {
        ArgumentNullException.ThrowIfNull(call);
        ArgumentNullException.ThrowIfNull(watch);
        var sent = false;
        _ = Task.Run(() => WatchAsync(watch, () => Volatile.Read(ref sent)), CancellationToken.None);
        try {
            call();
        } finally {
            Volatile.Write(ref sent, true); // or its answer was lost: the device may be moving
        }
    }

    private async Task WatchAsync(DeviceCommandWatch watch, Func<bool> sent) {
        var started = Environment.TickCount64;
        var (seen, changed) = (started, started);
        double? last = null;
        var still = 0;
        while (Environment.TickCount64 - started < watch.Limit.TotalMilliseconds) {
            await Task.Delay(_policy.PollInterval).ConfigureAwait(false);
            if (watch.IsOver()) {
                return;
            }
            var now = Environment.TickCount64;
            var position = watch.Position();
            if (watch.IsOver()) {
                return; // it ended during the read, which then says nothing about this command
            }
            if (position is double at) {
                seen = now;
                if (last is not double before || watch.HasMoved(before, at)) {
                    (last, changed) = (at, now);
                }
                if (watch.Objection(at) is { } reason) {
                    StopWatched(watch, reason);
                    return;
                }
            } else if (now - seen > watch.UnreadableLimit.TotalMilliseconds) {
                StopWatched(watch, watch.UnreadableReason);
                return;
            }
            var moving = watch.IsMoving();
            still = sent() && moving == false ? still + 1 : 0;
            // Rule 6: only a device with an optional motion flag may be at rest because its position no longer changes.
            var restsUnflagged = _policy.MotionFlagOptional && moving is null && sent()
                && now - changed > watch.UnreadableLimit.TotalMilliseconds;
            if (still >= StillReads || restsUnflagged) {
                return;
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Safety stop: a stop that fails is logged and sent again. CA1031's log-and-recover boundary applies.")]
    private void StopWatched(DeviceCommandWatch watch, string reason) {
        watch.Stopping(reason); // first: whoever waits for the command sees why it ended
        for (var left = StopAttempts; left > 0; left--) {
            try {
                watch.Stop();
                break;
            } catch (Exception ex) {
                LogStopFailed(ex);
                if (left > 1) {
                    Thread.Sleep(PauseBetweenStops);
                }
            }
        }
        watch.Stopped();
        Publish(watch.CurrentDevice, EquipmentFaultKind.OpError, reason);
    }

    // §42.4 — a fault may only be blamed on the LIVE device: a command whose device was superseded or
    // disposed mid-call stays a log line, so CurrentDevice supplies both the check and the snapshot.
    private void Publish(DeviceCommandRequest request, Exception failure, EquipmentFaultKind kind, string details) {
        if (request.FaultWhen?.Invoke(failure) != false) {
            Publish(request.CurrentDevice, kind, details);
        }
    }

    private void Publish(Func<DiscoveredDeviceDto?> currentDevice, EquipmentFaultKind kind, string details) {
        if (!_policy.PublishFaults || _faults is null || currentDevice() is not { } device) {
            return;
        }
        _faults.Publish(new EquipmentFaultEvent(_policy.Device, device.UniqueId, device.Name, kind, details, DateTimeOffset.UtcNow));
    }

    // Observes an abandoned (cancelled/timed-out) call so a later fault can't surface as an
    // UnobservedTaskException, and logs it at Debug for post-mortem.
    private void ObserveQuietly(Task task, string description) {
        _ = task.ContinueWith(
            t => LogAbandonedFaulted(t.Exception!, description),
            CancellationToken.None,
            TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
            TaskScheduler.Default);
    }

    [LoggerMessage(Level = LogLevel.Debug, Message = "abandoned {Description} (cancelled/timed-out) later faulted")]
    private partial void LogAbandonedFaulted(Exception ex, string description);

    [LoggerMessage(Level = LogLevel.Error, Message = "a device that left its way could not be stopped")]
    private partial void LogStopFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "{Description} failed")]
    private partial void LogCommandFailed(Exception ex, string description);
}
