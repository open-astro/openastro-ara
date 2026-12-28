#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using System;
using System.Linq;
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
    /// When the pictures are blurred the same try cannot work either: one autofocus takes its place, if the plan uses
    /// autofocus and a focuser is connected; otherwise the run pauses at once. After that autofocus the step centers where
    /// the mount stands, so blurred stars never add a slew. Each Resume brings one slew and, when needed, one autofocus.
    /// </summary>
    internal static class GoToOrPause {

        /// <summary>#2067 — why the run waits for the user when the mount was not stopped by a person.</summary>
        internal const string StoppedByAra = "Ara parked or stopped the mount.";

        /// <param name="goTo">The go-to. True = the mount stands at the target already: center there, without the opening slew.</param>
        /// <param name="autofocus">Runs the one autofocus when the stars are blurred; null = none on this daemon.</param>
        public static Task RunAsync(ISequenceItem step, Func<bool, Task> goTo, IProgress<ApplicationStatus>? progress, CancellationToken token, IAutofocusExecutor? autofocus = null) {
            var skips = step.ErrorBehavior == InstructionErrorBehavior.SkipInstructionSetOnError;
            var gate = skips || step.ErrorBehavior == InstructionErrorBehavior.ContinueOnError ? ItemUtility.GetPauseGate(step.Parent) : null;
            return RunAsync(gate, skips || ItemUtility.GetTargetBlock(step) is not null, goTo, progress, token, PlanFocuses(step.Parent) ? autofocus : null);
        }

        /// <param name="gate">The run's pause gate; null = a failure is thrown to the caller at once.</param>
        /// <param name="endsBelowHorizon">Whether the caller ends the target when it is under the horizon limit.</param>
        /// <param name="goTo">The go-to. True = the mount stands at the target already: center there, without the opening slew.</param>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Whatever stopped the go-to (mount, camera, solver), the run must not image from where it is: retried, then paused with its message. The run's own cancellation is rethrown.")]
        public static async Task RunAsync(PauseGate? gate, bool endsBelowHorizon, Func<bool, Task> goTo, IProgress<ApplicationStatus>? progress, CancellationToken token, IAutofocusExecutor? autofocus = null) {
            var retried = false;
            var focused = false; // an autofocus worked since the last slew, so the next try needs none
            while (true) {
                string reason;
                var kind = PauseKind.AwaitingUser;
                var what = "The mount did not reach the target.";
                try {
                    await goTo(focused);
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
                } catch (Exception ex) when (token.IsCancellationRequested) {
                    // The run was stopped and a device or the solver answered with a failure: the go-to did not fail.
                    throw new OperationCanceledException("The run was stopped during the go-to.", ex, token);
                } catch (TargetBelowHorizonException) when (endsBelowHorizon) {
                    throw;
                } catch (Exception ex) when (gate is not null) {
                    reason = ex.Message;
                    if (ex is MountStoppedException { ByPerson: true }) {
                        // #2067 — a person stopped the mount, and is there: their ordinary pause, as Stop Mount's own. Waiting for
                        // an absent user would start the unattended shutdown, and its end parks the mount they stopped.
                        kind = PauseKind.User;
                        gate.MountStopped = true;
                    } else if (ex is MountStoppedException) {
                        reason = StoppedByAra;
                        kind = gate.IsPausedOtherThanByPrompt ? PauseKind.User : kind; // the weather's own pause came first, and ends by itself
                    }
                    if (ex is RotatorRangeException) {
                        what = "The camera was not turned for this target.";
                    } else if (ex is CenteringFailedException { MountRefused: false } or PlateSolverConfigurationException or CameraUnavailableException) {
                        what = "The target is not centered.";
                    }
                    if (ex is CenteringFailedException { Stars: FrameStars.Blurred }) {
                        // The same try again gives the same blurred picture: focus once, or ask the user at once.
                        if (focused) {
                            reason = $"{FrameStarsJudge.Cause(FrameStars.Blurred)} Autofocus did not help. Check the focuser and the sky.";
                        } else if (autofocus?.CurrentFocus is not null) {
                            var focusFailure = gate.IsPauseRequested ? null : await FocusAsync(autofocus, progress, token);
                            retried = true;
                            if (gate.IsPauseRequested) {
                                // A hold for the user that came meanwhile (a tracking stop) holds what comes next, and the mount
                                // may stand elsewhere after it: Resume starts over with a slew, as below. (A person's Pause and
                                // a safety pause cancel the token instead: the whole step runs again.)
                                await gate.WaitWhilePausedAsync(token);
                                continue;
                            }
                            if (focusFailure is null) {
                                focused = true;
                                continue;
                            }
                            reason = focusFailure;
                        }
                    } else if (!retried && ex is not (TargetBelowHorizonException or RotatorRangeException or MountStoppedException)) {
                        retried = true;
                        Logger.Warning($"Go to target: {reason} — trying once more before pausing");
                        continue;
                    }
                }
                Logger.Error($"Go to target: {reason} — pausing the run awaiting the user");
                progress?.Report(new ApplicationStatus() {
                    Status = $"{what} {reason} Press Resume to try again"
                });
                gate.RequestPause(kind);
                await gate.WaitWhilePausedAsync(token);
                // One slew per Resume: Resume re-centers by itself too, and a third mount fault in a row parks the rig.
                retried = true;
                focused = false;
                Logger.Info("Go to target: resumed — trying again");
            }
        }

        /// <summary>One autofocus for blurred stars. Null = it worked; otherwise what to tell the user.</summary>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Whatever stopped the autofocus, the run pauses with a reason, as for the go-to itself. The run's own cancellation is rethrown.")]
        private static async Task<string?> FocusAsync(IAutofocusExecutor autofocus, IProgress<ApplicationStatus>? progress, CancellationToken token) {
            Logger.Warning("Go to target: the stars are blurred — running autofocus once before trying again");
            progress?.Report(new ApplicationStatus() { Status = "The stars are blurred. Running autofocus, then centering again" });
            string? why;
            try {
                if (await autofocus.RunAutofocusAsync(progress ?? new Progress<ApplicationStatus>(), token)) {
                    return null;
                }
                why = autofocus.LastFailure?.Reason;
            } catch (OperationCanceledException) when (token.IsCancellationRequested) {
                throw;
            } catch (Exception ex) {
                why = ex.Message;
            }
            token.ThrowIfCancellationRequested();
            Logger.Warning($"Go to target: the autofocus for blurred stars failed: {why ?? "no reason reported"}");
            return $"{FrameStarsJudge.Cause(FrameStars.Blurred)} Autofocus did not work{(why is null ? "" : $" ({why.TrimEnd('.')})")}. Check the focuser and the sky.";
        }

        /// <summary>Whether the plan around <paramref name="context"/> uses autofocus: a step or a trigger of it that is not
        /// switched off. A plan without one was made to leave the focuser alone.</summary>
        public static bool PlanFocuses(ISequenceContainer? context) => ItemUtility.GetRootContainer(context) is { } plan && Focuses(plan);

        private static bool Focuses(ISequenceContainer container) =>
            container.GetItemsSnapshot().Any(item => item.Status != SequenceEntityStatus.DISABLED
                && (item is RunAutofocus || (item is ISequenceContainer inner && Focuses(inner))))
            || (container is ITriggerable triggerable && triggerable.GetTriggersSnapshot().Any(trigger =>
                trigger.Status != SequenceEntityStatus.DISABLED && trigger is SequenceTrigger { TriggerRunner: { } runner } && Focuses(runner)));
    }
}
