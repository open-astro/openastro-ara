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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>#2362 — a step stopped guiding that was on, and the run has to start it again. It hangs off the run's
    /// <see cref="PauseGate"/>, because a Pause or a Skip can end the step before it does so. That step pays it when it runs
    /// again, otherwise the next light frame does. Nothing else pays it, so a Stop never starts guiding.</summary>
    /// <param name="guider">The guider that was stopped just now.</param>
    /// <param name="stoppedBy">The step that stopped it.</param>
    public sealed class OwedGuiding(IGuiderRole guider, ISequenceItem stoppedBy) {

        /// <summary>The guider's word of the stop that Ara asked for can come a little after the stop itself.</summary>
        private static readonly TimeSpan ReportOfTheStop = TimeSpan.FromSeconds(5);

        private readonly IGuiderRole _guider = guider;
        private readonly ISequenceItem _stoppedBy = stoppedBy;
        private readonly DateTimeOffset _stoppedUtc = DateTimeOffset.UtcNow;

        // Guiding that stopped later was started by somebody meanwhile, and that stop was not this step's.
        private bool IsOver => _guider.GetReading().GuidingStoppedUtc > _stoppedUtc + ReportOfTheStop;

        private bool IsPaidBy(ISequenceItem step) =>
            ReferenceEquals(step, _stoppedBy) || (step is IExposureItem exposure && UnguidedExposureWriter.IsLight(exposure));

        /// <summary>Stops guiding for <paramref name="step"/>, and the run owes it from then on. True: it guided and is
        /// stopped.</summary>
        internal static async Task<bool> StopForAsync(ISequenceItem step, IGuiderRole guider, CancellationToken token) {
            var guided = guider.GetReading() is { Connected: true, GuidingStoppedUtc: null };
            try {
                if (!await StopGuiding.BeforeMountMoveAsync(guider, token)) {
                    return false;
                }
            } catch (OperationCanceledException) when (guided) {
                Owe(); // a Skip or a Pause ended the wait for the guider's answer: the stop was sent
                throw;
            }
            Owe();
            return true;

            void Owe() {
                if (ItemUtility.GetPauseGate(step.Parent) is { } gate) {
                    gate.GuidingOwed = new OwedGuiding(guider, step);
                }
            }
        }

        /// <summary>Starts the guiding that the run owes, when <paramref name="step"/> is one that pays it. A guider that does not
        /// start pauses the run, as in a Start Guiding step. True: it is on now. False: there was nothing to start.</summary>
        internal static async Task<bool> StartAsync(ISequenceItem step, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (ItemUtility.GetPauseGate(step.Parent) is not { GuidingOwed: { } owed } gate || !owed.IsPaidBy(step)) {
                return false;
            }
            if (owed.IsOver) {
                gate.GuidingOwed = null;
                return false;
            }
            token.ThrowIfCancellationRequested(); // the step was skipped before it came to this: the next one that pays starts guiding
            try {
                await StartGuiding.StartOrPause(step, owed._guider, gate, () => owed._guider.StartGuidingAsync(false, progress, token), progress, token);
            } catch (OperationCanceledException) when (gate.GuidingOwed == owed) {
                // A Pause, and Ara can stop the guider with it (unsafe weather). Guiding may have begun, so that stop is no person's.
                gate.GuidingOwed = new OwedGuiding(owed._guider, owed._stoppedBy);
                throw;
            }
            return true;
        }

        /// <summary>The plan ends guiding here for good, so nothing starts it again but a step that is there for it.</summary>
        internal static void Forget(ISequenceContainer? parent) {
            if (ItemUtility.GetPauseGate(parent) is { } gate) {
                gate.GuidingOwed = null;
            }
        }
    }
}