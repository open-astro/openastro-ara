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
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Sequencer.SequenceItem;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>A step that takes the mount to a target. When it fails, nothing after it in the target's block may run: the
    /// frames would show another part of the sky under this target's name.</summary>
    public interface IGoToTargetStep : ISequenceItem {
    }

    /// <summary>
    /// Runs a go-to so that a run never images on from a target it did not reach (night of 2026-12-21: a refused slew was
    /// followed by a 300 s frame of the field before, filed as Carina). One retry at once, then the run pauses awaiting the
    /// user and Resume tries again, as Start Guiding does. "Skip the rest of the target" pauses too: the app writes it on
    /// every target it plans, and one passing fault must not cost the target. A step set to stop the run or to jump to its
    /// end keeps that, and a target under the horizon limit is skipped (<see cref="SequenceItem.SequenceItem"/>).
    /// </summary>
    internal static class GoToOrPause {

        public static Task RunAsync(ISequenceItem step, Func<Task> goTo, IProgress<ApplicationStatus>? progress, CancellationToken token) {
            var skips = step.ErrorBehavior == InstructionErrorBehavior.SkipInstructionSetOnError;
            var gate = skips || step.ErrorBehavior == InstructionErrorBehavior.ContinueOnError ? ItemUtility.GetPauseGate(step.Parent) : null;
            return RunAsync(gate, skips || ItemUtility.GetTargetBlock(step) is not null, goTo, progress, token);
        }

        /// <param name="gate">The run's pause gate; null = a failure is thrown to the caller at once.</param>
        /// <param name="endsBelowHorizon">Whether the caller ends the target when it is under the horizon limit.</param>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Whatever stopped the go-to (mount, camera, solver), the run must not image from where it is: retried, then paused with its message. The run's own cancellation is rethrown.")]
        public static async Task RunAsync(PauseGate? gate, bool endsBelowHorizon, Func<Task> goTo, IProgress<ApplicationStatus>? progress, CancellationToken token) {
            var retried = false;
            while (true) {
                string reason;
                var what = "The mount did not reach the target.";
                try {
                    await goTo();
                    return;
                } catch (OperationCanceledException) when (token.IsCancellationRequested) {
                    throw;
                } catch (OperationCanceledException ex) {
                    // Not the run's own cancel: a device call that timed out, or a centring someone stopped. The engine would
                    // read it as "skipped" and image on. No second try by itself: whoever stopped it did not ask for a move.
                    reason = "A device did not answer in time, or the centering was stopped.";
                    if (gate is null) {
                        throw new SequenceEntityFailedException(reason, ex);
                    }
                } catch (TargetBelowHorizonException) when (endsBelowHorizon) {
                    throw;
                } catch (Exception ex) when (gate is not null) {
                    reason = ex.Message;
                    if (ex is RotatorRangeException) {
                        what = "The camera was not turned for this target.";
                    }
                    if (!retried && ex is not (TargetBelowHorizonException or RotatorRangeException)) {
                        retried = true;
                        Logger.Warning($"Go to target: {reason} — trying once more before pausing");
                        continue;
                    }
                }
                Logger.Error($"Go to target: {reason} — pausing the run awaiting the user");
                progress?.Report(new ApplicationStatus() {
                    Status = $"{what} {reason} Press Resume to try again"
                });
                gate.RequestPause(PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
                // One try per Resume: Resume re-centers by itself too, and a third mount fault in a row parks the rig.
                retried = true;
                Logger.Info("Go to target: resumed — trying again");
            }
        }
    }
}
