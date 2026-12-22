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
    /// user and Resume tries again, as Start Guiding does. A step whose error setting the plan chose (skip the target, stop
    /// the run) keeps it, and a target under the horizon limit is skipped (<see cref="SequenceItem.SequenceItem"/>).
    /// </summary>
    internal static class GoToOrPause {

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Whatever stopped the go-to (mount, camera, solver), the run must not image from where it is: retried, then paused with its message. Cancellation is rethrown.")]
        public static async Task RunAsync(ISequenceItem step, Func<Task> goTo, IProgress<ApplicationStatus>? progress, CancellationToken token) {
            var gate = step.ErrorBehavior == InstructionErrorBehavior.ContinueOnError ? ItemUtility.GetPauseGate(step.Parent) : null;
            var retried = false;
            while (true) {
                try {
                    await goTo();
                    return;
                } catch (OperationCanceledException) {
                    throw;
                } catch (TargetBelowHorizonException) when (ItemUtility.GetTargetBlock(step) is not null) {
                    throw;
                } catch (Exception ex) when (gate is not null) {
                    if (!retried && ex is not TargetBelowHorizonException) {
                        retried = true;
                        Logger.Warning($"Go to target: {ex.Message} — trying once more before pausing");
                        continue;
                    }
                    Logger.Error($"Go to target: {ex.Message} — pausing the run awaiting the user");
                    progress?.Report(new ApplicationStatus() {
                        Status = $"The mount did not reach the target. {ex.Message} Press Resume to try again"
                    });
                    gate.RequestPause(PauseKind.AwaitingUser);
                    await gate.WaitWhilePausedAsync(token);
                    retried = false;
                    Logger.Info("Go to target: resumed — trying again");
                }
            }
        }
    }
}
