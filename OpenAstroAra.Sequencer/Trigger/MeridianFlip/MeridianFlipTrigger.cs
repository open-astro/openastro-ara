#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using Newtonsoft.Json;
using System;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// §58 meridian-flip trigger. Re-ported headless from NINA: the decision logic (<see cref="ShouldTrigger"/>
    /// + flip-time computation) is intact and depends only on <see cref="ITelescopeMediator"/> + the profile's
    /// <c>MeridianFlipSettings</c>; the WPF <c>MeridianFlipVM</c> orchestration it used to call is replaced by
    /// the headless <see cref="IMeridianFlipExecutor"/> seam (the §58.4 recovery sequence, its own sub-PR).
    /// </summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class MeridianFlipTrigger : SequenceTrigger, IMeridianFlipTrigger, IValidatable {
        private readonly IProfileService profileService;
        private readonly ITelescopeMediator telescopeMediator;
        private readonly IMeridianFlipExecutor executor;

        // Dedup state: written in Execute, read in ShouldTrigger. No synchronization — the sequence engine
        // runs a trigger on a single sequential flow (Run() awaits Execute(); ShouldTrigger is called between
        // items), so these never overlap for one instance. Revisit if trigger evaluation ever goes concurrent.
        private DateTime lastFlipTime = DateTime.MinValue;
        // #1597 — written on the run's flow, read by the run status on another thread.
        private volatile bool _flipping;
        private double _nextItemSeconds;
        private Coordinates? lastFlipCoordinates;
        // #1134 — where the mount pointed when a boundary last found it on the west side before the meridian; null once it flipped.
        private Coordinates? _westBeforeMeridian;
        // #2356 — the same for a pier side that decides nothing (switched off, or not reported): where a boundary last found
        // the target before the meridian, or the mount service did and the mount only followed the sky since. Null once it flipped,
        // once the mount is at another target, or once it says it is on the east side.
        private Coordinates? _beforeMeridianByTime;
        // #1589 — a flip failed and the run waits for the user. Until the mount is found connected, unparked
        // and tracking again no frame is taken: the trigger pauses the run again instead of skipping the
        // parked mount. Set and cleared on the run's flow, read by Resume on a request thread. Each
        // target's trigger keeps its own (a clone and a new parent start with none).
        private volatile bool _flipOwed;
        private volatile bool _parkedByFailedFlip;
        // #1589 — the flip worked but guiding did not come back, and the run waits for the user. The mount
        // stays tracking on the new side, but a park while the run waits (the unattended shutdown, the user,
        // the weather reaction) must not let the frames that follow be exposed on a mount at rest: until the
        // mount is found connected, unparked and tracking, the trigger pauses the run again. No flip is owed.
        // Set again each time guiding owed after a Resume does not start (BringGuidingBack): that pause is
        // the same wait, and "Do not resume guiding", which its alert offers, must not open it on a parked mount.
        private volatile bool _guidingLostAfterFlip;
        // #1589 — this trigger's flip stopped the guider on a guided run and the run paused before guiding
        // came back. After Resume the trigger brings guiding back before the next frame, or the run waits
        // again. Each target's trigger keeps its own, like the flip it owes.
        private volatile bool _guidingOwed;
        // What ShouldTrigger found for the Execute that follows it on the same flow: no flip is due, only
        // guiding is owed. Execute reads it once. This handoff holds only because the engine's RunTriggers
        // (SequenceContainer) is the one caller of ShouldTrigger and calls Execute straight after it on the
        // same flow. Anything else that wants the answer (Resume, a forecast, a status read) calls FlipDueNow,
        // which leaves this field alone; a new caller of ShouldTrigger must not, or Execute reads its answer.
        private bool _onlyGuidingIsOwed;
        // #2406 — the same handoff from FlipDueBefore: where the go-to that comes next takes the mount. The step that asked for the
        // person runs again after the flip, so the plan names no target for where the mount stands meanwhile.
        private Coordinates? _nextGoTo;
        // #2355 — the same handoff: no flip yet, the person is asked first, because nobody knows on which side the mount is.
        private bool _askAboutTheSide;
        // The person was asked, so their Resume is the go for the flip routine.
        private volatile bool _askedAboutTheSide;

        private const string SideInDoubtLine = "Ara cannot tell if the mount made its meridian flip. Check that the mount can move freely, then press Resume: Ara flips it before the next frame";

        public MeridianFlipTrigger(IProfileService profileService, ITelescopeMediator telescopeMediator, IMeridianFlipExecutor executor) : base() {
            this.profileService = profileService;
            this.telescopeMediator = telescopeMediator;
            this.executor = executor;
        }

        protected MeridianFlipTrigger(MeridianFlipTrigger cloneMe) : this(cloneMe.profileService, cloneMe.telescopeMediator, cloneMe.executor) {
            // Dedup state (lastFlipTime/lastFlipCoordinates) is intentionally NOT copied — a fresh clone starts
            // with no flip history so it evaluates the next flip on its own merits.
            CopyMetaData(cloneMe);
            RecalibrateGuider = cloneMe.RecalibrateGuider;
        }

        public override object Clone() {
            return new MeridianFlipTrigger(this);
        }

        /// <summary>#1716: set by Simple Mode plans: guiding comes back on a new calibration.</summary>
        [JsonProperty]
        public bool RecalibrateGuider { get; set; } = false;

        private IList<string> _issues = new List<string>();

        public IList<string> Issues {
            get => _issues;
            set {
                _issues = ImmutableList.CreateRange(value);
                RaisePropertyChanged();
            }
        }

        private DateTime _latestFlipTime;
        private DateTime _earliestFlipTime;

        public virtual double MinutesAfterMeridian {
            get => profileService.ActiveProfile.MeridianFlipSettings.MinutesAfterMeridian;
            set { }
        }

        public virtual double PauseTimeBeforeMeridian {
            get => profileService.ActiveProfile.MeridianFlipSettings.PauseTimeBeforeMeridian;
            set { }
        }

        public virtual double MaxMinutesAfterMeridian {
            get => profileService.ActiveProfile.MeridianFlipSettings.MaxMinutesAfterMeridian;
            set { }
        }

        public virtual bool AutoFlip {
            get => profileService.ActiveProfile.MeridianFlipSettings.AutoFlip;
            set { }
        }

        public virtual bool UseSideOfPier {
            get => profileService.ActiveProfile.MeridianFlipSettings.UseSideOfPier;
            set { }
        }

        public virtual DateTime LatestFlipTime {
            get => _latestFlipTime;
            protected set {
                _latestFlipTime = value;
                RaisePropertyChanged();
            }
        }

        public virtual DateTime EarliestFlipTime {
            get => _earliestFlipTime;
            protected set {
                _earliestFlipTime = value;
                RaisePropertyChanged();
            }
        }

        public virtual double TimeToMeridianFlip {
            get => telescopeMediator.GetInfo().TimeToMeridianFlip;
            set { }
        }

        public bool FlipOwed => _flipOwed;

        public bool ParkedByFailedFlip => _flipOwed && _parkedByFailedFlip;

        public bool GuidingLostAfterFlip => _guidingLostAfterFlip;

        public bool AsksAboutTheSide => _askedAboutTheSide && telescopeMediator.GetInfo().SideInDoubt;

        public (TimeSpan Before, TimeSpan After)? MeridianPause =>
            PauseTimeBeforeMeridian != 0
                ? (TimeSpan.FromMinutes(PauseTimeBeforeMeridian), TimeSpan.FromMinutes(MinutesAfterMeridian))
                : null;

        public async Task<bool> StopGuidingBeforeMountMove(CancellationToken token) {
            if (await executor.StopGuidingBeforeMountMove(token)) {
                // Stopped for Ara's own move: guiding is owed, also on a run whose flip found the guider idle.
                _guidingOwed = true;
                return true;
            }
            return false;
        }

        /// <summary>#1589 — why a mount cannot take frames after a failed flip, in words for the user; null when
        /// it is connected, unparked and tracking. Home and an unknown flip time are not rest states: NINA's
        /// rule (skip the evaluation) is kept for them.</summary>
        public static string? FailedFlipRestLine(TelescopeInfo info) {
            ArgumentNullException.ThrowIfNull(info);
            if (!info.Connected) {
                return "The mount is not connected after the failed meridian flip. Connect it, then press Resume";
            }
            if (info.AtPark) {
                return "The mount is still parked after the failed meridian flip. Unpark it and point it at your target, then press Resume";
            }
            if (!info.TrackingEnabled) {
                return "The mount is not tracking after the failed meridian flip. Check it and point it at your target, then press Resume";
            }
            return null;
        }

        /// <summary>#1589 — why a mount cannot take frames while the run waits after guiding did not come back
        /// from a flip that worked, in words for the user; null when it is connected, unparked and tracking.</summary>
        public static string? GuidingLostRestLine(TelescopeInfo info) {
            ArgumentNullException.ThrowIfNull(info);
            if (!info.Connected) {
                return "The mount is not connected. Connect it and point it at your target, then press Resume";
            }
            if (info.AtPark) {
                return "The mount was parked while the run waited. Unpark it and point it at your target, then press Resume";
            }
            if (!info.TrackingEnabled) {
                return "The mount is not tracking. Check it and point it at your target, then press Resume";
            }
            return null;
        }

        /// <summary>Arms the run's pause gate as awaiting the user, with <paramref name="line"/> on the run
        /// status when there is one. False when no gate is wired (a standalone container).
        /// <paramref name="noClock"/>: a person stopped the mount and is there, so no unattended-shutdown clock starts.</summary>
        private bool PauseAwaitingUser(ISequenceContainer context, IProgress<ApplicationStatus> progress, string? line, out ISequenceRootContainer? root, bool noClock = false) {
            root = ItemUtility.GetRootContainer(this.Parent) ?? ItemUtility.GetRootContainer(context);
            if ((root as IPauseGateHost)?.PauseGate is not { } gate) {
                return false;
            }
            if (line is not null) {
                progress.Report(new ApplicationStatus { Status = line });
            }
            gate.RequestPause(noClock ? PauseKind.Prompt : PauseKind.AwaitingUser);
            return true;
        }

        public override async Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (ItemUtility.GetPauseGate(context)?.HoldsAfterMountStop() == true) {
                return; // #2067 — a person stopped the mount while this trigger was asked; it is asked again after Resume
            }
            var onlyGuidingIsOwed = _onlyGuidingIsOwed && _guidingOwed;
            _onlyGuidingIsOwed = false;
            var nextGoTo = _nextGoTo;
            _nextGoTo = null;
            if (_askAboutTheSide) {
                // The meridian watch then stops the tracking and the guiding, as for every plan that waits for a person near the meridian.
                (_askAboutTheSide, _askedAboutTheSide) = (false, true);
                Logger.Warning($"Meridian Flip - {SideInDoubtLine}. Pausing the sequence awaiting user attention.");
                if (PauseAwaitingUser(context, progress, SideInDoubtLine, out var askedRoot)) {
                    return;
                }
                _ = askedRoot?.Interrupt();
                throw new InvalidOperationException(SideInDoubtLine);
            }
            if (_flipOwed && FailedFlipRestLine(telescopeMediator.GetInfo()) is { } stillAtRest) {
                // #1589 — ShouldTrigger sent the run here because the failed flip left the mount at rest and
                // it still is. The executor is not asked (it would only refuse): the run waits for the user
                // again, and says why.
                Logger.Error($"Meridian Flip - {stillAtRest}. Pausing the sequence awaiting user attention again.");
                if (PauseAwaitingUser(context, progress, stillAtRest, out var heldRoot)) {
                    return;
                }
                _ = heldRoot?.Interrupt();
                throw new InvalidOperationException(stillAtRest);
            }
            if (_guidingLostAfterFlip && GuidingLostRestLine(telescopeMediator.GetInfo()) is { } atRestAfterGuidingLoss) {
                // #1589 — the mount was put to rest while the run waited for guiding: the flip is done, so the
                // executor is not asked. The run waits for the user again, and says why.
                Logger.Error($"Meridian Flip - {atRestAfterGuidingLoss}. Pausing the sequence awaiting user attention again.");
                if (PauseAwaitingUser(context, progress, atRestAfterGuidingLoss, out var heldRoot)) {
                    return;
                }
                _ = heldRoot?.Interrupt();
                throw new InvalidOperationException(atRestAfterGuidingLoss);
            }
            if (onlyGuidingIsOwed) {
                await BringGuidingBack(context, progress, token);
                return;
            }
            // The block this flip runs in names the target, also in the plans Ara's client builds (no deep-sky container).
            var target = nextGoTo ?? ItemUtility.RetrieveTargetCoordinates(context);
            if (target == null) {
                target = telescopeMediator.GetCurrentPosition();
                Logger.Warning("No target information available for flip. Taking current telescope coordinates instead for the flip.");
            }
            if (target != null && target.RA == 0 && target.Dec == 0) {
                // RA 0h / Dec 0° is almost always a never-filled default — but it is also a real
                // spot on the sky (the vernal equinox). Trust it when the mount is actually
                // pointing there (within 1°); otherwise substitute the current position, the
                // inherited NINA heuristic for an unset target.
                var current = telescopeMediator.GetCurrentPosition();
                if (current != null && (target - current).Distance.Degree <= 1) {
                    Logger.Info("Meridian Flip - Target is RA 0h / Dec 0° and the mount is pointing there; treating it as a real vernal-equinox target.");
                } else {
                    target = current;
                    Logger.Warning("Target coordinates are all zero. Most likely not intended. Taking current telescope coordinates instead for the flip.");
                }
            }

            if (target == null) {
                // No target from the context AND the mount returned no current position (it can disconnect in
                // the window between ShouldTrigger and Execute). THROW rather than return: silently continuing
                // un-flipped carries the same OTA-collision risk the throwing placeholder guards against, so
                // the sequence must halt (Run() catches this → FAILED + failure event).
                Logger.Error("Meridian Flip - No target coordinates available (telescope returned none). Cannot flip safely.");
                throw new InvalidOperationException("Meridian flip aborted: no target coordinates available (telescope returned none).");
            }

            // Snapshot the time-to-flip ONCE (the mount can start reporting NaN between ShouldTrigger and
            // Execute). Without this guard CalculateMinimumTimeRemaining → TimeSpan.FromHours(NaN) throws a
            // confusing OverflowException; fail with a clear, intentional safety error instead.
            var beforeFlip = telescopeMediator.GetInfo();
            var timeToMeridian = beforeFlip.TimeToMeridianFlip;
            if (double.IsNaN(timeToMeridian)) {
                Logger.Error("Meridian Flip - Telescope reports an unknown (NaN) time to meridian flip during Execute. Cannot flip safely.");
                throw new InvalidOperationException("Meridian flip aborted: unknown (NaN) time to meridian flip.");
            }

            var timeToFlip = TimeUntilTheMountsPlaceCanFlip(timeToMeridian);
            // A go-to that comes next can lead back before the meridian (the mount never got to its target): then the flip waits longer.
            if (TimeUntilTargetCanFlip(target, beforeFlip) is { } targetsOwn && (nextGoTo is not null || targetsOwn < timeToFlip)) {
                timeToFlip = targetsOwn;
            }

            // #2449 — Resume, a centering or a go-to stopped the guider, so the flip finds it stopped. It comes back the flip's way.
            // The run owes it too until then: when this block is skipped, its next light starts it.
            // Not before a go-to: that stops the guider again, and it or the next light starts it.
            _guidingOwed |= nextGoTo is null && OwedGuiding.IsOwedBy(context);
            bool success;
            var mountFlipped = false;
            _flipping = true;
            try {
                success = RecalibrateGuider
                    ? await executor.MeridianFlip(target, timeToFlip, recalibrateGuider: true, progress, token)
                    : await executor.MeridianFlip(target, timeToFlip, progress, token);
            } catch (GuidingNotRestoredException) {
                // #1716: the mount did flip, so record it; a resume inside the window must not flip it again
                // (the record is read with side of pier off, and with it on while the mount reports no side).
                lastFlipTime = DateTime.Now;
                lastFlipCoordinates = target;
                _beforeMeridianByTime = null;
                TellTheOtherTriggers(context, target);
                success = false;
                mountFlipped = true;
                _guidingLostAfterFlip = true;
            } finally {
                _flipping = false;
            }
            if (!success) {
                // A failed flip must not continue un-flipped — by the next ShouldTrigger the mount may be past
                // its flip window, the very OTA-collision risk the design guards against. §58.12: instead of
                // failing the whole run, arm the pause gate as AwaitingUser so the engine suspends before the
                // next instruction and the user can resume once the rig is sorted (the resumed run re-evaluates
                // this trigger fresh at the next boundary, so the flip is re-attempted — including its §58.9
                // flight check). The executor has already put the mount in safe rest and fired the Critical
                // notification. (lastFlipTime is left unset so the dedup guard wouldn't suppress a retry.)
                Logger.Error("Meridian Flip - The flip executor reported failure.");
                // #1589 — the flip is owed until the mount is found fit for frames again (ShouldTrigger). Not
                // when only guiding failed: the mount did flip. When the failure left the mount at rest the
                // run status says so in plain words; otherwise the executor's own line (a refusal) stays.
                string? atRest = null;
                // The run was guided and guiding is down: owed until it is back (BringGuidingBack).
                _guidingOwed |= mountFlipped || executor.GuidingLeftStopped;
                if (!mountFlipped) {
                    var afterFlip = telescopeMediator.GetInfo();
                    _parkedByFailedFlip = !beforeFlip.AtPark && afterFlip.AtPark;
                    _flipOwed = true;
                    _guidingLostAfterFlip = false;
                    atRest = !afterFlip.Connected ? "The meridian flip failed and the mount is not connected. Connect it, then press Resume"
                        : afterFlip.AtPark ? "The meridian flip failed and the mount was parked. Check the mount, then press Resume"
                        : !afterFlip.TrackingEnabled ? "The meridian flip failed and the mount's tracking was stopped. Check the mount, then press Resume"
                        : null;
                }
                if (PauseAwaitingUser(context, progress, atRest, out var root, noClock: executor.MountStoppedByPerson)) {
                    Logger.Error("Meridian Flip - Pausing the sequence awaiting user attention (§58.12).");
                    return;
                }
                // No gate wired (standalone container) — a bare throw here is swallowed by
                // SequenceTrigger.Run() (→ FAILED + failure event) AND by RunTriggers' catch filter,
                // so the run would continue past the meridian un-flipped. Actively interrupt the root
                // instead: this cancels the run's token so no further instruction executes — the same
                // fire-and-forget Interrupt() pattern SequenceItem uses for AbortOnError.
                Logger.Error("Meridian Flip - No pause gate wired; interrupting the sequence to prevent imaging past the meridian.");
                _ = root?.Interrupt();
                throw new InvalidOperationException("Meridian flip failed: the executor reported failure.");
            }
            // Record the successful flip so the dedup guard skips a redundant re-flip for the same target.
            _flipOwed = false;
            _askedAboutTheSide = false;
            _westBeforeMeridian = null;
            _beforeMeridianByTime = null;
            _parkedByFailedFlip = false;
            _guidingLostAfterFlip = false;
            lastFlipTime = DateTime.Now;
            lastFlipCoordinates = target;
            TellTheOtherTriggers(context, target);
            if (executor.StoppedByAraAfterFlip) {
                await WaitAfterAraStoppedTheMount(context, progress);
                return;
            }
            if (_guidingOwed) {
                // The guider was stopped before this flip (an earlier flip, a centering), so the flip left it alone.
                await BringGuidingBack(context, progress, token);
            }
        }

        private TimeSpan TimeUntilTheMountsPlaceCanFlip(double timeToMeridianFlipHours) {
            var left = CalculateMinimumTimeRemaining(timeToMeridianFlipHours);
            //Assume a delayed flip when the time is more than two hours and flip immediately
            return left > TimeSpan.FromHours(2) ? TimeSpan.Zero : left;
        }

        public bool TargetCrossesAfterTheMount() {
            if (ItemUtility.RetrieveTargetCoordinates(Parent) is not { } target || (target.RA == 0 && target.Dec == 0)) {
                return false;
            }
            var mount = telescopeMediator.GetInfo();
            return !double.IsNaN(mount.TimeToMeridianFlip) && TimeUntilTargetCanFlip(target, mount) is { } targetsOwn
                && targetsOwn > TimeUntilTheMountsPlaceCanFlip(mount.TimeToMeridianFlip);
        }

        /// <summary>#2406 — the mount stood still while the run waited for a person, so it points before the meridian where its
        /// target was then. The flip goes to the target, and that may be past the meridian for hours: waiting for the mount's own
        /// place to cross would lose good sky for nothing. Null = the mount is at the target: its own time counts, as in NINA.</summary>
        private TimeSpan? TimeUntilTargetCanFlip(Coordinates target, TelescopeInfo mount) {
            if (mount.Coordinates is not { } at || double.IsNaN(mount.SiderealTime)) {
                return null;
            }
            try {
                var place = target.Transform(Epoch.JNOW);
                if ((at - place).Distance.Degree <= 1) {
                    return null;
                }
                var hoursPast = AstroUtil.EuclidianModulus(mount.SiderealTime - place.RA + 12, 24) - 12;
                var left = TimeSpan.FromMinutes(MinutesAfterMeridian) - TimeSpan.FromHours(hoursPast);
                return left > TimeSpan.Zero ? left + TimeSpan.FromSeconds(1) : TimeSpan.Zero; // never short of the profile's minutes
            } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException or TypeInitializationException) {
                return null;
            }
        }

        /// <summary>#2067 — the mount flipped, then the weather or a fault reaction parked or stopped it. A reaction that paused the
        /// run also takes it on again, so its pause stays as it is. One that left the run going leaves nobody to do that: the run
        /// waits for the user. While the mount is at rest the next Resume is held, as after guiding that did not come back.</summary>
        private async Task WaitAfterAraStoppedTheMount(ISequenceContainer context, IProgress<ApplicationStatus> progress) {
            _guidingOwed |= executor.GuidingLeftStopped;
            _guidingLostAfterFlip = true;
            if (ItemUtility.GetPauseGate(context)?.IsPauseRequested == true) {
                return;
            }
            await executor.TellThatTheRunWaitsAfterFlip();
            const string line = "Ara parked or stopped the mount after the meridian flip. Check the mount, then press Resume";
            if (PauseAwaitingUser(context, progress, line, out var root)) {
                return;
            }
            _ = root?.Interrupt();
            throw new InvalidOperationException(line);
        }

        /// <summary>#1589 — guiding is owed from a flip that paused the run. It comes back before the next
        /// frame, or the run waits for the user again (the executor has said why). NINA has no Resume; its
        /// flip brings guiding back whenever a guider is connected.</summary>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "An error that escaped here would only mark the trigger failed, and the frames would go on unguided. Every fault is guiding that did not come back: the run waits for the user. A Stop is rethrown.")]
        private async Task BringGuidingBack(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
            string? line = null;
            var gate = ItemUtility.GetPauseGate(context);
            var pause = gate?.InterruptToken ?? CancellationToken.None;
            bool PauseCame() => pause.IsCancellationRequested || gate?.IsPausedOtherThanByPrompt == true; // stays true after its Resume
            try {
                if (await executor.RestoreGuiding(RecalibrateGuider, progress, token, PauseCame)) {
                    _guidingOwed = false;
                    OwedGuiding.Forget(context);
                    return;
                }
            } catch (OperationCanceledException) when (token.IsCancellationRequested) {
                throw;
            } catch (Exception ex) {
                Logger.Error("Meridian Flip - Starting guiding again threw.", ex);
                line = $"Guiding did not start ({ex.Message.TrimEnd('.', ' ')}) — check the guider, then press Resume to try again";
            }
            // No flip is owed here (a failed flip's debt is settled before guiding is asked): the run waits as after
            // a flip whose guiding did not come back, so a park while it waits holds the next Resume too.
            _guidingLostAfterFlip = true;
            if (PauseCame() && !(executor.MountStoppedByPerson && gate?.MountStopped == true)) {
                // #2067 — the weather paused the run, and takes it on itself; or a person stopped the mount and pressed Resume
                // already. Guiding stays owed: after the pause this trigger is asked again before the next frame.
                return;
            }
            if (executor.MountStoppedByPerson) {
                line = "The mount was stopped, so guiding did not start. Press Resume to go on";
            }
            Logger.Error("Meridian Flip - Guiding did not start again. Pausing the sequence awaiting user attention again.");
            if (PauseAwaitingUser(context, progress, line, out var root, noClock: executor.MountStoppedByPerson)) {
                return;
            }
            _ = root?.Interrupt();
            throw new InvalidOperationException("Guiding did not start again after the meridian flip.");
        }

        public MeridianFlipForecast Forecast(DateTimeOffset now) {
            if (_flipping) {
                return new(MeridianFlipStates.Flipping, null);
            }
            if (!AutoFlip) {
                return new(MeridianFlipStates.AutoFlipOff, null);
            }
            var info = telescopeMediator.GetInfo();
            if (!info.Connected || double.IsNaN(info.TimeToMeridianFlip) || info.AtPark || info.AtHome || !info.TrackingEnabled
                    || info.Coordinates == null || AlreadyFlippedHere(info)) {
                return new(MeridianFlipStates.NoneTonight, null);
            }
            // ShouldTrigger also fires early when the next item would not finish in time.
            var (minimum, maximum) = FlipWindow(info.TimeToMeridianFlip);
            var margin = TimeSpan.FromSeconds(Volatile.Read(ref _nextItemSeconds));
            if (!UseSideOfPier || info.SideOfPier == PierSide.pierUnknown) {
                margin += TimeSpan.FromMinutes(2);
            }
            var beforeNextItem = maximum - margin;
            var remaining = minimum < beforeNextItem ? minimum : beforeNextItem;
            return remaining <= TimeSpan.Zero
                ? new(MeridianFlipStates.WaitingForExposure, now)
                : new(MeridianFlipStates.DueAt, now + remaining);
        }

        private (TimeSpan Minimum, TimeSpan Maximum) FlipWindow(double timeToMeridianFlipHours) {
            var minimum = CalculateMinimumTimeRemaining(timeToMeridianFlipHours);
            var maximum = CalculateMaximumTimeRemaining(timeToMeridianFlipHours);
            if (PauseTimeBeforeMeridian != 0) {
                //A pause prior to a meridian flip is a hard limit due to equipment obstruction. There is no possibility for a timerange as we have to pause early and wait for meridian to pass
                minimum = minimum - TimeSpan.FromMinutes(MinutesAfterMeridian) - TimeSpan.FromMinutes(PauseTimeBeforeMeridian);
                maximum = minimum;
            }
            return (minimum, maximum);
        }

        // The trigger's own record of its flip stands in for the pier side wherever the pier side decides
        // nothing: with side of pier off (NINA's rule), and with it on while the mount reports no side at
        // this read (a driver with no SideOfPier, or a read that failed). The second half is one clause past
        // NINA's source (#1589). NINA goes by time alone for an unknown side (Forecast, ShouldTrigger,
        // MeridianFlip.TimeToMeridianFlip) but never reads this record there, so it flips again at every
        // boundary while the window is open. A known side never uses the record: a mount that says it stayed
        // on its side is flipped again, so a side read that fails on and off only puts that repeat off to the
        // next boundary that reads a known side. Keep the unknown-side clause when syncing this file from NINA.
        private bool AlreadyFlippedHere(TelescopeInfo info) =>
            (UseSideOfPier == false || info.SideOfPier == PierSide.pierUnknown) && (DateTime.Now - lastFlipTime) < TimeSpan.FromHours(11) && lastFlipCoordinates != null && (lastFlipCoordinates - info.Coordinates).Distance.ArcMinutes < 20;

        // #2356 — another flip trigger of the run (one on a block around this one's) that saw this target before the meridian owes no
        // flip any more.
        private void TellTheOtherTriggers(ISequenceContainer context, Coordinates target) {
            if (ItemUtility.GetRootContainer(Parent ?? context) is { } root) {
                Tell(root);
            }
            void Tell(ISequenceContainer block) {
                foreach (var other in (block as ITriggerable)?.GetTriggersSnapshot().OfType<MeridianFlipTrigger>() ?? []) {
                    if (other._beforeMeridianByTime is { } seen && (seen - target).Distance.Degree < 1) {
                        other._beforeMeridianByTime = null;
                    }
                }
                foreach (var inner in block.GetItemsSnapshot().OfType<ISequenceContainer>()) {
                    Tell(inner);
                }
            }
        }

        public override void AfterParentChanged() {
            _flipOwed = false;
            _askedAboutTheSide = false;
            _westBeforeMeridian = null;
            _beforeMeridianByTime = null;
            _guidingOwed = false;
            _parkedByFailedFlip = false;
            _guidingLostAfterFlip = false;
            lastFlipTime = DateTime.MinValue;
            lastFlipCoordinates = null;
        }

        // Both take the time-to-meridian-flip as a parameter rather than re-reading the TimeToMeridianFlip
        // property (a fresh GetInfo() each access): the caller snapshots it ONCE after its NaN guard, so a
        // mid-evaluation disconnect/NaN can't slip a NaN into TimeSpan.FromHours() (→ OverflowException) here.
        protected virtual TimeSpan CalculateMinimumTimeRemaining(double timeToMeridianFlipHours) {
            //Substract delta from maximum to get minimum time
            var delta = MaxMinutesAfterMeridian - MinutesAfterMeridian;
            var time = CalculateMaximumTimeRemaining(timeToMeridianFlipHours) - TimeSpan.FromMinutes(delta);
            if (time < TimeSpan.Zero) {
                time = TimeSpan.Zero;
            }
            return time;
        }

        protected virtual TimeSpan CalculateMaximumTimeRemaining(double timeToMeridianFlipHours) {
            return TimeSpan.FromHours(timeToMeridianFlipHours);
        }

        /// <summary>A flip is never cut short by a pause: the mount is mid-move and tracking may be off.</summary>
        protected override bool RunsThroughPause => true;

        /// <summary>The engine's question before each item. It also leaves <c>_onlyGuidingIsOwed</c> for the
        /// <see cref="Execute"/> that follows on the same flow, so only the engine's RunTriggers calls it; any other
        /// reader asks <see cref="FlipDueNow"/>.</summary>
        public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) {
            var flipDue = FlipDueBefore(previousItem, nextItem);
            _nextGoTo = null;
            _askAboutTheSide = false;
            if (!flipDue && !_askedAboutTheSide && nextItem is IExposureItem frame && UnguidedExposureWriter.IsLight(frame) && SideIsInDoubt()) {
                return _askAboutTheSide = true;
            }
            // #1589 — with guiding owed the trigger runs also when no flip is due: Execute brings guiding
            // back before the next frame.
            _onlyGuidingIsOwed = !flipDue && _guidingOwed;
            return flipDue || _guidingOwed;
        }

        public bool FlipDueNow() => FlipIsDue(null, null) || TheAnswerIsAFlip();

        public bool FlipDueBefore(ISequenceItem? nextItem) {
            _onlyGuidingIsOwed = false; // the Execute that follows is for the flip
            _askAboutTheSide = false;
            _nextGoTo = NextGoTo(nextItem);
            return FlipDueBefore(null, nextItem);
        }

        private bool FlipDueBefore(ISequenceItem? previousItem, ISequenceItem? nextItem) =>
            (FlipIsDue(previousItem, nextItem) && !GoToLeadsAway(nextItem)) || (NextGoTo(nextItem) is null && TheAnswerIsAFlip());

        /// <summary>#2355 — the person pressed Resume after Ara asked about the side, and nothing moved the mount since. A go-to of
        /// their own, or of the plan, leaves nothing to flip.</summary>
        private bool TheAnswerIsAFlip() {
            if (_askedAboutTheSide && telescopeMediator.GetInfo() is { Connected: true, SideInDoubt: false }) {
                _askedAboutTheSide = false;
            }
            return _askedAboutTheSide && SideIsInDoubt();
        }

        /// <summary>#2355 — the mount tracks past the meridian, no flip comes from what is known, and nobody can say on which side it is.
        /// Until the flip window ends the flip comes by time alone.</summary>
        private bool SideIsInDoubt() {
            var mount = telescopeMediator.GetInfo();
            return AutoFlip && mount is { SideInDoubt: true, Connected: true, AtPark: false, AtHome: false, TrackingEnabled: true, Coordinates: { } at }
                && !double.IsNaN(mount.TimeToMeridianFlip) && !double.IsNaN(mount.SiderealTime)
                && OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide(at, Angle.ByHours(mount.SiderealTime)) == PierSide.pierEast
                && CalculateMaximumTimeRemaining(mount.TimeToMeridianFlip) > TimeSpan.FromHours(1) + TimeSpan.FromMinutes(MaxMinutesAfterMeridian);
        }

        /// <summary>How far in hour angle a go-to has to lead for the meridian to be out of the way: the mount is at it when a
        /// flip is due, and a go-to with its centring takes minutes.</summary>
        private const double AwayFromMeridianMinutes = 30;

        /// <summary>#1589 — the next step takes the mount to a target well away from the meridian: no flip for a target that is
        /// done. The trigger is asked again right after the go-to. Any other step first may take long while the mount
        /// tracks on: then the flip does not wait. Never for a mount at rest, where the run has to wait for the user.</summary>
        private bool GoToLeadsAway(ISequenceItem? nextItem) {
            if (NextGoTo(nextItem) is not { } goTo) {
                return false;
            }
            var mount = telescopeMediator.GetInfo();
            if (FailedFlipRestLine(mount) is not null || mount.Coordinates is not { } at) {
                return false;
            }
            var minutes = Math.Abs((at - goTo).RA.Degree) * 4;
            if (!(minutes >= AwayFromMeridianMinutes)) {
                return false;
            }
            Logger.Info(string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"Meridian Flip - The next step is a go-to {minutes:0} min of hour angle away. It comes first, then the flip is evaluated again"));
            return true;
        }

        /// <summary>Where the next step takes the mount; null when it is no go-to to a target.</summary>
        private static Coordinates? NextGoTo(ISequenceItem? nextItem) {
            var step = nextItem;
            while (step is ISequenceContainer block and not ParallelContainer) {
                step = block.GetItemsSnapshot().FirstOrDefault(x => x.Status == SequenceEntityStatus.CREATED);
            }
            return step is null ? null : ItemUtility.GoToTarget(step);
        }

        private bool FlipIsDue(ISequenceItem? previousItem, ISequenceItem? nextItem) {
            if (_flipOwed) {
                // #1589 — a flip failed and the run paused for the user. Asked first, before every guard that
                // skips the evaluation (auto flip off, not connected, parked, not tracking): the frames that
                // follow would be exposed on a mount at rest. Execute pauses the run again.
                if (FailedFlipRestLine(telescopeMediator.GetInfo()) is not null) {
                    Logger.Warning("Meridian Flip - A failed flip is still owed and the telescope is not connected, parked or not tracking. The run waits for the user again");
                    return true;
                }
                // Connected, unparked and tracking: the mount is back in use and nothing is owed.
                _flipOwed = false;
                _parkedByFailedFlip = false;
            }
            if (_guidingLostAfterFlip) {
                // #1589 — guiding did not come back after the flip and the run paused for the user; the mount
                // was put to rest since (the unattended shutdown parks it). Asked before the guards that skip a
                // parked mount, as for a failed flip: Execute pauses the run again.
                if (GuidingLostRestLine(telescopeMediator.GetInfo()) is not null) {
                    Logger.Warning("Meridian Flip - Guiding did not come back after the flip and the telescope is now not connected, parked or not tracking. The run waits for the user again");
                    return true;
                }
                _guidingLostAfterFlip = false;
            }

            if (!AutoFlip) {
                EarliestFlipTime = DateTime.MinValue;
                LatestFlipTime = DateTime.MinValue;
                Logger.Info("Meridian Flip - Auto flip is off in the profile. Skip flip evaluation");
                return false;
            }

            var telescopeInfo = telescopeMediator.GetInfo();

            if (!telescopeInfo.Connected || double.IsNaN(telescopeInfo.TimeToMeridianFlip)) {
                EarliestFlipTime = DateTime.MinValue;
                LatestFlipTime = DateTime.MinValue;
                // Warning, not Error: ShouldTrigger runs before every item, so a disconnected/NaN mount would
                // otherwise flood the log at Error level while the sequence waits. Matches the parked/home/
                // tracking guards' severity below.
                Logger.Warning(telescopeInfo.Connected
                    ? "Meridian Flip - Telescope reports an unknown (NaN) time to meridian flip; cannot evaluate a flip!"
                    : "Meridian Flip - Telescope is not connected to evaluate if a flip should happen!");
                return false;
            }

            if (telescopeInfo.AtPark) {
                EarliestFlipTime = DateTime.MinValue;
                LatestFlipTime = DateTime.MinValue;
                Logger.Info("Meridian Flip - Telescope is parked. Skip flip evaluation");
                return false;
            }

            if (telescopeInfo.AtHome) {
                EarliestFlipTime = DateTime.MinValue;
                LatestFlipTime = DateTime.MinValue;
                Logger.Info("Meridian Flip - Telescope is at home position. Skip flip evaluation");
                return false;
            }

            if (!telescopeInfo.TrackingEnabled) {
                EarliestFlipTime = DateTime.MinValue;
                LatestFlipTime = DateTime.MinValue;
                Logger.Info("Meridian Flip - Telescope is not tracking. Skip flip evaluation");
                return false;
            }

            // Coordinates is null until the first position read, and stays null for the whole session on a
            // mount whose EquatorialSystem can't be read (#1220). The dedup distance and the side-of-pier
            // projection below both dereference it, so treat an unknown position as "can't evaluate" (#1221).
            if (telescopeInfo.Coordinates == null) {
                EarliestFlipTime = DateTime.MinValue;
                LatestFlipTime = DateTime.MinValue;
                Logger.Warning("Meridian Flip - Telescope position is unknown (no coordinates reported). Skip flip evaluation");
                return false;
            }

            // #2356 — this trigger is asked at its own block's steps only. A go-to, a cooling or an autofocus before them can last over
            // the whole flip window: then the mount service says that the mount crossed the meridian.
            var sideNow = OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide(telescopeInfo.Coordinates, Angle.ByHours(telescopeInfo.SiderealTime));
            if (UseSideOfPier && telescopeInfo.SideOfPier == PierSide.pierWest
                    && (sideNow == PierSide.pierWest || telescopeInfo.SideBeforeMeridian == PierSide.pierWest)) {
                _westBeforeMeridian = telescopeInfo.Coordinates;
            }

            // When side of pier is disabled, or the driver reports an unknown side - check if the last flip time was less than 11 hours ago and further check if the current position is similar to the last flip position. If all are true, no flip is required.
            if (AlreadyFlippedHere(telescopeInfo)) {
                //A flip for the same target is only expected every 12 hours on planet earth and
                Logger.Info($"Meridian Flip - Flip for the current target already happened at {lastFlipTime}. Skip flip evaluation");
                return false;
            }

            // A mount that said "east" before the meridian is on the right side, also when this one read of its side is lost.
            var crossedUnflipped = telescopeInfo.SideBeforeMeridian is { } sideBefore && !(UseSideOfPier && sideBefore == PierSide.pierEast);
            if (UseSideOfPier && telescopeInfo.SideOfPier == PierSide.pierEast) {
                _beforeMeridianByTime = null;
            } else if (sideNow == PierSide.pierWest || crossedUnflipped) {
                _beforeMeridianByTime = telescopeInfo.Coordinates;
            } else if (_beforeMeridianByTime is { } before && (before - telescopeInfo.Coordinates).Distance.Degree >= 1) {
                _beforeMeridianByTime = null;
            }

            var nextInstructionTime = nextItem?.GetEstimatedDuration().TotalSeconds ?? 0;
            // For the countdown only (Forecast): the length of the last item that has one. A trigger on a
            // target's Imaging group is also asked before a filter change and before a filter loop, both
            // of length 0; the flip itself still waits for the next frame, so the countdown keeps the
            // frame's length and does not jump later at a filter change.
            if (nextInstructionTime > 0) {
                Volatile.Write(ref _nextItemSeconds, nextInstructionTime);
            }

            //The time to meridian flip reported by the telescope is the latest time for a flip to happen.
            //Use the snapshot guarded for NaN above — not the property — so the derived calc can't re-read a
            //changed (NaN) value mid-evaluation.
            var (minimumTimeRemaining, maximumTimeRemaining) = FlipWindow(telescopeInfo.TimeToMeridianFlip);
            var originalMaximumTimeRemaining = CalculateMaximumTimeRemaining(telescopeInfo.TimeToMeridianFlip);

            UpdateMeridianFlipTimeTriggerValues(minimumTimeRemaining, originalMaximumTimeRemaining, TimeSpan.FromMinutes(PauseTimeBeforeMeridian), TimeSpan.FromMinutes(MaxMinutesAfterMeridian));

            if (minimumTimeRemaining <= TimeSpan.Zero && maximumTimeRemaining > TimeSpan.Zero) {
                Logger.Info($"Meridian Flip - Remaining Time is between minimum and maximum flip time. Minimum time remaining {minimumTimeRemaining}, maximum time remaining {maximumTimeRemaining}. Flip should happen now");
                return true;
            } else {
                if (UseSideOfPier && telescopeInfo.SideOfPier == PierSide.pierUnknown) {
                    Logger.Error("Side of Pier usage is enabled, however the side of pier reported by the driver is unknown. Ignoring side of pier to calculate the flip time");
                }

                if (UseSideOfPier && telescopeInfo.SideOfPier != PierSide.pierUnknown) {
                    //The minimum time to flip has not been reached yet. Check if a flip is required based on the estimation of the next instruction
                    var noRemainingTime = maximumTimeRemaining <= TimeSpan.FromSeconds(nextInstructionTime);

                    if (noRemainingTime) {
                        // There is no more time remaining. Project the side of pier to that at the time after the flip and check if this flip is required
                        var projectedSiderealTime = Angle.ByHours(AstroUtil.EuclidianModulus(telescopeInfo.SiderealTime + originalMaximumTimeRemaining.TotalHours, 24));
                        var targetSideOfPier = OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide(
                            coordinates: telescopeInfo.Coordinates,
                            localSiderealTime: projectedSiderealTime);
                        if (telescopeInfo.SideOfPier == targetSideOfPier) {
                            Logger.Info($"Meridian Flip - Telescope already reports expected pier side {telescopeInfo.SideOfPier}. Automated Flip is not necessary.");
                            return false;
                        } else {
                            Logger.Info($"Meridian Flip - No more remaining time available before flip. Current pier side {telescopeInfo.SideOfPier} - expected pier side {targetSideOfPier}. Flip should happen now");
                            return true;
                        }
                    } else {
                        // There is still time remaining. A flip is likely not required. Double check by checking the current expected side of pier with the actual side of pier
                        var targetSideOfPier = OpenAstroAra.Astrometry.MeridianFlip.ExpectedPierSide(
                            coordinates: telescopeInfo.Coordinates,
                            localSiderealTime: Angle.ByHours(telescopeInfo.SiderealTime));
                        if (telescopeInfo.SideOfPier == targetSideOfPier) {
                            Logger.Info($"Meridian Flip - There is still time remaining - max remaining time {maximumTimeRemaining}, next instruction time {nextInstructionTime} - and the telescope reports expected pier side {telescopeInfo.SideOfPier}. Automated Flip is not necessary.");
                            return false;
                        } else {
                            // When pier side doesn't match the target, but remaining time indicating that a flip happened, the flip seems to have not happened yet and must be done immediately
                            // Only allow delayed flip behavior for the first hour after a flip should've happened
                            var delayedFlip =
                                maximumTimeRemaining <= TimeSpan.FromHours(12)
                                && maximumTimeRemaining
                                    >= (TimeSpan.FromHours(11)
                                        - TimeSpan.FromMinutes(MaxMinutesAfterMeridian)
                                        - TimeSpan.FromMinutes(PauseTimeBeforeMeridian)
                                       );
                            // #1134, one clause past NINA: a run held for more than that hour (clouds, a pause) still owes the
                            // flip when the mount was seen on this target before the meridian. Until the flip window
                            // ends no more than MaxMinutesAfterMeridian is left, and the flip waits for the window as always.
                            delayedFlip |= maximumTimeRemaining > TimeSpan.FromHours(1) + TimeSpan.FromMinutes(MaxMinutesAfterMeridian)
                                && targetSideOfPier == PierSide.pierEast && _westBeforeMeridian is { } seen
                                && (seen - telescopeInfo.Coordinates).Distance.Degree < 1;

                            if (delayedFlip) {
                                Logger.Info($"Meridian Flip - Flip seems to not have happened in time as pier side is {telescopeInfo.SideOfPier} but expected to be {targetSideOfPier}. Flip should happen now");
                            }
                            return delayedFlip;
                        }
                    }
                } else {
                    //The minimum time to flip has not been reached yet. Check if a flip is required based on the estimation of the next instruction plus a 2 minute window due to not having side of pier access for delayed flip evaluation
                    var noRemainingTime = maximumTimeRemaining <= (TimeSpan.FromSeconds(nextInstructionTime) + TimeSpan.FromMinutes(2));

                    if (noRemainingTime) {
                        Logger.Info($"Meridian Flip - (Side of Pier usage is disabled) No more remaining time available before flip. Max remaining time {maximumTimeRemaining}, next instruction time {nextInstructionTime}. Flip should happen now");
                        return true;
                    } else if (_beforeMeridianByTime is not null && sideNow == PierSide.pierEast
                            && maximumTimeRemaining > TimeSpan.FromHours(1) + TimeSpan.FromMinutes(MaxMinutesAfterMeridian)) {
                        // #2356, past NINA: the run was held over the whole flip window, so the time left counts to the next
                        // meridian. The target was seen before the meridian and no flip was made since: the flip is late.
                        // A mount that a go-to already turned stays where it is, and the routine runs once for nothing.
                        Logger.Info("Meridian Flip - (No side of pier to go by) The target crossed the meridian while the run was held, and no flip was made since. Flip should happen now");
                        return true;
                    } else {
                        Logger.Info($"Meridian Flip - (Side of Pier usage is disabled) There is still time remaining. Max remaining time {maximumTimeRemaining}, next instruction time {nextInstructionTime}");
                        return false;
                    }
                }
            }
        }

        protected virtual void UpdateMeridianFlipTimeTriggerValues(TimeSpan minimumTimeRemaining, TimeSpan maximumTimeRemaining, TimeSpan pauseBeforeMeridian, TimeSpan maximumTimeAfterMeridian) {
            //Update the FlipTimes
            if (pauseBeforeMeridian == TimeSpan.Zero) {
                EarliestFlipTime = DateTime.Now + minimumTimeRemaining;
                LatestFlipTime = DateTime.Now + maximumTimeRemaining;
            } else {
                EarliestFlipTime = DateTime.Now + maximumTimeRemaining - maximumTimeAfterMeridian - pauseBeforeMeridian;
                LatestFlipTime = DateTime.Now + maximumTimeRemaining - maximumTimeAfterMeridian - pauseBeforeMeridian;
            }
        }

        public override string ToString() {
            return $"Trigger: {nameof(MeridianFlipTrigger)}";
        }

        public virtual bool Validate() {
            var i = new List<string>();
            bool valid = true;
            var telescopeInfo = telescopeMediator.GetInfo();

            if (!telescopeInfo.Connected) {
                i.Add(Loc.Instance["LblTelescopeNotConnected"]);
                // #1589 — with a failed flip or guiding owed, Execute holds the run for the user; failing the
                // trigger here would let the frames go on with no mount.
                valid = _flipOwed || _guidingLostAfterFlip || _guidingOwed;
            }

            // A misconfigured window (pause_after > max_wait) inverts the flip-time math so the
            // remaining-time fast path never fires. Catch it at setup — Run() validates before Execute().
            if (MinutesAfterMeridian > MaxMinutesAfterMeridian) {
                i.Add($"Meridian flip: minutes after meridian ({MinutesAfterMeridian}) must not exceed max minutes after meridian ({MaxMinutesAfterMeridian}).");
                valid = false;
            }

            // Recenter (camera) + AutoFocusAfterFlip (focuser) preconditions are validated by the
            // IMeridianFlipExecutor, which owns those mediators (§58.4 orchestration sub-PR).
            Issues = i;
            return valid;
        }
    }
}
