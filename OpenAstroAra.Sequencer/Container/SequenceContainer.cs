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
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container.ExecutionStrategy;
using OpenAstroAra.Sequencer.DragDrop;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Input;
namespace OpenAstroAra.Sequencer.Container {

    [JsonObject(MemberSerialization.OptIn)]
    public abstract class SequenceContainer : SequenceItem.SequenceItem, ISequenceContainer, IDropContainer, IConditionable, ITriggerable {

        [OnDeserialized]
        public void OnDeserialized(StreamingContext context) {
            AfterParentChanged();
            // A serialized body writes Parent as null, so re-establish the parent chain here: each
            // child points back at this container. Newtonsoft fires [OnDeserialized] bottom-up, so by
            // the time the root's hook runs the whole tree is wired — which running-item tracking
            // (skip-current) and any other GetRootContainer/parent walk depends on.
            foreach (var item in Items) {
                item.AttachNewParent(this);
            }
            foreach (var condition in Conditions) {
                condition.AttachNewParent(this);
            }
            foreach (var trigger in Triggers) {
                trigger.AttachNewParent(this);
            }
        }

        private bool isExpanded = true;
        private readonly object lockObj = new object();

        [JsonProperty]
        public IExecutionStrategy Strategy { get; }

        protected SequenceContainer(IExecutionStrategy strategy) {
            this.Strategy = strategy;
        }

        [JsonProperty]
        public new string Name {
            get => base.Name;
            set {
                base.Name = value;
                RaisePropertyChanged();
            }
        }

        [JsonProperty]
        public IList<ISequenceCondition> Conditions { get; protected set; } = new ObservableCollection<ISequenceCondition>();

        public virtual ICommand DropIntoCommand => new GalaSoft.MvvmLight.Command.RelayCommand<DropIntoParameters>(DropInSequenceItem);

        public ICommand DropIntoConditionsCommand => new GalaSoft.MvvmLight.Command.RelayCommand<DropIntoParameters>(DropInSequenceCondition);

        public ICommand DropIntoTriggersCommand => new GalaSoft.MvvmLight.Command.RelayCommand<DropIntoParameters>(DropInSequenceTrigger);

        [JsonProperty]
        public virtual bool IsExpanded {
            get => isExpanded;
            set {
                isExpanded = value;
                RaisePropertyChanged(nameof(IsExpanded));
            }
        }

        public int Iterations { get; set; }

        public IList<string> Issues { get; protected set; } = new ObservableCollection<string>();

        [JsonProperty]
        public IList<ISequenceItem> Items { get; protected set; } = new ObservableCollection<ISequenceItem>();

        public override ICommand ResetProgressCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>(
            (o) => {
                ResetAll();
                base.ResetProgressCommand.Execute(o);
            }
        );

        [JsonProperty]
        public IList<ISequenceTrigger> Triggers { get; protected set; } = new ObservableCollection<ISequenceTrigger>();

        private void DropInSequenceCondition(DropIntoParameters? parameters) {
            if (parameters == null) { return; }
            lock (lockObj) {
                ISequenceCondition item;
                var source = parameters.Source as ISequenceCondition;
                if (source == null) { return; }
                //var target = parameters.Target as ISequenceItem;

                if (source.Parent != null && !parameters.Duplicate) {
                    item = source;
                } else {
                    item = (ISequenceCondition)source.Clone();
                }

                var existing = Conditions.FirstOrDefault(x => x.Name == item.Name);
                if (existing == null || item.AllowMultiplePerSet == true) {
                    InsertIntoSequenceBlocks(Conditions.Count, item);
                }
            }
        }

        private void DropInSequenceItem(DropIntoParameters? parameters) {
            if (parameters == null) { return; }
            lock (lockObj) {
                ISequenceItem item;
                var source = parameters.Source as ISequenceItem;
                if (source == null) { return; }
                if (source.Parent != null && !parameters.Duplicate) {
                    item = source;
                } else {
                    item = (ISequenceItem)source.Clone();
                }
                var target = parameters.Target as ISequenceItem;

                if (parameters.Position == DropTarget.Center && item.Parent != this) {
                    InsertIntoSequenceBlocks(Items.Count, item);
                }

                var targetContainer = parameters.Target == this ? Parent : this;

                if ((parameters.Position == DropTarget.Bottom || parameters.Position == DropTarget.Top)
                    && targetContainer is IDropContainer drop) {
                    var newIndex = targetContainer.Items.IndexOf((targetContainer == Parent ? this : target)!);
                    var oldIndex = targetContainer.Items.IndexOf(item);

                    if (oldIndex == -1) {
                        if (parameters.Position == DropTarget.Top) {
                            drop.InsertIntoSequenceBlocks(newIndex, item);
                        } else {
                            drop.InsertIntoSequenceBlocks(newIndex + 1, item);
                        }
                    } else {
                        if (parameters.Position == DropTarget.Top && newIndex > oldIndex) newIndex--;
                        if (parameters.Position == DropTarget.Bottom && newIndex < oldIndex) newIndex++;
                        drop.MoveWithinIntoSequenceBlocks(oldIndex, newIndex);
                    }
                }

                RaisePropertyChanged(nameof(Items));
            }
        }

        private void DropInSequenceTrigger(DropIntoParameters? parameters) {
            if (parameters == null) { return; }
            lock (lockObj) {
                ISequenceTrigger item;
                var source = parameters.Source as ISequenceTrigger;
                if (source == null) { return; }

                if (source.Parent != null && !parameters.Duplicate) {
                    item = source;
                } else {
                    item = (ISequenceTrigger)source.Clone();
                }

                var existing = Triggers.FirstOrDefault(x => x.Name == item.Name);
                if (existing == null || item.AllowMultiplePerSet == true) {
                    InsertIntoSequenceBlocks(Triggers.Count, item);
                }
            }
        }

        public void Add(ISequenceItem item) {
            lock (lockObj) {
                item.Parent?.Remove(item);
                item.AttachNewParent(this);
                Items.Add(item);
            }
        }

        public void Add(ISequenceCondition condition) {
            lock (lockObj) {
                condition.Parent?.Remove(condition);
                condition.AttachNewParent(this);
                Conditions.Add(condition);
            }
        }

        public void Add(ISequenceTrigger trigger) {
            lock (lockObj) {
                trigger.Parent?.Remove(trigger);
                trigger.AttachNewParent(this);
                Triggers.Add(trigger);
            }
        }

        public override void AfterParentChanged() {
            lock (lockObj) {
                foreach (var item in Items) {
                    item.AfterParentChanged();

                    IValidatable? validatable = (item as IValidatable);
                    if (validatable != null) {
                        try {
                            validatable.Validate();
                        } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) {
                            Logger.Error(ex);
                        }
                    }
                }
                foreach (var condition in Conditions) {
                    condition.AfterParentChanged();

                    IValidatable? validatable = (condition as IValidatable);
                    if (validatable != null) {
                        try {
                            validatable.Validate();
                        } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) {
                            Logger.Error(ex);
                        }
                    }
                }
                foreach (var trigger in Triggers) {
                    trigger.AfterParentChanged();

                    IValidatable? validatable = (trigger as IValidatable);
                    if (validatable != null) {
                        try {
                            validatable.Validate();
                        } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) {
                            Logger.Error(ex);
                        }
                    }
                }
            }
        }

        public bool CheckConditions(ISequenceItem? previousItem, ISequenceItem? nextItem) {
            lock (lockObj) {
                var c = GetConditionsSnapshot().Where(x => x.Status != SequenceEntityStatus.DISABLED).ToList();

                if (c.Count == 0) {
                    return false;
                }

                bool check = true;
                foreach (var condition in c) {
                    if (condition.Status == SequenceEntityStatus.DISABLED) { continue; }
                    if (!condition.RunCheck(previousItem, nextItem)) {
                        condition.Status = SequenceEntityStatus.FINISHED;
                        check = false;
                    }
                }

                return check;
            }
        }

        public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            executionTask = Task.Run(async () => {
                using (localCTS = CancellationTokenSource.CreateLinkedTokenSource(token)) {
                    try {
                        await Strategy.Execute(this, progress, localCTS.Token);
                    } catch (OperationCanceledException) {
                        if (token.IsCancellationRequested) {
                            // The main token got cancelled - bubble up exception
                            throw;
                        }
                    }
                }
            }, token);
            return executionTask;
        }

        public static ISequenceRootContainer? GetRootContainer(ISequenceContainer container) {
            if (container.Parent == null) {
                if (!(container is ISequenceRootContainer)) {
                    return null;
                } else {
                    return container as ISequenceRootContainer;
                }
            } else {
                return GetRootContainer(container.Parent);
            }
        }

        public void InsertIntoSequenceBlocks(int index, ISequenceTrigger sequenceBlock) {
            lock (lockObj) {
                if (sequenceBlock.Parent != this) {
                    sequenceBlock.Parent?.Remove(sequenceBlock);
                    sequenceBlock.AttachNewParent(this);
                }

                if (index == Triggers.Count) {
                    Triggers.Add(sequenceBlock);
                } else {
                    Triggers.Insert(index, sequenceBlock);
                }
            }
        }

        public void InsertIntoSequenceBlocks(int index, ISequenceCondition sequenceBlock) {
            lock (lockObj) {
                if (sequenceBlock.Parent != this) {
                    sequenceBlock.Parent?.Remove(sequenceBlock);
                    sequenceBlock.AttachNewParent(this);
                }

                if (index == Conditions.Count) {
                    Conditions.Add(sequenceBlock);
                } else {
                    Conditions.Insert(index, sequenceBlock);
                }
            }
        }

        public void InsertIntoSequenceBlocks(int index, ISequenceItem sequenceBlock) {
            lock (lockObj) {
                if (index < 0) return;

                if (sequenceBlock.Parent != this) {
                    sequenceBlock.Parent?.Remove(sequenceBlock);
                    sequenceBlock.AttachNewParent(this);
                }

                if (index > Items.Count) {
                    Items.Add(sequenceBlock);
                } else {
                    Items.Insert(index, sequenceBlock);
                }
            }
        }

        public void MoveDown(ISequenceItem item) {
            lock (lockObj) {
                var index = Items.IndexOf(item);
                if (index == Items.Count - 1) {
                    if (Parent == null) return;
                    var thisIndex = Parent.Items.IndexOf(this);

                    // Special handling for root level having the static three container
                    if (Parent is SequenceRootContainer) {
                        if (thisIndex == Parent.Items.Count - 1) return;
                        var newParent = Parent.Items[thisIndex + 1] as ISequenceContainer;
                        if (newParent == null) { return; }
                        newParent.Items.Insert(0, item);
                        item.Parent?.Remove(item);
                        item.AttachNewParent(newParent);
                    } else {
                        if (thisIndex == Parent.Items.Count - 1) {
                            Parent.Items.Add(item);
                        } else {
                            Parent.Items.Insert(thisIndex + 1, item);
                        }
                        item.Parent?.Remove(item);
                        item.AttachNewParent(Parent);
                    }
                } else {
                    int newIndex = index + 1;
                    var container = Items[newIndex] as ISequenceContainer;
                    if (container?.IsExpanded == true && !(container is IImmutableContainer)) {
                        container.Items.Insert(0, item);
                        item.Parent?.Remove(item);
                        item.AttachNewParent(container);
                    } else {
                        MoveWithinIntoSequenceBlocks(index, newIndex);
                    }
                }
            }
        }

        public void MoveUp(ISequenceItem item) {
            lock (lockObj) {
                var index = Items.IndexOf(item);
                if (index == 0) {
                    if (Parent == null) return;
                    var thisIndex = Parent.Items.IndexOf(this);

                    // Special handling for root level having the static three container
                    if (Parent is SequenceRootContainer) {
                        if (thisIndex == 0) return;
                        var newParent = Parent.Items[thisIndex - 1] as ISequenceContainer;
                        if (newParent == null) { return; }
                        newParent.Add(item);
                    } else {
                        Parent.Items.Insert(thisIndex, item);
                        item.Parent?.Remove(item);
                        item.AttachNewParent(Parent);
                    }
                } else {
                    int newIndex = index - 1;
                    var container = Items[newIndex] as ISequenceContainer;
                    if (container?.IsExpanded == true && !(container is IImmutableContainer)) {
                        container.Items.Add(item);
                        item.Parent?.Remove(item);
                        item.AttachNewParent(container);
                    } else {
                        MoveWithinIntoSequenceBlocks(index, newIndex);
                    }
                }
            }
        }

        public void MoveWithinIntoSequenceBlocks(int index, int newIndex) {
            lock (lockObj) {
                if (Items.Count == 0) return;
                if (index < 0 || index >= Items.Count) return;
                if (newIndex < 0) return;

                if (index == newIndex) return;
                var item = Items[index];
                Items.RemoveAt(index);
                if (newIndex >= Items.Count) {
                    Items.Add(item);
                } else {
                    Items.Insert(newIndex, item);
                }
            }
        }

        public bool Remove(ISequenceItem item) {
            lock (lockObj) {
                if (item.Parent == this) {
                    item.AttachNewParent(null);
                }
                item.Parent?.Remove(item);
                return Items.Remove(item);
            }
        }

        public bool Remove(ISequenceCondition condition) {
            lock (lockObj) {
                if (condition.Parent == this) {
                    condition.AttachNewParent(null);
                }
                condition.Parent?.Remove(condition);
                return Conditions.Remove(condition);
            }
        }

        public bool Remove(ISequenceTrigger trigger) {
            lock (lockObj) {
                if (trigger.Parent == this) {
                    trigger.AttachNewParent(null);
                }
                trigger.Parent?.Remove(trigger);
                return Triggers.Remove(trigger);
            }
        }

        public void ResetConditions() {
            lock (lockObj) {
                foreach (var condition in Conditions) {
                    condition.ResetProgress();
                }
            }
        }

        private void ResetTriggers() {
            lock (lockObj) {
                foreach (ISequenceTrigger trigger in Triggers) {
                    trigger.Status = SequenceEntityStatus.CREATED;
                    if (trigger is SequenceTrigger seqTrigger) {
                        seqTrigger.TriggerRunner.ResetAll();
                    }
                }
            }
        }

        public virtual void ResetAll() {
            lock (lockObj) {
                ResetTriggers();
                ResetConditions();
                ResetProgress();
                foreach (var child in Items) {
                    if (child is ISequenceContainer container) container.ResetAll();
                    else child.ResetProgress();
                }
            }
        }

        public override void ResetProgress() {
            lock (lockObj) {
                base.ResetProgress();
                Iterations = 0;
                foreach (var item in Items) {
                    item.ResetProgress();
                }
            }
        }

        public override void ResetProgressCascaded() {
            base.ResetProgress();
            this.Parent?.ResetProgressCascaded();
        }

        public async Task RunTriggers(ISequenceItem? previousItem, ISequenceItem? nextItem, IProgress<ApplicationStatus> progress, CancellationToken token, ISet<ISequenceTrigger>? ran = null) {
            IList<ISequenceTrigger> localTriggers;
            lock (lockObj) {
                localTriggers = Triggers.ToArray();
            }
            var gate = ItemUtility.GetPauseGate(this);
            foreach (var trigger in localTriggers) {
                if (gate?.HoldsAfterMountStop() == true) {
                    return; // #2067 — the strategy waits for Resume, then asks them all again
                }
                if (trigger.Status == SequenceEntityStatus.DISABLED) { continue; }
                if (ran?.Contains(trigger) == true && trigger is not Interfaces.IMeridianFlipTrigger) { continue; }
                try {
                    if (trigger.ShouldTrigger(previousItem, nextItem)) {
                        var context = nextItem?.Parent ?? previousItem?.Parent ?? this;
                        await trigger.Run(context, progress, token);
                        if (trigger.Status != SequenceEntityStatus.CREATED) { // CREATED: a pause cut it short
                            ran?.Add(trigger);
                        }
                    }
                } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or OperationCanceledException or System.IO.IOException) {
                    Logger.Error(ex);
                }
            }
        }

        public async Task RunTriggersAfter(ISequenceItem? previousItem, ISequenceItem? nextItem, IProgress<ApplicationStatus> progress, CancellationToken token) {
            IList<ISequenceTrigger> localTriggers;
            lock (lockObj) {
                localTriggers = Triggers.ToArray();
            }
            var gate = ItemUtility.GetPauseGate(this);
            foreach (var trigger in localTriggers) {
                if (gate?.HoldsAfterMountStop() == true) {
                    await gate.WaitWhilePausedAsync(token); // #2067 — nobody asks these again for the item that finished
                }
                if (trigger.Status == SequenceEntityStatus.DISABLED) { continue; }
                try {
                    if (trigger.ShouldTriggerAfter(previousItem, nextItem)) {
                        var context = nextItem?.Parent ?? previousItem?.Parent ?? this;
                        await trigger.Run(context, progress, token);
                    }
                } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or OperationCanceledException or System.IO.IOException) {
                    Logger.Error(ex);
                }
            }
        }

        public virtual bool Validate() {
            lock (lockObj) {
                var valid = true;
                foreach (var item in Items) {
                    IValidatable? validatable = (item as IValidatable);
                    if (validatable != null) {
                        try {
                            valid = validatable.Validate() && valid;
                        } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) {
                            Logger.Error(ex);
                            valid = false;
                        }
                    }
                }
                foreach (var item in Conditions) {
                    IValidatable? validatable = (item as IValidatable);
                    if (validatable != null) {
                        try {
                            valid = validatable.Validate() && valid;
                        } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) {
                            Logger.Error(ex);
                            valid = false;
                        }
                    }
                }
                foreach (var item in Triggers) {
                    IValidatable? validatable = (item as IValidatable);
                    if (validatable != null) {
                        try {
                            valid = validatable.Validate() && valid;
                        } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) {
                            Logger.Error(ex);
                            valid = false;
                        }
                    }
                }
                return valid;
            }
        }

        public override string ToString() {
            lock (lockObj) {
                var conditions = GetConditionsSnapshot();
                var conditionString = conditions.Count == 0 ? "" : ", Conditions: ";
                foreach (var condition in conditions) {
                    conditionString += condition.ToString() + ", ";
                }
                var triggers = GetTriggersSnapshot();
                var triggerString = triggers.Count == 0 ? "" : ", Triggers: ";
                foreach (var trigger in GetTriggersSnapshot()) {
                    triggerString += trigger.ToString();
                }
                var items = GetItemsSnapshot();
                var itemsByStatus = items.GroupBy(x => x.Status);
                var itemString = string.Empty;
                foreach (var i in itemsByStatus) {
                    itemString += $", Items[{i.Key}]: {i.Count()}";
                }

                return $"Category: {Category}, Container: {this.GetType()}, Strategy: {Strategy.GetType().Name}{itemString}{conditionString}{triggerString}";
            }
        }

        private CancellationTokenSource? localCTS;
        private Task? executionTask;

        public virtual async Task Interrupt() {
            if (localCTS != null) {
                try {
                    await localCTS.CancelAsync();
                } catch (ObjectDisposedException) { }

                if (executionTask != null) {
                    await executionTask;
                }
            }
        }

        public ICollection<ISequenceItem> GetItemsSnapshot() {
            lock (lockObj) {
                return Items.ToArray();
            }
        }

        public ICollection<ISequenceCondition> GetConditionsSnapshot() {
            lock (lockObj) {
                return Conditions.ToArray();
            }
        }

        public ICollection<ISequenceTrigger> GetTriggersSnapshot() {
            lock (lockObj) {
                return Triggers.ToArray();
            }
        }

        public override bool HasChanged {
            get {
                if (base.HasChanged) {
                    return true;
                }
                foreach (ISequenceItem item in Items) {
                    if (item.HasChanged) {
                        return true;
                    }
                }
                foreach (ISequenceTrigger item in Triggers) {
                    if (item.HasChanged) {
                        return true;
                    }
                }
                foreach (ISequenceCondition item in Conditions) {
                    if (item.HasChanged) {
                        return true;
                    }
                }
                return false;
            }
            set => base.HasChanged = value;
        }

        public override void ClearHasChanged() {
            base.ClearHasChanged();
            foreach (ISequenceItem item in Items) {
                item.ClearHasChanged();
            }
            foreach (ISequenceTrigger item in Triggers) {
                item.ClearHasChanged();
            }
            foreach (ISequenceCondition item in Conditions) {
                item.ClearHasChanged();
            }
        }
    }
}