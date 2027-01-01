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
using OpenAstroAra.Core.Utility.Notification;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Input;

namespace OpenAstroAra.Sequencer.SequenceItem {

    [JsonObject(MemberSerialization.OptIn)]
    [SuppressMessage("Naming", "CA1724:Type names should not match namespaces",
        Justification = "SequenceItem is the established public base type of the inherited OpenAstroAra.Sequencer.SequenceItem namespace (NINA-derived API). Renaming either the type or the namespace would break the serialized sequence format and every derived instruction. CA1724 documents that suppression is safe for shipping libraries.")]
    public abstract class SequenceItem : SequenceHasChanged, ISequenceItem, IRunningSince {

        protected SequenceItem() {
        }

        protected SequenceItem(SequenceItem cloneMe) {
            CopyMetaData(cloneMe);
        }

        protected void CopyMetaData(SequenceItem cloneMe) {
            Icon = cloneMe.Icon;
            Name = cloneMe.Name;
            Category = cloneMe.Category;
            Description = cloneMe.Description;
            Attempts = cloneMe.Attempts;
            ErrorBehavior = cloneMe.ErrorBehavior;
        }

        private string name = string.Empty;
        private bool showMenu;
        private SequenceEntityStatus status = SequenceEntityStatus.CREATED;
        public ICommand AddCloneToParentCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>((o) => { AddCloneToParent(); ShowMenu = false; });
        public string Category { get; set; } = string.Empty;
        public string Description { get; set; } = string.Empty;
        public virtual ICommand DetachCommand => new GalaSoft.MvvmLight.Command.RelayCommand(Detach);
        public string Icon { get; set; } = string.Empty;
        public ICommand MoveDownCommand => new GalaSoft.MvvmLight.Command.RelayCommand(MoveDown);
        public ICommand MoveUpCommand => new GalaSoft.MvvmLight.Command.RelayCommand(MoveUp);
        public ICommand DisableEnableCommand => new GalaSoft.MvvmLight.Command.RelayCommand(() => {
            if (Status != SequenceEntityStatus.DISABLED) {
                Status = SequenceEntityStatus.DISABLED;
                ShowMenu = false;
            } else {
                Status = SequenceEntityStatus.CREATED;
            }

        });

        public string Name {
            get => name;
            set {
                name = value;
                RaisePropertyChanged();
            }
        }

        [JsonProperty]
        public ISequenceContainer? Parent { get; private set; }

        /// <summary>Did this item's most recent <see cref="Run"/> finish? Null before it has run. Unlike
        /// <see cref="Status"/>, a loop's block reset leaves it alone, so the next pass's triggers still
        /// know a failed frame failed when it was the block's last item (2026-10-16: every failed frame
        /// of a SmartExposure loop still dithered). Not persisted: it describes this run only.</summary>
        public bool? LastRunFinished { get; private set; }

        private static long starts;

        /// <summary>#2501 — the running number of this item's most recent start, over all items: the higher one started later. 0 before it has run,
        /// and a skip or a reset leaves it alone. Neither copied nor persisted, as <see cref="LastRunFinished"/>.</summary>
        internal long StartedAs { get; private set; }

        private InstructionErrorBehavior errorBehavior = InstructionErrorBehavior.ContinueOnError;

        [JsonProperty]
        public virtual InstructionErrorBehavior ErrorBehavior {
            get => errorBehavior;
            set {
                errorBehavior = value;
                RaisePropertyChanged();
            }
        }

        private int attempts = 1;

        [JsonProperty]
        public virtual int Attempts {
            get => attempts;
            set {
                if (value > 0) {
                    attempts = value;
                    RaisePropertyChanged();
                }
            }
        }

        public virtual ICommand ResetProgressCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>((o) => { ResetProgressCascaded(); ShowMenu = false; });

        public bool ShowMenu {
            get => showMenu;
            set {
                showMenu = value;
                RaisePropertyChanged();
            }
        }

        public ICommand ShowMenuCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>((o) => ShowMenu = !ShowMenu, (o) => Status != SequenceEntityStatus.DISABLED);

        public SequenceEntityStatus Status {
            get => status;
            set {
                // #1155 — stamp the moment an item starts running (the run ETA subtracts the
                // elapsed part of a running instruction); cleared on any other transition.
                if (value != SequenceEntityStatus.RUNNING) {
                    Volatile.Write(ref _runningSinceTicks, 0);
                } else if (status != SequenceEntityStatus.RUNNING) {
                    StampRunningSince(); // first entry only: a re-assigned RUNNING keeps its stamp
                }
                status = value;
                RaisePropertyChanged();
            }
        }

        // UTC ticks, 0 = not running. A long with Volatile access, not a DateTimeOffset?: the sequence
        // thread writes it while the run-state / WS / checkpoint threads read it during the ETA walk,
        // and a 24-byte nullable struct can tear (hasValue set, value still default → an "elapsed" of
        // two millennia, charging a running exposure 0 until the cache turns over).
        private long _runningSinceTicks;

        private void StampRunningSince() => Volatile.Write(ref _runningSinceTicks, DateTimeOffset.UtcNow.UtcTicks);

        /// <inheritdoc cref="IRunningSince.RunningSinceUtc"/>
        public DateTimeOffset? RunningSinceUtc {
            get {
                var ticks = Volatile.Read(ref _runningSinceTicks);
                return ticks == 0 ? null : new DateTimeOffset(ticks, TimeSpan.Zero);
            }
        }

        public void AddCloneToParent() {
            Parent?.Add((ISequenceItem)this.Clone());
        }

        public virtual void AfterParentChanged() {
            //Hook for behavior when parent changes
        }

        public void AttachNewParent(ISequenceContainer? newParent) {
            Parent = newParent;

            AfterParentChanged();
        }

        public abstract object Clone();

        public void Detach() {
            // ISimpleDSOContainer-guarded confirm-prompt removed — interface
            // was in the deleted ViewModel namespace per playbook §8.1.
            // Headless detach always proceeds; REST callers gate.
            if (!AskHasChanged(Name)) {
                Parent?.Remove(this);
            }
        }

        public abstract Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token);

        public virtual TimeSpan GetEstimatedDuration() {
            return TimeSpan.Zero;
        }

        public virtual void MoveDown() {
            Parent?.MoveDown(this);
        }

        public virtual void MoveUp() {
            Parent?.MoveUp(this);
        }

        public virtual void ResetProgress() {
            if (this.Status != SequenceEntityStatus.DISABLED) {
                this.Status = SequenceEntityStatus.CREATED;
            }
        }

        public virtual void ResetProgressCascaded() {
            ResetProgress();
            this.Parent?.ResetProgressCascaded();
        }

        /// <summary>The check of <see cref="Run"/> right before the item starts. False fails the item with its
        /// <see cref="IValidatable.Issues"/>. An item that answers a missing device while it runs leaves that to its execution.</summary>
        protected virtual bool MayStart() => this is not IValidatable validatable || this is ISequenceContainer || validatable.Validate();

        private CancellationTokenSource? localCts;

        private void RunErrorBehavior(ISequenceRootContainer? root) {
            var attemptWord = Attempts != 1 ? "attempts" : "attempt";
            Status = SequenceEntityStatus.FAILED;
            switch (ErrorBehavior) {
                case InstructionErrorBehavior.AbortOnError:
                    Logger.Error($"Instruction {Name} failed after {Attempts} {attemptWord}. Error behavior is set to {ErrorBehavior}. Aborting Sequence!");
                    _ = root?.Interrupt();
                    break;

                case InstructionErrorBehavior.ContinueOnError or InstructionErrorBehavior.SkipInstructionSetOnError
                        when this is ISkyTargetStep step && BlockTarget.BlockLeftWithoutTarget(step) is { } block:
                    // #2501 — each set up to the block: Interrupt tells the sets inside a little later, and they would start their next step.
                    Logger.Error($"Instruction {Name} failed after {Attempts} {attemptWord}. The block {block.Name} has no target, so the rest of it is skipped.");
                    for (var c = Parent; c is not null; c = ReferenceEquals(c, block) ? null : c.Parent) {
                        _ = c.Interrupt();
                    }
                    break;

                case InstructionErrorBehavior.SkipInstructionSetOnError:
                    Logger.Error($"Instruction {Name} failed after {Attempts} {attemptWord}. Error behavior is set to {ErrorBehavior}. Skipping current instruction set.");
                    _ = Parent?.Interrupt();
                    break;

                case InstructionErrorBehavior.SkipToSequenceEndInstructions:
                    Logger.Error($"Instruction {Name} failed after {Attempts} {attemptWord}. Error behavior is set to {ErrorBehavior}. Skipping to end of sequence instructions.");
                    if (root != null) { _ = SkipToEndOfSequence(root); }
                    break;

                case InstructionErrorBehavior.ContinueOnError when this is IGoToTargetStep && (ItemUtility.GetTargetBlock(this) ?? Parent) is { } target:
                    // The mount is not on this target: whatever comes next would be filed under the wrong name.
                    Logger.Error($"Instruction {Name} failed after {Attempts} {attemptWord}. The mount is not on the target, so the rest of {target.Name} is skipped.");
                    _ = target.Interrupt();
                    break;

                default:
                    Logger.Error($"Instruction {Name} failed after {Attempts} {attemptWord}. Error behavior is set to {ErrorBehavior}. Continuing.");
                    break;
            }
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Per-attempt instruction execution boundary: an instruction's Execute() may throw any exception type. All must be captured here to log, raise the failure event, and drive the retry loop / configured InstructionErrorBehavior. CA1031 documents that catching general exceptions is acceptable at such top-level/boundary handlers that log and recover.")]
        public async Task Run(IProgress<ApplicationStatus> progress, CancellationToken token) {
            using (localCts = CancellationTokenSource.CreateLinkedTokenSource(token)) {
                if (Status == SequenceEntityStatus.CREATED) {
                    Status = SequenceEntityStatus.RUNNING;
                    LastRunFinished = false;
                    StartedAs = Interlocked.Increment(ref starts);

                    var root = ItemUtility.GetRootContainer(this.Parent);

                    try {
                        Logger.Info($"Starting {this}");
                        if (!MayStart()) {
                            RunErrorBehavior(root);
                            throw new SequenceEntityFailedValidationException(string.Join(", ", (this as IValidatable)?.Issues ?? []));
                        }

                        if (root != null && !(this is ISequenceContainer)) {
                            root.AddRunningItem(this);
                        }

                        var success = false;
                        Exception? lastAttemptException = null;
                        for (int i = 0; i < Attempts; i++) {
                            // #1155 — each attempt starts the clock again: a retried 300 s exposure
                            // owes its full length on the second try, not 0.
                            StampRunningSince();
                            using var checkTokenSource = new CancellationTokenSource();
                            var checkTimeout = TimeSpan.FromMinutes(2);
                            try {
                                if (this is ISequenceContainer) {
                                    await this.Execute(progress, localCts.Token);
                                } else {
                                    var localToken = localCts.Token;
                                    var checkToken = checkTokenSource.Token;
                                    var checkTask = Task.Run(async () => {
                                        try {
                                            while (!localToken.IsCancellationRequested) {
                                                await Task.Delay(TimeSpan.FromSeconds(1), checkToken);
                                            }
                                            await Task.Delay(10, checkToken);
                                            await CoreUtil.Wait(checkTimeout, progress, Loc.Instance["Lbl_SequenceItem_WaitingForCancellation"], checkToken);
                                        } catch (OperationCanceledException) { }

                                    }, checkToken);
                                    var executionTask = this.Execute(progress, localToken);
                                    var completedTask = await Task.WhenAny(checkTask, executionTask);
                                    if (completedTask == checkTask) {
                                        Logger.Error($"Execution for {this} did not finish after being cancelled for over {checkTimeout.Minutes} minutes! Continuing...");
                                        Notifier.ShowError(string.Format(CultureInfo.CurrentCulture, Loc.Instance["Lbl_SequenceItem_SkippingAfterFailedCancellation"], this, checkTimeout.Minutes));
                                        root?.RaiseFailureEvent(this, new SequenceEntityFailedException($"Execution for {this} did not finish after being cancelled for over {checkTimeout.Minutes} minutes!"));
                                    } else {
                                        // Ensure any exceptions from main task are observed
                                        await executionTask;
                                    }
                                    localToken.ThrowIfCancellationRequested();
                                }

                                Logger.Info($"Finishing {this}");
                                Status = SequenceEntityStatus.FINISHED;
                                LastRunFinished = true;
                                success = true;
                                break;
                            } catch (SequenceItemSkippedException) {
                                throw;
                            } catch (SequenceItemNotReadyException) {
                                throw;
                            } catch (OperationCanceledException) {
                                throw;
                            } catch (MountStoppedException ex) when (ItemUtility.GetPauseGate(this.Parent) is not null) {
                                // #2067 — the step did not fail: the mount was stopped. Whatever the step does on an error (go
                                // on, or go to the end of the plan with its park) would move it again, so the run pauses, as Stop
                                // Mount pauses it, and the step runs again on Resume. Nobody is there when Ara stopped the mount
                                // itself: then the run waits for the user.
                                Logger.Warning($"{this} - The mount was stopped. Pausing the run; the step runs again on Resume.");
                                var gate = ItemUtility.GetPauseGate(this.Parent)!;
                                if (ex.ByPerson) {
                                    gate.MountStopped = true;
                                } else {
                                    localCts.Token.ThrowIfCancellationRequested(); // its own pause came first, and ends by itself
                                    progress?.Report(new ApplicationStatus { Status = $"{GoToOrPause.StoppedByAra} Check the mount. Press Resume to run this step again" });
                                }
                                gate.RequestPause(ex.ByPerson || gate.IsPausedOtherThanByPrompt ? PauseKind.User : PauseKind.AwaitingUser); // in a parallel block a pause cancels nothing
                                await gate.WaitWhilePausedAsync(localCts.Token);
                                i--; // no attempt was used up
                            } catch (Exception ex) {
                                // Per-attempt instruction execution boundary: an Execute() implementation
                                // may throw any exception. It is logged and surfaced via RaiseFailureEvent,
                                // then the retry loop / configured InstructionErrorBehavior takes over.
                                Logger.Error($"{this} - ", ex);
                                success = false;
                                lastAttemptException = ex;
                                root?.RaiseFailureEvent(this, ex);
                                if (ex is MountStoppedException) {
                                    break; // #2067 — another attempt would move the mount after the user stopped it
                                }
                            } finally {
                                try {
                                    await checkTokenSource.CancelAsync();
                                } catch (ObjectDisposedException) { }
                            }
                        }

                        if (!success) {
                            RunErrorBehavior(root);
                            // Attempts exhausted: the per-attempt raises above all fired while the
                            // item was still RUNNING (it might yet have succeeded on a retry); this
                            // is the raise that carries the actual FAILED transition. Every path
                            // that turns an item FAILED must raise exactly once with that status —
                            // FailureEvent subscribers (the server's per-occurrence
                            // instruction-failure channel) rely on it as their only signal.
                            root?.RaiseFailureEvent(this, lastAttemptException
                                ?? new SequenceEntityFailedException($"{this} failed after {Attempts} attempt(s)"));
                        }
                    } catch (SequenceEntityFailedException ex) {
                        Logger.Error($"Failed: {this} - " + ex.Message);
                        Status = SequenceEntityStatus.FAILED;
                        root?.RaiseFailureEvent(this, ex);
                    } catch (SequenceEntityFailedValidationException ex) {
                        Logger.Error($"Failed validation: {this} - " + ex.Message);
                        Status = SequenceEntityStatus.FAILED;
                        root?.RaiseFailureEvent(this, ex);
                    } catch (SequenceItemNotReadyException ex) {
                        // Neither run nor failed: the strategy asks this item again, in a sequential block after the triggers.
                        Logger.Info($"Not started: {this} - {ex.Message}");
                        Status = SequenceEntityStatus.CREATED;
                    } catch (SequenceItemSkippedException) {
                        Logger.Warning($"Skipped {this}");
                        Status = SequenceEntityStatus.SKIPPED;
                    } catch (OperationCanceledException) {
                        if (token.IsCancellationRequested) {
                            Status = SequenceEntityStatus.CREATED;
                            Logger.Debug($"Cancelled {this}");
                            throw;
                        } else {
                            Status = SequenceEntityStatus.SKIPPED;
                            Logger.Debug($"Skipped {this}");
                        }
                    } finally {
                        progress?.Report(new ApplicationStatus());
                        if (root != null && !(this is ISequenceContainer)) {
                            root.RemoveRunningItem(this);
                        }
                    }
                }
            }
        }

        /// <summary>Asked by the strategy of the block right before <see cref="Run"/>: may the item start now
        /// (<see cref="IStartsWhenReady"/>)? While it waits it is the running item, for the live status, Skip and live
        /// edits; after that it is as if it had not started. True after a Skip, so that the plan goes on past it.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Instruction boundary: WaitUntilReady runs arbitrary instruction code. A fault is logged and the item runs, where its attempts and error behavior apply; it must not end the run from here.")]
        public async Task<bool> BecomeReady(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (this is not IStartsWhenReady waits || Status != SequenceEntityStatus.CREATED) {
                return true;
            }
            var root = ItemUtility.GetRootContainer(this.Parent);
            using (localCts = CancellationTokenSource.CreateLinkedTokenSource(token)) {
                Status = SequenceEntityStatus.RUNNING;
                Volatile.Write(ref _runningSinceTicks, 0); // the wait is no part of its duration
                LastRunFinished = false;
                root?.AddRunningItem(this);
                try {
                    return await waits.WaitUntilReady(progress, localCts.Token);
                } catch (OperationCanceledException) when (token.IsCancellationRequested) {
                    throw;
                } catch (OperationCanceledException) {
                    return true;
                } catch (Exception ex) {
                    Logger.Error($"{this} - ", ex);
                    return true;
                } finally {
                    root?.RemoveRunningItem(this);
                    if (Status == SequenceEntityStatus.RUNNING) {
                        Status = SequenceEntityStatus.CREATED;
                    }
                }
            }
        }

        private static async Task<bool> SkipToEndOfSequence(ISequenceRootContainer root) {
            var startContainer = root.Items[0] as ISequenceContainer;
            var targetContainer = root.Items[1] as ISequenceContainer;
            if (startContainer?.Status == SequenceEntityStatus.RUNNING) {
                await startContainer.Interrupt();
                await Task.Delay(100);
            }
            if (targetContainer?.Status == SequenceEntityStatus.RUNNING) {
                await targetContainer.Interrupt();
            }
            return true;
        }

        public void Skip() {
            if (this.Status != SequenceEntityStatus.DISABLED) {
                this.Status = SequenceEntityStatus.SKIPPED;
                try {
                    localCts?.Cancel();
                } catch (ObjectDisposedException) { }
            }
        }

        public virtual void Initialize() {
        }

        public virtual void SequenceBlockInitialize() {
        }

        public virtual void SequenceBlockStarted() {
        }

        public virtual void SequenceBlockFinished() {
        }

        public virtual void SequenceBlockTeardown() {
        }

        public virtual void Teardown() {
        }
    }
}