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
using OpenAstroAra.Sequencer;
using OpenAstroAra.Sequencer.Connections;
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
/// are worthless and the run would end "Completed". On a plan with a target it brings the mount back to
/// the target first (the tap on Resume is the user asking the run to go on), also when the user has
/// unparked the mount by hand and it points somewhere else; otherwise it keeps the run paused and says why.
/// <para>Ara unparks only a park the failed flip made, and moves the mount only to the target the run
/// paused on, with the sky not unsafe (safety monitor and weather limits) and the target outside the
/// profile's pause around the meridian. One try per tap. A try that fails puts a mount the flip had
/// parked back to rest and the run waits again.</para>
/// <para>The trigger holds the same line by itself (<see cref="MeridianFlipTrigger.FailedFlipRestLine"/>)
/// when this service has no mount to read, or the mount goes back to rest after the gate opened.</para>
/// </summary>
public sealed partial class SequencerService {

    private readonly Func<ITelescopeMediator?>? _telescopeResolver;
    private readonly Func<ISafetyMonitorRole?>? _safetyMonitorResolver;
    private readonly Func<SafetyReactionService?>? _safetyReactionResolver;

    /// <summary>The mount Resume reads after a failed flip, as the daemon wired it (tests).</summary>
    internal ITelescopeMediator? MountForResume => _telescopeResolver?.Invoke();

    /// <summary>The safety monitor Resume asks before it moves the mount, as the daemon wired it (tests).</summary>
    internal ISafetyMonitorRole? SafetyMonitorForResume => _safetyMonitorResolver?.Invoke();

    /// <summary>The safety reaction (monitor and weather limits together) Resume asks before it moves the
    /// mount, as the daemon wired it (tests).</summary>
    internal SafetyReactionService? SafetyReactionForResume => _safetyReactionResolver?.Invoke();

    /// <summary>The clock the pause-around-the-meridian check reads; a test's night sets its own.</summary>
    internal Func<DateTimeOffset> UtcNow { get; set; } = () => DateTimeOffset.UtcNow;

    internal const string FlipRecoveryDescription = "Resumed — unparking the mount and going back to the target";
    internal const string FlipGoBackDescription = "Resumed — going back to the target";
    internal const string FlipUnparkForNextDescription = "Resumed — unparking the mount for the next target";
    internal const string FlipHoldTitle = "Sequence still paused";
    internal const string FlipRecoveredTitle = "Mount brought back after the failed flip";
    internal const string GuidingLostRecoveredTitle = "Mount brought back to the target";
    /// <summary>Added to the "Mount brought back" alert when Ara stopped a guider that was guiding before its
    /// go-to and the profile's "Guiding after flip" is "Do not resume guiding": nothing starts it again.</summary>
    internal const string GuidingStoppedNotRestartedSentence =
        "Ara stopped guiding to move the mount. \"Guiding after flip\" is set to \"Do not resume guiding\", so Ara does not start it again: the frames left are unguided until you start guiding yourself.";
    internal const string SkyUnsafeParkedLine = "Conditions are unsafe, so the mount stays parked. Press Resume when it is safe";
    internal const string SkyUnsafeNotMovedLine = "Conditions are unsafe, so Ara does not move the mount. Press Resume when it is safe";

    /// <summary>
    /// True = this Resume is settled here: the run stays paused with a reason, or a background task is
    /// bringing the mount back and owns the gate. False = no failed flip is owed, there is no mount to
    /// read, or the mount is in use and Ara has no target to take it back to: the usual Resume goes on.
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
            flip = OwedFlip(run, root);
            // A flip owed by the target in hand comes before one left by a target skipped earlier.
            if (run.SkippedFlip is { } skipped && (flip is null || ReferenceEquals(flip, skipped.Flip))) {
                return TryResumeAfterSkippedFlip(id, run, skipped, root);
            }
            mount = flip is null ? null : _telescopeResolver?.Invoke();
            if (flip is null || mount is null) {
                return false;
            }
            info = mount.GetInfo();
        } catch (Exception ex) {
            LogFlipResumeProbeFailed(ex, id);
            return false;
        }
        // GuidingLostAfterFlip is cleared only when the trigger's next ShouldTrigger finds the mount in use. Reading
        // it as "this pause is the guiding-loss pause" holds because after Resume the engine asks the triggers
        // again before any item (SequentialStrategy), so the flag is gone before any later pause. A trigger asked
        // ahead of the flip trigger that waits for the user inside itself would land here with the flag still set.
        if (flip.GuidingLostAfterFlip && !flip.FlipOwed) {
            return TryResumeAfterGuidingLoss(id, run, request, flip, mount, info, root);
        }
        var atRest = MeridianFlipTrigger.FailedFlipRestLine(info);
        var parked = info.Connected && info.AtPark;
        // A park made since the run paused (the user's, the weather reaction's, the shutdown's) is not the flip's own,
        // even when the flip had parked the mount first.
        var parkedByTheFlip = flip.ParkedByFailedFlip && !MountParkedSincePause(run, mount);
        if (atRest is not null && !(parked && parkedByTheFlip)) {
            // Not connected or not tracking, or parked by the user, the weather reaction or the shutdown: not Ara's to undo.
            HoldFlipPause(id, run, atRest);
            return true;
        }
        var target = TargetToGoBackTo(run.PausedTarget, root, flip);
        var coords = target is null ? null : OpenAstroAra.Sequencer.Utility.ItemUtility.BlockTargetCoordinates(target);
        if (target is null || coords is null) {
            if (atRest is null) {
                return false; // in use on a plan with no target: the mount is the user's to point
            }
            HoldFlipPause(id, run, atRest); // a plan with no target: Ara does not know where to go back to
            return true;
        }
        // Everything below is read before anything is sent to the mount.
        if (SkyReadsUnsafe()) {
            HoldFlipPause(id, run, parked ? SkyUnsafeParkedLine : SkyUnsafeNotMovedLine);
            return true;
        }
        if (MoveAdmission.TargetTooLow(MoveAsker.MeridianFlip, _profileStore, coords, _logger) is { } low) {
            if (!parked) {
                return false; // the usual Resume says the target is low; the plan's conditions decide
            }
            HoldFlipPause(id, run, FormattableString.Invariant(
                $"The target is at {low.AltitudeDeg:F0}°, below your {low.LimitDeg:F0}° horizon limit, so the mount stays parked. Unpark it yourself to carry on, or stop the run"));
            return true;
        }
        if (MinutesLeftInMeridianPause(flip, coords) is { } minutes) {
            var stays = parked ? "the mount stays parked" : "Ara does not move the mount";
            HoldFlipPause(id, run, FormattableString.Invariant(
                $"The target is crossing the meridian, where your profile pauses the mount, so {stays}. Press Resume in {minutes} min"));
            return true;
        }
        if (GuiderIsStarting(id)) {
            HoldFlipPause(id, run, GuiderStartingLine);
            return true;
        }
        if (!run.TryClaimResumeRefinement()) {
            return true; // a second tap: the first one's task owns the gate
        }
        if (!TakeOnForUser(run, SequenceRunState.PausedAwaitingUser)) {
            run.ReleaseResumeRefinementClaim();
            return false; // a Stop or Abort got in first
        }
        run.SetDescription(parked ? FlipRecoveryDescription : FlipGoBackDescription);
        _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
        WriteCheckpointIfOwner(run, id);
        LogFlipRecoveryStarted(id, parked);
        var recovery = new FlipRecovery(mount, target, coords, Unpark: parked, RestIfItFails: parkedByTheFlip, Refocus: request?.Refocus ?? false, flip);
        RearmTrackingWatchForResume(id);
        _ = Task.Run(() => RecoverFromFlipRestAsync(id, run, recovery), CancellationToken.None);
        return true;
    }

    /// <summary>A failed flip (or one whose guiding did not come back) whose target the user skipped while the run
    /// waited. <c>Parked</c>: that flip's own safe rest had parked the mount.</summary>
    private sealed record SkippedFlip(IMeridianFlipTrigger Flip, bool Parked);

    /// <summary>
    /// Resume after "Skip this target" ended the target of a failed flip. Its trigger went with it, so nothing in
    /// the plan holds a mount still at rest: every go-to after it would fail on "Telescope is parked" and the run
    /// would end "Completed". A park the flip itself made is undone for the next target (unpark and tracking on;
    /// that target's own go-to moves the mount); any other rest keeps the run paused and says why. Never back to
    /// the skipped target, and the mount stays parked when nothing left in the plan needs it.
    /// </summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs on the request path before the resume CAS: a resolver or mount-read fault degrades to the usual Resume. Log-and-recover boundary.")]
    private bool TryResumeAfterSkippedFlip(Guid id, RunState run, SkippedFlip skipped, ISequenceContainer root) {
        ITelescopeMediator? mount;
        TelescopeInfo info;
        try {
            mount = _telescopeResolver?.Invoke();
            if (mount is null) {
                return false;
            }
            info = mount.GetInfo();
        } catch (Exception ex) {
            LogFlipResumeProbeFailed(ex, id);
            return false;
        }
        var atRest = skipped.Flip is { GuidingLostAfterFlip: true, FlipOwed: false }
            ? MeridianFlipTrigger.GuidingLostRestLine(info)
            : MeridianFlipTrigger.FailedFlipRestLine(info);
        if (atRest is null || !MountStillNeeded(root)) {
            run.SkippedFlip = null;
            return false;
        }
        if (!info.Connected || !info.AtPark || !skipped.Parked || MountParkedSincePause(run, mount)) {
            HoldFlipPause(id, run, atRest); // not the flip's own park: not Ara's to undo
            return true;
        }
        if (SkyReadsUnsafe()) {
            HoldFlipPause(id, run, SkyUnsafeParkedLine);
            return true;
        }
        if (!run.TryClaimResumeRefinement()) {
            return true; // a second tap: the first one's task owns the gate
        }
        if (!TakeOnForUser(run, SequenceRunState.PausedAwaitingUser)) {
            run.ReleaseResumeRefinementClaim();
            return false; // a Stop or Abort got in first
        }
        run.SetDescription(FlipUnparkForNextDescription);
        _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
        WriteCheckpointIfOwner(run, id);
        LogSkippedFlipUnpark(id);
        var recovery = new FlipRecovery(mount, Target: null, Coords: null, Unpark: true, RestIfItFails: true, Refocus: false, skipped.Flip);
        RearmTrackingWatchForResume(id);
        _ = Task.Run(() => RecoverFromFlipRestAsync(id, run, recovery), CancellationToken.None);
        return true;
    }

    /// <summary>Whether an entry that has not ended still goes to a target or takes a light. The end of the night
    /// (flats, darks, warm-up, park) does not: a mount unparked for it would track on with nobody watching.</summary>
    private static bool MountStillNeeded(ISequenceContainer container) =>
        container.GetItemsSnapshot()
            .Where(item => item.Status is SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING)
            .Any(item => item is ISequenceContainer child
                ? child is IDeepSkyObjectContainer || MountStillNeeded(child)
                : item is OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec
                    or OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToAltAz
                    or OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate
                    || (item is IExposureItem exposure && OpenAstroAra.Sequencer.Utility.UnguidedExposureWriter.IsLight(exposure)));

    /// <summary>2026-12-03 — this Resume settles the pause after a flip that worked but whose guiding did not
    /// come back (TryResumeAfterGuidingLoss's case). False when the run is not held for the user, has no flip
    /// trigger owing it, or a failed flip is owed instead.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs on the request path before the resume CAS: a probe fault degrades to the usual Resume. Log-and-recover boundary.")]
    private bool GuidingLossResumeOwed(Guid id, RunState run) {
        if (run.State != SequenceRunState.PausedAwaitingUser || run.Root is not ISequenceContainer root) {
            return false;
        }
        try {
            return OwedFlip(run, root) is { GuidingLostAfterFlip: true, FlipOwed: false };
        } catch (Exception ex) {
            LogFlipResumeProbeFailed(ex, id);
            return false;
        }
    }

    /// <summary>
    /// #1589 — Resume after a flip that worked but whose guiding did not come back. The mount was left
    /// tracking on the new side, so the usual Resume goes on, unless the mount was put to rest while the run
    /// waited (the unattended shutdown parks it after 30 minutes, or the user or the weather reaction did):
    /// none of those parks is Ara's to undo, so the run stays paused and says why. After the user unparked it
    /// (the mount is in use but no longer points at the target the run paused on), Resume takes the mount back
    /// to that target before any frame, as after a failed flip: an unparked mount points where the park left
    /// it. The pointing is read, not a park count: a park made at the mount itself (its hand controller or
    /// driver) reaches no count.
    /// </summary>
    private bool TryResumeAfterGuidingLoss(Guid id, RunState run, SequenceResumeRequestDto? request, IMeridianFlipTrigger flip,
            ITelescopeMediator mount, TelescopeInfo info, ISequenceContainer root) {
        if (MeridianFlipTrigger.GuidingLostRestLine(info) is { } atRest) {
            HoldFlipPause(id, run, atRest);
            return true;
        }
        var target = TargetToGoBackTo(run.PausedTarget, root, flip);
        var coords = target is null ? null : OpenAstroAra.Sequencer.Utility.ItemUtility.BlockTargetCoordinates(target);
        if (target is null || coords is null) {
            return false; // a plan with no target: the mount is the user's to point, as after a failed flip
        }
        if (!PointsAway(info, coords)) {
            return false; // the mount kept tracking on the target: the usual Resume
        }
        if (SkyReadsUnsafe()) {
            HoldFlipPause(id, run, SkyUnsafeNotMovedLine);
            return true;
        }
        if (MoveAdmission.TargetTooLow(MoveAsker.MeridianFlip, _profileStore, coords, _logger) is not null) {
            return false; // the usual Resume says the target is low; the plan's conditions decide
        }
        if (MinutesLeftInMeridianPause(flip, coords) is { } minutes) {
            HoldFlipPause(id, run, FormattableString.Invariant(
                $"The target is crossing the meridian, where your profile pauses the mount, so Ara does not move the mount. Press Resume in {minutes} min"));
            return true;
        }
        if (GuiderIsStarting(id)) {
            HoldFlipPause(id, run, GuiderStartingLine);
            return true;
        }
        if (!run.TryClaimResumeRefinement()) {
            return true; // a second tap: the first one's task owns the gate
        }
        if (!TakeOnForUser(run, SequenceRunState.PausedAwaitingUser)) {
            run.ReleaseResumeRefinementClaim();
            return false; // a Stop or Abort got in first
        }
        run.SetDescription(FlipGoBackDescription);
        _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
        WriteCheckpointIfOwner(run, id);
        LogFlipRecoveryStarted(id, false);
        var recovery = new FlipRecovery(mount, target, coords, Unpark: false, RestIfItFails: false, Refocus: request?.Refocus ?? false, flip,
            AfterGuidingLoss: true);
        RearmTrackingWatchForResume(id);
        _ = Task.Run(() => RecoverFromFlipRestAsync(id, run, recovery), CancellationToken.None);
        return true;
    }

    /// <summary>2026-12-03 — the run goes on through the go-to back to the target: as on every Resume that
    /// goes on, a tracking loss the watch already reported may be reported again, so a mount that does not
    /// track after the go-to holds the run again. The go-to's own unpark and slew are mount commands the watch
    /// is told of (their grace window), and a failed try's park or tracking off is expected off: neither reads
    /// as a tracking loss.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs after the resume CAS, before the recovery task that owns the gate starts: a resolver fault must not leave the run Running with a shut gate. Log-and-recover boundary.")]
    private void RearmTrackingWatchForResume(Guid id) {
        try {
            _telescopeServiceResolver?.Invoke()?.RearmTrackingWatch();
        } catch (Exception ex) {
            LogFlipResumeRearmFailed(ex, id);
        }
    }

    /// <summary>One try to bring the mount back. <c>RestIfItFails</c>: the failed flip's safe rest had
    /// parked the mount, so a try that fails parks it again. No <c>Target</c>: the user skipped it, so the mount
    /// is only unparked and set tracking, and the next target's own go-to moves it.</summary>
    private sealed record FlipRecovery(ITelescopeMediator Mount, ISequenceContainer? Target, Coordinates? Coords, bool Unpark, bool RestIfItFails, bool Refocus, IMeridianFlipTrigger Flip,
        bool AfterGuidingLoss = false);

    /// <summary>The mount points more than a degree from the target, or its pointing cannot be read. A park
    /// position is far from any target; a degree is well clear of a re-centre's error and of a J2000 / JNow
    /// mix-up (about a third of a degree in 2026). The target is J2000; the mount reports its own frame.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A pointing that cannot be compared reads as 'away': the go-to back to the run's own target is what the tap on Resume asked for. Log-and-recover boundary.")]
    private bool PointsAway(TelescopeInfo info, Coordinates coords) {
        try {
            return info.Coordinates is not { } at || (at - OfDate(coords)).Distance.Degree > 1;
        } catch (Exception) {
            return true;
        }
    }

    // The failed flip's trigger on the running branch (or the one whose guiding did not come back): each
    // target carries its own.
    private static IMeridianFlipTrigger? FindOwedFlip(ISequenceContainer container) {
        var own = (container as ITriggerable)?.GetTriggersSnapshot().OfType<IMeridianFlipTrigger>()
            .FirstOrDefault(t => t.FlipOwed || t.GuidingLostAfterFlip);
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

    /// <summary>The target Resume may take the mount back to: the one the run paused on, while the plan
    /// is still running it, and the one the owed flip was for (the trigger sits in it, or it sits under the
    /// trigger's container). Null when the pause had no target, the plan has moved on to another, or the
    /// flip belongs to a part of the plan with no target (the finder's fallback is a target that already ran).</summary>
    internal static ISequenceContainer? TargetToGoBackTo(ISequenceContainer? paused, ISequenceContainer root, ISequenceEntity flip) =>
        paused is not null && ReferenceEquals(paused, FindActiveTarget(root))
            && paused.Status == SequenceEntityStatus.RUNNING
            && (Encloses(paused, flip) || Encloses(flip.Parent, paused))
            ? paused : null;

    private static bool Encloses(ISequenceContainer? outer, ISequenceEntity inner) {
        for (var parent = inner.Parent; outer is not null && parent is not null; parent = parent.Parent) {
            if (ReferenceEquals(parent, outer)) {
                return true;
            }
        }
        return false;
    }

    /// <summary>The mount's stop count (Stop Mount, Emergency Stop, a park, a Find Home) now, noted when a run pauses; null
    /// when the mount service gives none.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs on the engine thread at the pause: a resolver fault leaves the count unknown, which Resume reads as 'nothing since'. Log-and-recover boundary.")]
    private long? MountStopsNow() {
        try {
            return MountStops()?.AbortEpoch;
        } catch (Exception) {
            return null;
        }
    }

    /// <summary>The mount as the one that counts its stops; null when there is none.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A resolver fault leaves the count unknown, which every caller reads as 'nothing since'. Log-and-recover boundary.")]
    private IMountMotionControl? MountStops() {
        try {
            return _telescopeResolver?.Invoke() as IMountMotionControl;
        } catch (Exception) {
            return null;
        }
    }

    /// <summary>The stops that take the mount from the failed flip's rest (an allow-list, so a new reason is decided here,
    /// not counted by default): a park, a Find Home, an Emergency Stop, the safety and fault reactions' parks and stops, and
    /// the flip watchdog's abort. A Stop Mount, Polar Align's own stop and a direction-pad stop end a move; they park nothing.</summary>
    private static readonly HashSet<string> StopsThatParkTheMount = new(StringComparer.Ordinal) {
        MountStopReasons.Park, MountStopReasons.FindHome, MountStopReasons.EmergencyStop, MountStopReasons.SafetyPark,
        MountStopReasons.FaultPark, MountStopReasons.FaultReaction, MountStopReasons.PoseUnverified, MountStopReasons.Watchdog,
    };

    /// <summary>A park, a Find Home, an Emergency Stop or a safety or fault reaction counted since the run paused (a Stop
    /// Mount alone is not a park). The stops since that the mount service no longer keeps read as a park: Resume then
    /// holds rather than undo a park it cannot see.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A mount-service fault reads as 'nothing since', the behaviour before the count was kept. Log-and-recover boundary.")]
    private static bool MountParkedSincePause(RunState run, ITelescopeMediator mount) {
        try {
            if (run.MountStopsAtPause is not long since || mount is not IMountMotionControl stops || stops.AbortEpoch == since) {
                return false;
            }
            return stops.AbortReasonsSince(since) is not { } reasons || reasons.Any(StopsThatParkTheMount.Contains);
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>Ara's own unsafe verdict: a connected safety monitor that reads unsafe now, or the safety
    /// reaction holding the rig (its monitor and weather-limit verdict, latched until a safe reading).
    /// Neither wired = nothing to ask, as for a go-to. A profile whose safety policy is "take no action"
    /// has said that unsafe readings do not stop its imaging: they do not stop this Resume either.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A resolver, profile or monitor fault must not fault the Resume request; unknown reads as 'no monitor'. Log-and-recover boundary.")]
    private bool SkyReadsUnsafe() {
        try {
            if (SafetyReactionService.ParseAction(_profileStore?.GetSafetyPolicies()?.OnUnsafe) == SafetyReactionService.UnsafeAction.Ignore) {
                return false;
            }
            if (_safetyReactionResolver?.Invoke()?.IsHoldingRig == true) {
                return true;
            }
        } catch (Exception) {
            // fall through to the monitor
        }
        try {
            return _safetyMonitorResolver?.Invoke()?.GetReading() == SafetyReading.Unsafe;
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>The profile's pause around the meridian is where the camera can reach the mount: a go-to
    /// must not put the mount on the target inside it, nor so shortly before it that the mount tracks into
    /// it while Ara brings it back (the re-centre's bound, <see cref="ResumeRecenterTimeout"/>, before the
    /// flip trigger is asked). Null = outside it (or the profile sets none, or the site is unknown); else the
    /// whole minutes until it ends. The plan's target is J2000; the hour angle is taken from its place in
    /// today's sky, as the mount service's go-to does.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile read fault degrades to 'unknown', as the horizon guard does. Log-and-recover boundary.")]
    private int? MinutesLeftInMeridianPause(IMeridianFlipTrigger flip, Coordinates coords) {
        try {
            if (flip.MeridianPause is not { } pause || _profileStore?.GetSiteSettings() is not { } site) {
                return null;
            }
            var lst = SiteAstrometry.LocalSiderealTimeDeg(UtcNow(), site.LongitudeDeg);
            var hourAngleDeg = ((lst - OfDate(coords).RADegrees) % 360.0 + 540.0) % 360.0 - 180.0;
            var pastMeridian = TimeSpan.FromHours(hourAngleDeg / 15.0);
            if (pastMeridian <= -(pause.Before + ResumeRecenterTimeout) || pastMeridian >= pause.After) {
                return null;
            }
            return Math.Max(1, (int)Math.Ceiling((pause.After - pastMeridian).TotalMinutes));
        } catch (Exception) {
            return null;
        }
    }

    // The same fallback as the mount service's go-to: without the astrometry natives the target is used
    // as it is (about a minute and a half of right ascension off in 2026).
    private Coordinates OfDate(Coordinates coords) {
        try {
            return coords.Transform(Epoch.JNOW);
        } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException
                or BadImageFormatException or TypeInitializationException) {
            LogFlipResumeNoPrecession(ex);
            return coords;
        }
    }

    /// <summary>The run stays paused awaiting the user. Nothing is sent to the mount and the gate stays
    /// shut; the Run tab and an alert say why. The tap started the unattended clock again (#2409); one that Stop Mount had
    /// ended starts here. After a finished shutdown the held Resume of the same wait starts nothing.</summary>
    private void HoldFlipPause(Guid id, RunState run, string line) {
        LogFlipResumeHeld(id, line);
        run.SetDescription(line);
        run.HoldForUserAfterTheFlip();
        StartShutdownClock(id, run);
        _ = EmitAsync(WsEventCatalog.SequencePaused, id, run);
        _ = NotifyFlipResumeAsync(NotificationSeverity.Warning, FlipHoldTitle, line + ".");
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Mount-recovery boundary: an unpark or go-to can throw any driver, refusal or HTTP exception. Every one must end with the run paused again and an honest reason, never a faulted background task. Log-and-recover boundary.")]
    private async Task RecoverFromFlipRestAsync(Guid id, RunState run, FlipRecovery recovery) {
        var mount = recovery.Mount;
        string? failure = null;
        // A Stop Mount (or Emergency Stop, or a park by the safety reaction) while Ara moves the mount ends the
        // move at once: the mount service would otherwise wait for an arrival that never comes, then fail and
        // let this task park the mount minutes after the user stopped it.
        var stops = mount as IMountMotionControl;
        long? stopsAtStart = null;
        var cancelled = false;
        var guidingStopped = false;
        CancellationToken runToken;
        try {
            runToken = run.Cts.Token;
        } catch (ObjectDisposedException) {
            run.ReleaseResumeRefinementClaim();
            return; // the run reached a terminal state and was disposed
        }
        // A stop at any moment since the tap ends it, also one between the tap and here.
        void ThrowIfStopped(CancellationTokenSource move) {
            if (stopsAtStart is long since && stops!.AbortEpoch != since) {
                move.Cancel();
            }
            move.Token.ThrowIfCancellationRequested();
        }
        using (var move = CancellationTokenSource.CreateLinkedTokenSource(runToken))
        using (var watchEnd = new CancellationTokenSource()) {
            Task? watch = null;
            if (stops is not null) {
                stopsAtStart = run.MountStopsAtResume ?? stops.AbortEpoch;
                watch = WatchForMountStopAsync(stops, stopsAtStart.Value, move.Cancel, watchEnd.Token);
            }
            using var held = stopsAtStart is long from ? stops!.HoldGoTosAfterStopSince(from) : null;
            try {
                var progress = new Progress<ApplicationStatus>(_ => { });
                ThrowIfStopped(move);
                // A guider that is guiding (the user started it while the run waited, or a flip that failed
                // with flip safety off put it back) is stopped before the mount moves, as before every go-to.
                // The flip trigger then owes the run its guiding and brings it back once the gate opens. The
                // move's token, so a Stop Mount during a guider that will not stop ends the wait as it ends the go-to.
                guidingStopped = await recovery.Flip.StopGuidingBeforeMountMove(move.Token).ConfigureAwait(false);
                ThrowIfStopped(move);
                if (recovery.Unpark && !await mount.UnparkTelescope(progress, move.Token).ConfigureAwait(false)) {
                    failure = "the mount did not unpark";
                } else if (recovery.Coords is null) {
                    ThrowIfStopped(move);
                    // Some mounts refuse the write at the park position: the next go-to turns tracking on itself.
                    mount.SetTrackingEnabled(true);
                    if (mount.GetInfo() is not { Connected: true, AtPark: false }) {
                        failure = "the mount did not unpark";
                    } else if (SkyReadsUnsafe()) {
                        failure = "conditions turned unsafe";
                    }
                } else if (!await mount.SlewToCoordinatesAsync(recovery.Coords, MoveAsker.MeridianFlip, move.Token).ConfigureAwait(false)) {
                    // The go-to turns tracking on itself (some mounts refuse the write at the park position)
                    // and waits for arrival under the mount service's own bound, as the plan's go-to does.
                    failure = "the mount did not reach the target";
                } else if (MeridianFlipTrigger.FailedFlipRestLine(mount.GetInfo()) is not null) {
                    failure = "the mount is not tracking on the target";
                } else if (SkyReadsUnsafe()) {
                    failure = "conditions turned unsafe";
                }
            } catch (OperationCanceledException) when (run.Cts.IsCancellationRequested) {
                cancelled = true; // Stop or Abort: the run ends through its own token. The gate is not opened.
            } catch (ObjectDisposedException) {
                cancelled = true; // the run reached a terminal state and was disposed
            } catch (OperationCanceledException) when (move.IsCancellationRequested) {
                failure = MountStoppedFailure;
            } catch (Exception ex) {
                LogFlipRecoveryFault(ex, id);
                failure = PlainFailure(ex);
            } finally {
                await watchEnd.CancelAsync().ConfigureAwait(false);
                if (watch is not null) {
                    await watch.ConfigureAwait(false);
                }
            }
        }
        if (cancelled) {
            run.ReleaseResumeRefinementClaim();
            return;
        }
        if (failure is not null && stopsAtStart is long since && stops!.AbortEpoch != since) {
            failure = MountStoppedFailure; // also a go-to that answered no after the stop
        }

        if (failure is not null) {
            LogFlipRecoveryFailed(id, failure);
            // A stopped mount is left as the stop left it. An unpark that answered no, or threw, can still have
            // taken the mount off its park position: the mount is read, not assumed.
            var rest = failure == MountStoppedFailure ? "Ara left it where it is"
                : !recovery.RestIfItFails ? "The mount was left where it is"
                : StillParked(mount) ? "The mount is still parked"
                : await RestAgainAsync(mount).ConfigureAwait(false);
            if (failure != MountStoppedFailure && recovery.RestIfItFails) {
                run.MountStopsAtPause = MountStopsNow(); // the park just sent is the flip's own rest again
            }
            var aim = recovery.Target is null ? "get the mount ready for the next target" : "bring the mount back to the target";
            var line = $"Resume could not {aim}: {failure}. {rest}. Check the mount, then press Resume";
            // #2067 — a person stopped the mount, and is there: no clock, whose end would park it.
            var person = MountStopWatch.PersonStoppedSince(stops, stopsAtStart);
            run.HeldByMountStop |= person;
            if (run.PauseAgainAfterRecovery(line, needsUser: !person)) {
                AnnouncePause(id, run, needsUser: !person);
                await NotifyFlipResumeAsync(NotificationSeverity.Critical, FlipHoldTitle, line + ".").ConfigureAwait(false);
            }
            return;
        }

        // The guider is stopped (the failed flip's safe rest, guiding that did not come back after the flip, or
        // the stop before this go-to). Nothing here starts it: once the gate opens the flip trigger brings
        // guiding back before the first frame, on a run that was guided, and says so itself if it cannot.
        run.SkippedFlip = null;
        var broughtBack = recovery.Target is null ? "Ara unparked the mount for the next target" : recovery.Unpark ? "Ara unparked the mount and went back to the target" : "Ara went back to the target";
        // With "Do not resume guiding" the guider Ara stopped for this move (the user had started it) stays
        // stopped: the trigger reads the same setting and starts nothing, so the alert says it.
        var guiding = guidingStopped && GuidingAfterFlipIsSkip() ? " " + GuidingStoppedNotRestartedSentence : string.Empty;
        if (recovery.AfterGuidingLoss) {
            await NotifyFlipResumeAsync(NotificationSeverity.Warning, GuidingLostRecoveredTitle, broughtBack + " after the mount was parked." + guiding).ConfigureAwait(false);
        } else {
            await NotifyFlipResumeAsync(NotificationSeverity.Warning, FlipRecoveredTitle, broughtBack + "." + guiding).ConfigureAwait(false);
        }
        run.PausedTarget = null;
        run.SetDescription(ResumedDescription);
        if (recovery.Target is null) {
            EndResumeRefinement(id, run, null);
            return;
        }
        if (FlipDueNow(recovery.Flip)) {
            // The go-to left the mount on the side the flip must leave: the flip comes first, as NINA asks its
            // trigger before a Center step, so the mount does not track on past the flip time through a plate
            // solve. The flip goes to the target itself.
            LogFlipRecoveryFlipFirst(id);
            AskFlipFirst(run, recovery.Flip); // #2406 — its block may not have started
            EndResumeRefinement(id, run, recovery.Target);
            return;
        }
        bool wantsCentering, wantsFocus;
        try {
            wantsCentering = _centeringResolver?.Invoke() is not null;
            wantsFocus = recovery.Refocus && _autofocusResolver?.Invoke() is not null;
        } catch (Exception ex) {
            LogResumeRefinementProbeFailed(ex, id);
            wantsCentering = wantsFocus = false;
        }
        // The mount came from somewhere else, so the pointing is confirmed by plate solve whatever the
        // tap asked. This task keeps the claim through it: the refinement's own end releases the claim
        // and opens the gate, and the flip trigger is then asked again before the first frame.
        await ResumeRefinementAsync(id, run, recovery.Target, wantsCentering, wantsFocus).ConfigureAwait(false);
    }

    internal const string MountStoppedFailure = "the mount was stopped";

    /// <summary>The profile's "Guiding after flip" is "Do not resume guiding" (the setting the flip trigger's
    /// guiding step reads).</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile read fault reads as 'not skip': the alert then says nothing more, and the trigger's own read decides. Log-and-recover boundary.")]
    private bool GuidingAfterFlipIsSkip() {
        try {
            return MeridianFlipPolicy.GuiderPlan(_profileStore?.GetSafetyPolicies()).Mode == MeridianFlipPolicy.GuiderSkip;
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>How often the recovery reads the mount's stop count while it moves the mount (tests shorten it).</summary>
    internal TimeSpan MountStopPollInterval { get; set; } = TimeSpan.FromMilliseconds(250);

    private async Task WatchForMountStopAsync(IMountMotionControl stops, long since, Action stopTheMove, CancellationToken end) {
        try {
            while (!end.IsCancellationRequested) {
                await Task.Delay(MountStopPollInterval, end).ConfigureAwait(false);
                if (stops.AbortEpoch != since) {
                    stopTheMove();
                    return;
                }
            }
        } catch (OperationCanceledException) {
            // the move ended first
        }
    }

    /// <summary>The user reads the reason: a refusal in words stays; the mount service's own wording for a
    /// move that never ended, or a driver error, becomes a plain sentence (the log keeps the full text).</summary>
    internal static string PlainFailure(Exception ex) {
        var message = ex.Message.TrimEnd('.', ' ');
        if (ex is TimeoutException || message.Contains("did not reach its terminal state", StringComparison.Ordinal)
                || message.Contains("did not complete within", StringComparison.Ordinal)) {
            return "the mount did not finish the move in time";
        }
        if (message.StartsWith("telescope.", StringComparison.Ordinal) || message.StartsWith("mount op ", StringComparison.Ordinal)) {
            return "the mount reported an error";
        }
        return message;
    }

    /// <summary>The owed flip's own answer, asked as soon as the mount is back on the target. Runs on the recovery's
    /// thread-pool thread, not the engine thread, and the trigger's <c>ShouldTrigger</c> may change the
    /// trigger's state: that is safe only because the engine is held at the pause gate for the whole recovery (the run is
    /// still gated until the recovery opens the gate), so nothing else asks the trigger meanwhile. Keep it that way.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A trigger or mount-read fault degrades to the plate solve first, the order before this check. Log-and-recover boundary.")]
    private static bool FlipDueNow(IMeridianFlipTrigger flip) {
        try {
            return flip.FlipDueNow();
        } catch (Exception) {
            return false;
        }
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs from the failure path: a mount that cannot be read is treated as not parked, so the park is tried. Log-and-recover boundary.")]
    private static bool StillParked(ITelescopeMediator mount) {
        try {
            return mount.GetInfo() is { Connected: true, AtPark: true };
        } catch (Exception) {
            return false;
        }
    }

    /// <summary>After a recovery that failed with the mount off its park position: park again, or stop the
    /// tracking when the park fails, so the mount is at rest while the run waits. Says what was done.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Runs from the failure path: a park or tracking fault degrades to the next step and a truthful line. Log-and-recover boundary.")]
    private async Task<string> RestAgainAsync(ITelescopeMediator mount) {
        try {
            using var bound = new CancellationTokenSource(FlipRestParkTimeout);
            if (await mount.ParkTelescope(new Progress<ApplicationStatus>(_ => { }), MoveAsker.MeridianFlip, bound.Token).ConfigureAwait(false)) {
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

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#1589 resume after a failed flip on run {SequenceId}: the mount's tracking watch could not be re-armed; the go-to back to the target goes on")]
    private partial void LogFlipResumeRearmFailed(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#1589 resume after a failed flip on run {SequenceId}: the run stays paused: {Reason}")]
    private partial void LogFlipResumeHeld(Guid sequenceId, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "#1589 resume after a failed flip on run {SequenceId}: going back to the target (unpark first: {Unpark})")]
    private partial void LogFlipRecoveryStarted(Guid sequenceId, bool unpark);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "#1589 resume after a failed flip on run {SequenceId}: its target was skipped, unparking the mount for the next one")]
    private partial void LogSkippedFlipUnpark(Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "#1589 resume after a failed flip: the astrometry natives are missing, so the pause around the meridian is judged on the target's catalogue position")]
    private partial void LogFlipResumeNoPrecession(Exception ex);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "#1589 resume after a failed flip on run {SequenceId}: the mount was not brought back ({Reason}); the run waits for the user again")]
    private partial void LogFlipRecoveryFailed(Guid sequenceId, string reason);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "#1589 resume after a failed flip: putting the mount back to rest failed at '{Step}'")]
    private partial void LogFlipRestAgainFailed(Exception ex, string step);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Error, Message = "#1589 resume after a failed flip on run {SequenceId}: the unpark or go-to threw")]
    private partial void LogFlipRecoveryFault(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Information, Message = "#1589 resume after a failed flip on run {SequenceId}: the mount is back on the target and the flip is due, so the flip runs before any plate solve")]
    private partial void LogFlipRecoveryFlipFirst(Guid sequenceId);
}
