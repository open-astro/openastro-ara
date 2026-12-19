#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Guider {

    [JsonObject(MemberSerialization.OptIn)]
    public class Dither : SequenceItem, IValidatable, IEstimatesOwnDuration {
        private readonly IGuiderMediator guiderMediator;
        private readonly IProfileService profileService;
        private readonly IGuidingRestartRecenter? restartRecenter;

        public Dither(IGuiderMediator guiderMediator, IProfileService profileService, IGuidingRestartRecenter? restartRecenter = null) {
            this.guiderMediator = guiderMediator;
            this.profileService = profileService;
            this.restartRecenter = restartRecenter;
        }

        private Dither(Dither cloneMe) : this(cloneMe.guiderMediator, cloneMe.profileService, cloneMe.restartRecenter) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new Dither(this);
        }

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            // A settle timeout or settle failure is never a reason to pause (repo owner, 2026-11-15, #1894):
            // it logs a warning and the next frame starts (after a timeout's second wait, marked unsettled); a lost star or runaway is the star-lost watch's
            // job. A dither the guider refused because it is not guiding restarts guiding once and parks
            // only when that fails (2026-10-18); Resume restarts it again. A rig whose guider is not
            // connected keeps the old behaviour: nothing to wait for.
            if (!guiderMediator.GetInfo().Connected) {
                await guiderMediator.Dither(token);
                return;
            }
            var gate = ItemUtility.GetPauseGate(this.Parent);
            var restartTried = false;
            while (true) {
                var sent = await guiderMediator.Dither(token);
                token.ThrowIfCancellationRequested();
                var verdict = guiderMediator.LastDitherError;
                var notGuiding = !sent && (verdict is null or "refused") && guiderMediator.GetInfo().Connected;
                var error = sent ? verdict
                    : verdict is not (null or "refused") ? verdict
                    : guiderMediator.GetInfo().Connected ? "the guider is not guiding" : "the guider is not connected";
                if (error is null) {
                    return;
                }
                if (sent) {
                    // A settle timeout has already had its second wait (the guider mediator gives it one more
                    // settle timeout while guiding); still unsettled, the next frame starts marked "started
                    // unsettled" (IGuiderMediator.LastDitherStartedUnsettled), never silently.
                    var unsettled = guiderMediator.LastDitherStartedUnsettled;
                    Logger.Warning(unsettled
                        ? $"Dither: the guider did not settle ({error}) even after a second wait — the next frame starts unsettled"
                        : $"Dither: the guider did not settle ({error}) — carrying on with the next frame");
                    progress?.Report(new ApplicationStatus {
                        Status = unsettled ? $"Guider did not settle ({error}) — next frame starts unsettled" : $"Guider did not settle ({error}) — carrying on"
                    });
                    return;
                }
                if (notGuiding && !restartTried) {
                    // A guider that is merely not guiding (it stopped on a slew, or lost its star for longer
                    // than the dither waits) is restarted here, the way an ASIAIR carries on: the guider
                    // picks a star, guides on its stored calibration (calibrating first when it has none)
                    // and settles, then the dither goes ahead. A calibrating or deliberately paused guider
                    // answers with that reason instead of "refused" and is parked on, never restarted. The
                    // user is only asked when that restart fails. Rig night 2026-10-18: a
                    // 2-frame star loss and a Planning GoTo each parked the run, and every Resume parked
                    // it again within 2 ms because guiding had to be restarted by hand first.
                    restartTried = true;
                    await RecenterAfterLongGapAsync(progress, token);
                    Logger.Warning("Dither: the guider is not guiding — restarting guiding before the dither");
                    progress?.Report(new ApplicationStatus { Status = "Guider is not guiding — restarting guiding, then dithering" });
                    var (restarted, fault) = await TryRestartGuidingAsync(progress, token);
                    // An abort during the restart makes StartGuiding return false rather than throw: leave
                    // without a brief "paused awaiting user" on the way out.
                    token.ThrowIfCancellationRequested();
                    if (restarted) {
                        continue;
                    }
                    error = fault is null
                        ? "the guider is not guiding and restarting it did not help"
                        : $"the guider is not guiding and restarting it failed: {fault}";
                }
                if (gate is null) {
                    throw new SequenceEntityFailedException($"Dither failed: {error}");
                }
                Logger.Warning($"Dither: {error} — pausing the run awaiting the user");
                progress?.Report(new ApplicationStatus {
                    Status = $"Dither failed ({error}) — check the guider, then press Resume to dither again"
                });
                gate.RequestPause(PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
                Logger.Info("Dither: resumed — dithering again");
                restartTried = false; // Resume restarts guiding itself if the guider is still stopped
            }
        }

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A guider fault while restarting is the reason to park the run awaiting the user, with its message; cancellation is rethrown.")]
        /// <summary>Started, or not and why: a guider fault's message rides into the park reason so the
        /// user reads "no star selected" rather than a generic "did not help".</summary>
        private async Task<(bool Started, string? Fault)> TryRestartGuidingAsync(IProgress<ApplicationStatus>? progress, CancellationToken token) {
            try {
                return (await guiderMediator.StartGuiding(false, progress ?? new Progress<ApplicationStatus>(), token), null);
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception ex) {
                Logger.Warning($"Dither: restarting guiding failed — {ex.Message}");
                return (false, string.IsNullOrWhiteSpace(ex.Message) ? ex.GetType().Name : ex.Message);
            }
        }

        /// <summary>§42.2 — guiding that has been off for a long gap left the mount drifting on tracking
        /// alone; restarting on the guider's own star pick would lock that framing in, so the target is
        /// re-centered by plate solve first. A short gap (a slew's stop, a brief star loss) keeps the
        /// plain restart; a failed re-center is logged and the restart goes ahead regardless.</summary>
        private async Task RecenterAfterLongGapAsync(IProgress<ApplicationStatus>? progress, CancellationToken token) {
            if (restartRecenter is null || guiderMediator.GuidingStoppedUtc is not { } stoppedUtc) {
                return;
            }
            var gap = DateTimeOffset.UtcNow - stoppedUtc;
            if (gap < restartRecenter.LongGap) {
                return;
            }
            var target = ItemUtility.RetrieveContextCoordinates(this.Parent)?.Coordinates;
            if (target is null) {
                return;
            }
            var minutes = Math.Max(1, (int)Math.Round(gap.TotalMinutes));
            Logger.Warning($"Dither: guiding stopped {minutes} min ago — re-centering the target before restarting guiding");
            progress?.Report(new ApplicationStatus { Status = $"Guiding stopped {minutes} min ago — re-centering before restarting guiding" });
            var recentered = await restartRecenter.RecenterAsync(target, progress, token);
            token.ThrowIfCancellationRequested();
            if (!recentered) {
                Logger.Warning("Dither: the re-center did not go through — restarting guiding where the mount points");
            }
        }

        public bool Validate() {
            var i = new List<string>();
            if (!guiderMediator.GetInfo().Connected) {
                i.Add(Loc.Instance["LblGuiderNotConnected"]);
            }
            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(Dither)}";
        }

        public override TimeSpan GetEstimatedDuration() {
            return TimeSpan.FromSeconds(Math.Min(profileService.ActiveProfile.GuiderSettings.SettleTimeout, 300));
        }
    }
}