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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Autofocus {

    /// <summary>
    /// NINA's "Run Autofocus" — runs an autofocus routine on the focuser. Common in real plans
    /// (one per target, plus filter changes). No serialized fields beyond the base.
    ///
    /// Ported as a first-class type so NINA exports round-trip instead of degrading to an
    /// <see cref="UnknownSequenceItem"/>. EXECUTION runs the real §59.8 V-curve sweep through
    /// <see cref="IAutofocusExecutor"/> (probe positions → HFR → curve fit → move to best); a
    /// failed sweep is retried (3 attempts in all), then parks the run awaiting the user; an unwired
    /// sweep, or a failure with no pause gate, fails this step loudly rather than silently skipping
    /// focus (which would quietly ruin the subsequent frames). A step reached while the mount is parked
    /// is skipped: the scope stands still, so there is nothing to focus on.
    /// </summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class RunAutofocus : SequenceItem {

        public RunAutofocus(IAutofocusExecutor? autofocusExecutor = null, ITelescopeMediator? telescopeMediator = null) {
            this.autofocusExecutor = autofocusExecutor;
            this.telescopeMediator = telescopeMediator;
        }

        private readonly IAutofocusExecutor? autofocusExecutor;
        private readonly ITelescopeMediator? telescopeMediator;

        /// <summary>A failed sweep is tried this many times in all before the run parks.</summary>
        internal const int MaxAttempts = 3;

        /// <summary>How long a focus from Resume stands in for this step: longer than a guider calibration, which may come
        /// between the two.</summary>
        internal static readonly TimeSpan ResumeFocusHolds = TimeSpan.FromMinutes(15);

        private ResumeFocus? focusedByResume;

        /// <summary>#1589 — set by Resume when its own autofocus worked and this step is the next thing that needs focus:
        /// the step is then skipped, once, while that focus still holds. Never saved with the plan.</summary>
        public ResumeFocus? FocusedByResume {
            get => Volatile.Read(ref focusedByResume);
            set => Volatile.Write(ref focusedByResume, value);
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (autofocusExecutor is null) {
                throw new SequenceEntityFailedException("Autofocus is not wired for sequence execution on this daemon.");
            }
            // #1892: imaging on out of focus ruins every frame. Retry, then park awaiting the user (the Start
            // Guiding pattern; Resume tries again). Outside a run (no pause gate) the failure throws as before.
            var gate = ItemUtility.GetPauseGate(Parent);
            while (true) {
                // A plan that ends with a park and then an autofocus ran one on a parked mount (2026-12-22).
                if (telescopeMediator?.GetInfo() is { Connected: true, AtPark: true }) {
                    const string parked = "Autofocus skipped: the mount is parked";
                    Logger.Info(parked);
                    progress.Report(new ApplicationStatus() { Status = parked });
                    return;
                }
                // Asked again after a park: the Resume that ended it may have focused already.
                if (TakeFocusFromResume(autofocusExecutor) is { } resumed) {
                    var said = $"Autofocus skipped: focused on Resume {Math.Round((DateTimeOffset.UtcNow - resumed.AtUtc).TotalMinutes)} min ago";
                    Logger.Info(said);
                    progress.Report(new ApplicationStatus() { Status = said });
                    return;
                }
                AutofocusFailure? failure = null;
                var failed = $"Autofocus failed {MaxAttempts} times";
                for (var attempt = 1; attempt <= MaxAttempts; attempt++) {
                    // #2437: a focuser that drops off USB for a few seconds must not cost all the attempts at once.
                    if (await autofocusExecutor.BringFocuserBackAsync(progress, token) is { } away) {
                        failure = new AutofocusFailure(away);
                        failed = "Autofocus did not run";
                        break;
                    }
                    if (await autofocusExecutor.RunAutofocusAsync(progress, token)) {
                        if (attempt > 1) {
                            Logger.Info($"Autofocus: succeeded on attempt {attempt}");
                        }
                        return;
                    }
                    token.ThrowIfCancellationRequested();
                    failure = autofocusExecutor.LastFailure;
                    if (failure is { Cancelled: true }) {
                        throw new SequenceEntityFailedException("Autofocus was cancelled.");
                    }
                    Logger.Warning($"Autofocus: attempt {attempt} of {MaxAttempts} failed: {failure?.Reason ?? "no reason reported"}");
                }
                // Here Resume runs it again.
                var why = (failure?.Reason ?? "see the daemon log (probe quality, curve fit, or focuser fault)").Replace(", then run autofocus again", "", StringComparison.Ordinal);
                // A reason that says what to do ("what is wrong — what to do") needs no second advice.
                var hint = why.Contains(" — ", StringComparison.Ordinal) ? " Then press Resume to try again."
                    : failure is { AtFocuserLimit: true }
                    ? " The best focus sat at the focuser's travel limit: re-zero the focuser or move it out, then press Resume."
                    : " Check the focuser and sky, then press Resume to try again.";
                if (gate is null) {
                    throw new SequenceEntityFailedException($"{failed}: {why}.{hint}");
                }
                Logger.Warning($"{failed} ({why}) - pausing the run awaiting the user");
                progress.Report(new ApplicationStatus() {
                    Status = $"{failed} ({why}).{hint}"
                });
                gate.RequestPause(PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
                Logger.Info("Autofocus: resumed - trying again");
            }
        }

        /// <summary>The focus from Resume when it still holds: recent, and the focuser and the filter where it left them.
        /// Gone after one look, whatever the answer.</summary>
        private ResumeFocus? TakeFocusFromResume(IAutofocusExecutor executor) {
            if (Interlocked.Exchange(ref focusedByResume, null) is not { } focus) {
                return null;
            }
            var age = DateTimeOffset.UtcNow - focus.AtUtc;
            if (age >= TimeSpan.Zero && age < ResumeFocusHolds && executor.CurrentFocus == focus.Place) {
                return focus;
            }
            Logger.Info("Autofocus: the focus found on Resume no longer holds (too old, or the focuser or filter changed) - running");
            return null;
        }

        public override object Clone() {
            return new RunAutofocus(autofocusExecutor, telescopeMediator) {
                Icon = Icon,
                Name = Name,
                Category = Category,
                Description = Description,
            };
        }
    }
}
