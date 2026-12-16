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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Input;

namespace OpenAstroAra.Sequencer.Trigger {

    [JsonObject(MemberSerialization.OptIn)]
    public abstract class SequenceTrigger : SequenceHasChanged, ISequenceTrigger {

        protected SequenceTrigger() {
            TriggerRunner = new SequentialContainer();
        }

        protected SequenceTrigger(SequenceTrigger cloneMe) : this() {
            CopyMetaData(cloneMe);
        }

        protected void CopyMetaData(SequenceTrigger cloneMe) {
            Icon = cloneMe.Icon;
            Name = cloneMe.Name;
            Category = cloneMe.Category;
            Description = cloneMe.Description;
        }

        [OnDeserializing]
        public void OnDeserializing(StreamingContext context) {
            this.TriggerRunner?.Items.Clear();
            this.TriggerRunner?.Conditions.Clear();
            this.TriggerRunner?.Triggers.Clear();
        }

        public string Name { get; set; } = string.Empty;

        public virtual bool AllowMultiplePerSet => false;

        public string Description { get; set; } = string.Empty;
        public string Icon { get; set; } = string.Empty;
        public string Category { get; set; } = string.Empty;

        private bool showMenu;

        public bool ShowMenu {
            get => showMenu;
            set {
                showMenu = value;
                RaisePropertyChanged();
            }
        }

        public ICommand ShowMenuCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>((o) => ShowMenu = !ShowMenu, (o) => Status != SequenceEntityStatus.DISABLED);
        public ICommand DisableEnableCommand => new GalaSoft.MvvmLight.Command.RelayCommand(() => {
            if (Status != SequenceEntityStatus.DISABLED) {
                Status = SequenceEntityStatus.DISABLED;
                ShowMenu = false;
            } else {
                Status = SequenceEntityStatus.CREATED;
            }

        });

        [JsonProperty]
        public ISequenceContainer? Parent { get; set; }

        [JsonProperty]
        public SequentialContainer TriggerRunner { get; protected set; }

        private SequenceEntityStatus status = SequenceEntityStatus.CREATED;

        public SequenceEntityStatus Status {
            get => status;
            set {
                status = value;
                RaisePropertyChanged();
            }
        }

        //public abstract string Description { get; }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Trigger execution boundary: a trigger's Validate()/Execute() may throw any exception type. All are logged, mark the trigger FAILED, and surface via RaiseFailureEvent so one trigger cannot crash the run loop. CA1031 sanctions general catches at such recover-and-report boundaries.")]
        public async Task Run(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (this.Status == SequenceEntityStatus.DISABLED) { return; }

            Status = SequenceEntityStatus.RUNNING;

            var root = ItemUtility.GetRootContainer(this.Parent);
            // The runner deliberately hangs off nothing (its items must not walk the enclosing
            // containers' triggers and conditions), so it carries the run's pause gate itself: a
            // Dither inside the Dither-after-exposures trigger parks the run when a dither fails (a
            // failed settle only warns, #1894), exactly like a Dither in the tree (2026-10-16: a
            // runner with no gate just failed the trigger instead of waiting for the user).
            if (this.TriggerRunner is IPauseGateHost runnerGate) {
                runnerGate.PauseGate = (root as IPauseGateHost)?.PauseGate;
            }
            try {
                Logger.Info($"Starting {this}");
                this.TriggerRunner.ResetAll();

                if (this is IValidatable validatable && !(this is ISequenceContainer)) {
                    if (!validatable.Validate()) {
                        throw new SequenceEntityFailedValidationException(string.Join(", ", validatable.Issues));
                    }
                }

                // A user's pause stops the trigger (an autofocus); it is asked again on Resume.
                var gate = RunsThroughPause ? null : (root as IPauseGateHost)?.PauseGate;
                using var interruptible = gate is null ? null : CancellationTokenSource.CreateLinkedTokenSource(token, gate.InterruptToken);
                await this.Execute(context, progress, interruptible?.Token ?? token);
                foreach (var instruction in TriggerRunner.GetItemsSnapshot()) {
                    if (instruction.Status == SequenceEntityStatus.FAILED) {
                        throw new SequenceEntityFailedException($"{(string.IsNullOrWhiteSpace(instruction.Name) ? instruction.GetType().Name : instruction.Name)} failed");
                    }
                }
                Status = SequenceEntityStatus.FINISHED;
            } catch (SequenceEntityFailedException ex) {
                Logger.Error($"Failed: {this} - " + ex.Message);
                Status = SequenceEntityStatus.FAILED;
                root?.RaiseFailureEvent(this, ex);
            } catch (SequenceEntityFailedValidationException ex) {
                Status = SequenceEntityStatus.FAILED;
                Logger.Error($"Failed validation: {this} - " + ex.Message);
                root?.RaiseFailureEvent(this, ex);
            } catch (OperationCanceledException) {
                Status = SequenceEntityStatus.CREATED;
            } catch (Exception ex) {
                Status = SequenceEntityStatus.FAILED;
                Logger.Error(ex);
                root?.RaiseFailureEvent(this, ex);
                //Todo Error policy - e.g. Continue; Throw and cancel; Retry;
            } finally {
                // The gate is lent for this run only; a cloned or standalone runner must not keep it.
                if (this.TriggerRunner is IPauseGateHost lent) {
                    lent.PauseGate = null;
                }
            }
        }

        public virtual void AfterParentChanged() {
        }

        public void AttachNewParent(ISequenceContainer? newParent) {
            Parent = newParent;

            AfterParentChanged();
        }

        /// <summary>
        /// True when firing this trigger now would collide with an imminent meridian flip —
        /// the §58 window check over the runner's first item plus the upcoming instruction.
        /// Triggers that yield to the flip (the §59.5 autofocus family) consult this AFTER
        /// deciding they want to fire, and must not mutate their own reference state until
        /// the veto has passed — a vetoed attempt retries on the next check.
        /// </summary>
        protected bool IsVetoedByImminentMeridianFlip(ISequenceItem? nextItem) {
            var duration = (TriggerRunner?.GetItemsSnapshot().FirstOrDefault()?.GetEstimatedDuration() ?? TimeSpan.Zero)
                + (nextItem?.GetEstimatedDuration() ?? TimeSpan.Zero);
            return Parent is { } parent && ItemUtility.IsTooCloseToMeridianFlip(parent, duration);
        }

        /// <summary>A user's pause never cuts this trigger short (a meridian flip): the pause lands
        /// after it. Every other trigger stops with the pause and is asked again on Resume.</summary>
        protected virtual bool RunsThroughPause => false;

        public abstract bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem);

        public virtual bool ShouldTriggerAfter(ISequenceItem? previousItem, ISequenceItem? nextItem) {
            return false;
        }

        public abstract Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token);

        public abstract object Clone();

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

        public ICommand DetachCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>((o) => Detach());

        public ICommand? MoveUpCommand => null;

        public ICommand? MoveDownCommand => null;

        public void Detach() {
            Parent?.Remove(this);
        }

        public void MoveUp() {
            throw new NotImplementedException();
        }

        public void MoveDown() {
            throw new NotImplementedException();
        }
    }
}