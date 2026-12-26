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
using OpenAstroAra.Core.Utility.Extensions;
using OpenAstroAra.Sequencer.Container.ExecutionStrategy;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Input;

namespace OpenAstroAra.Sequencer.Container {

    [JsonObject(MemberSerialization.OptIn)]
    public class SequenceRootContainer : SequenceContainer, ISequenceRootContainer, IImmutableContainer, IPauseGateHost {

        /// <summary>
        /// §38 headless pause — the run's instruction-boundary gate. Attached by
        /// the daemon's SequencerService before execution; the execution
        /// strategies resolve it from the tree root and suspend on it between
        /// instructions. Null (default) = pause unavailable. Not serialized —
        /// runtime-only wiring (no [JsonProperty] under MemberSerialization.OptIn).
        /// </summary>
        public PauseGate? PauseGate { get; set; }

        /// <summary>#1185 — these are twilight sky flats that the daemon started by itself, not a person: they are for the next
        /// dawn and for no later twilight. Runtime-only, as <see cref="PauseGate"/> is: the same plan started by a person waits
        /// for the evening.</summary>
        public bool NextDawnOnly { get; set; }

        /// <summary>Such a run found the sun up and ended there, with the telescope where it was.</summary>
        public bool DawnIsOver { get; internal set; }

        [OnDeserializing]
        public void OnDeserializing(StreamingContext context) {
            this.Items.Clear();
        }

        public SequenceRootContainer() : base(new SequentialStrategy()) {
        }

        // Reset/Detach UI commands removed — the WPF MyMessageBox confirm-dialog
        // round-trip has no headless equivalent. Triggered from REST via the
        // §38 sequence endpoints which call the corresponding domain method
        // directly.

        private static void ClearContainer(ISequenceContainer container) {
            foreach (var item in container.GetItemsSnapshot()) {
                item.Detach();
            }
        }

        private object runningItemsLock = new object();
        private List<ISequenceItem> runningItems = new List<ISequenceItem>();

        public void AddRunningItem(ISequenceItem item) {
            lock (runningItemsLock) {
                runningItems.Add(item);
            }
        }

        public void RemoveRunningItem(ISequenceItem item) {
            lock (runningItemsLock) {
                runningItems.Remove(item);
            }
        }

        public int SkipCurrentRunningItems() {
            lock (runningItemsLock) {
                foreach (var item in runningItems) {
                    item.Skip();
                }
                return runningItems.Count;
            }
        }

        public IReadOnlyCollection<ISequenceItem> GetCurrentRunningItems() {
            lock (runningItemsLock) {
                return runningItems.ToList().AsReadOnly();
            }
        }

        public event Func<object, SequenceEntityFailureEventArgs, Task>? FailureEvent;

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Event-dispatch boundary: FailureEvent subscribers are arbitrary callbacks that may throw; their exceptions are logged so one faulty subscriber cannot break failure reporting for the run. CA1031 sanctions general catches at such event-raising boundaries.")]
        public async Task RaiseFailureEvent(ISequenceEntity sender, Exception ex) {
            try {
                await (FailureEvent?.InvokeAsync(sender, new SequenceEntityFailureEventArgs(sender, ex)) ?? Task.CompletedTask);
            } catch (Exception eventException) {
                Logger.Error(eventException);
            }
        }

        public override ICommand DropIntoCommand => new GalaSoft.MvvmLight.Command.RelayCommand<object>((o) => {
            (Items[1] as TargetAreaContainer)?.DropIntoCommand.Execute(o);
        });

        public override object Clone() {
            return new SequenceRootContainer() {
                Icon = Icon,
                Name = Name,
                Category = Category,
                Description = Description,
            };
        }

        private string sequenceTitle = string.Empty;

        public string SequenceTitle {
            get => string.IsNullOrEmpty(sequenceTitle) ? Name : sequenceTitle;
            set {
                if (sequenceTitle != value) {
                    sequenceTitle = value;
                    RaisePropertyChanged();
                    Name = value;
                }
            }
        }
    }
}