#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;
// Both the server contracts and the equipment interfaces define a DeviceType; the reconnector
// speaks the server-contract one.
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §58.4 meridian-flip orchestration — the real <see cref="IMeridianFlipExecutor"/> that runs once
/// <see cref="OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger"/> has decided a flip is due.
/// Replaces the throwing <c>PlaceholderMeridianFlipExecutor</c> and the deleted WPF <c>MeridianFlipVM</c>:
/// the trigger owns the <em>decision</em> (when), this owns the <em>orchestration</em> (the post-flip
/// recovery sequence, in order).
///
/// The §58.4 recovery sequence, faithfully ported from NINA's <c>MeridianFlipVM.DoMeridianFlip</c>:
/// <list type="number">
///   <item>Stop guiding (if a guider is connected).</item>
///   <item>Pass meridian — stop tracking, wait out <c>timeToFlip</c>, resume tracking.</item>
///   <item>Flip slew — <see cref="ITelescopeMediator.MeridianFlip"/> → §58.5 side-of-pier check (#1589: right
///         after the slew, before anything re-centres or guides) → settle → best-effort dome sync.</item>
///   <item>Re-focus — <em>deferred</em>: the live focuser V-curve AF sweep is unbuilt (focuser-gated). When
///         <c>AutoFocusAfterFlip</c> is set we log that it was skipped rather than fail the flip (re-focus is
///         best-effort per §58.7).</item>
///   <item>Re-center — mandatory plate-solve + sync via <see cref="ICenteringService"/> (§28). Best-effort:
///         a failed centre logs + continues (matches NINA), it does not fail the flip.</item>
///   <item>Resume guiding — auto-select a new guide star, then start guiding (if a guider is connected).
///         #1589: the guider is asked two times, after a wait for a link that dropped during the flip; when
///         guiding still does not come back the flip stays done, the user is alerted and the run pauses
///         (<see cref="GuidingNotRestoredException"/>). The same on every plan.</item>
///   <item>Settle.</item>
///   <item>§58.8 (#1589) — on a profile with no confirmed flip, record the completed flip for the user to
///         confirm. The executor never confirms a flip itself.</item>
/// </list>
///
/// Mount-gated to live-validate (it slews/flips the mount); the orchestration is unit-testable with mocked
/// mediators + a mocked centering service. §58.9's four-layer unattended-safety pipeline (pre-flight flight
/// check, in-slew watchdog, park-on-failure safe-rest state, looping alarm) is a separate follow-up tracked
/// in the P1–P5 issue backlog — this is the core §58.4 recovery sequence.
/// </summary>
public sealed class MeridianFlipExecutor : IMeridianFlipExecutor {
    private readonly IProfileService profileService;
    private readonly ITelescopeMediator telescopeMediator;
    private readonly IGuiderPort guider;
    private readonly ICenteringService centeringService;
    private readonly IDomeRole dome;
    private readonly IDomeFollower domeFollower;
    // §58.9 collaborators — nullable so the pre-§58.9 ctor (kept for the existing tests + any
    // direct construction) still works; DI always supplies them. With any of them absent the
    // corresponding safety behaviour degrades to the §58.4/§58.5 baseline.
    private readonly IProfileStore? profileStore;
    private readonly INotificationService? notifications;
    private readonly IEquipmentReconnector? reconnector;
    private readonly ICameraRole? camera;
    private readonly IFocuserRole? focuser;

    // §58.9 timing knobs — spec values by default; internal so the unit tests can shrink them
    // (a 5 s watchdog sample would make every watchdog test take wall-clock seconds).
    internal TimeSpan WatchdogSampleInterval { get; set; } = TimeSpan.FromSeconds(5);
    internal TimeSpan WatchdogStallWindow { get; set; } = TimeSpan.FromSeconds(15);
    // #2436 — three times the longest home search seen on a CGX (39 s). It leaves 150 s of the default 270 s hard timeout
    // for the way to the target, which is expected to take 90 s.
    internal TimeSpan WatchdogNoPositionLimit { get; set; } = TimeSpan.FromMinutes(2);
    internal TimeSpan WatchdogHardCap { get; set; } = TimeSpan.FromMinutes(5);
    internal TimeSpan ReconnectPollInterval { get; set; } = TimeSpan.FromSeconds(2);
    internal TimeSpan ReconnectWait { get; set; } = TimeSpan.FromSeconds(30);
    // #1134 — a driver may go on answering the old pier side for some seconds after the slew (it serves its last poll):
    // how many times, and how far apart, the check after the slew looks again before it says that the mount did not flip.
    internal int PierSideLooks { get; set; } = 15;
    internal TimeSpan PierSidePollInterval { get; set; } = TimeSpan.FromSeconds(1);
    // #1589 — how long Resume's go-to waits for the guider to stop before it moves the mount anyway: the
    // same bound as every other go-to's guider stop (TelescopeService.StopGuidingBeforeMoveTimeout).
    internal TimeSpan StopGuidingBeforeMoveTimeout { get; set; } = TimeSpan.FromSeconds(3);

    /// <summary>#1596 - the status source of the two reports that become the run status reason: waiting out
    /// the meridian, and a flight-check refusal. Every other flip report keeps source "MeridianFlip".</summary>
    internal const string WaitSource = "MeridianFlipWait";
    /// <summary>#1747 - a flight-check refusal reports under its own source, so the run status gives it its
    /// own reason code and never shows it as a wait.</summary>
    internal const string RefusedSource = "MeridianFlipRefused";

    /// <summary>#1747 - the wait's report carries its whole seconds left for the run status.</summary>
    internal sealed class WaitStatus : ApplicationStatus {
        public int SecondsLeft { get; init; }

        /// <summary>#1589 - no flip is confirmed on this profile, so the user may want to stop the run before the mount
        /// moves. True through the notice and the wait for the meridian after it.</summary>
        public bool Unconfirmed { get; init; }
    }
    // §58.8 — the unconfirmed-flip proceed-on-timeout window (spec: ~60 s).
    internal TimeSpan FirstFlipConfirmWait { get; set; } = TimeSpan.FromSeconds(60);
    internal const string FirstFlipWaitText = "Meridian flip — not confirmed yet, the mount moves in";

    /// <summary>#1589 — what the §58.5 side-of-pier check read right after the flip slew.</summary>
    internal enum PierSideCheck {
        /// <summary>The mount reported a different pier side after the slew.</summary>
        Changed,
        /// <summary>The mount reported an unknown pier side, before or after: nothing to verify.</summary>
        Unknown,
        /// <summary>The mount reported the same pier side: it likely did not flip.</summary>
        Unchanged,
        /// <summary>"Use telescope side of pier" is off for the profile (NINA's UseSideOfPier): nothing
        /// was compared.</summary>
        NotUsed,
    }
    // Injectable clock for the Layer-1 altitude prediction (tests pin the instant).
    internal Func<DateTimeOffset> UtcNow { get; set; } = () => DateTimeOffset.UtcNow;

    public MeridianFlipExecutor(
            IProfileService profileService,
            ITelescopeMediator telescopeMediator,
            IGuiderPort guider,
            ICenteringService centeringService,
            IDomeRole dome,
            IDomeFollower domeFollower)
        : this(profileService, telescopeMediator, guider, centeringService, dome,
            domeFollower, null, null, null, null, null) {
    }

    public MeridianFlipExecutor(
            IProfileService profileService,
            ITelescopeMediator telescopeMediator,
            IGuiderPort guider,
            ICenteringService centeringService,
            IDomeRole dome,
            IDomeFollower domeFollower,
            IProfileStore? profileStore,
            INotificationService? notifications,
            IEquipmentReconnector? reconnector,
            ICameraRole? camera,
            IFocuserRole? focuser,
            OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor? autofocusExecutor = null,
            OpenAstroAra.Sequencer.Interfaces.IImageHistory? imageHistory = null) {
        this.profileService = profileService;
        this.telescopeMediator = telescopeMediator;
        this.guider = guider;
        this.centeringService = centeringService;
        this.dome = dome;
        this.domeFollower = domeFollower;
        this.profileStore = profileStore;
        this.notifications = notifications;
        this.reconnector = reconnector;
        this.camera = camera;
        this.focuser = focuser;
        this.autofocusExecutor = autofocusExecutor;
        this.imageHistory = imageHistory;
    }

    private readonly OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor? autofocusExecutor;
    // §58.4 step 3 — the session's completed autofocus runs (their focuser temperature) for if_temp_drifted.
    private readonly OpenAstroAra.Sequencer.Interfaces.IImageHistory? imageHistory;

    public Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip,
            IProgress<ApplicationStatus> progress, CancellationToken token) =>
        MeridianFlip(targetCoordinates, timeToFlip, recalibrateGuider: false, progress, token);

    private int _flipping;

    /// <summary>A meridian flip is running (from its flight check to its guiding resume). Ara's guiding self-tuning
    /// changes nothing while it does.</summary>
    public bool InProgress => Volatile.Read(ref _flipping) > 0;

    private int _flipsStarted;

    /// <summary>#2518 — the flips that were about to turn the mount since the daemon started. The Guiding step's Undo then does not
    /// put back a one-way Dec mode from before one.</summary>
    public int FlipsStarted => Volatile.Read(ref _flipsStarted);

    public async Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip, bool recalibrateGuider,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        Interlocked.Increment(ref _flipping);
        MountStoppedByPerson = false;
        StoppedByAraAfterFlip = false;
        // From here on, not from the slew on: the wait for the meridian says that the mount will move, and somebody who stops
        // the mount then does not want that move.
        await using var stop = WatchForMountStop(token);
        using var held = stop.HoldGoTos();
        try {
            return await MeridianFlipCore(targetCoordinates, timeToFlip, recalibrateGuider, progress, stop, token);
        } finally {
            MountStoppedByPerson |= stop.Stopped && stop.ByPerson;
            Interlocked.Decrement(ref _flipping);
        }
    }

    public bool MountStoppedByPerson { get; private set; }

    public bool StoppedByAraAfterFlip { get; private set; }

    public Task TellThatTheRunWaitsAfterFlip() => NotifyCritical(StoppedByAraAfterFlipTitle,
        "The meridian flip is done. After it, Ara parked or stopped the mount, so the plan waits for you. Check the mount, then press Resume.");

    private MountStopWatch WatchForMountStop(CancellationToken token) {
        var mount = telescopeMediator as IMountMotionControl;
        return new MountStopWatch(mount, token, mount?.PlanAbortEpoch);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Flip-recovery boundary: any step (mount slew/flip, tracking toggle, plate-solve recenter, guider resume) can throw arbitrary driver/HTTP/IO exceptions. A flip MUST fail safe on ANY of them — restore tracking + resume the guider, then halt the sequence (return false) — never let an escape leave the OTA mid-flip or fault the engine. CA1031's fail-safe boundary applies.")]
    private async Task<bool> MeridianFlipCore(Coordinates targetCoordinates, TimeSpan timeToFlip, bool recalibrateGuider,
            IProgress<ApplicationStatus> progress, MountStopWatch stop, CancellationToken token) {
        ArgumentNullException.ThrowIfNull(targetCoordinates);

        var settings = profileService.ActiveProfile.MeridianFlipSettings;
        // #1589 — "Use telescope side of pier" is read once, here: a save during the flip must not
        // change how this flip's pier side is judged after the slew.
        var useSideOfPier = settings.UseSideOfPier;
        // The guider only matters when it was guiding: a connected but idle guider (an unguided plan) is left
        // alone, or the flip would start guiding, and calibrating, that nobody asked for. ARA's guider is
        // PHD2-backed, so there is no NINA "DirectGuider" exclusion to make here.
        // One that did not say what it does is asked to stop, and its answer decides.
        var guiderAtStart = guider.GetStatus();
        var wasGuiding = guiderAtStart.Guiding == true;
        GuidingLeftStopped = false;
        calibrationToLearnFrom = null;
        guiderLine = GuiderStopped;

        Logger.Info(
            $"Meridian Flip - Initializing. Target RA: {targetCoordinates.RAString} Dec: {targetCoordinates.DecString} Epoch: {targetCoordinates.Epoch}. " +
            $"Remaining wait: {timeToFlip}. Recenter: {settings.Recenter}. AutoFocusAfterFlip: {settings.AutoFocusAfterFlip}. " +
            $"SettleTime: {settings.SettleTime}s. WasGuiding: {wasGuiding}.");

        // §58.9 Layer 1 — the pre-flip flight check runs BEFORE any state is touched: on a failed
        // check the flip never starts, the mount stays in its known-safe pre-flip state (tracking
        // sidereal, guider running) and a critical notification fires. Only active when the safety
        // config is available (server DI) and enabled in the profile.
        SafetyPoliciesDto? safety = null;
        string? failReason = null;
        try {
            safety = profileStore?.GetSafetyPolicies();
            failReason = TargetPlaceCheck(targetCoordinates, timeToFlip, settings);
            // #1589 — the clearance limit gates the flip whether or not the §58.9 layers are on: it is the
            // user's statement of where the camera reaches the mount, not an unattended-only extra.
            failReason ??= ClearanceFlightCheck(targetCoordinates, timeToFlip, safety);
            if (failReason is null && safety is { FlipSafetyEnabled: true }) {
                failReason = await PreFlipFlightCheck(targetCoordinates, timeToFlip, settings, safety, token);
            }
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            // The flight check itself must sit inside the same fail-safe boundary as everything
            // else: a throwing equipment/profile query is a FAILED check (flip never starts,
            // notification fires), never an unnotified escape.
            Logger.Error("Meridian Flip - The pre-flip flight check itself threw.", ex);
            failReason = $"the flight check itself failed ({ex.Message}).";
        }
        if (failReason is not null) {
            Logger.Error($"Meridian Flip - Pre-flip flight check failed: {failReason}. The flip will not start; the mount stays in its pre-flip state.");
            await NotifyCritical("Meridian flip aborted before it started",
                $"Pre-flip flight check failed: {failReason} The mount was left tracking in its pre-flip state and the sequence has been halted.");
            // #1596 — stays on the run status until the resumed flip reports again.
            progress.Report(new ApplicationStatus { Source = RefusedSource, Status = $"Flip refused: {failReason}" });
            return false;
        }

        // Track what we actually touched so the catch blocks only undo real state changes: don't resume a
        // guider we never stopped, don't "restore" tracking we never disabled (either would log a misleading
        // state change).
        var guidingTouched = false; // the stop was asked for, also when its answer never came
        var guidingStopped = false;
        var trackingDisabled = false;
        var guidingAsked = false; // #2067 — the flip has begun to start guiding again
        PierSideCheck? flipped = null; // set once the mount is on the target on its new side

        try {
            // §58.8 — first-flip confirmation safety net: every flip on a profile with no confirmed
            // flip announces itself and gives the user a proceed-on-timeout window instead of
            // flipping silently. Runs AFTER the flight check (announcing a flip that Layer 1 would
            // refuse is noise) and BEFORE any state is touched, so a user who stops the sequence
            // (or the mount, #2067) during the window leaves the mount exactly as it was. The window is
            // no consent (#1589): only the user confirms, after a flip completed.
            await AnnounceUnconfirmedFlip(safety, timeToFlip, progress, stop.Token);
            stop.ThrowIfStopped();
            if (wasGuiding || guiderAtStart is { Connected: true, Guiding: null }) {
                guidingTouched = wasGuiding;
                wasGuiding |= await StopAutoguider(stop.Token);
                guidingTouched = guidingStopped = wasGuiding;
            }
            // #2518 — before the mount can turn: a stop, a park or a fault can end the flip on the new side, no second flip is due
            // then, and Resume starts the guider.
            await LookAtOneWayDecMode();
            // #1589 — read before the mount moves: the guider flips this calibration itself once it guides again.
            // Also when it does not guide: a guider that was stopped for a move before the flip guides again after it (RestoreGuiding).
            var measuredBeforeFlip = guiderAtStart.Connected ? await ReadMeasuredBeforeFlip(stop.Token) : null;

            // The flag is set from inside PassMeridian, only after the SetTrackingEnabled(false) call returns —
            // so a throw from that call doesn't leave us "restoring" tracking that was never disabled.
            await PassMeridian(timeToFlip, FlipsUnconfirmed(safety), () => trackingDisabled = true, progress, stop);

            // Snapshot the pier side BEFORE the flip so §58.5 can verify it actually changed afterward — a
            // mount that reports the same (non-unknown) pier side after the slew likely didn't flip.
            // Not compared when "Use telescope side of pier" is off for the profile (see VerifySideOfPier).
            // #2355 — nor when that side is only the driver's guess: "east" from the hour angle says nothing about this flip.
            var beforeFlip = telescopeMediator.GetInfo();
            var pierSideBeforeFlip = beforeFlip is { SideInDoubt: true, SideOfPier: PierSide.pierEast } ? PierSide.pierUnknown : beforeFlip.SideOfPier;

            stop.ThrowIfStopped();
            var pierSide = await DoFlip(targetCoordinates, settings.SettleTime, pierSideBeforeFlip, useSideOfPier, safety, progress, stop, token);
            // A side that did not change, is unknown or is not used says nothing about what a flip does to Dec.
            calibrationToLearnFrom = pierSide == PierSideCheck.Changed ? measuredBeforeFlip : null;

            if (settings.Recenter) {
                stop.ThrowIfStopped();
                await Recenter(targetCoordinates, safety, progress, stop.Token);
            }
            flipped = pierSide;

            // §58.4 step 3 (after the re-centre, as the spec orders it) — re-focus is conditional on the
            // profile's meridian_refocus policy (#1138), and per §58.7 a re-focus FAILURE must not abort
            // the night: the recovery proceeds (guiding resume) with the focuser restored to its
            // pre-sweep position by the sweep's own failure policy, and the skip/failure logged.
            var (refocus, refocusReason) = RefocusDecision(settings, safety);
            if (!refocus) {
                Logger.Info($"Meridian Flip - no re-focus: {refocusReason}.");
            } else if (autofocusExecutor is null) {
                Logger.Warning($"Meridian Flip - re-focus wanted ({refocusReason}) but no autofocus executor is wired; skipping re-focus.");
            } else {
                Logger.Info($"Meridian Flip - re-focusing: {refocusReason}.");
                stop.ThrowIfStopped();
                var focused = await autofocusExecutor.RunAutofocusAsync(progress, stop.Token);
                stop.ThrowIfStopped(); // an autofocus that was cut short did not fail
                if (!focused) {
                    Logger.Warning("Meridian Flip - post-flip autofocus failed; continuing the flip recovery (per §58.7 re-focus failures do not abort the night).");
                    await Notify(NotificationSeverity.Warning, "Post-flip autofocus failed",
                        "The re-focus after the meridian flip failed (the focuser was restored to its "
                        + "pre-sweep position); imaging continues and focus may have drifted.");
                }
            }

            // §58.4 step 4 — the guider comes back per meridian_guider_recal: auto_restore (the guider's
            // own restore, reverse-Dec), full (a full recalibration), or skip.
            var guiderMode = MeridianFlipPolicy.GuiderPlan(safety).Mode;
            if (wasGuiding && guiderMode != MeridianFlipPolicy.GuiderSkip) {
                var calibrateAgain = MustCalibrateAfterFlip(guiderMode);
                stop.ThrowIfStopped();
                guidingAsked = true;
                // #1589: on a plan that does not recalibrate the answer was dropped here, and the run went on
                // unguided with no alert.
                if (await GuidingRefusedAfterFlip(recalibrateGuider, calibrateAgain, progress, stop.Token) is { } refusal) {
                    stop.ThrowIfStopped(); // the start was cut short, not refused
                    var what = (recalibrateGuider && guider.WhyCalibrationNoLongerFits is null
                        ? "guiding did not start again on a new calibration or on an earlier one"
                        : "guiding did not start again") + (refusal.Length > 0 ? $" ({refusal})" : string.Empty);
                    Logger.Error($"Meridian Flip - After the flip, {what}.");
                    await GuidingDidNotComeBack(what, progress);
                }
            } else if (wasGuiding) {
                Logger.Info("Meridian Flip - guiding not resumed (meridian_guider_recal = skip).");
            }

            // Final settle — distinct from the post-flip-slew settle inside DoFlip. That one lets the mount
            // mechanically settle before plate-solving; this one lets guiding re-converge before imaging
            // resumes. Both use the same SettleTime (matching NINA's two-settle DoMeridianFlip).
            await Settle(settings.SettleTime, progress, stop.Token);
            stop.ThrowIfStopped();

            // #1589 — the flip ran to the end: an unconfirmed profile records it for the user to
            // confirm. An unchanged pier side reaches here only with flip safety off (a driver that
            // misreports pier side), so it is recorded too, for the user to check by eye: otherwise
            // such a rig could never confirm a flip and every flip would alert and wait for good.
            await RecordCompletedFlip(safety, pierSide);

            Logger.Info("Meridian Flip - Completed successfully.");
            return true;
        } catch (CenteringStoppedException) when (!token.IsCancellationRequested) {
            // #2142 — a stop ladder (the safety or fault park, the shutdown) ended the re-center to take the mount, and the
            // run itself was not stopped: the flip failed. The mount is the ladder's now, so nothing is sent to it here:
            // tracking switched on would land beside its park, and a safe rest would be a second park. The guider stays
            // stopped, and the run waits for the user with the flip and its guiding owed.
            Logger.Error("Meridian Flip - The re-center was stopped from outside (the mount is being parked or stopped). The flip did not finish; leaving the mount and the guider alone.");
            await NotifyCritical("Meridian flip failed",
                "The re-center after the flip was stopped because Ara is parking or stopping the mount. "
                + guiderLine + ", and the sequence is paused awaiting your attention. Check the mount, then press Resume.");
            GuidingLeftStopped = wasGuiding;
            return false;
        } catch (Exception ex) when (ex is MountStoppedException || (stop.Stopped && ex is not GuidingNotRestoredException)) {
            token.ThrowIfCancellationRequested(); // the run was stopped too: nothing failed, and nothing is sent
            // #2067 — somebody stopped the mount during the flip, whatever step that cut short. A safe rest would park it, a
            // restore would start the guider on it, right after that stop: it is left as the stop left it, as a Resume's go-to
            // leaves it. (The watchdog's own stop does not come here: it ends the flip with its reason, and the safe rest follows.)
            Logger.Error($"Meridian Flip - The mount was stopped during the flip ({ex.Message}). The flip did not finish; leaving the mount alone.");
            MountStoppedByPerson = stop.ByPerson;
            if (guidingAsked) {
                await StopGuidingAfterMountStop();
            }
            GuidingLeftStopped = guidingTouched;
            if (flipped is { } side && !MountStoppedByPerson) {
                // The mount was on its new side and on the target when Ara itself parked or stopped it (the weather, a fault): the
                // flip did not fail, and only the focus and the guiding after it are left out. The trigger sees to the pause.
                Logger.Warning("Meridian Flip - The flip is done; Ara parked or stopped the mount after it.");
                await RecordCompletedFlip(safety, side);
                StoppedByAraAfterFlip = true;
                return true;
            }
            await NotifyCritical("Meridian flip failed",
                (MountStoppedByPerson ? "The mount was stopped during the flip, and Ara left it where it is. "
                    : "Ara itself parked or stopped the mount during the flip. ")
                + (guidingTouched ? guiderLine + ", and the" : "The") + " sequence is paused awaiting your attention. Check the mount, then press Resume.");
            return false;
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            // Cancellation is not a flip failure — restore a safe tracking state, then let it propagate so the
            // sequence engine records CANCELLED (not FAILED). Only restore tracking if we actually disabled it
            // (cancellation can fire during StopAutoguider, before PassMeridian).
            //
            // Deliberately do NOT resume guiding here (unlike the error path below): a cancel is the user
            // stopping the session, so re-starting PHD2 would fight that intent — leaving the guider stopped is
            // the expected outcome of a Stop (matches NINA's OCE path, which resumes nothing). Tracking is still
            // restored because a mount sitting with tracking off is a worse rest state than one tracking sidereal.
            Logger.Info("Meridian Flip - Cancelled. Restoring tracking (leaving the guider stopped) before propagating cancellation.");
            if (trackingDisabled) {
                TryRestoreTracking();
            }
            throw;
        } catch (Exception ex) when (ex is not GuidingNotRestoredException) {
            // A failed flip suspends the sequence: the trigger arms the pause gate as
            // AwaitingUser on our false return (§58.12), so the run sits resumable once
            // the user sorts the rig out (it halts outright only when no gate is wired).
            // A cancel that is not the run's own is a device call that timed out: a failed flip like any other.
            Logger.Error("Meridian Flip - Failed.", ex);
            var why = ex is OperationCanceledException ? "A step of the flip did not answer in time." : ex.Message;
            if (safety is { FlipSafetyEnabled: true }) {
                // §58.9 Layer 4 — safe rest: the guider stays STOPPED (PHD2 corrections on a
                // mis-aimed scope drift it further) and the mount parks (or stops tracking when it
                // can't park). The cooler keeps running and the captured frames are preserved —
                // the user may resume if conditions allow.
                var rest = await SafeRest(progress);
                await NotifyCritical("Meridian flip failed",
                    $"{why} §58.9 safe rest: {rest} {guiderLine}, the cooler keeps running, and the sequence is paused awaiting your attention.");
            } else {
                // Baseline (§58.4) best-effort restore: resume guiding + re-enable tracking so the
                // mount keeps the target rather than drifting. Only resume a guider we actually
                // stopped: if StopAutoguider itself threw, guiding was never stopped, so a resume
                // would be spurious (and log a misleading "resume also failed").
                var guiderResumed = !guidingStopped;
                if (guidingStopped) {
                    try {
                        // Fail-safe, not policy: whatever meridian_guider_recal says, a flip that died
                        // mid-way hands the mount back guided (the sequence halts anyway).
                        // One try, so the alert and the tracking restore below do not wait on a second one.
                        await ResumeAutoguider(forceCalibration: false, progress, CancellationToken.None);
                        guiderResumed = true;
                    } catch (Exception resumeEx) {
                        Logger.Error("Meridian Flip - Resuming the guider after a flip error also failed.", resumeEx);
                    }
                }
                if (trackingDisabled) {
                    TryRestoreTracking();
                }
                // §58.7 — the failure must reach the user in BOTH modes, not only under the
                // §58.9 safety layers: an unattended sequence just stopped imaging. Fold the
                // guider outcome in — "restored but unguided" and "restored" are different
                // mornings — and only claim a tracking restore that actually ran (a failure
                // before PassMeridian never touched tracking, so "restored" would overstate it).
                var trackingClause = trackingDisabled
                    ? "Tracking was restored best-effort"
                    : "Tracking was never disabled (the failure occurred before the meridian wait)";
                await NotifyCritical("Meridian flip failed",
                    $"{why} {trackingClause} and the sequence is paused awaiting your attention."
                    + (guiderResumed ? string.Empty : " The guider could NOT be resumed — the mount is unguided."));
            }
            // #1589 — the flip stopped a guided run's guider (or its safe rest did): the trigger brings
            // guiding back after Resume, before the next frame (RestoreGuiding). Not read back from the
            // guider here: its state arrives a moment after a stop, and a restart whose answer is not
            // known reads as guiding. Asking a guider that is guiding to start costs nothing.
            GuidingLeftStopped = wasGuiding;
            return false;
        } finally {
            progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
        }
    }

    public bool GuidingLeftStopped { get; private set; }

    // The calibration that Ara saw measured on the old side, from a flip that saw the pier side change. The first start by this
    // class that works uses it up. Guiding that a light or a person starts does not, so it can stay until the next flip clears it.
    // Null = that start teaches nothing.
    private MeasuredGuiderCalibration? calibrationToLearnFrom;

    internal const string GuidingNotRestartedTitle = "Guiding did not start again";
    internal const string StoppedByAraAfterFlipTitle = "The plan waits after the meridian flip";

    /// <summary>#1589 — why guiding cannot be started on this mount, or null. A guider calibrating on a mount
    /// at rest, or one that is still moving, learns a wrong calibration.</summary>
    private static string? MountCannotBeGuided(TelescopeInfo mount) =>
        !mount.Connected ? "the mount is not connected"
        : mount.AtPark ? "the mount is parked"
        : !mount.TrackingEnabled ? "the mount is not tracking"
        : mount.Slewing ? "the mount is still moving"
        : null;

    /// <summary>#1589 — the flip's guider step alone, after Resume on a run whose flip left guiding down (see
    /// <see cref="IMeridianFlipExecutor.RestoreGuiding"/>). NINA has no Resume; its flip brings guiding back
    /// whenever a guider is connected, and this is that step (<see cref="GuidingRefusedAfterFlip"/>: one wait for
    /// a guider link that dropped, a star pick, two asks), kept to runs that were guided.
    /// A guider that reads as guiding may still be calibrating or have lost its star (the user started it,
    /// or the fail-safe restart did): it is not sent a star pick, which would end a calibration, and the
    /// start itself waits for the calibration or starts again after a lost star. That guider is on a mount
    /// Ara has not moved since: before Resume's own go-to it is stopped
    /// (<see cref="StopGuidingBeforeMountMove"/>) and gets the whole step here.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Guider boundary: the profile read, the mount read and the start can throw any driver or RPC exception. Every one is guiding that did not come back: the user is told and the run waits again. A Stop is rethrown.")]
    public async Task<bool> RestoreGuiding(bool recalibrateGuider, IProgress<ApplicationStatus> progress, CancellationToken token, Func<bool>? pauseCame = null) {
        string why;
        var mountAtFault = false;
        var asked = false;
        MountStoppedByPerson = false;
        await using var stop = WatchForMountStop(token);
        try {
            var guiderMode = MeridianFlipPolicy.GuiderPlan(profileStore?.GetSafetyPolicies()).Mode;
            if (guiderMode == MeridianFlipPolicy.GuiderSkip) {
                // True before the mount is read: the one caller (MeridianFlipTrigger's BringGuidingBack) asks only
                // after a flip that worked, after its own rest checks (FailedFlipRestLine, GuidingLostRestLine), or
                // after Resume's go-to that checked the mount tracks on the target. A new caller must make those
                // checks itself, or the run goes on with the mount at rest.
                Logger.Info("Meridian Flip - guiding not started again after Resume (meridian_guider_recal = skip).");
                return true;
            }
            stop.ThrowIfStopped();
            if (MountCannotBeGuided(telescopeMediator.GetInfo()) is { } mountReason) {
                why = mountReason;
                mountAtFault = true;
            } else if (guider.GetStatus().Guiding == true) {
                // In a session already: no star pick and no new calibration, only the start's own wait.
                Logger.Info("Meridian Flip - The run was guided before the flip and the guider is already in a session: asking it to guide on.");
                why = string.Empty; // it guides, and the mount was stopped
                try {
                    await ResumeAutoguider(forceCalibration: false, progress, stop.Token);
                    if (!stop.Stopped) {
                        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
                        return true;
                    }
                } catch (GuidingNotStartedException refused) {
                    why = OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(guider, refused.Reason);
                }
            } else {
                Logger.Info("Meridian Flip - The run was guided before the flip: starting guiding again before the next frame.");
                asked = true;
                var refusal = await GuidingRefusedAfterFlip(recalibrateGuider, MustCalibrateAfterFlip(guiderMode), progress, stop.Token);
                if (refusal is null) {
                    await Settle(profileService.ActiveProfile.MeridianFlipSettings.SettleTime, progress, stop.Token);
                }
                if (refusal is null && !stop.Stopped) {
                    progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = string.Empty });
                    return true;
                }
                why = OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(refusal);
            }
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) when (stop.Stopped) {
            why = ex.Message; // what ended it is the stop, below
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Starting guiding again after Resume threw.", ex);
            why = OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(ex.Message);
        }
        token.ThrowIfCancellationRequested();
        if (stop.Stopped) {
            // #2067 — as in the flip: the guider's pulses would move the mount after the stop. A person is there and knows why the
            // run waits; after a stop by Ara the user is told, as after any start that did not work.
            if (asked) {
                await StopGuidingAfterMountStop();
            }
            if (stop.ByPerson) {
                Logger.Warning("Meridian Flip - The mount was stopped while guiding came back after Resume. Guiding is started again after the next Resume.");
                MountStoppedByPerson = true;
                return false;
            }
            (why, mountAtFault) = ("Ara parked or stopped the mount", true);
        }
        why = why.TrimEnd('.', ' ');
        Logger.Error($"Meridian Flip - Guiding did not start again after Resume ({why}).");
        if (pauseCame?.Invoke() == true) {
            return false; // the weather pauses the run, then stops the guider, then parks: nobody has to come for that
        }
        var check = mountAtFault ? "the mount" : "the guider";
        await NotifyCritical(GuidingNotRestartedTitle,
            $"This run was guided before the meridian flip, and guiding did not start again ({why}). No frame is taken while the run waits for you. "
            + $"Check {check}, then press Resume to try again"
            + (mountAtFault ? ", or stop the run."
                : ". To carry on unguided, set \"Guiding after flip\" to \"Do not resume guiding\" (Settings → Unattended running → When to stop) and press Resume, or stop the run. "
                    + "That setting stays set: guiding is then not started again after any later flip either, so set it back when you guide again."));
        // The same sentence the Start Guiding step leaves on a paused run.
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = $"Guiding did not start ({why}) — check {check}, then press Resume to try again" });
        return false;
    }

    /// <summary>#1589 — see <see cref="IMeridianFlipExecutor.StopGuidingBeforeMountMove"/>. Best effort, as
    /// for every go-to: a guider that cannot be read or will not stop does not block the move back to the
    /// target. A guider that only loops or holds a star is left alone, and one that did not say is asked.
    /// The wait for the stop is bounded (<see cref="StopGuidingBeforeMoveTimeout"/>) and ends early when <paramref name="token"/> is cancelled
    /// (a Stop Mount or a Stop): PHD2's stop largely ignores its token, so a hung guider never holds the move.
    /// A cancel is not thrown here: the stop was sent, so guiding is still owed, and the caller checks its own
    /// token before it moves the mount.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Guider boundary: the read and the stop can throw any driver or RPC exception. The move back to the target goes ahead; a cancel is the caller's to act on.")]
    public async Task<bool> StopGuidingBeforeMountMove(CancellationToken token) {
        var inSession = false;
        try {
            var status = guider.GetStatus();
            inSession = status.Guiding == true;
            if (inSession || status is { Connected: true, Guiding: null }) {
                Logger.Info("Meridian Flip - Resume moves the mount back to the target: stopping the guider first.");
                using var delayEnd = CancellationTokenSource.CreateLinkedTokenSource(token);
                var stop = guider.StopGuidingAsync(token);
                var finished = await Task.WhenAny(stop, Task.Delay(StopGuidingBeforeMoveTimeout, delayEnd.Token));
                if (!ReferenceEquals(finished, stop)) {
                    _ = stop.ContinueWith(t => _ = t.Exception, CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default); // observe a late fault
                    if (token.IsCancellationRequested) {
                        return inSession; // a Stop Mount or a Stop: the caller's token ends the move
                    }
                    Logger.Error($"Meridian Flip - The guider did not stop within {StopGuidingBeforeMoveTimeout.TotalSeconds:0} s; Resume moves the mount anyway.");
                    return inSession;
                }
                await delayEnd.CancelAsync(); // retire the delay
                inSession |= await stop;
            }
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            // A Stop Mount or a Stop: the stop was sent, and the caller's token ends the move.
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - The guider could not be stopped before Resume moves the mount.", ex);
        }
        return inSession;
    }

    /// <summary>#2067 — a start of the guider that a stop of the mount cut short may go on in the guider program: its pulses would
    /// move the mount. Best effort, and bounded as <see cref="StopGuidingBeforeMountMove"/> is.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Guider boundary on the way out of a stopped flip: the stop can throw any driver or RPC exception, and must not keep the alert and the pause back.")]
    private async Task StopGuidingAfterMountStop() {
        try {
            await StopAutoguider(CancellationToken.None).WaitAsync(StopGuidingBeforeMoveTimeout);
        } catch (Exception ex) {
            guiderLine = GuiderNotStopped;
            Logger.Error("Meridian Flip - The guider could not be stopped after the mount was stopped.", ex);
        }
    }

    private const string GuiderStopped = "The guider is stopped";
    private const string GuiderNotStopped = "The guider could NOT be stopped";
    private const string GuiderNotConnected = "The guider is not connected"; // it may guide on by itself
    // What an alert of this flip says of the guider: how the last stop ended.
    private string guiderLine = GuiderStopped;

    /// <summary>True when the guider guided, also when it did not stop: the flip goes on without it, as it always did.</summary>
    private async Task<bool> StopAutoguider(CancellationToken token) {
        Logger.Info("Meridian Flip - Stopping the guider.");
        guiderLine = GuiderStopped;
        try {
            return await guider.StopGuidingAsync(token);
        } catch (EquipmentRefusedException ex) {
            guiderLine = ex.Cause == EquipmentRefusalCause.NotConnected ? GuiderNotConnected : GuiderNotStopped;
            Logger.Warning($"Meridian Flip - The guider was not stopped: {ex.Message}.");
            return false;
        } catch (SequenceEntityFailedException ex) {
            guiderLine = GuiderNotStopped;
            Logger.Warning($"Meridian Flip - The guider did not stop ({ex.Message}). Going on.");
            return true;
        }
    }

    // Stop tracking, wait out the remaining time to the flip, then resume tracking — so the mount actually
    // crosses the meridian before the flip slew. timeToFlip is 0 when the meridian was already passed by
    // pause_after, in which case this returns immediately after toggling tracking. onTrackingDisabled fires
    // only after the disable call returns, so the caller's restore-tracking guard reflects the real state.
    private async Task PassMeridian(TimeSpan timeToFlip, bool unconfirmed, Action onTrackingDisabled, IProgress<ApplicationStatus> progress, MountStopWatch stop) {
        stop.ThrowIfStopped();
        Logger.Info("Meridian Flip - Stopping tracking to pass the meridian.");
        telescopeMediator.SetTrackingEnabled(false);
        onTrackingDisabled();

        var remaining = timeToFlip;
        while (remaining.TotalSeconds >= 1) {
            progress.Report(new WaitStatus {
                Source = WaitSource,
                Status = $"Passing meridian — {remaining:hh\\:mm\\:ss}",
                SecondsLeft = (int)Math.Ceiling(remaining.TotalSeconds),
                Unconfirmed = unconfirmed,
            });
            var delta = await CoreUtil.Delay(1000, stop.Token);
            remaining -= delta;
        }

        stop.ThrowIfStopped();
        Logger.Info("Meridian Flip - Resuming tracking after passing the meridian.");
        telescopeMediator.SetTrackingEnabled(true);
    }

    private async Task<PierSideCheck> DoFlip(Coordinates target, int settleSeconds, PierSide pierSideBeforeFlip,
            bool useSideOfPier, SafetyPoliciesDto? safety, IProgress<ApplicationStatus> progress, MountStopWatch stop, CancellationToken token) {
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Flipping scope" });
        Logger.Info($"Meridian Flip - Flipping to RA: {target.RAString} Dec: {target.DecString} Epoch: {target.Epoch}");
        LogGuiderDecFlipSetting();
        // §58.9 Layer 2 — with the safety layers on, the flip slew runs under the watchdog (stall
        // detection + hard timeout + mid-slew fault detection); otherwise the plain awaited call.
        // The run's own token: the slew ends by itself at a stop of the mount, and a cancel would send that stop again.
        var flipSuccess = safety is { FlipSafetyEnabled: true }
            ? await FlipWithWatchdog(target, safety.ExpectedFlipSlewSeconds, token)
            : await telescopeMediator.MeridianFlip(target, token);
        if (!flipSuccess) {
            // The mount itself reported the flip slew did not succeed — fail loudly; resuming imaging on a
            // possibly-still-on-the-wrong-side mount risks an OTA collision (§58.9 Layer 2 intent).
            throw new InvalidOperationException("Meridian flip aborted: the mount reported the flip slew did not succeed.");
        }

        // §58.5 (#1589) — check the pier side as soon as the slew returns (the mediator refreshes its
        // cache before it returns), before anything re-centres, re-focuses or guides the mount.
        var pierSide = await VerifySideOfPier(pierSideBeforeFlip, useSideOfPier, safety, progress, stop.Token);

        // Post-flip-slew settle — let the mount mechanically settle before the recenter plate-solve. Distinct
        // from the final settle in the main body (which waits for guiding to re-converge); both use SettleTime.
        await Settle(settleSeconds, progress, stop.Token);

        await SynchronizeDome(progress, stop.Token);
        return pierSide;
    }

    /// <summary>#1589 — the guider flips its own calibration from the mount's pier side; the profile's
    /// "Meridian flip reverses Dec" (pushed to the guider) decides the Dec sign. Logged at each flip so a
    /// Dec runaway after a flip can be traced to it. Null = the guider keeps its own value.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A log line only: a profile-store fault while reading it must never fail the flip.")]
    private void LogGuiderDecFlipSetting() {
        try {
            var decFlip = profileStore?.GetGuiderAdvancedSettings()?.CalFlipRequiresDecFlip;
            Logger.Info($"Meridian Flip - The guider flips its calibration from the pier side; \"Meridian flip reverses Dec\" = {(decFlip is { } v ? v.ToString() : "the guider's own value")}.");
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Could not read the guider's Dec flip setting: {ex.Message}");
        }
    }

    internal const string DecModeBackToAutoTitle = "Dec guiding is back on Auto for the meridian flip";
    internal const string DecModeAutoNotTakenTitle = "The Guider did not take Dec guide mode Auto";
    internal const string DecModeOneWayTitle = "Dec is guided one way only";

    /// <summary>#2518 — once the mount has turned round, the same drift can need the other Dec pulse, which a one-way mode never
    /// sends. A mode Ara set goes to Auto, which is right on both sides, so it stays when the flip then fails; one that a person
    /// set, or that nobody knows who set, stays and gives a warning. Not under the run's token: a Stop here must not leave the
    /// guider on another mode than the profile.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store or guider fault here must not fail the flip. It is logged, and the person is told when the guider did not take the mode.")]
    private async Task LookAtOneWayDecMode() {
        Interlocked.Increment(ref _flipsStarted);
        try {
            if (profileStore is null) {
                return;
            }
            static string Way(string mode) => GuiderService.DecGuideModeFromGuider(mode) == "north" ? "North" : "South";
            if (OneWayDecMode.TakeBack(profileStore) is not { } was) {
                if (profileStore.GetPhd2Settings()?.DecGuideMode is { } kept && OneWayDecMode.Is(kept)) {
                    Logger.Warning($"Meridian Flip - Dec guide mode {Way(kept)} stays for the flip: Ara did not set it.");
                    await Notify(NotificationSeverity.Warning, DecModeOneWayTitle,
                        $"The guider's Dec guide mode is {Way(kept)}, and Ara left it so. After a meridian flip the same drift can need the other direction. "
                        + "If Dec drifts away after the flip, set Dec guide mode to Auto in Guider settings.");
                }
                return;
            }
            var way = Way(was);
            var taken = true;
            if (guider.GetReading().Connected) { // else its connect brings the profile's, also one that is under way
                try {
                    await guider.SendDecGuideModeAsync(CancellationToken.None);
                } catch (Exception ex) {
                    taken = false;
                    Logger.Warning($"Meridian Flip - The guider did not take Dec guide mode Auto: {ex.Message}");
                }
            }
            Logger.Info($"Meridian Flip - Dec guide mode {way}, which Ara had set, is back on Auto.");
            await Notify(taken ? NotificationSeverity.Info : NotificationSeverity.Warning, taken ? DecModeBackToAutoTitle : DecModeAutoNotTakenTitle,
                $"Ara had set the guider's Dec guide mode to {way} because of the mount's backlash. After a meridian flip the same drift can need the other direction, so Ara set it to Auto"
                + (taken ? " before the mount turns. It stays on Auto, also when the flip does not finish."
                    : " in the profile. The Guider did not take it: open Guider settings and press Apply."));
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Could not look at the Dec guide mode: {ex.Message}");
        }
    }

    /// <summary>#1589 — true when the guider must calibrate again after a flip: the profile says so, or nobody
    /// knows yet whether a flip reverses Dec on this mount. The guider then guesses "no", and on a mount where
    /// the answer is "yes" every Dec correction goes the wrong way (rig night 2026-12-15).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault must not fail the flip: the answer is then unknown, and a new calibration is right on every mount.")]
    private bool MustCalibrateAfterFlip(string guiderMode) {
        if (guiderMode == MeridianFlipPolicy.GuiderFull) {
            return true;
        }
        try {
            return profileStore?.GetGuiderAdvancedSettings() is { CalFlipRequiresDecFlip: null };
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Could not read whether a flip reverses Dec ({ex.Message}); calibrating the guider again.");
            return true;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Only used to learn the Dec direction: a guider fault here must never fail the flip. A Stop is rethrown.")]
    private async Task<GuiderCalibrationData?> ReadCalibration(CancellationToken token) {
        try {
            return await guider.GetCalibrationAsync(token);
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Could not read the guider's calibration: {ex.Message}");
            return null;
        }
    }

    /// <summary>The calibration the run guided on, when Ara saw it being measured on this side of the pier and the guider
    /// still holds it. Null otherwise: a calibration from the other side that the guider turned itself has the angles of
    /// a mount that keeps Dec, so a flip would learn the guider's own guess (rig night 2026-12-15: 99.9°/12.1°).</summary>
    private async Task<MeasuredGuiderCalibration?> ReadMeasuredBeforeFlip(CancellationToken token) {
        if (await ReadMeasured(token) is not { } measured || await ReadCalibration(token) is not { } held) {
            return null;
        }
        var mountSide = telescopeMediator.GetInfo().SideOfPier switch {
            PierSide.pierEast => "East",
            PierSide.pierWest => "West",
            _ => null,
        };
        return measured.MountSide is { } side && side == mountSide && MeridianFlipPolicy.IsStillThe(measured.Data, held) ? measured : null;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Only used to learn the Dec direction: a guider fault here must never fail the flip. A Stop is rethrown.")]
    private async Task<MeasuredGuiderCalibration?> ReadMeasured(CancellationToken token) {
        try {
            return await guider.GetMeasuredCalibrationAsync(token);
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Could not read the guider's measured calibration: {ex.Message}");
            return null;
        }
    }

    /// <summary>#1589 — the guider calibrated on both sides of the pier: compare the two, keep the answer in the
    /// profile and give it to the guider, so later flips need no new calibration. A value that is set already
    /// is never changed. Both have to be calibrations Ara saw being measured.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The flip worked and guiding is back: failing to keep the answer only means the next flip calibrates again. A Stop is rethrown.")]
    private async Task LearnDecDirection(MeasuredGuiderCalibration? measuredBefore, CancellationToken token) {
        try {
            if (profileStore?.GetGuiderAdvancedSettings() is not { CalFlipRequiresDecFlip: null }) {
                return;
            }
            var measuredAfter = await ReadMeasured(token);
            if (measuredBefore is null || measuredAfter is null || ReferenceEquals(measuredBefore, measuredAfter) || measuredBefore.MountSide == measuredAfter.MountSide) {
                Logger.Info("Meridian Flip - Ara did not see the pier side change and a calibration being measured on each side, so it does not learn whether a flip reverses Dec; the next flip calibrates again.");
                return;
            }
            var (before, after) = (measuredBefore.Data, measuredAfter.Data);
            var angles = string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"RA {before.XAngleDeg:0.#}° → {after.XAngleDeg:0.#}°, Dec {before.YAngleDeg:0.#}° → {after.YAngleDeg:0.#}°");
            if (MeridianFlipPolicy.FlipReversesDec(before, after) is not { } reverses) {
                Logger.Info($"Meridian Flip - The two calibrations do not say whether a flip reverses Dec ({angles}); the next flip calibrates again.");
                return;
            }
            // The guider first: the profile must not say "known" while the guider still has its own guess.
            try {
                await guider.SetFlipReversesDecAsync(reverses, token);
            } catch (SequenceEntityFailedException ex) {
                Logger.Warning($"Meridian Flip - The guider did not take \"Meridian flip reverses Dec\" ({ex.Message}); the next flip calibrates again.");
                return;
            }
            profileStore.PutGuiderAdvancedSettings(profileStore.GetGuiderAdvancedSettings() with { CalFlipRequiresDecFlip = reverses });
            Logger.Info($"Meridian Flip - Learned from this flip: \"Meridian flip reverses Dec\" = {reverses} ({angles}).");
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Could not keep the Dec direction learned from this flip: {ex.Message}");
        }
    }

    // Best-effort dome sync after the flip slew (§58.4). No-ops when no dome is connected (the common case);
    // a sync failure logs a warning and continues rather than failing the flip.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort post-flip dome sync: a dome driver fault must degrade to a warning + continue (the imaging payload doesn't depend on the dome being perfectly aligned this instant), not abort the flip. Cancellation is rethrown. CA1031's log-and-recover boundary applies.")]
    private async Task SynchronizeDome(IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (dome.GetReading() is not { Connected: true, CanSetAzimuth: true }) {
            return;
        }

        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Synchronizing dome" });
        try {
            if (domeFollower.IsFollowing) {
                Logger.Info("Meridian Flip - Waiting for the dome to synchronize to the scope.");
                await domeFollower.WaitForDomeSynchronization(token);
            } else {
                Logger.Info("Meridian Flip - Synchronizing the dome to the scope (following is disabled).");
                if (!await domeFollower.TriggerTelescopeSync(token)) {
                    Logger.Warning("Meridian Flip - Dome synchronization did not complete successfully. Moving on.");
                }
            }
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Dome synchronization did not complete successfully. Moving on.", ex);
        }
    }

    // §58.9 Layer 3 — the post-flip gate (owner decisions 2026-12-04, #1589): 5 solve tries back to back
    // (the wait between them is the profile's, 0 by default), and a solve more than 2° from the target stops
    // the flip at once.
    internal const int RecenterSolveTriesWithSafety = 5;
    internal const double RecenterSanityBoundDeg = 2.0;

    // Post-flip re-center via mandatory plate-solve + sync (§28 centering).
    //
    // With §58.9 safety OFF (or no server collaborators): best-effort — a failed centre logs +
    // continues (matches NINA), a stubborn solve doesn't abort an otherwise-good flip.
    //
    // With safety ON this is the Layer-3 verification gate: ONE centre with up to 5 solve tries and
    // a 2° bound that centering checks BEFORE it syncs or slews (checked after the centre, a wrong
    // solve had already been synced into the mount). A solve that says "you're 30° off" fails the flip
    // at once; 5 failed tries fail it too. Either way imaging does not resume — better to lose the rest
    // of the night than to image with a misaimed scope. NB the gate hardens the existing recenter step,
    // so it engages only when Recenter is enabled (the default): with Recenter off there is no solve to
    // verify — the §58.9 "plate-solve mandatory" presumes recenter-on.
    private async Task Recenter(Coordinates target, SafetyPoliciesDto? safety, IProgress<ApplicationStatus> progress, CancellationToken token) {
        Logger.Info("Meridian Flip - Re-centering after the flip.");
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Re-centering" });

        if (safety is not { FlipSafetyEnabled: true }) {
            var result = await centeringService.CenterOnTarget(target, null, progress, token);
            if (result == null || !result.Success) {
                // LOG at Warning (not Logger.Error): without the safety layers re-centering stays
                // best-effort and does not halt the flip (same log severity as the best-effort
                // dome sync). The §58.7 NOTIFICATION is deliberately a notch higher (Error): the
                // night continues on an unverified pointing, which the user should hear about
                // before the morning's subs turn out framed on nothing.
                Logger.Warning("Meridian Flip - Re-center after the flip failed. Continuing without it.");
                await Notify(NotificationSeverity.Error, "Post-flip re-center failed",
                    "The plate-solve re-center after the meridian flip failed" + StarsCause(result) + "; imaging continues on an "
                    + "unverified pointing. Enable the §58.9 flip-safety layers to make this a hard gate.");
            }
            return;
        }

        var options = new CenterOptions(Attempts: RecenterSolveTriesWithSafety, MaxSolveOffsetDeg: RecenterSanityBoundDeg);
        var verified = await centeringService.CenterOnTarget(target, options, null, progress, token);
        if (verified is OpenAstroAra.PlateSolving.CenteringSolveResult { OffsetRefused: true } refused) {
            if (refused.RefusedOffsetDeg is not { } offsetDeg) {
                Logger.Error("Meridian Flip - Layer-3 verification: the solve is far from where the mount points and a second frame did not confirm it. Not trusting it.");
                throw new InvalidOperationException(
                    "Post-flip check failed: the plate solve is far from where the mount points, and a second frame did not confirm it. Imaging will not resume on a pointing that may be wrong.");
            }
            Logger.Error($"Meridian Flip - Layer-3 verification: the solve says the scope is {offsetDeg:0.#}° from the target (bound {RecenterSanityBoundDeg}°). Not trusting it.");
            throw new InvalidOperationException(string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"Post-flip check failed: the plate solve says the scope is {offsetDeg:0.#}° from the target (more than {RecenterSanityBoundDeg:0}°). Imaging will not resume on a pointing that may be wrong."));
        }
        if (verified is { Success: false, Coordinates: not null }) {
            // The solves worked, but the scope was still off the target after centering's re-slews: the mount
            // did not settle (a sync it ignored, backlash), not a sky or focus problem.
            Logger.Error("Meridian Flip - Layer-3 verification: the solves worked but the scope never centred within the profile tolerance.");
            throw new InvalidOperationException(
                "Post-flip check failed: the plate solves worked, but the scope could not be centred on the target after repeated slews. Imaging will not resume on an unverified pointing.");
        }
        if (verified is not { Success: true, Coordinates: not null }) { // no coordinates = nothing verified
            Logger.Error($"Meridian Flip - Layer-3 verification: the re-center did not succeed after {RecenterSolveTriesWithSafety} solve tries.");
            throw new InvalidOperationException(
                $"Post-flip check failed: the plate solve did not succeed after {RecenterSolveTriesWithSafety} tries{StarsCause(verified)}. Imaging will not resume on an unverified pointing.");
        }
        Logger.Info($"Meridian Flip - Layer-3 verification passed: centred within the profile tolerance (bound {RecenterSanityBoundDeg}°).");
    }

    /// <summary>Text only: why the picture did not match the sky, when its stars say so. The tries and what a failed check
    /// does stay as they are.</summary>
    private static string StarsCause(OpenAstroAra.PlateSolving.PlateSolveResult? result) => result?.Stars switch {
        OpenAstroAra.PlateSolving.FrameStars.Blurred => " (the stars are blurred)",
        OpenAstroAra.PlateSolving.FrameStars.HardlyAny => " (hardly any stars in the picture)",
        _ => "",
    };

    /// <summary>The guide star for the new side. A pick that fails is not a failed flip: the guiding start
    /// that follows picks a star itself when none is chosen.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The flip itself worked and the guiding start that follows picks its own star: a guider fault here is logged and the start decides. A Stop is rethrown.")]
    private async Task SelectNewGuideStar(CancellationToken token) {
        Logger.Info("Meridian Flip - Selecting a new guide star.");
        try {
            await guider.AutoSelectGuideStarAsync(token);
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Warning($"Meridian Flip - Picking a guide star failed ({ex.Message}); the guiding start picks one itself.");
        }
    }

    /// <summary>One guiding start. It throws when the guider does not guide.</summary>
    private async Task ResumeAutoguider(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token) {
        Logger.Info(forceCalibration ? "Meridian Flip - Resuming the guider with a full recalibration." : "Meridian Flip - Resuming the guider.");
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = forceCalibration ? "Recalibrating the guider" : "Resuming guiding" });
        await guider.StartGuidingAsync(forceCalibration, progress, token);
    }

    /// <summary>#1716 — a plan that recalibrates: guide on a new calibration, or failing that on the earlier
    /// one while it still fits (#2360). It throws when neither gives guiding.</summary>
    private async Task RecalibrateAutoguider(IProgress<ApplicationStatus> progress, CancellationToken token) {
        Logger.Info("Meridian Flip - Resuming the guider on a new calibration, or on the earlier one.");
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Recalibrating the guider" });
        await guider.RecalibrateAndGuideAsync(progress, token);
    }

    /// <summary>#1589 — guiding comes back after a good flip, on every plan, and after Resume on a run whose
    /// flip left guiding down (<see cref="RestoreGuiding"/>). Null = guiding started. Otherwise why it did not,
    /// in plain words, or empty when the guider gave no reason.
    /// The guider is asked two times: a start that is refused, or that throws, is tried once more, as the
    /// Start Guiding step does (#1875). A plan that recalibrates (<paramref name="recalibrate"/>) makes its
    /// two asks inside <see cref="IGuiderPort.RecalibrateAndGuideAsync"/> (a new calibration, then the earlier
    /// one, or a new one again when that no longer fits), so after a no it is asked again only when the link
    /// dropped under it.
    /// A guider whose link dropped during the flip gets one wait for the link first
    /// (<see cref="WaitForTheGuiderLink"/>). Only a Stop is passed on as a cancel: any
    /// other cancel (a timeout inside the guider client) is a guider fault.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The flip itself worked: a guider fault of any kind here is guiding that did not come back (the run pauses, the mount keeps tracking), not a failed flip that parks the mount. A Stop is rethrown.")]
    private async Task<string?> GuidingRefusedAfterFlip(bool recalibrate, bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token) {
        string? reason = null;
        var waitedForTheLink = false;
        var pickStar = true;
        for (var attempt = 1; attempt <= 2; attempt++) {
            var askedTwoTimes = attempt == 2;
            try {
                if (!waitedForTheLink && !guider.GetReading().Connected) {
                    waitedForTheLink = true;
                    await WaitForTheGuiderLink(progress, token);
                    pickStar = true; // a new link: the guider program may have started again
                }
                if (pickStar) {
                    pickStar = false;
                    await SelectNewGuideStar(token);
                }
                await (recalibrate
                    ? RecalibrateAutoguider(progress, token)
                    : ResumeAutoguider(forceCalibration, progress, token));
                (var before, calibrationToLearnFrom) = (calibrationToLearnFrom, null);
                if (forceCalibration && !recalibrate) {
                    // Not after RecalibrateAndGuide: that may have put the earlier calibration back.
                    await LearnDecDirection(before, token);
                }
                return null;
            } catch (OperationCanceledException) when (token.IsCancellationRequested) {
                throw;
            } catch (SequenceEntityFailedException ex) when (ex is GuidingNotStartedException or EquipmentRefusedException { Cause: EquipmentRefusalCause.NotConnected }) {
                var notStarted = ex as GuidingNotStartedException;
                reason = notStarted is null ? ex.Message : notStarted.Reason;
                // A calibration that ran and failed, or a guider that was stopped, is not asked again.
                askedTwoTimes |= notStarted?.EndedForGood == true;
                // A plan that recalibrates was answered no on both of its asks, unless the link dropped under it.
                askedTwoTimes |= recalibrate && (waitedForTheLink || guider.GetReading().Connected);
            } catch (Exception ex) {
                Logger.Error("Meridian Flip - Starting guiding after the flip threw.", ex);
                reason = ex.Message;
            }
            token.ThrowIfCancellationRequested();
            if (askedTwoTimes) {
                break;
            }
            Logger.Warning($"Meridian Flip - The guider did not start guiding ({reason ?? "no reason given"}); trying once more.");
        }
        if (string.IsNullOrWhiteSpace(reason)) {
            if (!guider.GetReading().Connected) {
                return "the guider is not connected";
            }
            if (guider.WhyCalibrationNoLongerFits is null) {
                return string.Empty;
            }
        }
        return OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding.PlainReason(guider, reason);
    }

    /// <summary>The guider's link dropped during the flip: wait for it through the sequencer's own guider
    /// connect (<see cref="IGuiderPort.ConnectAsync"/>, as Connect Equipment does). That connect waits on the
    /// guider's recovery, which restarts the guider program and reconnects inside the profile's guider retry
    /// time (60 s unless changed), and never takes its place. The flight check's reconnect is the user's
    /// connect: it would end that recovery and dial once. A Stop ends the wait; the connect goes on alone.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A connect fault is a guider that is still not connected: the guiding start that follows answers no and the user is told. A Stop is rethrown.")]
    private async Task WaitForTheGuiderLink(IProgress<ApplicationStatus> progress, CancellationToken token) {
        Logger.Warning("Meridian Flip - The guider is not connected; waiting for it to reconnect before guiding starts again.");
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Waiting for the guider to reconnect" });
        try {
            await guider.ConnectAsync(CancellationToken.None).WaitAsync(token);
            Logger.Info("Meridian Flip - The guider reconnected.");
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (SequenceEntityFailedException ex) {
            Logger.Warning($"Meridian Flip - The guider did not reconnect: {ex.Message}.");
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Waiting for the guider to reconnect failed.", ex);
        }
    }

    /// <summary>The flip worked but guiding is down: alert, leave the run status saying what to do, and throw
    /// <see cref="GuidingNotRestoredException"/>. No safe rest: the mount flipped and keeps tracking. The
    /// trigger records the flip and pauses the run. After Resume the trigger starts guiding again before the
    /// next frame (<see cref="RestoreGuiding"/>), so the text says so.</summary>
    private async Task GuidingDidNotComeBack(string what, IProgress<ApplicationStatus> progress) {
        await NotifyCritical("Guiding did not come back after the flip",
            $"The mount flipped, but {what}. The run is paused awaiting your attention and the mount is still tracking. "
            + "Check the guider, then press Resume: Ara starts guiding again before the next frame.");
        // The closing empty report does not replace this, so the paused run keeps it as its status.
        progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Guiding did not come back after the flip — check the guider, then press Resume" });
        throw new GuidingNotRestoredException();
    }

    /// <summary>§58.4 step 3 — whether this flip re-focuses: the profile's meridian_refocus policy when the
    /// store is wired (the normal daemon), else the NINA profile's AutoFocusAfterFlip flag (legacy).</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The focuser temperature read is advisory for the drift decision; a device fault must not fail the flip.")]
    private (bool Refocus, string Reason) RefocusDecision(IMeridianFlipSettings settings, SafetyPoliciesDto? safety) {
        if (safety is null) {
            return settings.AutoFocusAfterFlip ? (true, "AutoFocusAfterFlip is enabled") : (false, "AutoFocusAfterFlip is off");
        }
        double? lastAutofocusTemperature = null;
        var points = imageHistory?.AutofocusPoints;
        if (points is { Count: > 0 }) {
            var last = points[points.Count - 1];
            lastAutofocusTemperature = double.IsFinite(last.Temperature) ? last.Temperature : double.NaN;
        }
        // No focuser (a manual-focus refractor, or one that is not connected): nothing to re-focus
        // with — whatever the policy says, the flip must not fail or run a sweep (review of #1320).
        bool focuserConnected;
        double? focuserTemperature = null;
        try {
            var info = focuser?.GetReading();
            focuserConnected = info?.Connected == true;
            focuserTemperature = info?.Temperature;
        } catch (Exception) {
            focuserConnected = false;
        }
        if (!focuserConnected) {
            return (false, "no focuser is connected");
        }
        return MeridianFlipPolicy.RefocusDecision(safety.MeridianRefocus, safety.MeridianRefocusTempThresholdC, lastAutofocusTemperature, focuserTemperature);
    }

    private static async Task Settle(int settleSeconds, IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (settleSeconds <= 0) {
            return;
        }
        Logger.Info($"Meridian Flip - Settling the scope for {settleSeconds}s.");
        var remaining = TimeSpan.FromSeconds(settleSeconds);
        while (remaining.TotalSeconds >= 1) {
            progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = $"Settling — {remaining:hh\\:mm\\:ss}" });
            var delta = await CoreUtil.Delay(1000, token);
            remaining -= delta;
        }
    }

    // §58.5 — verify the flip via side-of-pier by comparing the pier side read right after the flip slew
    // against the snapshot taken before it. An unknown pier side (before or after) can't verify anything and
    // only warns. An answer after the slew that is not a changed side is read again for a short time first (#1134): the
    // mount service reads the mount every 2 s and a driver answers from its own last poll, so the first answer can be older
    // than the slew's end. A look that gives no side (a lost read, a link that is down) proves nothing and clears no doubt:
    // the last side that was read decides.
    // One that stays unchanged means the mount likely didn't actually flip: with the §58.9
    // safety layers ON this is the Layer-2 HARD fail, before anything re-centres or guides the mount; with
    // them off the user is warned at once and the flip continues.
    // #1589 — a mount whose driver misreports the pier side is what "Use telescope side of pier" is for
    // (NINA's "Use Telescope Side Of Pier", the profile's UseSideOfPier). With it off nothing is compared:
    // the user said this mount's pier side cannot be trusted, and the trigger already flipped by time alone.
    // NINA has no after-flip pier-side check, so this is its behaviour; the flight check and the watchdog stay.
    // useSideOfPier is the switch as it was when the flip started.
    private async Task<PierSideCheck> VerifySideOfPier(PierSide pierSideBeforeFlip, bool useSideOfPier, SafetyPoliciesDto? safety,
            IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (!useSideOfPier) {
            Logger.Info("Meridian Flip - \"Use telescope side of pier\" is off for this profile; not checking the pier side after the flip slew.");
            return PierSideCheck.NotUsed;
        }
        var sideOfPier = telescopeMediator.GetInfo().SideOfPier;
        for (var look = 0; look < PierSideLooks && pierSideBeforeFlip != PierSide.pierUnknown
                && (sideOfPier == pierSideBeforeFlip || sideOfPier == PierSide.pierUnknown); look++) {
            progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Checking the pier side" });
            await Task.Delay(PierSidePollInterval, token);
            var seen = telescopeMediator.GetInfo().SideOfPier;
            sideOfPier = seen == PierSide.pierUnknown ? sideOfPier : seen;
        }
        if (sideOfPier == PierSide.pierUnknown || pierSideBeforeFlip == PierSide.pierUnknown) {
            Logger.Warning("Meridian Flip - The mount reports an unknown pier side; cannot verify the flip via side-of-pier. Continuing.");
            return PierSideCheck.Unknown;
        }
        if (sideOfPier != pierSideBeforeFlip) {
            Logger.Info($"Meridian Flip - Side-of-pier verified: {pierSideBeforeFlip} → {sideOfPier}.");
            return PierSideCheck.Changed;
        }
        if (safety is { FlipSafetyEnabled: true }) {
            throw new InvalidOperationException(
                $"The mount reports the same pier side ({sideOfPier}) after the flip slew as before it — the flip likely did not happen. " +
                "Ara did not re-center or restart guiding. If this mount misreports its pier side, turn off \"Use telescope side of pier\" (Settings → Unattended running).");
        }
        Logger.Warning($"Meridian Flip - The mount reports the same pier side ({sideOfPier}) after the flip slew as before it; the flip may not have actually happened. Continuing (some drivers misreport pier side).");
        await Notify(NotificationSeverity.Warning, "The mount may not have flipped",
            $"After the meridian flip slew the mount still reports the same pier side ({sideOfPier}). "
            + "Flip safety is off, so Ara continues; check that the scope is on the other side of the mount. "
            + "If this mount misreports its pier side, turn off \"Use telescope side of pier\" (Settings → Unattended running).");
        return PierSideCheck.Unchanged;
    }

    // ─── §58.9 Layer 1 — pre-flip flight check ─────────────────────────────────────────────────

    /// <summary>The Layer-1 flight check. Returns null when every gate passes, or a human-readable
    /// reason when the flip must not start. Checks, per the §58.9 spec: the predicted post-flip
    /// target altitude clears the site horizon floor; the mount is healthy (connected, not parked,
    /// tracking, not already slewing); and the required equipment is connected (camera always;
    /// guider for any meridian_guider_recal but "skip" — the legacy bool decides when the mode is
    /// absent; focuser only when meridian_refocus is "always", #1138) — with
    /// one §42.3 hot-reconnect attempt before giving up on a disconnected device. The spec's
    /// "predicted slew duration sane" gate has no Alpaca API to read an estimate from, so the
    /// profile's ExpectedFlipSlewSeconds stands in for it in the Layer-2 watchdog instead.</summary>
    private async Task<string?> PreFlipFlightCheck(Coordinates target, TimeSpan timeToFlip,
            IMeridianFlipSettings settings, SafetyPoliciesDto safety, CancellationToken token) {
        Logger.Info("Meridian Flip - Running the §58.9 pre-flip flight check.");

        // Endpoint prediction: the flip re-points at the same target from the other pier side, so
        // the question is "is the target still above the hard floor AT THE FLIP" — predicted at
        // now + timeToFlip, since PassMeridian can wait out tens of minutes and a target near the
        // floor keeps sinking through the wait. The site horizon altitude is the profile's floor
        // (§35/§36 semantics).
        // #2140 — Move Admission answers it (record 0026): the flip is bound by the position limits (the lowest altitude,
        // custom horizon included, and the counterweight), asked for the flip time. The clearance limit
        // was asked before this (ClearanceFlightCheck), because it binds the flip with flip safety off too.
        var site = profileStore!.GetSiteSettings();
        var predictedAlt = PredictedTargetAltitudeDeg(target, site.LatitudeDeg, site.LongitudeDeg, UtcNow() + timeToFlip);
        if (MoveAdmission.LimitRefusal(MoveAsker.MeridianFlip, profileStore, target, alignmentMode: null, logger: null, UtcNow() + timeToFlip) is { } limit) {
            return $"{limit.Message} At the flip the target would be past a limit ({limit.Cause.Token}): it should be skipped, not flipped to.";
        }

        var mount = telescopeMediator.GetInfo();
        if (!mount.Connected) {
            return "the mount is not connected.";
        }
        if (mount.AtPark) {
            return "the mount reports it is parked.";
        }
        if (mount.Slewing) {
            return "the mount reports it is already slewing.";
        }
        if (!mount.TrackingEnabled) {
            return "the mount is not tracking — a flip from an untracked state would slew to a stale position.";
        }

        // Required equipment, each with one §42.3 hot-reconnect attempt. Camera is always required
        // (imaging resumes after the flip); guider/focuser only when the flip flow will use them.
        // The guider is required whenever the recovery will bring it back (any mode but "skip" —
        // the #1138 mode alone decides; the legacy bool is only its wire mirror); the focuser only when
        // the policy insists on a re-focus.
        var recalGuider = MeridianFlipPolicy.GuiderPlan(safety).Required;
        if (await EnsureConnected(DeviceType.Camera, () => camera?.GetReading().Connected ?? false, token) is { } cameraFail) {
            return cameraFail;
        }
        if (recalGuider && await EnsureConnected(DeviceType.Guider, () => guider.GetReading().Connected, token) is { } guiderFail) {
            return guiderFail;
        }
        // The focuser is REQUIRED only when the policy insists on a re-focus ("always"); the default
        // if_temp_drifted re-focuses when it can and a rig with no focuser simply keeps its focus, so a
        // manual-focus refractor must not fail every flip (review of #1320).
        var mustRefocus = MeridianFlipPolicy.RefocusMode(safety.MeridianRefocus) == MeridianFlipPolicy.RefocusAlways;
        if (mustRefocus && await EnsureConnected(DeviceType.Focuser, () => focuser?.GetReading().Connected ?? false, token) is { } focuserFail) {
            return focuserFail;
        }

        Logger.Info($"Meridian Flip - Pre-flip flight check passed (predicted target altitude {predictedAlt:0.#}°).");
        return null;
    }

    /// <summary>How far from the target the mount may point and still count as on it: well clear of a night's drift, dithers
    /// and a pointing error, and the same degree Resume uses (SequencerService.PointsAway).</summary>
    private const double OnTargetDeg = 1;

    /// <summary>#1589 — the flip is timed by where the mount points, but it goes to the run's target. When the two are far
    /// apart (the mount was moved, or never reached the target) the target's own place decides: it must be past the
    /// meridian by the profile's minutes at the flip, as the mount is. A go-to to a target that has not crossed lands
    /// on the old side of the pier. Null = the flip may go there.</summary>
    private string? TargetPlaceCheck(Coordinates target, TimeSpan timeToFlip, IMeridianFlipSettings settings) {
        var mount = telescopeMediator.GetInfo();
        if (mount.Coordinates is not { } at) {
            return null; // the trigger asks for no flip on a mount whose position is unknown
        }
        var apart = (at - target).Distance.Degree;
        if (apart <= OnTargetDeg) {
            return null;
        }
        var pastMeridian = TelescopeService.HourAngleHours(target, mount.SiderealTime + timeToFlip.TotalHours);
        Logger.Warning(string.Create(System.Globalization.CultureInfo.InvariantCulture,
            $"Meridian Flip - The mount points {apart:0.#}° away from the run's target; the target's hour angle at the flip is {pastMeridian:0.##} h."));
        if (pastMeridian * 60 >= settings.MinutesAfterMeridian) {
            return null;
        }
        return string.Create(System.Globalization.CultureInfo.InvariantCulture,
            $"the mount points {apart:0.#}° away from the run's target, and that target is not far enough past the meridian to flip to. "
            + $"Check where the mount points, then press Resume: Ara goes back to the target first.");
    }

    /// <summary>#1589 — the clearance gate: with the profile's clearance limit on, the flip does not start when
    /// the target will be at or above the limit at the flip (predicted at now + <paramref name="timeToFlip"/>,
    /// as the horizon gate is). Returns null when the limit is off or the target stays under it. Nothing is
    /// touched before it, so the mount keeps its pre-flip state; <see cref="MountClearanceWatch"/> stops the
    /// tracking if the mount reaches the limit.</summary>
    private string? ClearanceFlightCheck(Coordinates target, TimeSpan timeToFlip, SafetyPoliciesDto? safety) {
        if (!MoveAdmission.Binds(MoveAsker.MeridianFlip, MoveKind.Slew, MoveRule.Clearance) // record 0026
                || ClearanceGuard.LimitDeg(safety) is not double limit || profileStore is null) {
            return null;
        }
        var site = profileStore.GetSiteSettings();
        var predictedAlt = PredictedTargetAltitudeDeg(target, site.LatitudeDeg, site.LongitudeDeg, UtcNow() + timeToFlip);
        if (!ClearanceGuard.Reached(predictedAlt, limit)) {
            return null;
        }
        return $"the target will be at {predictedAlt:0.#}° at the flip, at or above the {limit:0.#}° clearance limit, where the camera can reach the mount.";
    }

    /// <summary>Connected-or-reconnect gate for one required device: already connected → ok;
    /// otherwise dispatch a §42.3 hot-reconnect and poll until <see cref="ReconnectWait"/> runs
    /// out. Returns null when the device is (or comes back) connected, else the failure reason.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The reconnect dispatch is best-effort inside a pre-flight gate: a reconnector fault must yield a clean 'still disconnected' verdict (flip aborts safely), not an unhandled escape. CA1031's log-and-recover boundary applies.")]
    private async Task<string?> EnsureConnected(DeviceType type, Func<bool> isConnected, CancellationToken token) {
        if (isConnected()) {
            return null;
        }
        Logger.Warning($"Meridian Flip - Required device {type} is disconnected; attempting a §42.3 hot-reconnect before the flip.");
        try {
            var outcome = reconnector is null
                ? default
                : await reconnector.ReconnectAsync(type, token);
            if (outcome.Dispatched > 0) {
                var waited = TimeSpan.Zero;
                while (waited < ReconnectWait) {
                    await Task.Delay(ReconnectPollInterval, token);
                    waited += ReconnectPollInterval;
                    if (isConnected()) {
                        Logger.Info($"Meridian Flip - {type} reconnected after {waited.TotalSeconds:0}s.");
                        return null;
                    }
                }
            }
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            Logger.Error($"Meridian Flip - Hot-reconnect attempt for {type} failed.", ex);
        }
        return $"required device {type} is disconnected and could not be reconnected.";
    }

    /// <summary>The target's altitude (degrees) at <paramref name="atUtc"/> from the site — the
    /// Layer-1 endpoint prediction. Same spherical-trig path Tonight's Sky uses (one sky model).</summary>
    internal static double PredictedTargetAltitudeDeg(Coordinates target, double latDeg, double lonDeg, DateTimeOffset atUtc) {
        var lst = SiteAstrometry.LocalSiderealTimeDeg(atUtc, lonDeg);
        var hourAngle = (lst - target.RADegrees % 360.0 + 360.0) % 360.0;
        return SiteAstrometry.AltitudeFromHourAngleDeg(target.Dec, latDeg, hourAngle);
    }

    // ─── §58.9 Layer 2 — in-slew watchdog ──────────────────────────────────────────────────────

    /// <summary>Runs the flip slew under the Layer-2 watchdog: samples mount state every
    /// <see cref="WatchdogSampleInterval"/> while the slew is in flight, and aborts the slew
    /// (StopSlew + cancel) on a position stall (&#8805; <see cref="WatchdogStallWindow"/> with no
    /// RA/Dec movement) or a position that stays away (<see cref="FlipPositionWatch"/>), a mid-slew fault
    /// (mount drops Connected), or the hard timeout (min(3 × expected, <see cref="WatchdogHardCap"/>)). The
    /// pier-side-changed assertion runs separately in <see cref="VerifySideOfPier"/> as soon as the slew returns.</summary>
    private async Task<bool> FlipWithWatchdog(Coordinates target, int expectedSlewSeconds, CancellationToken token) {
        var expected = TimeSpan.FromSeconds(Math.Max(1, expectedSlewSeconds));
        var hardTimeout = TimeSpan.FromTicks(Math.Min(expected.Ticks * 3, WatchdogHardCap.Ticks));
        Logger.Info($"Meridian Flip - Watchdog armed: sample {WatchdogSampleInterval.TotalSeconds:0}s, stall window {WatchdogStallWindow.TotalSeconds:0}s, hard timeout {hardTimeout.TotalSeconds:0}s.");

        using var slewCts = CancellationTokenSource.CreateLinkedTokenSource(token);
        var flipTask = telescopeMediator.MeridianFlip(target, slewCts.Token);

        var elapsed = Stopwatch.StartNew();
        var position = new FlipPositionWatch(WatchdogStallWindow, WatchdogNoPositionLimit, line => Logger.Info("Meridian Flip - " + line));

        while (!flipTask.IsCompleted) {
            var finished = await Task.WhenAny(flipTask, Task.Delay(WatchdogSampleInterval, token));
            if (finished == flipTask) {
                break;
            }
            token.ThrowIfCancellationRequested();

            var info = telescopeMediator.GetInfo();
            if (!info.Connected) {
                return await AbortWatchedSlew(flipTask, slewCts, "the mount dropped its connection mid-slew");
            }
            if (position.Observe(info, elapsed.Elapsed) is { } fault) {
                return await AbortWatchedSlew(flipTask, slewCts, fault);
            }
            if (elapsed.Elapsed >= hardTimeout) {
                return await AbortWatchedSlew(flipTask, slewCts,
                    $"the flip slew exceeded its hard timeout of {hardTimeout.TotalSeconds:0}s");
            }
        }

        return await flipTask;
    }

    /// <summary>Watchdog abort path: stop the slew, cancel the flip call, observe its outcome so
    /// nothing goes unobserved, then throw the watchdog's reason (the flip failure).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Draining the cancelled flip task: it may end with OCE or any driver exception — all superseded by the watchdog's own diagnosis, which is thrown instead. CA1031's fail-safe boundary applies.")]
    private async Task<bool> AbortWatchedSlew(Task<bool> flipTask, CancellationTokenSource slewCts, string reason) {
        Logger.Error($"Meridian Flip - Watchdog abort: {reason}. Issuing StopSlew.");
        try {
            telescopeMediator.StopSlew();
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - StopSlew during the watchdog abort also failed.", ex);
        }
        await slewCts.CancelAsync();
        try {
            await flipTask;
        } catch (Exception) {
            // Expected: the cancelled/aborted flip call unwinds however the driver ends it. The
            // watchdog's diagnosis below is the truth worth reporting.
        }
        throw new InvalidOperationException($"Meridian flip aborted by the §58.9 watchdog: {reason}.");
    }

    // §58.9 Layer 4 — bound the park wait so a wedged park can't hang the failure path forever.
    private const int ParkTimeoutSeconds = 90;

    /// <summary>§58.9 Layer 4 — put the mount in the safest reachable state after a flip failure:
    /// park when <c>CanPark</c> (the safest possible position, bounded by
    /// <see cref="ParkTimeoutSeconds"/>), else stop tracking where the abort caught it. Every step
    /// is best-effort — this runs from the failure path and must never throw. Returns a one-line
    /// description of what was actually done, for the notification.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The safe-rest path runs from the failure handler: a park/tracking-stop fault must degrade to the next-safest action and a truthful message, never mask the original flip fault. CA1031's fail-safe boundary applies.")]
    private async Task<string> SafeRest(IProgress<ApplicationStatus> progress) {
        // Stop the guider FIRST, unconditionally — the failure may have landed after the resume
        // step (a failure in the final settle does), and PHD2 corrections on a mis-aimed scope
        // drift it further. Spec Layer 4 lists "guider stopped" as part of the rest state, so this
        // must hold for every path into it.
        try {
            if (guider.GetReading().Connected) {
                Logger.Info("Meridian Flip - Safe rest: stopping the guider.");
                await StopAutoguider(CancellationToken.None);
            } else {
                guiderLine = GuiderNotConnected;
            }
        } catch (Exception ex) {
            guiderLine = GuiderNotStopped;
            Logger.Error("Meridian Flip - Safe rest: stopping the guider failed.", ex);
        }

        TelescopeInfo mount;
        try {
            mount = telescopeMediator.GetInfo();
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Safe rest: reading the mount state failed; no park/tracking action taken.", ex);
            return "the mount state could not be read — no park or tracking change was possible.";
        }

        // Distinguish "this mount has no park capability" from "the park ATTEMPT failed" — the
        // returned line lands in the Critical notification an operator reads to diagnose an
        // unattended incident, so it must say which one actually happened.
        var parkAttemptFailed = false;
        if (mount.CanPark && !mount.AtPark) {
            try {
                Logger.Info("Meridian Flip - Safe rest: parking the mount.");
                progress.Report(new ApplicationStatus { Source = "MeridianFlip", Status = "Parking (safe rest)" });
                using var parkCts = new CancellationTokenSource(TimeSpan.FromSeconds(ParkTimeoutSeconds));
                if (await telescopeMediator.ParkTelescope(progress, MoveAsker.MeridianFlip, parkCts.Token)) {
                    return "the mount was parked.";
                }
                parkAttemptFailed = true;
                Logger.Error("Meridian Flip - Safe rest: the park command reported failure; stopping tracking instead.");
            } catch (Exception ex) {
                parkAttemptFailed = true;
                Logger.Error("Meridian Flip - Safe rest: parking failed; stopping tracking instead.", ex);
            }
        }

        try {
            telescopeMediator.SetTrackingEnabled(false);
            if (mount.AtPark) {
                return "the mount was already parked.";
            }
            return parkAttemptFailed
                ? "the park attempt failed — tracking was stopped instead; check the mount."
                : "the mount cannot park — tracking was stopped where the abort caught it.";
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Safe rest: stopping tracking also failed.", ex);
            return "parking and stopping tracking both failed — check the mount.";
        }
    }

    /// <summary>§58.8 — on a profile with no confirmed flip, announce the flip and wait out the
    /// proceed-on-timeout window. The user's "no" is stopping the sequence during the window
    /// (cancellation propagates). It writes nothing (#1589): the window is no consent, so every
    /// flip announces until the user confirms a completed one. No-ops without the profile store
    /// (legacy construction) or once confirmed.
    /// <paramref name="timeToFlip"/>, the wait for the meridian, comes after the window: on 2026-12-15 the alert said
    /// "starts in 60 s" and the mount moved 10 min 36 s later, so every number here counts to the mount's move.</summary>
    private async Task AnnounceUnconfirmedFlip(SafetyPoliciesDto? safety, TimeSpan timeToFlip, IProgress<ApplicationStatus> progress, CancellationToken token) {
        if (!FlipsUnconfirmed(safety)) {
            return;
        }
        Logger.Info($"Meridian Flip - This profile's flips are not confirmed (§58.8): announcing, then proceeding in {FirstFlipConfirmWait.TotalSeconds:0}s unless the sequence is stopped. The mount moves {Spoken(FirstFlipConfirmWait + timeToFlip)} from now.");
        await NotifyCritical("Meridian flip not confirmed on this profile",
            $"This profile's meridian flips are not confirmed yet. The mount moves in {(timeToFlip > TimeSpan.Zero ? "about " : string.Empty)}{Spoken(FirstFlipConfirmWait + timeToFlip)}. "
            + "Stop the run before then if the scope could hit the mount. "
            + "Confirm a completed flip in Settings → Unattended running → When to stop.");
        // #1783 — report the countdown so the run status shows the wait, not the last exposure.
        var remaining = FirstFlipConfirmWait;
        while (remaining > TimeSpan.Zero) {
            var left = (int)Math.Ceiling((remaining + timeToFlip).TotalSeconds);
            progress.Report(new WaitStatus {
                Source = WaitSource,
                Status = string.Create(CultureInfo.InvariantCulture, $"{FirstFlipWaitText} {left / 60}:{left % 60:00}"),
                SecondsLeft = left,
                Unconfirmed = true,
            });
            var step = remaining < TimeSpan.FromSeconds(1) ? remaining : TimeSpan.FromSeconds(1);
            await Task.Delay(step, token); // a Stop or an Abort: the flip's own end takes the wait off the run status
            remaining -= step;
        }
    }

    private bool FlipsUnconfirmed(SafetyPoliciesDto? safety) => profileStore is not null && safety is { FirstFlipConfirmed: false };

    /// <summary>"60 s", "10 min 36 s": seconds alone up to a minute and a half.</summary>
    private static string Spoken(TimeSpan time) {
        var s = (int)Math.Ceiling(time.TotalSeconds);
        return s <= 90 ? string.Create(CultureInfo.InvariantCulture, $"{s} s") : string.Create(CultureInfo.InvariantCulture, $"{s / 60} min {s % 60} s");
    }

    /// <summary>#1589 — record a flip that ran to the end on a profile with no confirmed flip, so the
    /// user can confirm it (POST /profile/safety/first-flip/confirm), and ask them to. Never confirms.
    /// <paramref name="pierSide"/> is what the side-of-pier check read: only <c>Changed</c> records a
    /// pier-side change; unknown, unchanged (flip safety off) or not used asks the user to check by eye.
    /// Re-checked under the store lock, so a confirm made during the flip is not undone.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Recording the completed flip is best-effort: a briefly-unwritable profile file must not fail a flip that worked — the only cost is that the user has no flip to confirm until the next one. CA1031's log-and-recover boundary applies.")]
    private async Task RecordCompletedFlip(SafetyPoliciesDto? safety, PierSideCheck pierSide) {
        if (profileStore is null || safety is null || safety.FirstFlipConfirmed) {
            return;
        }
        var pierSideChanged = pierSide == PierSideCheck.Changed;
        SafetyPoliciesDto recorded;
        try {
            var completed = UtcNow();
            recorded = profileStore.UpdateSafetyPolicies(current => current.FirstFlipConfirmed
                ? null
                : current with { FirstFlipCompletedUtc = completed, FirstFlipPierSideChanged = pierSideChanged });
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Recording the completed flip failed; there is no flip to confirm until the next one.", ex);
            return;
        }
        if (recorded is not { FirstFlipConfirmed: false, FirstFlipCompletedUtc: not null }) {
            return;
        }
        Logger.Info($"Meridian Flip - Recorded the completed flip for the user to confirm (pier side: {pierSide}).");
        await Notify(NotificationSeverity.Warning, "Confirm this profile's meridian flip",
            "The meridian flip completed. "
            + (pierSide switch {
                PierSideCheck.Changed => "The mount reported its pier side changed. ",
                PierSideCheck.Unchanged => "The mount reported the same pier side as before the flip, so check by eye. ",
                PierSideCheck.NotUsed => "\"Use telescope side of pier\" is off for this profile, so check by eye. ",
                _ => "The mount did not report its pier side, so check by eye. ",
            })
            + "If the scope cleared the mount and the tripod, and frames and guiding came back, confirm the flip in "
            + "Settings → Unattended running → When to stop. Until you do, every flip alerts you at least 60 s before the mount moves. "
            + "If Dec ran away after the flip, change the guider's \"Meridian flip reverses Dec\" for this mount and watch the next flip.");
    }

    /// <summary>Best-effort critical notification (§58.9 → §35.5 alarm on connected WILMA
    /// devices). Swallows its own failure — alerting must never mask the flip fault itself.</summary>
    private Task NotifyCritical(string title, string message) =>
        Notify(NotificationSeverity.Critical, title, message);

    /// <summary>§58.7 — best-effort flip notification at any severity (Critical = the §35.5
    /// alarm-worthy failures; Error = the "continuing degraded" paths an unattended user must
    /// hear about come morning). Swallows its own failure — alerting must never mask the flip
    /// fault itself.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification publish is best-effort from failure paths: a notification-store fault must not mask the flip failure being reported. CA1031's log-and-recover boundary applies.")]
    private async Task Notify(NotificationSeverity severity, string title, string message) {
        if (notifications is null) {
            return;
        }
        try {
            await notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: UtcNow(),
                Severity: severity,
                Category: NotificationCategory.Safety,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: "meridian_flip",
                RelatedEntityId: null), CancellationToken.None);
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Publishing the flip notification failed.", ex);
        }
    }

    // Re-enable tracking on a failure/cancellation so the mount keeps its target instead of drifting. Swallows
    // its own failure — this runs from a catch block and must not mask the original fault.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Cleanup boundary called from catch blocks: re-enabling tracking can itself throw a driver/HTTP exception, which must be logged and swallowed so it doesn't mask the original flip fault being handled. CA1031's log-and-recover boundary applies.")]
    private void TryRestoreTracking() {
        try {
            telescopeMediator.SetTrackingEnabled(true);
        } catch (Exception ex) {
            Logger.Error("Meridian Flip - Re-enabling tracking after a flip error also failed.", ex);
        }
    }
}
