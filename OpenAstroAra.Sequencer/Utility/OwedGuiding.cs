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

    /// <summary>#2362 — guiding that was on was stopped for a move of the mount, and the run has to start it again. It hangs off
    /// the run's <see cref="PauseGate"/>, because a Pause or a Skip can end a step before it does so. That step pays it when it
    /// runs again, otherwise the next light frame does, or a meridian flip that is due before it. Nothing else pays it, so a Stop
    /// never starts guiding.</summary>
    /// <param name="guider">The guider that was stopped just now.</param>
    /// <param name="stoppedBy">The step that stopped it; null when no step did (a trigger, a Resume): only a light pays it then.</param>
    public sealed class OwedGuiding(IGuiderRole guider, ISequenceItem? stoppedBy) {

        /// <summary>The guider's word of the stop that Ara asked for can come a little after the stop itself.</summary>
        private static readonly TimeSpan ReportOfTheStop = TimeSpan.FromSeconds(5);

        private readonly IGuiderRole _guider = guider;
        private readonly ISequenceItem? _stoppedBy = stoppedBy;
        private readonly DateTimeOffset _stoppedUtc = DateTimeOffset.UtcNow;

        // Guiding that stopped later was started by somebody meanwhile, and that stop was not the run's.
        private bool IsOver => _guider.GetReading().GuidingStoppedUtc > _stoppedUtc + ReportOfTheStop;

        private bool IsPaidBy(ISequenceItem step) =>
            ReferenceEquals(step, _stoppedBy) || (step is IExposureItem exposure && UnguidedExposureWriter.IsLight(exposure));

        /// <summary>Stops guiding for a move of <paramref name="step"/>, and the run around it owes it from then on. True: it
        /// guided and is stopped.</summary>
        internal static Task<bool> StopForAsync(ISequenceItem step, IGuiderRole? guider, CancellationToken token) =>
            StopForAsync(ItemUtility.GetPauseGate(step.Parent), step, guider, token);

        /// <summary>The same for a move that no step of the plan makes (#2449): a trigger's or a Resume's, with no
        /// <paramref name="step"/>. Without a <paramref name="gate"/> there is no run to owe it.</summary>
        public static async Task<bool> StopForAsync(PauseGate? gate, ISequenceItem? step, IGuiderRole? guider, CancellationToken token) {
            if (guider is null) {
                return false;
            }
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
                if (gate is not null) {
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

        /// <summary>The run around <paramref name="block"/> has guiding to start again.</summary>
        internal static bool IsOwedBy(ISequenceContainer? block) => ItemUtility.GetPauseGate(block)?.GuidingOwed is { IsOver: false };

        /// <summary>Nothing is owed any more: the plan ends guiding here for good, or a flip has seen to it.</summary>
        internal static void Forget(ISequenceContainer? parent) {
            if (ItemUtility.GetPauseGate(parent) is { } gate) {
                gate.GuidingOwed = null;
            }
        }
    }
}