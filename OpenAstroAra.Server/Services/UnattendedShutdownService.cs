#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §58.12 — the unattended-failure graceful-shutdown countdown.
///
/// When a run enters <see cref="SequenceRunState.PausedAwaitingUser"/> because an
/// urgent failure suspended it (e.g. a §58.9 meridian-flip abort with the
/// mount in safe rest; a <c>WaitForUser</c> prompt the plan asked for does not
/// count), this service starts a countdown (profile
/// <c>safety.unattended_shutdown_wait_minutes</c>, default 30). Any sign of the
/// user coming back starts the full window again, for as long as the run still
/// waits because of the failure (#2409): one tap must not leave the rig
/// powered all night. If the full window elapses unattended, the rig is put to
/// bed gracefully so a sleeping user's equipment doesn't sit powered and cold
/// all night. A notice comes 5 minutes before. After a shutdown that ran to its
/// end only a new pause starts a countdown.
///
/// What counts as "the user came back" (per the playbook): dismissing or
/// marking-read a notification, any explicit sequence lifecycle command, an
/// equipment-control POST, a FRESH §27 control-slot claim (no prior session
/// id), or a WebSocket from a client without an existing session. What does
/// NOT: background REST polling (GETs), pre-existing quiet sockets, WILMA's
/// own automatic reconnect/re-claim after a network blip (an existing session
/// id marks those — flaky Wi-Fi must not defeat this safety net all night),
/// or the daemon's own automated actions (the §29 disk monitor's abort calls
/// <c>AbortActiveRunsAsync</c> directly, which never touches this service) —
/// the hooks live at the HTTP layer precisely so internal calls don't
/// masquerade as attention.
///
/// The shutdown ladder (the shared <see cref="ShutdownLadder"/>; each step best-effort, logged, never throws):
///   1. stop the guider (corrections on a mis-aimed scope drift it further)
///   2. park the mount when it can park (90 s cap), else stop tracking
///   3. disconnect filter wheel / focuser / rotator / flat panel
///   4. warm the cooler by stepping the set-point toward ambient at the
///      profile's <c>CoolerRampCPerMin</c> (hard 30-minute cap, sooner once the
///      sensor is as warm as the night), then cooler off
///   5. disconnect the camera — only AFTER the warm-up, per §58.12 (a
///      disconnect mid-warm-up strands the TEC cold and the sensor warms
///      violently when power drops)
///   6. post a Warning summary notification. Deliberately NOT Critical: the
///      situation is now stable and a Critical would re-trigger the client's
///      §35.5 alarm the shutdown just resolved.
///
/// Deliberate deviations from the playbook's config block: the action ladder is
/// fixed (no per-action toggles — enabled + wait_minutes are the real dials),
/// the server always keeps running, and the run stays suspended with its §40
/// capture session open — the worker's terminal finally still owns the session,
/// and the §28.2 reconciler covers a daemon restart. "[Resume session]" the
/// next morning therefore keeps working: resume re-attempts the flip, whose
/// §58.9 flight check reports exactly which equipment needs reconnecting.
/// </summary>
public sealed partial class UnattendedShutdownService : IHostedService, IDisposable {

    private readonly IProfileStore? _profiles;
    private readonly Func<ISequencerService?>? _sequencerResolver;
    private readonly ShutdownLadder _ladder;
    private readonly INotificationService? _notifications;
    private readonly ILogger<UnattendedShutdownService> _logger;

    private readonly TimeProvider _time;
    private readonly object _lock = new();
    // Non-null from the first failure until the run no longer waits. Further failures in that period join the
    // first one's clock, or its finished ladder, instead of starting their own: a rig that keeps failing must
    // still be put to bed once.
    private Period? _period;
    private DateTimeOffset _shutdownAt;
    // The daemon stops: nothing starts any more.
    private bool _stopped;
    // Non-null while a countdown is pending. One at a time: a second
    // awaiting-user entry while a countdown is already running joins it (the
    // first failure started the clock; the user is equally absent for both).
    [SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
        Justification = "Dispose ends the countdown through EndForGood, which cancels and disposes it.")]
    private CancellationTokenSource? _pending;
    // True from the moment an elapsed countdown disarms itself until its ladder
    // finishes. A second awaiting-user entry in that window is dropped: the
    // ladder already puts the SHARED rig to bed, and two concurrent ladders
    // would race the same mediators (and cross-stamp each other's summary).
    private bool _executing;
    // Non-null exactly while _executing: user activity mid-ladder cancels it so
    // the ladder stops taking equipment down under a user who just came back.
    [SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
        Justification = "Owned by CountdownAsync, which disposes its local reference in a finally after nulling this field; disposing here would race that owner.")]
    private CancellationTokenSource? _ladderCts;
    // The newest countdown. It waits for the one before it, whose abandoned ladder may still finish its step.
    private Task? _worker;
    // The "soon" notice of the pending countdown. It is taken back with it: its time is then no longer true.
    private Task<Guid?>? _soonNotice;

    /// <summary>One wait of a run for the person because of a failure. Read and written under <see cref="_lock"/>.</summary>
    private sealed class Period(Guid sequenceId, Guid runId) {
        public Guid SequenceId { get; } = sequenceId;
        public Guid RunId { get; } = runId;
        /// <summary>The failures that joined: an answer about the run from before the last one is out of date.</summary>
        public int Joined { get; set; }
        /// <summary>A wait too short for a notice 5 minutes before its end had its notice.</summary>
        public bool ToldOfShortWait { get; set; }
        /// <summary>The ladder ran to its end: the rig is in bed.</summary>
        public bool ShutDown { get; set; }
        /// <summary>A sign of the person came after that.</summary>
        public bool Answered { get; set; }
    }

    // ─── test seams (the ClientSessionService knob pattern) ───
    /// <summary>Maps the profile's wait_minutes to the actual delay; tests compress it.</summary>
    internal Func<int, TimeSpan> WaitFromMinutes { get; set; } = m => TimeSpan.FromMinutes(m);
    /// <summary>The ladder's warm-up time scale (see <see cref="ShutdownLadder.WarmTimeScale"/>).</summary>
    internal double WarmTimeScale { get => _ladder.WarmTimeScale; set => _ladder.WarmTimeScale = value; }
    /// <summary>Hard cap on the whole warm-up, per §58.12 step 5.</summary>
    internal TimeSpan WarmHardCap { get => _ladder.WarmHardCap; set => _ladder.WarmHardCap = value; }
    /// <summary>Cap on the park attempt (mirrors §58.9 SafeRest's bound).</summary>
    internal TimeSpan ParkTimeout { get => _ladder.ParkTimeout; set => _ladder.ParkTimeout = value; }

    /// <summary>The set-point the warm-up ramps toward. +10 °C is a safely
    /// "warm" TEC target for any climate; the cooler turns OFF once reached, so
    /// the sensor finishes settling to true ambient passively.</summary>
    internal const double WarmTargetC = ShutdownLadder.WarmTargetC;

    /// <summary>The wait when the profile cannot be read; the same as a new profile's default.</summary>
    internal const int DefaultWaitMinutes = 30;

    /// <summary>#2409 — how long before the shutdown its notice comes.</summary>
    internal static readonly TimeSpan NoticeBefore = TimeSpan.FromMinutes(5);

    /// <summary>#2409 — a wait that is no longer than <see cref="NoticeBefore"/> gets its notice this long after the sign of
    /// the person: a Resume, Stop or Abort has ended the wait by then, and nothing is said.</summary>
    internal static readonly TimeSpan ShortWaitNoticeAfter = TimeSpan.FromSeconds(10);

    public UnattendedShutdownService(
            IProfileStore? profiles = null,
            Func<ISequencerService?>? sequencerResolver = null,
            IGuiderRole? guider = null,
            ITelescopeMediator? telescope = null,
            ICameraService? camera = null,
            IFilterWheelService? filterWheel = null,
            IFocuserService? focuser = null,
            IRotatorService? rotator = null,
            IFlatDeviceService? flatDevice = null,
            INotificationService? notifications = null,
            ILogger<UnattendedShutdownService>? logger = null,
            TimeProvider? time = null,
            RigOccupancy? occupancy = null) {
        _profiles = profiles;
        _sequencerResolver = sequencerResolver;
        // #2066, #2142 — the ladder ends every routine on the rig before it parks (the mediator refuses a park while polar
        // alignment holds the mount, and a Center would re-slew).
        _ladder = new ShutdownLadder(profiles, guider, telescope, camera, filterWheel, focuser, rotator, flatDevice, logger, occupancy);
        _notifications = notifications;
        _logger = logger ?? NullLogger<UnattendedShutdownService>.Instance;
        _time = time ?? TimeProvider.System;
    }

    /// <summary>When the pending countdown ends, or null when none is pending.</summary>
    internal DateTimeOffset? ShutdownAt {
        get { lock (_lock) { return _pending is null ? null : _shutdownAt; } }
    }

    /// <summary>Whether a countdown is currently pending (armed, not yet fired).</summary>
    public bool IsCountingDown {
        get { lock (_lock) { return _pending is not null; } }
    }

    /// <summary>#1901 — the ladder runs now: the bad weather's closing of the dome ends.</summary>
    internal bool IsShuttingDown {
        get { lock (_lock) { return _executing; } }
    }

    /// <summary>
    /// A run just suspended awaiting the user — start the countdown (no clock when
    /// the profile disables the shutdown, or a countdown is already pending).
    /// Called from the engine thread (SequencerService.OnPauseEntered), so it
    /// must return fast: the wait runs on a background task.
    /// </summary>
    /// <param name="sequenceId">The sequence of the run.</param>
    /// <param name="runId">The run.</param>
    /// <param name="newPause">False = the run never went on since its last pause: after a finished shutdown that starts
    /// nothing (#2409).</param>
    public void NotifyRunPausedAwaitingUser(Guid sequenceId, Guid runId, bool newPause = true) {
        var wait = ReadWait();
        DateTimeOffset at;
        lock (_lock) {
            if (_stopped) return;
            if (_period is { } open) {
                open.Joined++;
                // The first failure already started the clock (or its ladder already put the rig to bed), and the
                // user is equally absent for every later one. After the ladder it takes a sign of the user and a
                // new pause.
                if (_pending is not null || _executing || (open.ShutDown && !(open.Answered && newPause))) return;
            }
            // Also with the shutdown off: once it is turned on, a sign of the user starts the clock of this wait.
            _period = new Period(sequenceId, runId);
            if (wait is null) {
                LogCountdownDisabled(sequenceId);
                return;
            }
            StartCountdownLocked(_period, wait.Value, first: true);
            at = _shutdownAt;
        }
        LogCountdownStarted(sequenceId, runId, wait.Value);
        _ = PostNoticeAsync(sequenceId, "Unattended shutdown scheduled",
            $"The sequence needs you. If nobody responds, the equipment will be shut down at {Clock(at)}.");
    }

    /// <summary>The profile's wait, or null when the unattended shutdown is off.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown/countdown.")]
    private TimeSpan? ReadWait() {
        SafetyPoliciesDto? safety = null;
        try {
            safety = _profiles?.GetSafetyPolicies();
        } catch (Exception ex) {
            // Best-effort like the §58.10 escalation shim: a profile fault must
            // not break the pause itself. No policy readable → default-enabled
            // (the safe direction for an unattended failure) with the default wait.
            LogPolicyReadFailed(ex);
        }
        return safety is { UnattendedShutdownEnabled: false }
            ? null
            : WaitFromMinutes(Math.Max(1, safety?.UnattendedShutdownWaitMinutes ?? DefaultWaitMinutes));
    }

    private CancellationTokenSource StartCountdownLocked(Period period, TimeSpan wait, bool first) {
        var cts = new CancellationTokenSource();
        var token = cts.Token; // here: a sign of the user may dispose the source before the task runs
        var at = _shutdownAt = _time.GetUtcNow() + wait;
        var before = _worker;
        _pending = cts;
        _worker = Task.Run(() => CountdownAsync(period, wait, at, first, before, cts, token), CancellationToken.None);
        return cts;
    }

    private static string Clock(DateTimeOffset at) =>
        at.ToLocalTime().ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort notice: failing to post it must not affect the countdown.")]
    private async Task<Guid?> PostNoticeAsync(Guid sequenceId, string title, string message) {
        try {
            if (_notifications is null) return null;
            var id = Guid.NewGuid();
            await _notifications.CreateAsync(new NotificationDto(
                Id: id,
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: NotificationSeverity.Warning,
                Category: NotificationCategory.Safety,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: "sequence",
                RelatedEntityId: sequenceId.ToString()), CancellationToken.None).ConfigureAwait(false);
            return id;
        } catch (Exception ex) {
            LogStepFailed("countdown-notification", ex);
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort: a notice that cannot be taken back must not affect the countdown.")]
    private async Task TakeNoticeBackAsync(Task<Guid?> notice) {
        try {
            // Yields first: the caller holds the lock.
            if (await notice.ConfigureAwait(ConfigureAwaitOptions.ForceYielding) is { } id && _notifications is not null) {
                await _notifications.DismissAsync(id, new NotificationActionRequestDto("countdown-ended"), CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogStepFailed("countdown-notification-dismiss", ex);
        }
    }

    /// <summary>
    /// Evidence the user is back (an explicit API command, a notification
    /// dismiss/mark-read, a fresh WS connection, a §27 connect). Starts the full
    /// wait again when the run still waits because of a failure (#2409), and
    /// ends the countdown when it does not; harmless when none is running.
    /// Several commands call this before they change the run: whatever ends the
    /// wait calls again after it (<see cref="NotifyRunEnded"/> for a run that ends).
    /// </summary>
    public void NotifyUserActivity(string source) {
        while (true) {
            Period? period;
            int joined;
            lock (_lock) {
                if (_stopped || _period is null) return;
                period = _period;
                joined = period.Joined;
                if (period.ShutDown) {
                    period.Answered = true; // the rig is in bed: only a new pause starts a countdown
                    return;
                }
            }
            // The sequencer and the profile are asked outside the lock: the sequencer has locks of its own.
            var waits = StillWaits(period);
            var wait = waits ? ReadWait() : null;

            CancellationTokenSource? ended;
            CancellationTokenSource? abandoned;
            CancellationTokenSource? started = null;
            lock (_lock) {
                if (_stopped) return;
                if (!ReferenceEquals(_period, period) || period.ShutDown || period.Joined != joined) {
                    continue; // a failure or the end of the ladder came meanwhile: ask again
                }
                (ended, abandoned) = TakeRunningLocked();
                if (wait is not null) {
                    started = StartCountdownLocked(period, wait.Value, first: false);
                } else if (!waits) {
                    _period = null;
                }
            }
            End(source, period.SequenceId, ended, abandoned);
            if (started is not null) {
                LogCountdownStartedAgain(source, period.SequenceId, wait!.Value);
                // The wait may have ended after the question above, and its own call may have come before this countdown.
                if (!StillWaits(period)) {
                    EndCountdown(source, period, started, joined);
                }
            }
            return;
        }
    }

    /// <summary>#2409 — the run ended (Stop, Abort, or the daemon's own stop), so nobody is waited for. A ladder that already
    /// puts the rig to bed goes on.</summary>
    public void NotifyRunEnded(Guid runId) {
        Period? period;
        CancellationTokenSource? pending;
        int joined;
        lock (_lock) {
            period = _period;
            pending = _pending;
            joined = period?.Joined ?? 0;
        }
        if (period?.RunId == runId && pending is not null) {
            EndCountdown("run-ended", period, pending, joined);
        }
    }

    /// <summary>End Night, or the daemon stops: the countdown ends, or its ladder is abandoned, and nothing starts again.</summary>
    public void EndForGood(string source) => EndForGood(source, stopped: false);

    private void EndForGood(string source, bool stopped) {
        CancellationTokenSource? ended;
        CancellationTokenSource? abandoned;
        Guid sequenceId;
        lock (_lock) {
            _stopped |= stopped;
            sequenceId = _period?.SequenceId ?? Guid.Empty;
            _period = null;
            (ended, abandoned) = TakeRunningLocked();
        }
        End(source, sequenceId, ended, abandoned);
    }

    // Not when another countdown took its place, or a failure joined it since the run was asked: that one is owed its clock.
    private void EndCountdown(string source, Period period, CancellationTokenSource countdown, int joined) {
        lock (_lock) {
            if (!ReferenceEquals(_pending, countdown) || period.Joined != joined) return;
            TakePendingLocked();
            _period = null;
        }
        End(source, period.SequenceId, countdown, abandoned: null);
    }

    /// <summary>#2409 — the person turned the shutdown off during the countdown: nothing is announced or shut down. The period
    /// stays open, so a sign of the user starts the clock once it is on again.</summary>
    private bool EndIfTurnedOff(Period period, CancellationTokenSource ownCts) {
        if (ReadWait() is not null) return false;
        lock (_lock) {
            if (!ReferenceEquals(_pending, ownCts)) return true;
            TakePendingLocked();
        }
        End("turned-off", period.SequenceId, ownCts, abandoned: null);
        return true;
    }

    private (CancellationTokenSource? Ended, CancellationTokenSource? Abandoned) TakeRunningLocked() =>
        (TakePendingLocked(), _executing ? _ladderCts : null);

    private CancellationTokenSource? TakePendingLocked() {
        var pending = _pending;
        _pending = null;
        if (_soonNotice is { } notice) {
            _soonNotice = null;
            _ = TakeNoticeBackAsync(notice);
        }
        return pending;
    }

    private void End(string source, Guid sequenceId, CancellationTokenSource? ended, CancellationTokenSource? abandoned) {
        if (ended is not null) {
            LogCountdownCancelled(source, sequenceId);
            try {
                ended.Cancel();
            } finally {
                ended.Dispose();
            }
        }
        if (abandoned is not null) {
            // The user came back MID-LADDER (the teardown can run ~30 min
            // through the cooler ramp). Abandon the remaining steps so the
            // ladder never takes equipment down underneath a user who is now
            // driving it — the in-flight step finishes, nothing further runs.
            LogLadderAbandoned(source, sequenceId);
            try {
                abandoned.Cancel();
            } catch (ObjectDisposedException) {
                // The ladder finished (and disposed its CTS) in this instant —
                // there is nothing left to abandon.
            }
        }
    }

    /// <summary>Whether the run still waits for the person because of a failure. Yes when it cannot be asked: the end of the
    /// countdown asks again, and does nothing without an answer.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown/countdown.")]
    private bool StillWaits(Period period) {
        try {
            return _sequencerResolver?.Invoke()?.WaitsBecauseOfFailure(period.SequenceId, period.RunId) == true;
        } catch (Exception ex) {
            LogRunNotAsked(period.SequenceId, ex);
            return true;
        }
    }

    /// <summary>#2409 — tells the person of the shutdown while there is still time. Nothing is said when the countdown ended or
    /// the run went on.</summary>
    private async Task TellOfTheShutdownAsync(Period period, TimeSpan wait, DateTimeOffset at, CancellationTokenSource ownCts) {
        if (!StillWaits(period)) return;
        var notice = new TaskCompletionSource<Guid?>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_lock) {
            if (!ReferenceEquals(_pending, ownCts)) return;
            if (wait <= NoticeBefore) {
                // Closing the notice is a sign of the person too, and the next one would come at once.
                if (period.ToldOfShortWait) return;
                period.ToldOfShortWait = true;
            }
            _soonNotice = notice.Task;
        }
        notice.SetResult(await PostNoticeAsync(period.SequenceId, "Unattended shutdown soon",
            $"The sequence still needs you. The equipment will be shut down at {Clock(at)}. Touch anything in the app, for example close this notice, to get more time.")
            .ConfigureAwait(false));
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown/countdown.")]
    private async Task CountdownAsync(Period period, TimeSpan wait, DateTimeOffset at, bool first, Task? before,
            CancellationTokenSource ownCts, CancellationToken token) {
        LeftMoves.Leave();
        var (sequenceId, runId) = (period.SequenceId, period.RunId);
        try {
            var left = wait;
            // A short first wait was announced a moment ago.
            if (wait > NoticeBefore || !first) {
                var until = wait > NoticeBefore ? wait - NoticeBefore : wait < ShortWaitNoticeAfter ? wait : ShortWaitNoticeAfter;
                await Task.Delay(until, _time, token).ConfigureAwait(false);
                left -= until;
                if (EndIfTurnedOff(period, ownCts)) return;
                _ = TellOfTheShutdownAsync(period, wait, at, ownCts);
            }
            await Task.Delay(left, _time, token).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            return; // the user came back
        } finally {
            // An abandoned ladder still finishes its step: no second one beside it, and a stop of the daemon waits for it.
            if (before is not null) {
                await before.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            }
        }

        if (EndIfTurnedOff(period, ownCts)) return;

        // The window elapsed. Disarm the pending slot but hold _executing so a
        // later awaiting-user entry can NOT start a second countdown while this
        // ladder (up to ~30 min of cooler warm-up) is still running against the
        // shared rig; a fresh countdown becomes possible again once it ends.
        // Identity check closes the elapse-vs-activity TOCTOU: if a concurrent
        // NotifyUserActivity disarmed the slot in the instant AFTER the delay
        // completed but BEFORE this lock, the user came back — honor it (their
        // Cancel() was a no-op on an already-completed delay, so this check is
        // the only thing that stops the ladder for state-preserving activity
        // like a notification dismiss).
        CancellationTokenSource ladderCts;
        lock (_lock) {
            if (!ReferenceEquals(_pending, ownCts)) {
                return; // activity won the race — no ladder
            }
            _pending.Dispose();
            _pending = null;
            _soonNotice = null; // its time came true
            _executing = true;
            ladderCts = new CancellationTokenSource();
            _ladderCts = ladderCts;
        }

        try {
            // Re-verify the run is STILL awaiting the user: a resume/abort that
            // raced the timer's last tick (or any path that didn't route through
            // NotifyUserActivity) must not shut a now-running rig down. Nor a
            // run that a Stop Mount holds since the last tick: the notice asks
            // the same question, so no shutdown comes without one (#2409).
            try {
                var seq = _sequencerResolver?.Invoke();
                var state = seq is null ? null : await seq.GetRunStateAsync(sequenceId, CancellationToken.None).ConfigureAwait(false);
                if (state is null || state.RunId != runId || state.State != SequenceRunState.PausedAwaitingUser
                        || !seq!.WaitsBecauseOfFailure(sequenceId, runId)) {
                    LogCountdownStale(sequenceId, state?.State);
                    ClosePeriod(period); // nobody is owed: the next failure is a new one
                    return;
                }
            } catch (Exception ex) {
                // Can't confirm the run still needs the shutdown → do nothing. A
                // wrong no-op leaves equipment running (recoverable, and the §58.10
                // escalation already made the failure loud); a wrong shutdown
                // tears down a rig that resumed imaging.
                LogStateRecheckFailed(sequenceId, ex);
                ClosePeriod(period);
                return;
            }

            if (await ExecuteShutdownAsync(sequenceId, ladderCts.Token).ConfigureAwait(false)) {
                EndPeriodAfterShutdown(period);
            }
        } finally {
            lock (_lock) {
                _executing = false;
                _ladderCts = null;
            }
            ladderCts.Dispose();
        }
    }

    // Not when a sign of the user started the clock again meanwhile: that countdown asks for itself.
    private void ClosePeriod(Period period) {
        lock (_lock) {
            if (ReferenceEquals(_period, period) && _pending is null) {
                _period = null;
            }
        }
    }

    /// <summary>The rig is in bed. A sign of the user during the last step had nothing left to stop, so the countdown it
    /// started ends too.</summary>
    private void EndPeriodAfterShutdown(Period period) {
        CancellationTokenSource? ended = null;
        lock (_lock) {
            _executing = false; // with the line below: a failure after this one is not part of the ladder
            period.ShutDown = true;
            if (ReferenceEquals(_period, period) && _pending is not null) {
                period.Answered = true;
                (ended, _) = TakeRunningLocked();
            }
        }
        End("shutdown-done", period.SequenceId, ended, abandoned: null);
    }

    /// <summary>
    /// The §58.12 ladder, run through the shared <see cref="ShutdownLadder"/>. Every step is
    /// best-effort: a dead device mid-ladder must not stop the remaining equipment from being put to
    /// bed. Between steps the ladder honors <paramref name="abandon"/> — user activity
    /// mid-ladder cancels it, and the teardown must never continue underneath
    /// a user who just came back and started driving the rig (the resumed
    /// sequence believes it is Running; disconnecting its camera under it is a
    /// race, not safety). The in-flight step always finishes. False = it was abandoned.
    /// </summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown/countdown.")]
    internal async Task<bool> ExecuteShutdownAsync(Guid sequenceId, CancellationToken abandon = default) {
        LogShutdownStarted(sequenceId);
        var summary = new System.Text.StringBuilder();
        var abandoned = false;
        bool Abandoned() {
            if (abandoned) return true;
            if (!abandon.IsCancellationRequested) return false;
            abandoned = true;
            summary.Append("Remaining shutdown steps abandoned — you came back. ");
            return true;
        }

        // 1 — stop the guider. 2 — park the mount, or stop tracking (skipped, like every later step,
        // once the user is back — see Abandoned).
        summary.Append((await _ladder.StopGuidingAsync().ConfigureAwait(false)).Text);
        if (!Abandoned()) summary.Append((await _ladder.RestMountAsync().ConfigureAwait(false)).Step.Text);

        // 3 — disconnect the ancillary devices. The camera deliberately waits
        // for the warm-up (step 5).
        foreach (var device in Enum.GetValues<AncillaryDevice>()) {
            if (!Abandoned()) summary.Append((await _ladder.DisconnectAsync(device).ConfigureAwait(false)).Text);
        }

        // 4 — warm the cooler, then 5 — disconnect the camera. An abandon
        // during the (long) ramp leaves the cooler ON at its current set-point
        // and the camera CONNECTED: the returning user may resume imaging, and
        // killing their cooling or yanking the camera is exactly the race this
        // signal exists to prevent.
        if (!Abandoned()) {
            var warm = await _ladder.WarmCoolerAsync(abandon).ConfigureAwait(false);
            summary.Append(warm.Text);
            if (!Abandoned() && warm.Outcome is not (LadderOutcome.Failed or LadderOutcome.Cancelled)) {
                summary.Append((await _ladder.DisconnectCameraAsync().ConfigureAwait(false)).Text);
            }
        }

        var summaryText = summary.ToString();
        LogShutdownComplete(sequenceId, summaryText);

        // 6 — tell the (eventual) morning user what happened. Warning, not
        // Critical: stable now, no new siren (§58.10 may bump it to Error
        // during darkness — still below the alarm threshold). An abandoned
        // ladder posts Info — the user is demonstrably present and this is a
        // record of what already ran, not news that needs a morning surface.
        try {
            if (_notifications is not null) {
                await _notifications.CreateAsync(new NotificationDto(
                    Id: Guid.NewGuid(),
                    PostedUtc: DateTimeOffset.UtcNow,
                    Severity: abandoned ? NotificationSeverity.Info : NotificationSeverity.Warning,
                    Category: NotificationCategory.Safety,
                    Title: abandoned ? "Unattended shutdown abandoned" : "Unattended shutdown executed",
                    Message: (abandoned
                        ? "The unattended-shutdown ladder started, then you came back — the remaining steps were skipped. Steps that already ran: "
                        : "The sequence paused awaiting your attention and nobody responded within the "
                            + "configured window, so the equipment was put to bed: ")
                        + summaryText
                        + "The run stays paused — resume it after reconnecting the equipment, or stop it.",
                    Read: false,
                    Dismissed: false,
                    DismissedUtc: null,
                    Payload: null,
                    RelatedEntityType: "sequence",
                    RelatedEntityId: sequenceId.ToString()), CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogStepFailed("summary-notification", ex);
        }
        return !abandoned;
    }

    // IHostedService — nothing to start; on daemon shutdown cancel a pending
    // countdown so the host isn't held up and no ladder fires mid-teardown.
    Task IHostedService.StartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    Task IHostedService.StopAsync(CancellationToken cancellationToken) {
        // A deliberate daemon stop starts nothing again: cancel a still-pending
        // countdown AND abandon an in-flight ladder at its next step boundary
        // (an abandoned mid-ramp cooler stays ON at its set-point — the camera
        // keeps its own TEC powered across the daemon exiting, so this is no
        // worse than ARA never having started the warm-up).
        EndForGood("daemon-shutdown", stopped: true);
        Task? worker;
        lock (_lock) { worker = _worker; }
        // Then await the worker inside the host's shutdown window (mirroring
        // SequencerService): the abandoning ladder finishes its in-flight step
        // and posts its record instead of being killed mid-await. The host
        // deadline still bounds the wait.
        return worker is null ? Task.CompletedTask : AwaitWorkerAsync(worker, cancellationToken);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Shutdown must never throw; the worker is fire-and-forget by design.")]
    private static async Task AwaitWorkerAsync(Task worker, CancellationToken ct) {
        try {
            await worker.WaitAsync(ct).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            // Host shutdown deadline hit — nothing more graceful is possible.
        } catch (Exception) {
            // CountdownAsync catches everything itself; belt-and-braces only.
        }
    }

    public void Dispose() => EndForGood("dispose", stopped: true);

    [LoggerMessage(Level = LogLevel.Information, Message = "UNATTENDED_SHUTDOWN countdown started for sequence {SequenceId} run {RunId}: {Wait} unattended before the rig is put to bed")]
    private partial void LogCountdownStarted(Guid sequenceId, Guid runId, TimeSpan wait);

    [LoggerMessage(Level = LogLevel.Information, Message = "UNATTENDED_SHUTDOWN countdown cancelled — {Source} (sequence {SequenceId})")]
    private partial void LogCountdownCancelled(string source, Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Information, Message = "UNATTENDED_SHUTDOWN countdown starts again — user activity via {Source}, sequence {SequenceId} still waits: {Wait} unattended before the rig is put to bed")]
    private partial void LogCountdownStartedAgain(string source, Guid sequenceId, TimeSpan wait);

    [LoggerMessage(Level = LogLevel.Warning, Message = "UNATTENDED_SHUTDOWN could not ask whether sequence {SequenceId} still waits — the countdown goes on")]
    private partial void LogRunNotAsked(Guid sequenceId, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "UNATTENDED_SHUTDOWN ladder abandoned mid-flight — user activity via {Source} (sequence {SequenceId}); remaining steps skipped")]
    private partial void LogLadderAbandoned(string source, Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Information, Message = "UNATTENDED_SHUTDOWN disabled by profile — no countdown for sequence {SequenceId}")]
    private partial void LogCountdownDisabled(Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Information, Message = "UNATTENDED_SHUTDOWN countdown for sequence {SequenceId} expired but the run no longer awaits the user because of a failure (state {State}) — no action")]
    private partial void LogCountdownStale(Guid sequenceId, SequenceRunState? state);

    [LoggerMessage(Level = LogLevel.Warning, Message = "UNATTENDED_SHUTDOWN could not re-verify the run state for sequence {SequenceId} — declining to shut down")]
    private partial void LogStateRecheckFailed(Guid sequenceId, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "UNATTENDED_SHUTDOWN profile read failed — using defaults")]
    private partial void LogPolicyReadFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "UNATTENDED_SHUTDOWN executing for sequence {SequenceId}: the awaiting-user window elapsed with no response")]
    private partial void LogShutdownStarted(Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Warning, Message = "UNATTENDED_SHUTDOWN step {Step} failed")]
    private partial void LogStepFailed(string step, Exception ex);

    [LoggerMessage(Level = LogLevel.Information, Message = "UNATTENDED_SHUTDOWN complete for sequence {SequenceId}: {Summary}")]
    private partial void LogShutdownComplete(Guid sequenceId, string summary);
}