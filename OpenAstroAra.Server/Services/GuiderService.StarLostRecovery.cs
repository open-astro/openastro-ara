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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §42.2 "Guider (PHD2): loses guide star", the long-outage half. The star-lost watch pauses the run
/// and waits for the guider to guide settled again (#1891). That is right for a short cloud: the guider keeps
/// hunting near its lock position and locks again. On a long one the mount drifts on tracking alone,
/// the star comes back outside the guider's search box, the guider never relocks, and without this
/// the run sat paused all night under a clear sky. So after <see cref="StarLostRecoverAfter"/> the
/// guider's own frames are asked whether stars are back (<c>get_star_centroids</c>, which touches no
/// guider state): clouds still there → ask again in a minute; stars back → stop guiding, re-center
/// on the run's target by plate solve, restart guiding and resume the run. A failed attempt (the
/// solve fails, the restart does not take) keeps the run paused and tries again with backoff —
/// never parks: the safety engine and the plan's own end conditions decide that.
/// </summary>
public sealed partial class GuiderService {

    internal static readonly TimeSpan DefaultStarLostRecoverAfter = TimeSpan.FromMinutes(3);

    /// <summary>How long a star may stay lost (after the pause) before the first clear-sky probe.
    /// Under it the guider's own relock does the recovering; past it the mount has drifted enough
    /// that a relock is unlikely. Internal so tests can shorten it.</summary>
    internal TimeSpan StarLostRecoverAfter { get; set; } = DefaultStarLostRecoverAfter;

    /// <summary>Cadence of the clear-sky probe while the frames stay starless.</summary>
    internal TimeSpan StarLostProbeInterval { get; set; } = TimeSpan.FromMinutes(1);

    /// <summary>Waits before the next probe after a failed recovery attempt (the last one repeats).</summary>
    internal IReadOnlyList<TimeSpan> StarLostRetryBackoff { get; set; } = new[] {
        TimeSpan.FromMinutes(5), TimeSpan.FromMinutes(10), TimeSpan.FromMinutes(15),
    };

    internal static readonly TimeSpan DefaultStarLostRecenterTimeout = TimeSpan.FromMinutes(10);

    /// <summary>Bound on the re-center (capture → solve → slew iterates for minutes on a slow rig).
    /// The Dither's long-gap re-center shares the default.</summary>
    internal TimeSpan StarLostRecenterTimeout { get; set; } = DefaultStarLostRecenterTimeout;

    /// <summary>How long an attempt waits for the guider's event about the stop it just made.</summary>
    internal TimeSpan StarLostStopMarkerWait { get; set; } = TimeSpan.FromSeconds(10);

    /// <summary>A guide frame counts as clear when one detected star reaches this SNR; a cloud bank's
    /// noise peaks sit well under it, a real star well over.</summary>
    internal const double StarLostProbeMinSnr = 8.0;

    /// <summary>True while the safety engine owns the rig (unsafe latched, holding paused runs, or
    /// counting down an auto-resume). Set by the composition root; null = no safety engine.</summary>
    public Func<bool>? SafetyHoldsRig { get; set; }

    /// <summary>The shared re-center (horizon guard + bounded CenterOnTarget). Null = this daemon cannot
    /// re-center, and the recovery says so once and leaves the run paused.</summary>
    public TargetRecenter? Recenter { get; set; }

    /// <summary>The restart after a successful re-center, and after a reconnect that ended a guided link
    /// loss (#2169): every start of guiding (stored calibration, the guider's own star pick, settle
    /// wait). Internal so tests can stand in for the guider's multi-RPC start flow.</summary>
    internal Func<CancellationToken, Task<bool>>? RestartGuidingOverride { get; set; }

    private Timer? _starLostProbeTimer;          // the next probe / attempt (under _gate)
    [SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
        Justification = "Owned by the in-flight probe/attempt task, which disposes it in a finally after nulling this field; Dispose only cancels it (the SafetyReactionService._resumeCountdown pattern).")]
    private CancellationTokenSource? _recoveryCts; // the in-flight probe/attempt's token (under _gate)
    private bool _recoveryInFlight;
    private bool _recoveryStoppedGuiding;        // this episode's attempt stopped the guider itself
    private bool _recoveryStopPending;           // ...and its guiding_stopped marker has not been seen yet
    private bool _recoveryGaveUp;                // target too low / nothing to re-center with: no more probes
    private int _recoveryFailures;               // failed attempts this episode (drives the backoff)
    private bool _recoveryFailureNotified;       // one Warning per episode, not one per retry

    // Caller holds _gate. Arms the next probe; a no-op once the episode is over or given up.
    private void ArmStarLostRecoveryLocked(TimeSpan delay) {
        if (_disposed || !_starLostReacted || _starLostPausedRuns.Count == 0 || _recoveryGaveUp) {
            return;
        }
        _starLostProbeTimer?.Dispose();
        _starLostProbeTimer = new Timer(OnStarLostProbeDue, state: null, delay, Timeout.InfiniteTimeSpan);
    }

    // Caller holds _gate. Stops the next probe and cancels an attempt in flight (the attempt's own
    // finally disposes the token source).
    private void DisarmStarLostRecoveryLocked() {
        _starLostProbeTimer?.Dispose();
        _starLostProbeTimer = null;
        _recoveryCts?.Cancel();
    }

    // Caller holds _gate. A new episode starts clean.
    private void ResetStarLostRecoveryLocked() {
        DisarmStarLostRecoveryLocked();
        _recoveryStoppedGuiding = false;
        _recoveryStopPending = false;
        _recoveryGaveUp = false;
        _recoveryFailures = 0;
        _recoveryFailureNotified = false;
    }

    private void OnStarLostProbeDue(object? _) {
        PHD2Guider guider;
        CancellationTokenSource cts;
        // Resolved outside _gate: the first call may construct the safety engine from DI, and a
        // constructor that called back into this service would deadlock under the lock.
        var safetyHolds = SafetyHoldsRig?.Invoke() == true;
        lock (_gate) {
            _starLostProbeTimer?.Dispose();
            _starLostProbeTimer = null;
            if (_disposed || _guider is null || _state != EquipmentConnectionState.Connected
                || !_starLostReacted || _recoveryGaveUp) {
                return;
            }
            if (_recoveryInFlight) {
                ArmStarLostRecoveryLocked(StarLostProbeInterval);
                return;
            }
            // The star-lost pause is the guider's to recover only while the guider is still the one
            // looking: once it relocks (Guiding) a settled stretch of guiding resumes the run; once it was stopped by
            // the user or a park there is nothing to probe. Our own stop (a failed attempt) keeps the
            // episode alive: the guider was put back to looping for the next probe.
            var state = _guider.AppState?.State;
            var ownStop = _recoveryStoppedGuiding && (state == PhdAppState.LOOPING || state == PhdAppState.STOPPED);
            if (state != PhdAppState.LOSTLOCK && !ownStop) {
                if (_recoveryStoppedGuiding || state == PhdAppState.GUIDING) {
                    // Guiding: the settled-guiding resume owns it now, and it disarms this probe. Until then the
                    // star can be lost again, and a second loss inside the episode arms nothing: keep looking.
                    // Selected or Calibrating after a partial restart: ask again rather than fall silent.
                    ArmStarLostRecoveryLocked(StarLostProbeInterval);
                }
                return;
            }
            if (safetyHolds) {
                LogStarLostRecoveryStandsAside(RunsHeldBy.SafetyEngine);
                ArmStarLostRecoveryLocked(StarLostProbeInterval);
                return;
            }
            guider = _guider;
            cts = new CancellationTokenSource();
            _recoveryCts = cts;
            _recoveryInFlight = true;
        }
        _ = Task.Run(() => ProbeAndRecoverAsync(guider, cts), CancellationToken.None);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background recovery boundary: any rig fault leaves the run paused and schedules a retry; logged, never an unobserved task exception.")]
    private async Task ProbeAndRecoverAsync(PHD2Guider guider, CancellationTokenSource cts) {
        var ct = cts.Token;
        TimeSpan? next = null;
        try {
            if (_sequencerResolver?.Invoke() is not { } sequencer) {
                return;
            }
            var (by, _) = await WhoHoldsTheRunsAsync(sequencer, ct).ConfigureAwait(false);
            if (by != RunsHeldBy.Recovery) {
                next = StandAside(by);
                return;
            }
            if (!await SkyIsClearAsync(guider, ct).ConfigureAwait(false)) {
                LogStarLostProbeStillCloudy();
                next = StarLostProbeInterval;
                return;
            }
            next = await RecoverAsync(guider, sequencer, ct).ConfigureAwait(false);
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            // A guide step, a stop, a disconnect or the user ended the episode: nothing of ours is left.
        } catch (Exception ex) {
            LogStarLostRecoveryFailed(ex);
            next = await OnAttemptFailedAsync(guider, ex.Message).ConfigureAwait(false);
        } finally {
            lock (_gate) {
                _recoveryInFlight = false;
                _recoveryStopPending = false; // a stop whose marker never came (looping guider) must not swallow the user's next one
                if (ReferenceEquals(_recoveryCts, cts)) {
                    _recoveryCts = null;
                }
                if (next is { } delay && !ct.IsCancellationRequested) {
                    ArmStarLostRecoveryLocked(delay);
                }
            }
            cts.Dispose();
        }
    }

    /// <summary>Stars on the guider's current frame, without touching its state. A guider that is not
    /// looping (or any RPC fault) answers "not clear": the next probe asks again.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A probe RPC fault is the same as a starless frame: try again next interval. Log-and-recover boundary.")]
    private async Task<bool> SkyIsClearAsync(PHD2Guider guider, CancellationToken ct) {
        try {
            var stars = await guider.GetStarCentroidsAsync(roi: null, maxStars: 5, ct, PHD2Guider.LiveRpcTimeoutMs, notifyOnError: false)
                .ConfigureAwait(false);
            foreach (var star in stars) {
                if (star.Snr is double snr && snr >= StarLostProbeMinSnr) {
                    return true;
                }
            }
            return false;
        } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            LogStarLostProbeFailed(ex);
            return false;
        }
    }

    private enum RunsHeldBy {
        /// <summary>This episode: it may re-center and resume them.</summary>
        Recovery,
        /// <summary>The safety engine. It lets go of them later, or takes them on itself.</summary>
        SafetyEngine,
        /// <summary>#2397 — the sky was unsafe during the pause: only the person's Resume takes them on.</summary>
        PersonAfterUnsafeSky,
        /// <summary>Nobody: the person resumed, paused or stopped them, or they finished.</summary>
        NoPause,
    }

    /// <summary>Who may take on the runs the episode paused (the shared reaction tells this service, see
    /// <see cref="IGuiderEpisodeListener"/>). Asked before every probe and again right before the slew, so a Resume pressed
    /// during the wait or the stop never meets a mount in motion, and nothing moves under or after an unsafe sky.</summary>
    private async Task<(RunsHeldBy By, IReadOnlyList<Guid> Runs)> WhoHoldsTheRunsAsync(ISequencerService sequencer, CancellationToken ct) {
        IReadOnlyList<Guid> paused;
        lock (_gate) {
            paused = _starLostPausedRuns;
        }
        var still = await sequencer.DaemonPausedRunsAsync(paused, ct).ConfigureAwait(false);
        if (still.Count == 0) {
            return (RunsHeldBy.NoPause, still);
        }
        // The sky first: one that turns unsafe between the two reads is the safety engine's by the second.
        var skyHolds = still.Any(id => sequencer.WaitsForTheSky(id) == SkyHold.WaitsForThePerson);
        return (SafetyHoldsRig?.Invoke() == true ? RunsHeldBy.SafetyEngine
            : skyHolds ? RunsHeldBy.PersonAfterUnsafeSky
            : RunsHeldBy.Recovery, still);
    }

    /// <summary>The runs are not the recovery's to take on now. The person's own command ends the episode, and its fault is
    /// recovered. Else the next probe asks again who holds them.</summary>
    private TimeSpan? StandAside(RunsHeldBy by) {
        if (by != RunsHeldBy.NoPause) {
            LogStarLostRecoveryStandsAside(by);
            return StarLostProbeInterval;
        }
        lock (_gate) {
            if (!_starLostReacted) {
                return null;
            }
            _recoveryStoppedGuiding = false;
            EndStarLostEpisodeLocked();
        }
        LogStarLostRecoveryUserActed();
        return null;
    }

    /// <summary>One recovery attempt. Returns the delay before the next probe, or null when the episode
    /// is over (resumed, handed to the user, or given up).</summary>
    /// <remarks>#2067 — a stop of the mount ends the attempt, whichever step it is at. After a person's stop the episode is theirs:
    /// no further go-to, no guiding, no next probe. After any other stop the attempt failed, and the next probe asks again.</remarks>
    private async Task<TimeSpan?> RecoverAsync(PHD2Guider guider, ISequencerService sequencer, CancellationToken ct) {
        await using var stop = Recenter?.WatchForMountStop(null, ct) ?? new MountStopWatch(null, ct);
        TimeSpan? next;
        try {
            next = await RecoverUnlessStoppedAsync(guider, sequencer, stop).ConfigureAwait(false);
        } catch (Exception ex) when (!ct.IsCancellationRequested && stop.Stopped && ex is OperationCanceledException or MountStoppedException) {
            if (!stop.ByPerson) {
                return await OnAttemptFailedAsync(guider, "the mount was stopped").ConfigureAwait(false);
            }
            next = null;
        }
        if (!stop.StoppedByPerson) {
            return next;
        }
        await LeaveTheEpisodeToThePersonAsync(guider).ConfigureAwait(false);
        return null;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Stopping the guider is best-effort: the episode is over whatever it answers. Log-and-recover boundary.")]
    private async Task LeaveTheEpisodeToThePersonAsync(PHD2Guider guider) {
        bool stopGuiding;
        lock (_gate) {
            stopGuiding = _recoveryStoppedGuiding; // this attempt stopped the guider, so what runs now is its own start
            _recoveryStoppedGuiding = false;
            if (_starLostReacted) {
                EndStarLostEpisodeLocked();
            }
        }
        LogStarLostRecoveryUserActed();
        if (stopGuiding && guider.AppState?.State != PhdAppState.STOPPED) {
            try {
                await guider.StopGuiding(CancellationToken.None).ConfigureAwait(false);
            } catch (Exception ex) {
                LogStarLostProbeFailed(ex);
            }
        }
    }

    private async Task<TimeSpan?> RecoverUnlessStoppedAsync(PHD2Guider guider, ISequencerService sequencer, MountStopWatch stop) {
        var ct = stop.Token;
        var (by, runs) = await WhoHoldsTheRunsAsync(sequencer, ct).ConfigureAwait(false);
        if (by != RunsHeldBy.Recovery) {
            return StandAside(by);
        }
        EquipmentFaultEvent? fault;
        lock (_gate) {
            fault = _starLostFault;
        }
        var lostMinutes = fault is null ? 0 : Math.Max(1, (int)Math.Round((DateTimeOffset.UtcNow - fault.DetectedUtc).TotalMinutes));
        if (Recenter is null) {
            // Nothing to re-center with: say so and leave the guider as it is (no stop has happened,
            // so _recoveryStoppedGuiding is false and GiveUpAsync restarts nothing), so a star that
            // drifts back into the box still relocks and resumes the run once guiding settles.
            return await GiveUpAsync(guider, stop, "Run stays paused — Ara cannot re-center on this rig",
                $"The guide star has been lost for {lostMinutes} min and the guider has not found it again. "
                + "This daemon has no plate solver wired, so Ara cannot re-center the target itself. Check the sky and press Resume.").ConfigureAwait(false);
        }
        LogStarLostRecoveryStarted(lostMinutes);

        // 1. Stop the guider chasing a star that is gone; its own guiding_stopped must not end the
        // episode (consumed once by NoteStarLostMarker; a later stop by the user disarms as usual).
        // A guider that is only looping (a retry after a failed attempt) answers the stop with
        // LoopingExposuresStopped, never guiding_stopped: no marker to consume then.
        var wasGuiding = guider.AppState?.State is var s && (s == PhdAppState.LOSTLOCK || s == PhdAppState.GUIDING);
        lock (_gate) {
            _recoveryStoppedGuiding = true;
            _recoveryStopPending = wasGuiding;
        }
        var stopped = await guider.StopGuiding(ct).ConfigureAwait(false);
        ct.ThrowIfCancellationRequested();
        if (wasGuiding && !stopped) {
            // A guider that would not stop is still chasing: slewing under it would swallow a relock
            // mid-slew and issue guide to a guider that may already be guiding.
            return await OnAttemptFailedAsync(guider, "the guider did not stop").ConfigureAwait(false);
        }
        await WaitForOwnStopMarkerAsync(ct).ConfigureAwait(false);
        // The stop takes seconds and the user may have pressed Resume meanwhile: never slew under a
        // run that is imaging again, or under a sky that turned meanwhile.
        (by, runs) = await WhoHoldsTheRunsAsync(sequencer, ct).ConfigureAwait(false);
        if (by != RunsHeldBy.Recovery) {
            if (by != RunsHeldBy.NoPause) {
                await LoopQuietlyAsync(guider).ConfigureAwait(false); // the next look needs frames
            }
            return StandAside(by);
        }

        // 2. Re-center by plate solve: the solve doubles as the clear-sky test for the imaging scope.
        var result = await Recenter.RecenterActiveTargetAsync(sequencer, runs, StarLostRecenterTimeout, ct, stop.Since).ConfigureAwait(false);
        stop.ThrowIfStopped();
        switch (result.Outcome) {
            case TargetRecenterOutcome.Recentered:
                break;
            case TargetRecenterOutcome.Cancelled:
                throw new OperationCanceledException(ct);
            case TargetRecenterOutcome.TargetTooLow:
                return await GiveUpAsync(guider, stop, "Run stays paused — target is low",
                    $"The guide star has been lost for {lostMinutes} min. The target now sits at {result.AltitudeDeg:F0}°, below your "
                    + $"{result.LimitDeg:F0}° horizon limit, so Ara did not re-center on it. The plan's altitude conditions decide what's next, or press Resume.").ConfigureAwait(false);
            case TargetRecenterOutcome.NoCenteringService:
            case TargetRecenterOutcome.Unconfigured:
            case TargetRecenterOutcome.NotAttempted:
                return await GiveUpAsync(guider, stop, "Run stays paused — Ara cannot re-center on this rig",
                    $"The guide star has been lost for {lostMinutes} min and the guider has not found it again. "
                    + (result.Outcome == TargetRecenterOutcome.NotAttempted
                        ? "The paused run carries no coordinate target to re-center on. "
                        : "No plate solver is configured, so Ara cannot re-center the target itself. ")
                    + "Check the sky and press Resume.").ConfigureAwait(false);
            default:
                return await OnAttemptFailedAsync(guider, result.Outcome == TargetRecenterOutcome.Timeout ? "the re-center timed out" : "the plate solve failed").ConfigureAwait(false);
        }

        // 3. Guiding again on the guider's own star pick and its stored calibration.
        var guiding = RestartGuidingOverride is { } restart
            ? await restart(ct).ConfigureAwait(false)
            : (await TryStartGuidingAsync(forceCalibration: false, _noProgress, ct).ConfigureAwait(false)).Started;
        ct.ThrowIfCancellationRequested();
        stop.ThrowIfStopped();
        if (!guiding) {
            return await OnAttemptFailedAsync(guider, "guiding did not restart").ConfigureAwait(false);
        }

        // 4. Resume exactly the runs this episode parked — once, and only when guiding has settled
        // (the error inside the profile's settle distance for its settle time, as for a relock). A
        // guide step from the restarted guider leaves the resume to us (NoteGuideStepLocked checks
        // _recoveryStoppedGuiding). A guider that never settles fails the attempt: it is left
        // guiding and its relock resumes the run once it settles.
        if (!await WaitForGuidingSettledAsync(StarLostRecenterTimeout, ct).ConfigureAwait(false)) {
            return await OnAttemptFailedAsync(guider, "guiding did not settle").ConfigureAwait(false);
        }
        stop.ThrowIfStopped();
        lock (_gate) {
            if (!_starLostReacted) {
                return null; // released by another path meanwhile
            }
            _recoveryStoppedGuiding = false;
            EndStarLostEpisodeLocked();
        }
        LogStarLostRecovered(lostMinutes);
        return null;
    }

    // The guider's answer ("Stopped") and its event (guiding_stopped) come on two connections, so the event can land
    // later. An attempt that failed before it did (a re-center refused at once) forgot its own stop, read the late
    // event as the user's, and never tried again. An event that does not come at all holds nothing up for longer.
    private async Task WaitForOwnStopMarkerAsync(CancellationToken ct) {
        var waited = Stopwatch.StartNew();
        while (waited.Elapsed < StarLostStopMarkerWait) {
            lock (_gate) {
                if (!_recoveryStopPending) {
                    return;
                }
            }
            await Task.Delay(50, ct).ConfigureAwait(false);
        }
    }

    private async Task<bool> WaitForGuidingSettledAsync(TimeSpan timeout, CancellationToken ct) {
        var deadline = DateTime.UtcNow + timeout;
        while (true) {
            lock (_gate) {
                if (GuidingSettledLocked()) {
                    return true;
                }
            }
            if (DateTime.UtcNow >= deadline) {
                return false;
            }
            await Task.Delay(100, ct).ConfigureAwait(false);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Looping is best-effort: a guider that will not loop fails the next look, which asks again. Log-and-recover boundary.")]
    private async Task LoopQuietlyAsync(PHD2Guider guider) {
        try {
            await guider.LoopAsync(CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogStarLostProbeFailed(ex);
        }
    }

    /// <summary>A failed attempt: the run stays paused, the guider goes back to looping so the next
    /// probe has frames, one Warning per episode, and the next probe waits out the backoff.</summary>
    private async Task<TimeSpan?> OnAttemptFailedAsync(PHD2Guider guider, string why) {
        int failures;
        bool notify;
        lock (_gate) {
            if (!_starLostReacted) {
                return null;
            }
            failures = ++_recoveryFailures;
            notify = !_recoveryFailureNotified;
            _recoveryFailureNotified = true;
        }
        var backoff = StarLostRetryBackoff.Count == 0
            ? StarLostProbeInterval
            : StarLostRetryBackoff[Math.Min(failures, StarLostRetryBackoff.Count) - 1];
        LogStarLostRecoveryAttemptFailed(why, failures, (int)backoff.TotalMinutes);
        if (guider.AppState?.State == PhdAppState.GUIDING) {
            // The restart took but did not settle in time: PHD2 is guiding on the re-centered target.
            // Leave it. Its guide steps reach NoteGuideStepLocked once this attempt is over and resume
            // the run as a relock; a loop here would stop it, and its guiding_stopped would read as
            // the user's (review round 5).
            LogStarLostGuiderLeftGuiding();
        } else {
            await LoopQuietlyAsync(guider).ConfigureAwait(false);
        }
        if (notify) {
            await NotifyQuietlyAsync(NotificationSeverity.Warning, "Guide star still lost — re-center failed, Ara keeps trying",
                $"Stars are back on the guide frames but the recovery did not go through ({why}). The run stays paused; "
                + $"Ara tries again in {(int)backoff.TotalMinutes} min and keeps trying until the run resumes, you act, or the safety engine takes over.", NotificationConditions.Fault(DeviceType.Guider))
                .ConfigureAwait(false);
        }
        return backoff;
    }

    /// <summary>Nothing more this recovery can do for the episode: say so once and stop probing. The
    /// pause stays the guider's and the user's Resume works as always. When the attempt had already
    /// stopped the guider, guiding is restarted best-effort so a star that drifts back into the box
    /// can still relock and resume the run once guiding settles (a stopped guider never relocks).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The restart is best-effort: a guider that will not start leaves the run paused for the user, which is the give-up outcome anyway.")]
    private async Task<TimeSpan?> GiveUpAsync(PHD2Guider guider, MountStopWatch stop, string title, string message) {
        bool restart;
        lock (_gate) {
            _recoveryGaveUp = true;
            restart = _recoveryStoppedGuiding;
            _recoveryStoppedGuiding = false;
        }
        LogStarLostRecoveryGaveUp(title);
        await NotifyQuietlyAsync(NotificationSeverity.Warning, title, message, NotificationConditions.Fault(DeviceType.Guider)).ConfigureAwait(false);
        if (restart && !stop.Stopped) {
            // After the notice: a relock from the restarted guider resumes the run once guiding settles, with
            // its own "Guide star back" notice, and that must read as the later event.
            try {
                bool started;
                try {
                    started = RestartGuidingOverride is { } seam
                        ? await seam(stop.Token).ConfigureAwait(false)
                        : (await TryStartGuidingAsync(forceCalibration: false, _noProgress, stop.Token).ConfigureAwait(false)).Started;
                } catch (OperationCanceledException) when (stop.Stopped) {
                    started = false;
                }
                if (stop.StoppedByPerson) {
                    await guider.StopGuiding(CancellationToken.None).ConfigureAwait(false); // #2067 — the start may have got through
                } else if (!started) {
                    await guider.LoopAsync(CancellationToken.None).ConfigureAwait(false);
                }
            } catch (Exception ex) {
                LogStarLostProbeFailed(ex);
            }
        }
        return null;
    }

    [LoggerMessage(EventId = 4231, Level = Microsoft.Extensions.Logging.LogLevel.Debug, Message = "§42.2 star-lost probe: the guide frame is still starless — asking again next interval")]
    private partial void LogStarLostProbeStillCloudy();

    [LoggerMessage(EventId = 4232, Level = Microsoft.Extensions.Logging.LogLevel.Debug, Message = "§42.2 star-lost probe RPC failed; treated as a starless frame")]
    private partial void LogStarLostProbeFailed(Exception exception);

    [LoggerMessage(EventId = 4233, Level = Microsoft.Extensions.Logging.LogLevel.Debug, Message = "§42.2 star-lost recovery stands aside: the paused runs are held by {HeldBy}")]
    private partial void LogStarLostRecoveryStandsAside(RunsHeldBy heldBy);

    [LoggerMessage(EventId = 4234, Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§42.2 guide star lost for {LostMinutes} min and stars are back on the guide frame — stopping guiding, re-centering by plate solve, restarting guiding")]
    private partial void LogStarLostRecoveryStarted(int lostMinutes);

    [LoggerMessage(EventId = 4235, Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§42.2 star-lost recovery: the user acted on the paused run — episode handed over")]
    private partial void LogStarLostRecoveryUserActed();

    [LoggerMessage(EventId = 4236, Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§42.2 star-lost recovery done after {LostMinutes} min — the star-lost fault is recovered")]
    private partial void LogStarLostRecovered(int lostMinutes);

    [LoggerMessage(EventId = 4237, Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§42.2 star-lost recovery attempt failed ({Why}); attempt {Attempt}, next probe in {BackoffMin} min")]
    private partial void LogStarLostRecoveryAttemptFailed(string why, int attempt, int backoffMin);

    [LoggerMessage(EventId = 4238, Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "§42.2 star-lost recovery stopped: {Reason}")]
    private partial void LogStarLostRecoveryGaveUp(string reason);

    [LoggerMessage(EventId = 4249, Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "§42.2 star-lost recovery: the guider is guiding after the failed restart (settle timed out) — left guiding, its guide steps resume the run")]
    private partial void LogStarLostGuiderLeftGuiding();

    [LoggerMessage(EventId = 4239, Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "§42.2 star-lost recovery faulted; the run stays paused and a retry is scheduled")]
    private partial void LogStarLostRecoveryFailed(Exception exception);
}