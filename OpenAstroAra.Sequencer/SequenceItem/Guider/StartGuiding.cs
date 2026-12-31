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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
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
    public class StartGuiding : SequenceItem, IValidatable {
        private IGuiderRole guider;

        public StartGuiding(IGuiderRole guider) {
            this.guider = guider;
        }

        private StartGuiding(StartGuiding cloneMe) : this(cloneMe.guider) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new StartGuiding(this) {
                ForceCalibration = ForceCalibration,
                CalibrateEachNight = CalibrateEachNight
            };
        }

        [JsonProperty]
        public bool ForceCalibration { get; set; } = false;

        /// <summary>#1716: set by Simple Mode plans: the night's first start recalibrates.</summary>
        [JsonProperty]
        public bool CalibrateEachNight { get; set; } = false;

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) =>
            StartOrPause(this, guider, ItemUtility.GetPauseGate(this.Parent), () => CalibrateEachNight
                ? guider.StartGuidingCalibratedTonightAsync(progress, token)
                : guider.StartGuidingAsync(ForceCalibration, progress, token), progress, token);

        /// <summary>Guiding comes back after a slew that stopped it, as the Start Guiding step starts it: a run whose guider
        /// does not start pauses instead of going on unguided. A run knows what it owes (<see cref="OwedGuiding"/>);
        /// <paramref name="stoppedGuiding"/> is for a step with no run around it.</summary>
        internal static async Task RestartAfterSlew(IGuiderRole? guider, ISequenceItem step, bool stoppedGuiding, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (ItemUtility.GetPauseGate(step.Parent) is not null) {
                await OwedGuiding.StartAsync(step, progress, token);
                return;
            }
            if (stoppedGuiding && guider is not null) {
                await RestartWithoutRun(guider, progress, token);
            }
        }

        /// <summary>The same where no run waits for guiding: a person's Center (#2449), or a step with no run around it. The mount
        /// is where it should be, so a guider that does not start is only logged.</summary>
        public static async Task RestartWithoutRun(IGuiderRole guider, IProgress<ApplicationStatus> progress, CancellationToken token) {
            try {
                await guider.StartGuidingAsync(false, progress, token);
            } catch (SequenceEntityFailedException ex) {
                Logger.Warning($"Guiding did not start again after the slew: {PlainReason(guider, ex.Message)}");
            }
        }

        /// <summary>#2362 — guiding that the run owes (<see cref="OwedGuiding"/>) is settled when it is on, and also when the person
        /// skips the step that starts it: the run then goes on without guiding.</summary>
        internal static async Task StartOrPause(ISequenceItem step, IGuiderRole guider, PauseGate? gate, Func<Task> start, IProgress<ApplicationStatus> progress, CancellationToken token) {
            try {
                await StartUntilItGuides(guider, gate, start, progress, token);
            } catch (OperationCanceledException) when (step.Status == SequenceEntityStatus.SKIPPED) {
                OwedGuiding.Forget(step.Parent);
                throw;
            }
            if (gate is not null) {
                gate.GuidingOwed = null;
            }
        }

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A guider fault of any kind is a reason to park the run awaiting the user, with its message, not a reason to image unguided; cancellation is rethrown.")]
        private static async Task StartUntilItGuides(IGuiderRole guider, PauseGate? gate, Func<Task> start, IProgress<ApplicationStatus> progress, CancellationToken token) {
            // A rig with a guider does not image unguided by accident: when guiding will not start the
            // run parks awaiting the user (the guider refused, lost its star, is not connected…) and
            // Resume tries again. Only a run with no pause gate (validation, standalone execution)
            // still fails the instruction outright. Night of 2026-10-03: Start Guiding failed once,
            // the run carried on unguided for an hour and every dither was skipped.
            var attempt = 0;
            var askedAgain = false;
            while (true) {
                attempt++;
                var pause = gate?.InterruptToken ?? CancellationToken.None;
                string? reason = null;
                var forGood = false;
                var started = false;
                try {
                    await start();
                    started = true;
                } catch (OperationCanceledException) {
                    throw;
                } catch (GuidingNotStartedException ex) {
                    reason = ex.Reason;
                    forGood = ex.EndedForGood;
                } catch (Exception ex) {
                    reason = ex.Message;
                }
                if (!started) {
                    token.ThrowIfCancellationRequested(); // #2067 — ended by a pause or a stop: the guider refused nothing
                    if (gate is not null && (pause.IsCancellationRequested || gate.MountStopped)) {
                        // The same in a parallel block, where a pause does not cancel the token. Resume may have come already.
                        gate.HoldsAfterMountStop();
                        await gate.WaitWhilePausedAsync(token);
                        askedAgain = false;
                        continue;
                    }
                }
                // #1875: one quiet retry before the run pauses; the first refusal is often equipment still connecting.
                // A calibration that failed gets none: the same pulses move the same star as far as they did.
                if (!started && !askedAgain && !forGood) {
                    askedAgain = true;
                    Logger.Warning($"Start guiding: {reason ?? "the guider did not start guiding"} — retrying once before pausing");
                    continue;
                }
                if (started) {
                    if (attempt > 1) {
                        Logger.Info($"Start guiding: guiding started on attempt {attempt}");
                    }
                    return;
                }
                var why = PlainReason(guider, reason);
                if (gate is null) {
                    throw new SequenceEntityFailedException($"Failed to start guiding: {why}");
                }
                Logger.Warning($"Start guiding: {why} — pausing the run awaiting the user (attempt {attempt})");
                progress.Report(new ApplicationStatus() {
                    Status = $"Guiding did not start ({why}) — check the guider, then press Resume to try again"
                });
                gate.RequestPause(PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
                askedAgain = false;
                Logger.Info("Start guiding: resumed — trying to start guiding again");
            }
        }

        /// <summary><see cref="PlainReason(string?)"/>, and why Ara did not guide on the calibration it had (#2360).</summary>
        public static string PlainReason(IGuiderRole guider, string? reason) {
            var plain = PlainReason(reason);
            return guider.WhyCalibrationNoLongerFits is { } misfit
                ? $"{plain.TrimEnd('.', ' ')}; the old calibration no longer fits, because {misfit}"
                : plain;
        }

        /// <summary>The guider's own refusal text for unconnected equipment is not a sentence for a person at the rig,
        /// and the guider client's text for a guider that did not answer names a program the user does not see
        /// (#1589). The reason is the text of a thrown error, or the guider's own words for a start that did not work.</summary>
        public static string PlainReason(string? reason) {
            if (string.IsNullOrWhiteSpace(reason)) {
                return "the guider did not start guiding";
            }
            if (reason.Contains("equipment must be connected", StringComparison.OrdinalIgnoreCase)) {
                return "the guider's camera or mount is not connected";
            }
            // "RA Calibration Failed: star did not move enough", "DEC Calibration Failed: …", "Backlash Clearing Failed: …"
            if (reason.EndsWith("Failed: star did not move enough", StringComparison.OrdinalIgnoreCase)) {
                var axis = reason.StartsWith("RA", StringComparison.OrdinalIgnoreCase) ? "RA" : "Dec";
                return $"the calibration failed: the guide star did not move enough in {axis}";
            }
            return reason.Contains("Unable to get response from phd2", StringComparison.OrdinalIgnoreCase)
                ? "the guider did not answer"
                : reason;
        }

        public bool Validate() {
            bool validated = true;
            var i = new List<string>();
            if (!guider.GetReading().Connected) {
                i.Add(Loc.Instance["LblGuiderNotConnected"]);
                validated = false;
            }
            Issues = i;

            return validated;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(StartGuiding)}";
        }
    }
}