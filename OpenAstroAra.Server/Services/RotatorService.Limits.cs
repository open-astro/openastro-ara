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
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The rotator's moves on a profile that limits its angles (<see cref="RigSetupDto"/>). Every move then goes through here:
/// it is checked and sent as a mechanical angle (a Sync only shifts the sky angle, the cables do not care), a turn a driver
/// would make the short way through the left-out angles is split into steps that stay inside, and the angle is watched
/// while it turns: a rotator with an end stop of its own may go the other way round, and is stopped. Without limits none of
/// this runs and the moves are the ones in the other two files.
/// </summary>
public sealed partial class RotatorService : IRotatorFraming {

    // More steps than any range needs (358 degrees is 4): a rotator that reports "stopped" without turning ends here.
    private const int MaxSteps = 12;

    // One lost read is no reason to stop a night: the angle is asked for again at once before it counts as unreadable.
    private const int AngleReads = 3;
    private static readonly TimeSpan PauseBetweenReads = TimeSpan.FromMilliseconds(200);

    // A rotator that turns and does not say where it is is stopped after this long.
    private static readonly TimeSpan BlindTurnLimit = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan WatchLimit = TimeSpan.FromMinutes(5);

    // A move holds these from when it was asked for. A newer move or a Reverse moves the first on, a Halt the second;
    // either way the older move sends nothing more.
    private int _moveStamp;
    private int _haltStamp;
    // One limited move is sent at a time, together with the read and the checks it was planned from.
    private readonly Lock _sendGate = new();
    private Leg? _leg; // the one that was sent last, and is watched

    // Which way the sky angle runs while Reverse is on: 1 with the mechanical angle, -1 against it (the driver leaves the
    // mechanical angle as it is and mirrors the sky angle only), 0 not known yet. No property tells; a turn does. It is the
    // driver's way, so a Sync or a Reverse does not change it, only another device does.
    private int _reversedSkyDirection;

    private DeviceCommand? _manualCommand;
    // A manual move that fails is a log line, as it is without limits.
    private DeviceCommand ManualCommand =>
        _manualCommand ??= new DeviceCommand(CommandPolicy with { PublishFaults = false }, _faults, _logger);

    // Internal: the wiring test reads it.
    internal RotatorRange? Limits => _profiles is null ? null : RotatorRange.From(_profiles.GetRigSetup());

    /// <summary>What a move asks for, in the terms the caller used.</summary>
    private enum AskedAngle { Mechanical, Sky, Relative, Framing }

    /// <summary><see cref="TargetDeg"/> is the mechanical angle to reach; null while that is not known, because the way
    /// the sky angle runs is not. Then <see cref="SkyDeg"/> is the sky angle that is wanted.</summary>
    private sealed record LimitedMove(RotatorRange Range, float? TargetDeg, double SkyDeg, bool Framing, int MoveStamp, int HaltStamp) {
        public string What => TargetDeg is float target ? $"rotator move to {target}°" : $"rotator move to {SkyDeg:0.#}° on the sky";
    }

    /// <summary>One move on its way from one mechanical angle to another.</summary>
    private sealed class Leg(RotatorRange range, double fromDeg, double toDeg, bool isTarget, (double Mechanical, double Sky)? start) {
        public bool IsTarget => isTarget;
        /// <summary>Both angles before it, when this turn can teach which way the sky angle runs.</summary>
        public (double Mechanical, double Sky)? Start => start;
        /// <summary>The move call has returned.</summary>
        public volatile bool Sent;
        /// <summary>Why Ara stopped it.</summary>
        public volatile string? Stopped;
        public bool Covers(double angleDeg) => range.IsOnTheWay(fromDeg, toDeg, angleDeg);
        public string LeftItsWay(double angleDeg) => string.Create(CultureInfo.InvariantCulture,
            $"The rotator did not turn the way Ara asked ({fromDeg:0.#}° to {toDeg:0.#}°), so Ara stopped it at {angleDeg:0.#}° to keep the cables free. It may have an end stop of its own between the profile's limits.");
    }

    // The live rotator and its limits, or null when the move takes today's path (no limits, or nothing connected).
    private (IRotatorDevice Client, RotatorRange Range)? LimitedRotator() =>
        !_lifecycle.IsDisposed && _lifecycle.Live is { } client && Limits is { } range ? (client, range) : null;

    private bool IsOver(LimitedMove move) =>
        Volatile.Read(ref _moveStamp) != move.MoveStamp || Volatile.Read(ref _haltStamp) != move.HaltStamp || Limits != move.Range;

    /// <summary>Checks a move against the limits, before anything is sent. Reads the device: a cached angle could be from
    /// before the last turn.</summary>
    /// <exception cref="RefusalException">The angle is outside the limits, or where the rotator is cannot be read.</exception>
    private LimitedMove PlanLimitedMove(IRotatorDevice client, RotatorRange range, float asked, AskedAngle kind) {
        var halt = Volatile.Read(ref _haltStamp);
        var now = ReadMechanicalAngle(client);
        var framing = kind == AskedAngle.Framing;
        double? target;
        var sky = 0.0;
        if (kind == AskedAngle.Mechanical) {
            target = RotatorRange.Wrap(asked);
            if (!range.Allows(target.Value)) {
                throw OutOfRange(range, target.Value);
            }
        } else {
            var direction = SkyDirection(client);
            var skyNow = kind == AskedAngle.Sky || direction == 0 ? ReadSkyAngle(client) : 0;
            var turn = kind == AskedAngle.Sky ? asked - skyNow : asked;
            sky = RotatorRange.Wrap(skyNow + turn);
            // Direction not known: allowed when either way round is; the first step then tells which one it is.
            target = range.TargetOf(now, direction == 0 ? turn : direction * turn, framing)
                ?? (direction == 0 ? range.TargetOf(now, -turn, framing) : null)
                ?? throw OutOfRange(range, RotatorRange.Wrap(now + (direction == 0 ? turn : direction * turn)));
            if (direction == 0) {
                target = null;
            }
        }
        // Only now: a refused move leaves the one that is running alone.
        return new LimitedMove(range, (float?)target, sky, framing, Interlocked.Increment(ref _moveStamp), halt);
    }

    /// <summary>The mechanical angle of a sky angle, once a first step has told which way the sky angle runs.</summary>
    private LimitedMove WithTarget(IRotatorDevice client, LimitedMove move) {
        var direction = Volatile.Read(ref _reversedSkyDirection);
        if (direction == 0) {
            throw new SequenceEntityFailedException($"{move.What} stopped short: the rotator does not turn");
        }
        var now = ReadMechanicalAngle(client);
        var turn = direction * (move.SkyDeg - ReadSkyAngle(client));
        return move with {
            TargetDeg = (float)(move.Range.TargetOf(now, turn, move.Framing) ?? throw OutOfRange(move.Range, RotatorRange.Wrap(now + turn))),
        };
    }

    private int SkyDirection(IRotatorDevice client) => ReadReverse(client) ? Volatile.Read(ref _reversedSkyDirection) : 1;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: a failed Reverse read is tried again, and refuses the move when it keeps failing. CA1031's log-and-recover boundary applies.")]
    private bool ReadReverse(IRotatorDevice client) {
        lock (_gate) {
            if (_capabilities is { CanReverse: false }) {
                return false;
            }
        }
        for (var left = AngleReads; ; Thread.Sleep(PauseBetweenReads)) {
            try {
                return client.Reverse;
            } catch (ASCOM.NotImplementedException) {
                return false;
            } catch (Exception) when (--left > 0) {
                // read again
            } catch (Exception) {
                throw AngleUnreadable();
            }
        }
    }

    private static double ReadMechanicalAngle(IRotatorDevice client) => ReadSurely(client, useMechanical: true);

    private static double ReadSkyAngle(IRotatorDevice client) => ReadSurely(client, useMechanical: false);

    private static double ReadSurely(IRotatorDevice client, bool useMechanical) {
        for (var left = AngleReads; ; Thread.Sleep(PauseBetweenReads)) {
            if (ReadFiniteAngle(client, useMechanical) is double angle) {
                return angle;
            }
            if (--left == 0) {
                throw AngleUnreadable();
            }
        }
    }

    private static double? ReadFiniteAngle(IRotatorDevice client, bool useMechanical) =>
        ReadAngle(client, useMechanical) is float angle && float.IsFinite(angle) ? angle : null;

    // Both angles of a rotator that is about to turn, when that turn can still teach something.
    private (double Mechanical, double Sky)? BothAngles(IRotatorDevice client, double mechanical) =>
        Volatile.Read(ref _reversedSkyDirection) == 0 && ReadsReversed(client) && ReadFiniteAngle(client, useMechanical: false) is double sky
            ? (mechanical, sky)
            : null;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read: a turn that teaches nothing is still a turn. CA1031's log-and-recover boundary applies.")]
    private static bool ReadsReversed(IRotatorDevice client) {
        try { return client.Reverse; } catch (Exception) { return false; }
    }

    // After a turn, at rest: how far each of the two angles went says whether they run the same way.
    private void LearnSkyDirection(IRotatorDevice client, Leg leg) {
        if (leg.Start is not { } start || !ReadsReversed(client) || ReadFiniteAngle(client, useMechanical: true) is not double mechanical
                || ReadFiniteAngle(client, useMechanical: false) is not double sky) {
            return;
        }
        var turned = RotatorDriftWatch.AngularDistanceDeg(mechanical, start.Mechanical);
        if (turned < 1) {
            return;
        }
        bool Runs(int direction) => RotatorDriftWatch.AngularDistanceDeg(sky - start.Sky, direction * (mechanical - start.Mechanical)) <= turned / 4;
        if (Runs(1) != Runs(-1)) {
            Volatile.Write(ref _reversedSkyDirection, Runs(1) ? 1 : -1);
        }
    }

    private static RefusalException OutOfRange(RotatorRange range, double targetDeg) => new(RefusalCatalog.RotatorOutOfRange,
        string.Create(CultureInfo.InvariantCulture,
            $"The rotator cannot turn to {targetDeg:0.#}° (mechanical angle). Its limits in the profile allow {range.MinDeg:0.#}° to {range.MaxDeg:0.#}°."),
        new Dictionary<string, object?> {
            ["target_deg"] = Math.Round(targetDeg, 2), ["min_deg"] = range.MinDeg, ["max_deg"] = range.MaxDeg,
        });

    private static RefusalException AngleUnreadable() => new(RefusalCatalog.RotatorAngleUnreadable,
        "The rotator does not report its mechanical angle, so Ara cannot keep it inside the profile's limits. It was not moved.");

    // The sequencer's form of a refusal (it cannot see the contract's type).
    private static RotatorRangeException ForSequence(RefusalException refusal) => new(refusal.Message, refusal);

    // The REST move: refused before the 202, turned in the background after it.
    private async Task<OperationAcceptedDto> MoveWithinLimitsAsync(IRotatorDevice client, RotatorRange range, float target,
            AskedAngle kind, string? idempotencyKey) {
        var move = await Task.Run(() => PlanLimitedMove(client, range, target, kind), CancellationToken.None).ConfigureAwait(false);
        _ = Task.Run(() => MoveWithinLimitsInBackgroundAsync(client, move), CancellationToken.None);
        return Accepted("rotator.move", idempotencyKey);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background move boundary: driver/HTTP exceptions and a concurrent disconnect are contained and logged, never fault the fire-and-forget task. CA1031's log-and-recover boundary applies.")]
    private async Task MoveWithinLimitsInBackgroundAsync(IRotatorDevice client, LimitedMove move) {
        try {
            await TurnAsync(client, move, ManualCommand, waitAtTarget: false, CancellationToken.None).ConfigureAwait(false);
            _lifecycle.Refresh();
        } catch (RotatorRangeException ex) when (ex.InnerException is RefusalException) {
            LogMoveFailed(ex, move.TargetDeg ?? (float)move.SkyDeg);
            // Found out after the 202 (only its first step told where the sky angle is): nobody else says so.
            PublishOpFault(client, EquipmentFaultKind.OpError, ex.Message);
        } catch (Exception ex) {
            LogMoveFailed(ex, move.TargetDeg ?? (float)move.SkyDeg);
        }
    }

    // The sequencer's move: waits until the rotator stands at the target, and answers its angle.
    private async Task<float> MoveWithinLimitsAsync(IRotatorDevice client, RotatorRange range, float asked, AskedAngle kind,
            CancellationToken ct) {
        LimitedMove move;
        try {
            move = await Task.Run(() => PlanLimitedMove(client, range, asked, kind), CancellationToken.None).ConfigureAwait(false);
        } catch (RefusalException refusal) {
            throw ForSequence(refusal);
        }
        await TurnAsync(client, move, Command, waitAtTarget: true, ct).ConfigureAwait(false);
        _lifecycle.Refresh();
        var mechanical = kind == AskedAngle.Mechanical;
        return ReadAngle(client, mechanical) ?? CachedAngle(mechanical);
    }

    private async Task TurnAsync(IRotatorDevice client, LimitedMove move, DeviceCommand command, bool waitAtTarget, CancellationToken ct) {
        Leg? leg = null;
        try {
            for (var step = 0; step < MaxSteps; step++) {
                leg = null;
                await command.RunAsync(new DeviceCommandRequest(move.What,
                    Call: () => leg = SendNext(client, move, targetOnly: false),
                    // A newer move or a stop ends the wait of a step, so the rest is never sent. The last move is waited
                    // for as one without limits is.
                    IsLive: () => _lifecycle.IsLive(client) && leg?.Stopped is null && (leg?.IsTarget == true || !IsOver(move)),
                    CurrentDevice: () => leg?.Stopped is not null || IsOver(move) ? null : _lifecycle.DeviceIfCurrent(client),
                    Terminal: () => (leg?.IsTarget == true && !waitAtTarget) ? true : ReadIsMoving(client) is bool moving ? !moving : null,
                    Dispatched: () => { if (leg?.IsTarget == true) { RecordMoveIfLive(client, move.TargetDeg!.Value, mechanical: true); } },
                    Polled: _lifecycle.Refresh), ct).ConfigureAwait(false);
                if (leg!.Stopped is { } reason) {
                    throw new RotatorRangeException(reason);
                }
                if (leg.IsTarget && !waitAtTarget) {
                    return; // still turning; its watch goes on without this
                }
                await Task.Run(() => {
                    LearnSkyDirection(client, leg);
                    if (move.TargetDeg is null) {
                        move = WithTarget(client, move);
                    }
                }, CancellationToken.None).ConfigureAwait(false);
                if (leg.IsTarget) {
                    return;
                }
            }
            throw new SequenceEntityFailedException($"{move.What} stopped short: the rotator does not turn");
        } catch (Exception ex) {
            var over = IsOver(move);
            // Nothing of this move may still be sent: a step that is waiting its turn finds it is over.
            Interlocked.CompareExchange(ref _moveStamp, move.MoveStamp + 1, move.MoveStamp);
            if (!over) {
                ResetDriftIfLive(client); // where the rotator sits now is unknown
            }
            if (leg?.Stopped is { } reason) {
                throw new RotatorRangeException(reason, ex);
            }
            if ((ex as RefusalException ?? ex.InnerException as RefusalException) is { } refusal) {
                throw ForSequence(refusal);
            }
            if (over && !ct.IsCancellationRequested) {
                throw new RotatorRangeException(string.Create(CultureInfo.InvariantCulture,
                    $"The rotator was stopped before it reached {move.TargetDeg ?? move.SkyDeg:0.#}°."), ex);
            }
            throw;
        }
    }

    // Reads where the rotator is and sends the next move towards the target, watched from before it starts.
    private Leg SendNext(IRotatorDevice client, LimitedMove move, bool targetOnly) {
        lock (_sendGate) {
            if (IsOver(move) || !_lifecycle.IsLive(client)) {
                throw new InvalidOperationException("the move was stopped");
            }
            if (move.TargetDeg is float target && !move.Range.Allows(target)) {
                throw OutOfRange(move.Range, target);
            }
            var now = ReadMechanicalAngle(client);
            var (angle, isTarget) = move.TargetDeg is float to ? move.Range.NextMove(now, to) : (move.Range.ShortTurnFrom(now), false);
            if (!isTarget) {
                if (targetOnly) {
                    throw new InvalidOperationException("the short way round is outside the rotator's limits");
                }
                // The angle an earlier move left is no longer expected while this one is under way.
                ResetDriftIfLive(client);
            }
            var leg = new Leg(move.Range, now, angle, isTarget, BothAngles(client, now));
            Volatile.Write(ref _leg, leg);
            _ = Task.Run(() => WatchAsync(client, leg, move.HaltStamp), CancellationToken.None);
            try {
                client.MoveMechanical((float)angle);
            } finally {
                leg.Sent = true; // or its answer was lost: it may be turning
            }
            if (Volatile.Read(ref _haltStamp) != move.HaltStamp) {
                client.Halt(); // a stop that crossed this move on its way to the rotator: the stop wins
            }
            return leg;
        }
    }

    // Follows one move until it is over, whoever waits for it, and stops a rotator that takes another way round.
    private async Task WatchAsync(IRotatorDevice client, Leg leg, int haltStamp) {
        var started = Environment.TickCount64;
        var seen = started;
        var still = started;
        var last = double.NaN;
        var atRest = 0;
        while (Environment.TickCount64 - started < WatchLimit.TotalMilliseconds) {
            await Task.Delay(CommandPolicy.PollInterval).ConfigureAwait(false);
            if (!ReferenceEquals(Volatile.Read(ref _leg), leg) || Volatile.Read(ref _haltStamp) != haltStamp || !_lifecycle.IsLive(client)) {
                return; // a newer move or a Reverse, a stop, or gone
            }
            var now = Environment.TickCount64;
            // Any of these may have come in during the read, and then it says nothing about this move.
            var angle = ReadFiniteAngle(client, useMechanical: true);
            if (!ReferenceEquals(Volatile.Read(ref _leg), leg) || Volatile.Read(ref _haltStamp) != haltStamp) {
                return;
            }
            if (angle is double at) {
                seen = now;
                if (double.IsNaN(last) || RotatorDriftWatch.AngularDistanceDeg(at, last) > RotatorRange.ToleranceDeg) {
                    (last, still) = (at, now);
                }
                if (!leg.Covers(at)) {
                    StopLeg(client, leg, leg.LeftItsWay(at));
                    return;
                }
            } else if (now - seen > BlindTurnLimit.TotalMilliseconds) {
                StopLeg(client, leg, "The rotator stopped reporting its angle while it turned, so Ara stopped it to keep the cables free.");
                return;
            }
            var moving = ReadIsMoving(client);
            atRest = leg.Sent && moving == false ? atRest + 1 : 0;
            // A driver without IsMoving: at rest when the angle no longer changes.
            if (atRest >= 3 || (leg.Sent && moving is null && now - still > BlindTurnLimit.TotalMilliseconds)) {
                return;
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Safety stop: a Halt that fails is logged and sent again. CA1031's log-and-recover boundary applies.")]
    private void StopLeg(IRotatorDevice client, Leg leg, string reason) {
        leg.Stopped = reason; // first: whoever waits for this move sees why it stopped
        Interlocked.Increment(ref _haltStamp);
        for (var left = AngleReads; ; Thread.Sleep(PauseBetweenReads)) {
            try {
                client.Halt();
                break;
            } catch (Exception ex) {
                LogHaltFailed(ex);
                if (--left == 0) {
                    break;
                }
            }
        }
        ResetDriftIfLive(client);
        PublishOpFault(client, EquipmentFaultKind.OpError, reason);
        _lifecycle.Refresh();
    }

    // §42.2's one repeat of a move that slipped, on a profile with limits: only when the angle is still allowed and one
    // move gets there inside them. Otherwise the drift fault reports it.
    private void RepeatWithinLimits(IRotatorDevice client, RotatorRange range, float targetDeg, bool mechanical, int moveStamp, int haltStamp) {
        if (!mechanical) {
            throw new InvalidOperationException("it was a sky angle, from before the profile had limits");
        }
        SendNext(client, new LimitedMove(range, targetDeg, 0, false, moveStamp, haltStamp), targetOnly: true);
    }

    /// <inheritdoc/>
    Task<float> IRotatorFraming.TurnToFramingAsync(float deltaDeg, CancellationToken ct) =>
        LimitedRotator() is { } limited
            ? MoveWithinLimitsAsync(limited.Client, limited.Range, deltaDeg, AskedAngle.Framing, ct)
            : MoveRelative(deltaDeg, ct);

    [LoggerMessage(Level = LogLevel.Error, Message = "The rotator could not be stopped on its way out of the profile's limits")]
    private partial void LogHaltFailed(Exception ex);
}
