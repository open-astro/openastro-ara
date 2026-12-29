#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;

namespace OpenAstroAra.Sequencer.Container.ExecutionStrategy {

    public class SequentialStrategy : IExecutionStrategy {

        public object Clone() {
            return new SequentialStrategy();
        }

        public async Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
            ISequenceItem? previous = null;
            ISequenceItem? next = null;
            bool canContinue = true;
            var root = ItemUtility.GetRootContainer(context);
            // §38 headless pause: the run's gate hangs off the root container (null
            // when pause isn't wired, e.g. standalone container tests). Awaited at
            // every instruction boundary BEFORE the pre-item triggers, so a trigger
            // whose condition ripened during a long pause (meridian flip!) is
            // evaluated fresh on resume rather than with pre-pause state.
            var pauseGate = (root as IPauseGateHost)?.PauseGate;

            context.Iterations = 0;
            InitializeBlock(context);

            try {
                while (((next, canContinue) = GetNextItem(context, previous)).next != null && canContinue) {
                    StartBlock(context);

                    (next, canContinue) = GetNextItem(context, previous);
                    // The finished item the triggers are told of before the next one. Null once they
                    // are asked a second time: after a pause that a trigger armed, or while the next
                    // item waits to start (see below).
                    var finished = previous;
                    // The triggers that ran since that item finished: while the next one waits to start, no
                    // trigger but the meridian flip runs twice, unless the run was paused in between.
                    var ran = new HashSet<ISequenceTrigger>();
                    var pausesSeen = pauseGate?.Pauses ?? 0;
                    var endedInWait = false;
                    void AskAgain() {
                        finished = null;
                        (next, canContinue) = GetNextItem(context, previous);
                        endedInWait = next != null && !canContinue;
                    }
                    while (next != null && canContinue) {
                        token.ThrowIfCancellationRequested();
                        if (pauseGate != null) {
                            var pauses = pauseGate.Pauses;
                            await pauseGate.WaitWhilePausedAsync(token);
                            if (pauseGate.Pauses != pausesSeen) {
                                ran.Clear(); // much can change in a pause (it got colder: focus again)
                            }
                            pausesSeen = pauses; // one that began since then is seen at the next look
                        }
                        if (pauseGate != null && !pauseGate.HoldsAfterMountStop() && pauseGate.TakeFlipToAskFirst() is { } flip) {
                            await FlipFirst(flip, context, next, progress, token);
                            if (pauseGate.IsPauseRequested) {
                                continue; // the flip failed, or a Pause came during it: no other trigger runs on that mount
                            }
                        }
                        var triggersInterrupt = pauseGate?.InterruptToken ?? CancellationToken.None;
                        await RunTriggers(context, finished, next, ran, progress, token);
                        if (triggersInterrupt.IsCancellationRequested && !token.IsCancellationRequested) {
                            // A pause stopped a trigger (an autofocus): suspend, then ask the
                            // triggers again before this item.
                            continue;
                        }
                        if (pauseGate != null) {
                            // A trigger can arm the gate itself (§58.12: a failed
                            // meridian flip pauses the run awaiting the user). Wait
                            // again so the suspension lands BEFORE this item — the
                            // pre-trigger wait above has already been passed, and
                            // imaging must not continue on a rig in safe rest.
                            // Free when the gate is unarmed. The wait is never skipped: it
                            // also carries the Stop check.
                            var armedByATrigger = pauseGate.IsPauseRequested;
                            await pauseGate.WaitWhilePausedAsync(token);
                            if (armedByATrigger) {
                                // #1589 — after Resume the triggers are asked again before this
                                // item: the flip that failed is tried again, or the run waits
                                // again, before any frame. Of the plan's own steps only the flip
                                // trigger leaves a pause armed here (Dither, Start Guiding,
                                // Autofocus and a prompt wait inside themselves); a Pause pressed
                                // while a trigger ran lands here too, and asking again is harmless.
                                // Every trigger of the container is asked again, not only the flip:
                                // each one's ShouldTrigger decides, so a trigger whose work is done
                                // declines. A new trigger must stay safe to be asked twice in a row.
                                // Every trigger has had its turn for the item that finished, so the
                                // second ask names none: a trigger that counts finished frames (Dither,
                                // Autofocus after exposures) would count that frame twice, and a Dither
                                // that fired on the recount started guiding ahead of the flip trigger.
                                finished = null;
                                continue;
                            }
                        }
                        // §38.9 live edit — the pause window: `next` was picked
                        // BEFORE the gate suspended, so a live remove during the
                        // pause detaches it from this container (Remove nulls its
                        // Parent) while the loop still holds the reference. Re-
                        // validate on resume: a detached item must never execute —
                        // re-pick from the current snapshot instead.
                        if (!ReferenceEquals(next.Parent, context)) {
                            (next, canContinue) = GetNextItem(context, previous);
                            continue;
                        }
                        // An item can have to wait before it starts (a light for a cold sensor). The mount
                        // tracks on, so it waits a short while at a time: before it is asked again, the pause
                        // gate, the triggers (a flip that became due) and the conditions have their turn.
                        if (!await IsReady(next, pauseGate, progress, token)) {
                            AskAgain();
                            continue;
                        }
                        // A user's pause stops the instruction in progress, and it runs again on
                        // Resume (user, 2026-11-11); a frame (and a container, whose frames are
                        // its own items) still finishes first (unless the pause is a guiding-lost one, which
                        // stops a LIGHT and has it taken again on Resume; a dark or bias needs no guiding and
                        // finishes, #2169; a person's Pause stops every exposure, dark and bias too, #2172), and so does a flat set, which takes its
                        // frames inside one instruction and would shoot the whole set again.
                        if (pauseGate != null && next is not ISequenceContainer
                                && next is not SequenceItem.FlatDevice.FlatPanelFlats && next is not SequenceItem.FlatDevice.SkyFlats) {
                            var interrupt = next is IExposureItem exposure
                                ? (UnguidedExposureWriter.IsLight(exposure) ? pauseGate.FrameInterruptToken : pauseGate.ExposureInterruptToken)
                                : pauseGate.InterruptToken;
                            using var interruptible = CancellationTokenSource.CreateLinkedTokenSource(token, interrupt);
                            try {
                                await next.Run(progress, interruptible.Token);
                            } catch (OperationCanceledException) when (interrupt.IsCancellationRequested && !token.IsCancellationRequested) {
                                // Stopped by the pause: back to the gate, then run again.
                            }
                            if (interrupt.IsCancellationRequested && !token.IsCancellationRequested &&
                                    next.Status != SequenceEntityStatus.FINISHED) {
                                next.ResetProgress();
                                continue;
                            }
                        } else {
                            await next.Run(progress, token);
                        }
                        if (next is IStartsWhenReady && next.Status == SequenceEntityStatus.CREATED) {
                            AskAgain(); // it found at its start that it has to wait after all
                            continue;
                        }
                        previous = next;
                        finished = previous;
                        ran.Clear();

                        (next, canContinue) = GetNextItem(context, previous);
                        await RunTriggersAfter(context, previous, next, progress, token);
                    }

                    if (endedInWait) {
                        break; // the block's time ran out while its item waited: this pass was not finished, so no loop counts it
                    }
                    FinishBlock(context);

                    if (CanContinue(context, previous, next)) {
                        foreach (var item in context.GetItemsSnapshot()) {
                            if (item is ISequenceContainer sequenceContainer) {
                                sequenceContainer.ResetAll();
                            } else {
                                item.ResetProgress();
                            }
                        }
                    }
                }

                //Mark rest of items as skipped
                foreach (var item in context.GetItemsSnapshot().Where(x => x.Status == SequenceEntityStatus.CREATED)) {
                    item.Skip();
                }
            } finally {
                TeardownBlock(context);
            }
        }

        // #2406 — as a block's RunTriggers does, for a trigger whose own block may not have started. Guiding that it owes waits for
        // that block: a step before it may move the mount again.
        private static async Task FlipFirst(IMeridianFlipTrigger flip, ISequenceContainer context, ISequenceItem next, IProgress<ApplicationStatus> progress, CancellationToken token) {
            try {
                if (flip.Status != SequenceEntityStatus.DISABLED && flip.FlipDueBefore(next)) {
                    await flip.Run(context, progress, token);
                }
            } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or OperationCanceledException or System.IO.IOException) {
                Logger.Error(ex);
            }
        }

        /// <summary>A user's pause ends the wait at once, like any instruction in progress.</summary>
        private static async Task<bool> IsReady(ISequenceItem next, PauseGate? pauseGate, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (next is not IStartsWhenReady || next is not SequenceItem.SequenceItem item) {
                return true;
            }
            var interrupt = pauseGate?.InterruptToken ?? CancellationToken.None;
            using var interruptible = CancellationTokenSource.CreateLinkedTokenSource(token, interrupt);
            try {
                return await item.BecomeReady(progress, interruptible.Token);
            } catch (OperationCanceledException) when (interrupt.IsCancellationRequested && !token.IsCancellationRequested) {
                return false;
            }
        }

        private static void TeardownBlock(ISequenceContainer context) {
            foreach (var item in context.GetItemsSnapshot()) {
                item.SequenceBlockTeardown();
            }

            var conditionable = context as IConditionable;
            if (conditionable != null) {
                foreach (var condition in conditionable.GetConditionsSnapshot()) {
                    condition.SequenceBlockTeardown();
                }
            }
            var triggerable = context as ITriggerable;
            if (triggerable != null) {
                foreach (var trigger in triggerable.GetTriggersSnapshot()) {
                    trigger.SequenceBlockTeardown();
                }
            }
        }

        private static void InitializeBlock(ISequenceContainer context) {
            foreach (var item in context.GetItemsSnapshot()) {
                item.SequenceBlockInitialize();
            }

            var conditionable = context as IConditionable;
            if (conditionable != null) {
                foreach (var condition in conditionable.GetConditionsSnapshot()) {
                    condition.SequenceBlockInitialize();
                }
            }
            var triggerable = context as ITriggerable;
            if (triggerable != null) {
                foreach (var trigger in triggerable.GetTriggersSnapshot()) {
                    trigger.SequenceBlockInitialize();
                }
            }
        }

        private static (ISequenceItem?, bool) GetNextItem(ISequenceContainer context, ISequenceItem? previous) {
            var items = context.GetItemsSnapshot();
            var next = items.FirstOrDefault(x => x.Status == SequenceEntityStatus.CREATED);

            var canContinue = false;
            if (next != null) {
                canContinue = CanContinue(context, previous, next);
            }

            return (next, canContinue);
        }

        private static async Task RunTriggers(ISequenceContainer container, ISequenceItem? previousItem, ISequenceItem? nextItem, ISet<ISequenceTrigger> ran, IProgress<ApplicationStatus> progress, CancellationToken token) {
            var triggerable = container as ITriggerable;
            if (triggerable != null) {
                await triggerable.RunTriggers(previousItem, nextItem, progress, token, ran);
            }

            if (container?.Parent != null) {
                await RunTriggers(container.Parent, previousItem, nextItem, ran, progress, token);
            }
        }

        private static async Task RunTriggersAfter(ISequenceContainer container, ISequenceItem? previousItem, ISequenceItem? nextItem, IProgress<ApplicationStatus> progress, CancellationToken token) {
            var triggerable = container as ITriggerable;
            if (triggerable != null) {
                await triggerable.RunTriggersAfter(previousItem, nextItem, progress, token);
            }

            if (container?.Parent != null) {
                await RunTriggersAfter(container.Parent, previousItem, nextItem, progress, token);
            }
        }

        private static void StartBlock(ISequenceContainer container) {
            foreach (var item in container.GetItemsSnapshot()) {
                item.SequenceBlockStarted();
            }

            var conditionable = container as IConditionable;
            if (conditionable != null) {
                foreach (var condition in conditionable.GetConditionsSnapshot()) {
                    condition.SequenceBlockStarted();
                }
            }
            var triggerable = container as ITriggerable;
            if (triggerable != null) {
                foreach (var trigger in triggerable.GetTriggersSnapshot()) {
                    trigger.SequenceBlockStarted();
                }
            }
        }

        private static void FinishBlock(ISequenceContainer container) {
            container.Iterations++;

            foreach (var item in container.GetItemsSnapshot()) {
                item.SequenceBlockFinished();
            }

            var conditionable = container as IConditionable;
            if (conditionable != null) {
                foreach (var condition in conditionable.GetConditionsSnapshot()) {
                    condition.SequenceBlockFinished();
                }
            }

            var triggerable = container as ITriggerable;
            if (triggerable != null) {
                foreach (var trigger in triggerable.GetTriggersSnapshot()) {
                    trigger.SequenceBlockFinished();
                }
            }
        }

        private static bool CanContinue(ISequenceContainer container, ISequenceItem? previousItem, ISequenceItem? nextItem) {
            var conditionable = container as IConditionable;
            var canContinue = false;
            var conditions = conditionable?.GetConditionsSnapshot()?.Where(x => x.Status != SequenceEntityStatus.DISABLED).ToList();
            if (conditionable != null && conditions != null && conditions.Count > 0) {
                canContinue = conditionable.CheckConditions(previousItem, nextItem);
            } else {
                canContinue = container.Iterations < 1;
            }

            if (container.Parent != null) {
                canContinue = canContinue && CanContinue(container.Parent, previousItem, nextItem);
            }

            return canContinue;
        }
    }
}