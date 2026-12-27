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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Trigger.Autofocus {

    /// <summary>
    /// NINA's "Autofocus after exposures" trigger — fires its <see cref="SequenceTrigger.TriggerRunner"/>
    /// (which holds a <c>RunAutofocus</c>) once every <see cref="AfterExposures"/> exposures taken
    /// within the parent container. The autofocus sibling of <c>DitherAfterExposures</c>.
    ///
    /// Ported as a first-class type so NINA exports round-trip: <see cref="AfterExposures"/> and the
    /// nested <c>TriggerRunner</c> deserialize intact instead of degrading to an
    /// <see cref="UnknownSequenceTrigger"/>.
    /// </summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class AutofocusAfterExposures : SequenceTrigger {

        public AutofocusAfterExposures(IAutofocusConditionGate? conditionGate = null, IImageHistory? history = null) : base() {
            this.conditionGate = conditionGate;
            this.history = history;
            owed = new OwedAutofocus(history);
        }

        private AutofocusAfterExposures(AutofocusAfterExposures cloneMe) : base(cloneMe) {
            AfterExposures = cloneMe.AfterExposures;
            conditionGate = cloneMe.conditionGate;
            history = cloneMe.history;
            owed = new OwedAutofocus(history);
        }

        private readonly IAutofocusConditionGate? conditionGate;
        private readonly IImageHistory? history;
        // Due on the Nth exposure only, so it is kept until it can run (§59.9).
        private readonly OwedAutofocus owed;

        private int afterExposures = 1;

        [JsonProperty]
        public int AfterExposures {
            get => afterExposures;
            set {
                afterExposures = value;
                RaisePropertyChanged();
            }
        }

        private int exposureCount;

        public override void Initialize() {
            owed.Clear();
        }

        public override void SequenceBlockInitialize() {
            // Zero the tally each time the parent block (re)starts (SequentialStrategy.InitializeBlock)
            // so a reset + replay doesn't carry the previous run's count and fire off-cadence. An
            // autofocus already owed stays owed: an outer loop restarts the block for every pass.
            Interlocked.Exchange(ref exposureCount, 0);
        }

        public override object Clone() {
            return new AutofocusAfterExposures(this) {
                // Null-safe: a malformed import could deserialize TriggerRunner as null (the base
                // [JsonProperty] setter would overwrite the ctor's instance), so don't NPE on Clone.
                TriggerRunner = (SequentialContainer)(TriggerRunner?.Clone() ?? new SequentialContainer()),
            };
        }

        public override async Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
            // Clone tolerates a null TriggerRunner (a malformed import), but executing one must fail
            // loudly — silently running nothing would skip the autofocus, the exact hazard this
            // family avoids (RunAutofocus.Execute throws for the same reason).
            if (TriggerRunner == null) {
                throw new SequenceEntityFailedException("Autofocus-after-exposures has no trigger runner to execute.");
            }
            await TriggerRunner.Run(progress, token);
        }

        public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) {
            // Only an exposure (IExposureItem) advances the tally, and the exposure that completes a
            // group of N makes the autofocus due before the next light frame. Capture AfterExposures once
            // so a concurrent write to 0 can't turn the modulo into a DivideByZeroException; Interlocked
            // keeps it atomic.
            // The tally counts exposures *taken*, independent of whether the fired autofocus then
            // succeeds — the cadence is exposure-driven, and a failed autofocus surfaces as a
            // SequenceEntityFailedException through the run-engine rather than rewinding the count.
            var after = AfterExposures;
            var due = false;
            if (previousItem is IExposureItem && ItemUtility.ExposureTaken(previousItem) && after > 0) {
                var count = Interlocked.Increment(ref exposureCount);
                due = count % after == 0;
            }
            if (owed.ClearIfFocusedSince()) {
                // The plan's own step, another trigger or the user focused in the meantime.
                Interlocked.Exchange(ref exposureCount, 0);
                return false;
            }
            if (due) {
                owed.Owe();
            }
            if (!owed.IsOwed) {
                return false;
            }
            if (nextItem is not null && !(nextItem is IExposureItem next && UnguidedExposureWriter.IsLight(next))) {
                // Like the rest of the family: focus is for the next light frame. When the plan parks
                // or warms the camera instead, nobody needs it.
                return false;
            }
            if (conditionGate?.DeferralReason() is { } reason) {
                // Debug, not Info: this fires on EVERY ShouldTrigger call while deferred (per item
                // transition), and the gate already logs + notifies once per episode.
                Logger.Debug($"Autofocus deferred — {reason}. Will run when conditions recover.");
                return false;
            }
            owed.Clear();
            // Every fire re-anchors the cadence. For a natural fire this is identical to the
            // modulo (counting to N ≡ firing at each multiple of N), but a CATCH-UP fire lands
            // at whatever exposure the sky recovered on — without the reset, the next natural
            // multiple could arrive one exposure later and run a second back-to-back autofocus,
            // burning exactly the sky time the deferral saved.
            Interlocked.Exchange(ref exposureCount, 0);
            return true;
        }
    }
}
