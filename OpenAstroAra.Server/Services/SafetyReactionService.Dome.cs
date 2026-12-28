#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1901 — the dome half of "Pause + park + close dome". The shutter closes only on a mount that READS parked: a shutter,
/// or a roll-off roof, that closes on a mount that is up breaks it. So the closing waits for the park beside the reaction,
/// and the first alert is not held back.
/// <para>Ara never opens the dome. A run the weather paused behind a dome goes on only under a dome that reads fully open;
/// else it stays paused, the mount stays in its park, and the person is told to open the dome and press Resume.</para>
/// </summary>
public sealed partial class SafetyReactionService {

    private readonly Func<IDomeMediator?>? _dome;
    private readonly Func<long>? _emergencyStops;
    private readonly Func<bool>? _shutdownLadderRuns;

    // All under _lock. The last unsafe reaction found a dome with a shutter.
    private bool _behindDome;
    [SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
        Justification = "Owned by the closing task, which nulls this field and disposes its own reference in a finally (the _resumeCountdown pattern).")]
    private CancellationTokenSource? _closingWaits; // the closing in hand still waits for the park: it can be ended
    private bool _shutterCloses;                    // Ara's own command is under way: it is not ended by a turn to safe
    private Task _closing = Task.CompletedTask;     // the last closing; the next one starts after it
    private Action? _closeAgain;                    // starts that closing once more

    /// <summary>How long the closing waits for a mount that reads parked, and for a dome that answers.</summary>
    internal TimeSpan ParkedLimit { get; set; } = TimeSpan.FromMinutes(5);
    internal TimeSpan DomePollInterval { get; set; } = TimeSpan.FromSeconds(2);
    /// <summary>A close that failed within this time is tried once more. One that took longer was already waited for: the
    /// person hears of it at once.</summary>
    internal TimeSpan QuickFailure { get; set; } = TimeSpan.FromMinutes(1);
    internal TimeSpan EmergencyStopPollInterval { get; set; } = TimeSpan.FromMilliseconds(200);

    internal const string DomeClosedTitle = "Unsafe — mount parked, dome closed";
    internal const string DomeStillOpenTitle = "Unsafe — the dome is still open";
    internal const string DomeNotClosedTitle = "Unsafe — the dome did not close";
    internal const string OpenTheDomeTitle = "Safe again — open the dome";
    internal const string NothingWatchesTitle = "Nothing watches the weather now";

    /// <summary>As the daemon wired them (tests).</summary>
    internal IDomeMediator? DomeForWeather => _dome?.Invoke();
    internal bool KnowsEmergencyStopAndLadder => _emergencyStops is not null && _shutdownLadderRuns is not null;

    // None: no dome, or the person disconnected it. NotSeen: it stopped answering, or has not said yet what it can do.
    private enum DomeReads { None, NoShutter, Open, Closed, NotFullyOpen, NotSeen }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort read from memory: a dome that cannot be read is one Ara cannot see; logged, never rethrown.")]
    private DomeReads ReadDome() {
        try {
            if (_dome?.Invoke() is not { } dome) {
                return DomeReads.None;
            }
            var info = dome.GetInfo();
            if (info is { Connected: true, CanSetShutter: true }) {
                return info.ShutterStatus switch {
                    ShutterState.ShutterOpen => DomeReads.Open,
                    ShutterState.ShutterClosed => DomeReads.Closed,
                    _ => DomeReads.NotFullyOpen,
                };
            }
            var device = (dome as IDomeService)?.GetAsync(CancellationToken.None).GetAwaiter().GetResult(); // from memory: it never waits
            return device switch {
                { State: EquipmentConnectionState.Error or EquipmentConnectionState.Connecting } => DomeReads.NotSeen,
                { State: EquipmentConnectionState.Connected, Capabilities: { } can } => can.CanSetShutter ? DomeReads.NotFullyOpen : DomeReads.NoShutter,
                { State: EquipmentConnectionState.Connected } => DomeReads.NotSeen,
                _ => DomeReads.None,
            };
        } catch (Exception ex) {
            LogRungFailed("read_dome", ex);
            return DomeReads.NotSeen;
        }
    }

    // ─── the closing ───

    /// <summary>Why the mount is not on its way to its park (null = the park was accepted), and the mount's stop count just
    /// before the park was asked for.</summary>
    private sealed record ParkAttempt(string? WhyNot, long StopsBefore);

    private void BeginClosingTheDome(ParkAttempt park, string why, long emergencyStops) {
        lock (_lock) {
            if (_disposed) {
                return;
            }
            var wait = new CancellationTokenSource();
            // The last closing, and an automatic resume this weather ended: it may still bring the mount back to its park.
            // The bad weather cancelled it, so it waits for no closing itself.
            var before = Task.WhenAll(_closing, _resumeWorker ?? Task.CompletedTask);
            _closingWaits = wait;
            _closeAgain = () => BeginClosingTheDome(park, why, emergencyStops);
            _closing = Task.Run(() => CloseTheDomeAsync(before, wait, park, why, emergencyStops), CancellationToken.None);
        }
    }

    // A closing whose command is out is not in this field any more: a shutter that closes finishes.
    private void EndTheWaitingClosingLocked() {
        _closingWaits?.Cancel();
        _closingWaits = null;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background boundary: any fault ends as a critical notice that sends the person to the dome, never as an unobserved task exception.")]
    private async Task CloseTheDomeAsync(Task before, CancellationTokenSource wait, ParkAttempt park, string why, long emergencyStops) {
        try {
            await before.ConfigureAwait(false);
            await CloseOnAParkedMountAsync(wait, park, why, emergencyStops).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            LogDomeClosingEnded(); // safe again, the person's Resume, or the daemon stops
        } catch (Exception ex) {
            LogRungFailed("close_dome", ex);
            await NotifyQuietlyAsync(NotificationSeverity.Critical, DomeNotClosedTitle,
                $"Conditions are unsafe and Ara could not close the dome: {Sentence(ex.Message)} Go to the rig and close it by hand.", NotificationConditions.Unsafe).ConfigureAwait(false);
        } finally {
            lock (_lock) {
                _shutterCloses = false;
                if (ReferenceEquals(_closingWaits, wait)) {
                    _closingWaits = null;
                }
            }
            wait.Dispose();
        }
    }

    private async Task CloseOnAParkedMountAsync(CancellationTokenSource wait, ParkAttempt park, string why, long emergencyStops) {
        var notParked = park.WhyNot ?? await WaitUntilParkedAsync(park.StopsBefore, emergencyStops, wait.Token).ConfigureAwait(false);
        wait.Token.ThrowIfCancellationRequested();
        var dome = ReadDome();
        if (dome is DomeReads.None or DomeReads.NoShutter or DomeReads.Closed) {
            return;
        }
        if (notParked is null && dome != DomeReads.NotSeen) {
            // Read again right before the command: somebody may have unparked the mount since.
            notParked = NothingMovesTheDome(park.StopsBefore, emergencyStops) ?? await ReadParkedAsync(wait.Token).ConfigureAwait(false) switch {
                true => null,
                false => "it left its park before the dome could close",
                null => "it does not answer",
            };
        }
        if (notParked is not null) {
            LogDomeLeftOpen(notParked);
            await NotifyQuietlyAsync(NotificationSeverity.Critical, DomeStillOpenTitle,
                $"Ara did not close the dome, because the mount is not known to be parked: {Sentence(notParked)} A dome that closes on a mount that is not parked can damage it. Go to the rig: park the mount, then close the dome.",
                NotificationConditions.Unsafe).ConfigureAwait(false);
            return;
        }
        if (dome == DomeReads.NotSeen) {
            LogDomeLeftOpen("no contact with the dome");
            await NotifyQuietlyAsync(NotificationSeverity.Critical, DomeNotClosedTitle,
                "Conditions are unsafe and Ara has no contact with the dome, so the dome may be open. The mount is parked. Go to the rig and close the dome by hand.",
                NotificationConditions.Unsafe).ConfigureAwait(false);
            return;
        }
        lock (_lock) {
            wait.Token.ThrowIfCancellationRequested();
            _closingWaits = null; // from here a turn to safe does not end it: a shutter that closes finishes closing
            _shutterCloses = true;
        }
        var began = Stopwatch.GetTimestamp();
        var failure = await CloseTheShutterAsync(emergencyStops).ConfigureAwait(false);
        if (failure is not null && Stopwatch.GetElapsedTime(began) < QuickFailure && await MayTryAgainAsync(park.StopsBefore, emergencyStops).ConfigureAwait(false)) {
            LogDomeSecondTry(failure);
            failure = await CloseTheShutterAsync(emergencyStops).ConfigureAwait(false);
        }
        if (failure is null) {
            LogDomeClosed();
            await NotifyQuietlyAsync(NotificationSeverity.Warning, DomeClosedTitle,
                $"Conditions turned unsafe ({why}), so Ara parked the mount and closed the dome.", NotificationConditions.Unsafe).ConfigureAwait(false);
        } else {
            await NotifyQuietlyAsync(NotificationSeverity.Critical, DomeNotClosedTitle,
                $"The mount is parked, but the dome did not close: {Sentence(failure)} Ara does not try again. Go to the rig and close it by hand.", NotificationConditions.Unsafe).ConfigureAwait(false);
        }
    }

    /// <summary>Null = the mount reads parked, twice in a row (a mount can pass through its park position), and the dome
    /// answers or <see cref="ParkedLimit"/> is over. Else why the wait ended.</summary>
    private async Task<string?> WaitUntilParkedAsync(long stopsBefore, long emergencyStops, CancellationToken ct) {
        var began = Stopwatch.GetTimestamp();
        var parkedReads = 0;
        while (true) {
            if (NothingMovesTheDome(stopsBefore, emergencyStops) is { } over) {
                return over;
            }
            parkedReads = await ReadParkedAsync(ct).ConfigureAwait(false) == true ? parkedReads + 1 : 0;
            if (parkedReads >= 2 && ReadDome() != DomeReads.NotSeen) {
                return null;
            }
            if (parkedReads == 0 && StoppedSince(stopsBefore) is { } by) {
                return $"the mount was stopped before it was parked ({MountStopReasons.Describe(by)})";
            }
            if (Stopwatch.GetElapsedTime(began) >= ParkedLimit) {
                return parkedReads >= 2 ? null : FormattableString.Invariant($"it did not report that it is parked within {ParkedLimit.TotalMinutes:0} minutes");
            }
            await Task.Delay(DomePollInterval, ct).ConfigureAwait(false);
        }
    }

    /// <summary>Emergency Stop, or a shutdown of the rig: after them nothing here moves the dome. Null = neither came.</summary>
    private string? NothingMovesTheDome(long stopsBefore, long emergencyStops) =>
        EmergencyStopCount() != emergencyStops ? "Emergency Stop was pressed"
        : _shutdownLadderRuns?.Invoke() == true || _goingDown?.IsGoingDown == true
            || _telescope?.AbortReasonsSince(stopsBefore)?.Contains(MountStopReasons.Shutdown) == true ? "the rig is shutting down"
        : null;

    // Who stopped the mount since the park was asked for, or null. A park (this one, or another reaction's) is no stop, nor
    // is what a park takes the mount away from.
    private string? StoppedSince(long stopsBefore) => _telescope?.AbortReasonsSince(stopsBefore)?.LastOrDefault(reason =>
        reason is not (MountStopReasons.Park or MountStopReasons.PolarAlign or MountStopReasons.SafetyPark or MountStopReasons.FaultPark
            or MountStopReasons.Shutdown)); // the next round of the wait says "the rig is shutting down"

    private long EmergencyStopCount() => _emergencyStops?.Invoke() ?? 0;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read that fails is 'not known' (null): the wait reads again until its limit, and no dome closes on it.")]
    private async Task<bool?> ReadParkedAsync(CancellationToken ct) {
        try {
            return _telescope is null ? null : await _telescope.ReadParkedNowAsync(ct).ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        } catch (Exception) {
            return null;
        }
    }

    // The one second try: still unsafe, the mount still parked, and nobody at Emergency Stop.
    private async Task<bool> MayTryAgainAsync(long stopsBefore, long emergencyStops) {
        await Task.Delay(DomePollInterval, CancellationToken.None).ConfigureAwait(false);
        lock (_lock) {
            if (_disposed || _lastSafe == true) {
                return false;
            }
        }
        return NothingMovesTheDome(stopsBefore, emergencyStops) is null && await ReadParkedAsync(CancellationToken.None).ConfigureAwait(false) == true;
    }

    /// <summary>One close, waited for until the shutter reads closed. Null = closed; else why not. An Emergency Stop meanwhile
    /// ends the wait and stops the shutter.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Device boundary: a dome command can throw any driver or HTTP exception; each one is a close that failed, with its reason.")]
    private async Task<string?> CloseTheShutterAsync(long emergencyStops) {
        using var move = new CancellationTokenSource();
        try {
            if (_dome?.Invoke() is not { } dome) {
                return "Ara lost contact with the dome";
            }
            var command = dome.CloseShutter(move.Token);
            while (!command.IsCompleted) {
                if (EmergencyStopCount() != emergencyStops) {
                    await move.CancelAsync().ConfigureAwait(false);
                    await ((Task)command).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
                    if (dome is IDomeService device) {
                        await device.AbortSlewAsync(null, CancellationToken.None).ConfigureAwait(false);
                    }
                    return "Emergency Stop was pressed, so Ara stopped it";
                }
                await Task.WhenAny(command, Task.Delay(EmergencyStopPollInterval, CancellationToken.None)).ConfigureAwait(false);
            }
            return await command.ConfigureAwait(false) ? null : "Ara lost contact with the dome";
        } catch (Exception ex) {
            LogRungFailed("close_dome", ex);
            // The driver's own words, without the name of the command; a command that ran out of time has none.
            return ex is SequenceEntityFailedException { InnerException: null or TimeoutException }
                ? "it did not report in time that it is closed"
                : ex is SequenceEntityFailedException { InnerException: { } driver } ? driver.Message : ex.Message;
        }
    }

    private static string Sentence(string text) => text.TrimEnd('.', ' ') + ".";

    // ─── safe again: the person opens the dome ───

    internal const string DomeClosedLine = "The dome is closed. Open it, then press Resume.";
    internal const string DomeNotFullyOpenLine = "The dome is not fully open. Open it fully, then press Resume.";
    internal const string StillUnsafeLine = "It is still unsafe. When it is safe again, open the dome and press Resume.";
    internal const string DomeNotSeenLine = "Ara cannot see whether the dome is open. Open it fully and connect it again, then press Resume.";

    /// <summary>Why a run the weather paused behind a dome cannot go on now, or null: the dome reads fully open, or the
    /// person disconnected it and sees to it.</summary>
    internal string? DomeInTheWay() {
        lock (_lock) {
            if (_shutterCloses) {
                return DomeNotFullyOpenLine; // the reading can be a moment behind Ara's own command
            }
        }
        return ReadDome() switch {
            DomeReads.Closed => DomeClosedLine,
            DomeReads.NotFullyOpen => DomeNotFullyOpenLine,
            DomeReads.NotSeen => DomeNotSeenLine,
            _ => null,
        };
    }

    // Ara going on by itself asks for more: a dome it saw at the start of the bad weather must be there, and open.
    // On a rig without one, only a dome that came since and is not open holds it.
    private string? DomeInTheWayOfAutoResume() {
        bool behindDome;
        lock (_lock) { behindDome = _behindDome; }
        return (DomeInTheWay(), ReadDome()) switch {
            ({ } line, var dome) when behindDome || dome != DomeReads.NotSeen => line,
            (null, DomeReads.None) when behindDome => DomeNotSeenLine,
            _ => null,
        };
    }

    /// <summary>The person resumes a run the weather paused. <c>Line</c>: why it cannot go on now. Else a closing that still
    /// waits for the park ends: the plan may move the mount from here on. <c>Unsafe</c>: conditions read unsafe now, so the
    /// mount is not brought out of its park. A source that is lost, or misses a poll, leaves them unsafe; one the person
    /// disconnected does not (<see cref="TheirWordCountsLocked"/>).</summary>
    /// <param name="settle">Not null = a closing ended here. The caller says with it whether the plan goes on: when it stays
    /// on hold (a failed flip in the rain), the closing starts again.</param>
    internal (string? Line, bool Unsafe) ThePersonResumes(out Action<bool>? settle) {
        settle = null;
        var line = DomeInTheWay();
        bool unsafeNow;
        lock (_lock) {
            unsafeNow = ReadsUnsafeLocked();
            line ??= _shutterCloses ? DomeNotFullyOpenLine : null;
            if (line is not null) {
                return (unsafeNow ? StillUnsafeLine : line, unsafeNow); // nobody opens a dome in the rain because Ara said so
            }
            if (_closingWaits is not null) {
                var again = _closeAgain;
                settle = goesOn => SettleTheEndedClosing(goesOn, again);
            }
            EndTheWaitingClosingLocked();
        }
        return (null, unsafeNow);
    }

    private void SettleTheEndedClosing(bool goesOn, Action? again) {
        if (goesOn) {
            _ = NotifyQuietlyAsync(NotificationSeverity.Warning, DomeStillOpenTitle,
                "You resumed the plan before the dome closed, so Ara does not close it. Close it yourself if you stop the plan.",
                NotificationConditions.Unsafe);
            return;
        }
        lock (_lock) {
            if (_lastSafe != true && _closingWaits is null) {
                again?.Invoke();
            }
        }
    }

    /// <summary>The person's Resume brought the mount out of its park: "open the dome" is over.</summary>
    internal Task TellThatThePlanGoesOnAsync() => NotifyQuietlyAsync(NotificationSeverity.Info, "Sequence resumed",
        "Ara unparked the mount and the plan goes on.", NotificationConditions.Unsafe);

    /// <summary>The runs stay paused behind a dome that is not open: Ara lets go of them, and the person's Resume takes them
    /// on. A run whose last frame still runs counts; one that somebody ended meanwhile does not.</summary>
    /// <param name="line">What is in the way of the plan; null = no dome is, and only the person's Resume is missing.</param>
    private async Task WaitForThePersonAsync(IReadOnlyCollection<Guid> ids, string? line, bool nothingWatches = false) {
        var (title, why) = nothingWatches
            ? (NothingWatchesTitle, "Ara does not know the weather: it has no weather station and no safety monitor to go by now."
                + (ReadDome() == DomeReads.Open ? " The dome is open." : string.Empty))
            : (OpenTheDomeTitle, "It is safe again.");
        ids = await StillPausedForTheWeatherAsync(ids).ConfigureAwait(false);
        if (ids.Count == 0) {
            await NotifyQuietlyAsync(NotificationSeverity.Info, title,
                why + (line is null ? string.Empty : " Ara never opens the dome: open it yourself when you need it."), NotificationConditions.Unsafe).ConfigureAwait(false);
            return;
        }
        await MarkBehindTheDomeAsync(ids).ConfigureAwait(false); // their Resume brings the mount out of its park
        LogDomeHoldsResume(line ?? why);
        await NotifyQuietlyAsync(NotificationSeverity.Warning, title,
            $"{why} {line ?? "Press Resume when you want to go on."} The plan stays paused and Ara does not move the mount until then."
            + (line is null ? string.Empty : " Ara never opens the dome."), NotificationConditions.Unsafe).ConfigureAwait(false);
    }

    // The automatic resume finds the dome no longer open after the mount left its park: back to the park, and the person decides.
    private async Task<bool> ParkAgainBehindTheDomeAsync(IReadOnlyCollection<Guid> ids) {
        if (DomeInTheWayOfAutoResume() is not { } line) {
            return false;
        }
        await ParkQuietlyAsync().ConfigureAwait(false);
        await WaitForThePersonAsync(ids, line).ConfigureAwait(false);
        return true;
    }

    /// <summary>The sequencer keeps on each run that it waits behind the dome, until somebody releases it. Returns all that do
    /// so now, an earlier episode's too: the next good weather may find the dome open.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer fault must not stop the park; logged, never rethrown.")]
    private async Task<IReadOnlyCollection<Guid>> MarkBehindTheDomeAsync(IReadOnlyCollection<Guid> ids) {
        try {
            return _sequencerResolver?.Invoke() is { } sequencer
                ? [.. ids.Union(await sequencer.MarkPausedBehindDomeAsync(ids, CancellationToken.None).ConfigureAwait(false))]
                : ids;
        } catch (Exception ex) {
            LogRungFailed("mark_behind_dome", ex);
            return ids;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a sequencer that cannot say keeps the runs, so the person is told to press Resume; logged, never rethrown.")]
    private async Task<IReadOnlyCollection<Guid>> StillPausedForTheWeatherAsync(IReadOnlyCollection<Guid> ids) {
        try {
            return ids.Count > 0 && _sequencerResolver?.Invoke() is { } sequencer
                ? await sequencer.DaemonPausedRunsAsync(ids, CancellationToken.None).ConfigureAwait(false)
                : ids;
        } catch (Exception ex) {
            LogRungFailed("filter_paused", ex);
            return ids;
        }
    }

    // It turned safe and no automatic resume comes: a plan that waits for the person, and the dome, which is theirs to open.
    private async Task TellThatItIsSafeAsync(IReadOnlyCollection<Guid> ids) {
        Task closing;
        bool behindDome;
        lock (_lock) {
            (closing, behindDome) = (_closing, _behindDome);
        }
        await closing.ConfigureAwait(false); // "dome closed" comes first
        lock (_lock) {
            if (_disposed || _lastSafe != true) {
                return;
            }
        }
        if (ids.Count == 0 && await TellThatAnotherPauseWaitsAsync().ConfigureAwait(false)) {
            return; // it names the dome too
        }
        if (behindDome && DomeInTheWayOfAutoResume() is { } line) {
            await WaitForThePersonAsync(ids, line).ConfigureAwait(false);
        }
    }

    // What the first alert says after "the mount was told to park".
    private static string DomeSentence(DomeReads dome, ParkAttempt park, int pausedRuns) => (dome, park.WhyNot) switch {
        (DomeReads.Closed, _) => " The dome is closed.",
        (DomeReads.NotSeen, _) => " Ara has no contact with the dome: check that it is closed.",
        (_, null) => " The dome closes when the mount is parked.",
        _ => string.Empty,
    } + (pausedRuns > 0 ? " When it is safe again, open the dome and press Resume." : string.Empty);

    [LoggerMessage(Level = LogLevel.Information, Message = "#1901 the mount reads parked and the dome closed")]
    private partial void LogDomeClosed();

    [LoggerMessage(Level = LogLevel.Error, Message = "#1901 the dome was not closed: {Reason}")]
    private partial void LogDomeLeftOpen(string reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "#1901 the dome did not close ({Reason}): one more try")]
    private partial void LogDomeSecondTry(string reason);

    [LoggerMessage(Level = LogLevel.Information, Message = "#1901 the closing of the dome ended before its command")]
    private partial void LogDomeClosingEnded();

    [LoggerMessage(Level = LogLevel.Information, Message = "#1901 the plan stays paused until the person resumes it: {Reason}")]
    private partial void LogDomeHoldsResume(string reason);
}
