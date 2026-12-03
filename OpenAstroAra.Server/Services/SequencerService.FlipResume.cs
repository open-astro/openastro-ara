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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1589 — Resume after a failed meridian flip. The flip's safe rest parks the mount (or stops its
/// tracking) and the run waits for the user; NINA has no such state (its flip never parks and it has no
/// Resume). A Resume that finds the mount still at rest never opens the gate: frames on a parked mount
/// are worthless and the run would end "Completed". It either brings the mount back first (the tap on
/// Resume is the user asking the run to go on) or keeps the run paused and says why.
/// <para>Ara unparks only its own park: the flip's safe rest, on the target the run paused on, with the
/// safety monitor not reading unsafe, the target above the horizon limit and outside the profile's pause
/// around the meridian. One try per tap. A try that fails parks the mount again and the run waits again.</para>
/// <para>The trigger holds the same line by itself (<see cref="MeridianFlipTrigger.FailedFlipRestLine"/>)
/// when this service has no mount to read, or the mount goes back to rest after the gate opened.</para>
/// </summary>
public sealed partial class SequencerService {

    private readonly Func<ITelescopeMediator?>? _telescopeResolver;
    private readonly Func<ISafetyMonitorMediator?>? _safetyMonitorResolver;

    /// <summary>The mount Resume reads after a failed flip, as the daemon wired it (tests).</summary>
    internal ITelescopeMediator? MountForResume => _telescopeResolver?.Invoke();

    /// <summary>The safety monitor Resume asks before it unparks, as the daemon wired it (tests).</summary>
    internal ISafetyMonitorMediator? SafetyMonitorForResume => _safetyMonitorResolver?.Invoke();

    /// <summary>The clock the pause-around-the-meridian check reads; a test's night sets its own.</summary>
    internal Func<DateTimeOffset> UtcNow { get; set; } = () => DateTimeOffset.UtcNow;

    internal const string FlipRecoveryDescription = "Resumed — unparking the mount and going back to the target";
    internal const string FlipHoldTitle = "Sequence still paused";
    internal const string FlipRecoveredTitle = "Mount brought back after the failed flip";
    internal const string SkyUnsafeLine = "Conditions are unsafe, so the mount stays parked. Press Resume when it is safe";

    /// <summary>
    /// True = this Resume is settled here: the run stays paused with a reason, or a background task is
    /// bringing the mount back and owns the gate. False = no failed flip is owed, the mount is fit for
    /// frames, or there is no mount to read: the usual Resume goes on.
    /// </summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs on the request path before the resume CAS: a resolver or mount-read fault degrades to the usual Resume, where the trigger still holds a mount at rest. Log-and-recover boundary.")]
    private bool TryResumeAfterFailedFlip(Guid id, RunState run, SequenceResumeRequestDto? request) {
        if (run.State != SequenceRunState.PausedAwaitingUser || run.Root is not ISequenceContainer root) {
            return false;
        }
        IMeridianFlipTrigger? flip;
        ITelescopeMediator? mount;
        TelescopeInfo info;
        try {
            flip = FindOwedFlip(root);
            mount = flip is null ? null : _telescopeResolver?.Invoke();
            if (flip is null || mount is null) {
                return false;
            }
            info = mount.GetInfo();
        } catch (Exception ex) {
            LogFlipResumeProbeFailed(ex, id);
            return false;
        }
        if (MeridianFlipTrigger.FailedFlipRestLine(info) is not { } atRest) {
            return false; // the user brought the mount back: the usual Resume, then the trigger is asked again
        }
        ISequenceContainer? target = null;
        Coordinates? coords = null;
        var refusal = info.Connected && info.AtPark ? WhyTheMountStaysParked(run, root, flip, atRest, out target, out coords) : atRest;
        if (refusal is not null || target is null || coords is null) {
            HoldFlipPause(id, run, refusal ?? atRest);
            return true;
        }
        if (!run.TryClaimResumeRefinement()) {
            return true; // a second tap: the first one's task owns the gate
        }
        if (!run.TryTransition(SequenceRunState.PausedAwaitingUser, SequenceRunState.Running)) {
            run.ReleaseResumeRefinementClaim();
            return false; // a Stop or Abort got in first
        }
        run.SetDescription(FlipRecoveryDescription);
        _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
        WriteCheckpointIfOwner(run, id);
        LogFlipRecoveryStarted(id);
        var refocus = request?.Refocus ?? false;
        _ = Task.Run(() => RecoverFromFlipRestAsync(id, run, mount, target, coords, refocus), CancellationToken.None);
        return true;
    }

    // The failed flip's trigger on the running branch: each target carries its own.
    private static IMeridianFlipTrigger? FindOwedFlip(ISequenceContainer container) {
        var own = (container as ITriggerable)?.GetTriggersSnapshot().OfType<IMeridianFlipTrigger>().FirstOrDefault(t => t.FlipOwed);
        if (own is not null) {
            return own;
        }
        foreach (var child in container.GetItemsSnapshot().OfType<ISequenceContainer>()) {
            if (child.Status == SequenceEntityStatus.RUNNING && FindOwedFlip(child) is { } found) {
                return found;
            }
        }
        return null;
    }

    /// <summary>Null = Resume may unpark the mount and go back to <paramref name="target"/>. Everything
    /// here is read before anything is sent to the mount.</summary>
    private string? WhyTheMountStaysParked(RunState run, ISequenceContainer root, IMeridianFlipTrigger flip, string stillParked,
            out ISequenceContainer? target, out Coordinates? coords) {
        target = null;
        coords = null;
        if (!flip.ParkedByFailedFlip) {
            return stillParked; // parked by the user or by the weather reaction: not Ara's park to undo
        }
        var paused = run.PausedTarget;
        if (paused is null || !ReferenceEquals(paused, FindActiveTarget(root)) || TargetCoordinates(paused) is not { } where) {
            return stillParked; // a plan with no target: Ara does not know where to go back to
        }
        if (SkyReadsUnsafe()) {
            return SkyUnsafeLine;
        }
        if (HorizonGuard.TargetBelowHorizon(_profileStore, where, _logger) is { } low) {
            return FormattableString.Invariant(
                $"The target is at {low.AltitudeDeg:F0}°, below your {low.LimitDeg:F0}° horizon limit, so the mount stays parked. Unpark it yourself to carry on, or stop the run");
        }
        if (MinutesLeftInMeridianPause(flip, where) is { } minutes) {
            return FormattableString.Invariant(
                $"The target is crossing the meridian, where your profile pauses the mount, so the mount stays parked. Press Resume in {minutes} min");
        }
        target = paused;
        coords = where;
        return null;
    }

    /// <summary>A connected safety monitor that reads unsafe. No monitor = nothing to ask, as for a go-to.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A resolver or monitor fault must not fault the Resume request; unknown reads as 'no monitor'. Log-and-recover boundary.")]
    private bool SkyReadsUnsafe() {
        try {
            return _safetyMonitorResolver?.Invoke()?.GetInfo() is { Connected: true, IsSafe: false };
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>The profile's pause around the meridian is where the camera can reach the mount: a go-to
    /// must not put the mount on the target inside it. Null = outside it (or the profile sets none, or
    /// the site is unknown); else the whole minutes until it ends.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile read fault degrades to 'unknown', as the horizon guard does. Log-and-recover boundary.")]
    private int? MinutesLeftInMeridianPause(IMeridianFlipTrigger flip, Coordinates coords) {
        try {
            if (flip.MeridianPause is not { } pause || _profileStore?.GetSiteSettings() is not { } site) {
                return null;
            }
            var lst = SiteAstrometry.LocalSiderealTimeDeg(UtcNow(), site.LongitudeDeg);
            var hourAngleDeg = ((lst - coords.RADegrees) % 360.0 + 540.0) % 360.0 - 180.0;
            var pastMeridian = TimeSpan.FromHours(hourAngleDeg / 15.0);
            if (pastMeridian <= -pause.Before || pastMeridian >= pause.After) {
                return null;
            }
            return Math.Max(1, (int)Math.Ceiling((pause.After - pastMeridian).TotalMinutes));
        } catch (Exception) {
            return null;
        }
    }

    /// <summary>The run stays paused awaiting the user. Nothing is sent to the mount and the gate stays
    /// shut; the Run tab and an alert say why, and the unattended clock (which the tap stopped) starts again.</summary>
    private void HoldFlipPause(Guid id, RunState run, string line) {
        LogFlipResumeHeld(id, line);
        run.SetDescription(line);
        _ = EmitAsync(WsEventCatalog.SequencePaused, id, run);
        _unattendedShutdown?.NotifyRunPausedAwaitingUser(id, run.RunId);
        _ = NotifyFlipResumeAsync(NotificationSeverity.Warning, FlipHoldTitle, line + ".");
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Mount-recovery boundary: an unpark or go-to can throw any driver, refusal or HTTP exception. Every one must end with the mount back at rest, the run paused again and an honest reason, never a faulted background task. Log-and-recover boundary.")]
    private async Task RecoverFromFlipRestAsync(Guid id, RunState run, ITelescopeMediator mount, ISequenceContainer target, Coordinates coords, bool refocus) {
        string? failure = null;
        var unparked = false;
        try {
            var runToken = run.Cts.Token;
            var progress = new Progress<ApplicationStatus>(_ => { });
            if (!await mount.UnparkTelescope(progress, runToken).ConfigureAwait(false)) {
                failure = "the mount did not unpark";
            } else {
                unparked = true;
                // The go-to turns tracking on itself (some mounts refuse the write at the park position)
                // and waits for arrival under the mount service's own bound, as the plan's go-to does.
                if (!await mount.SlewToCoordinatesAsync(coords, runToken).ConfigureAwait(false)) {
                    failure = "the mount did not reach the target";
                } else if (MeridianFlipTrigger.FailedFlipRestLine(mount.GetInfo()) is not null) {
                    failure = "the mount is not tracking on the target";
                } else if (SkyReadsUnsafe()) {
                    failure = "conditions turned unsafe";
                }
            }
        } catch (OperationCanceledException) when (run.Cts.IsCancellationRequested) {
            // Stop or Abort: the run ends through its own token. The gate is not opened.
            run.ReleaseResumeRefinementClaim();
            return;
        } catch (ObjectDisposedException) {
            run.ReleaseResumeRefinementClaim();
            return; // the run reached a terminal state and was disposed
        } catch (Exception ex) {
            failure = ex.Message.TrimEnd('.', ' ');
        }

        if (failure is not null) {
            LogFlipRecoveryFailed(id, failure);
            var rest = unparked ? await RestAgainAsync(mount).ConfigureAwait(false) : "The mount is still parked";
            var line = $"Resume could not bring the mount back to the target: {failure}. {rest}. Check the mount, then press Resume";
            // The state goes back before the claim is released: a second tap in between must find
            // either this task holding the gate or a paused run, never a free gate on a mount at rest.
            if (run.TryTransition(SequenceRunState.Running, SequenceRunState.PausedAwaitingUser)) {
                run.SetDescription(line);
                _ = EmitAsync(WsEventCatalog.SequencePaused, id, run);
                WriteCheckpointIfOwner(run, id);
                _unattendedShutdown?.NotifyRunPausedAwaitingUser(id, run.RunId);
                await NotifyFlipResumeAsync(NotificationSeverity.Critical, FlipHoldTitle, line + ".").ConfigureAwait(false);
            }
            run.ReleaseResumeRefinementClaim();
            return;
        }

        // Safe rest stopped the guider and nothing here starts it: say so instead of letting a guided run
        // go on unguided in silence.
        await NotifyFlipResumeAsync(NotificationSeverity.Warning, FlipRecoveredTitle,
            "Ara unparked the mount and went back to the target. The failed flip stopped the guider and Ara has not "
            + "started it again: if this run was guided, the frames that follow are unguided until you start guiding.").ConfigureAwait(false);
        run.PausedTarget = null;
        run.SetDescription(ResumedDescription);
        bool wantsCentering, wantsFocus;
        try {
            wantsCentering = _centeringResolver?.Invoke() is not null;
            wantsFocus = refocus && _autofocusResolver?.Invoke() is not null;
        } catch (Exception ex) {
            LogResumeRefinementProbeFailed(ex, id);
            wantsCentering = wantsFocus = false;
        }
        // The mount came from the park position, so the pointing is confirmed by plate solve whatever the
        // tap asked. This task keeps the claim through it: the refinement's own end releases the claim
        // and opens the gate, and the flip trigger is then asked again before the first frame.
        await ResumeRefinementAsync(id, run, target, wantsCentering, wantsFocus).ConfigureAwait(false);
    }

    /// <summary>After a recovery that failed past the unpark: park again, or stop the tracking when the
    /// park fails, so the next tap still finds the mount at rest and tries again. Says what was done.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs from the failure path: a park or tracking fault degrades to the next step and a truthful line. Log-and-recover boundary.")]
    private async Task<string> RestAgainAsync(ITelescopeMediator mount) {
        try {
            using var bound = new CancellationTokenSource(FlipRestParkTimeout);
            if (await mount.ParkTelescope(new Progress<ApplicationStatus>(_ => { }), bound.Token).ConfigureAwait(false)) {
                return "The mount was parked again";
            }
        } catch (Exception ex) {
            LogFlipRestAgainFailed(ex, "park");
        }
        try {
            if (mount.SetTrackingEnabled(false)) {
                return "The park failed, so tracking was stopped instead";
            }
        } catch (Exception ex) {
            LogFlipRestAgainFailed(ex, "tracking off");
        }
        return "The mount could not be parked or stopped";
    }

    /// <summary>Bound on the park after a failed recovery (the flip's own safe rest uses 90 s).</summary>
    internal TimeSpan FlipRestParkTimeout { get; set; } = TimeSpan.FromSeconds(90);

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never change what Resume does. Log-and-recover boundary.")]
    private async Task NotifyFlipResumeAsync(NotificationSeverity severity, string title, string message) {
        if (_notifications is null) return;
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: severity,
                Category: NotificationCategory.Sequence,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: null,
                RelatedEntityId: null), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogResumeNotifyFailed(ex);
        }
    }

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#1589 resume after a failed flip on run {SequenceId}: the trigger or the mount could not be read; the usual resume goes on")]
    private partial void LogFlipResumeProbeFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#1589 resume after a failed flip on run {SequenceId}: the run stays paused: {Reason}")]
    private partial void LogFlipResumeHeld(Guid sequenceId, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "#1589 resume after a failed flip on run {SequenceId}: unparking the mount and going back to the target")]
    private partial void LogFlipRecoveryStarted(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "#1589 resume after a failed flip on run {SequenceId}: the mount was not brought back ({Reason}); the run waits for the user again")]
    private partial void LogFlipRecoveryFailed(Guid sequenceId, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "#1589 resume after a failed flip: putting the mount back to rest failed at '{Step}'")]
    private partial void LogFlipRestAgainFailed(Exception ex, string step);
}
