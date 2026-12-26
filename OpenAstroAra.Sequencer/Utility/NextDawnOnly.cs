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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Camera;

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>
    /// #1185 — twilight sky flats that Ara starts by itself after a night. Nobody asks for them at that moment, so they are for
    /// the next dawn and for no later twilight: a mount must not move by itself in the evening, when nobody expects it. Once
    /// the sun is up such a run is over. It does not pause: there is nothing left to press Resume for.
    /// </summary>
    internal static class NextDawnOnly {

        /// <summary>Whether <paramref name="step"/> runs in such a plan (<see cref="SequenceRootContainer.NextDawnOnly"/>).</summary>
        public static bool Applies(ISequenceItem step) => RootOf(step) is { NextDawnOnly: true };

        /// <summary>The sun is up: leaves out the rest of the plan, a park too, and ends <paramref name="step"/>. Only a camera
        /// that this plan has cooled still warms.</summary>
        public static void End(ISequenceItem step) {
            RootOf(step)!.DawnIsOver = true;
            var cooled = false;
            foreach (var item in step.Parent!.GetItemsSnapshot()) {
                cooled |= item is CoolCamera && item.Status is not (SequenceEntityStatus.CREATED or SequenceEntityStatus.DISABLED);
                if (item.Status == SequenceEntityStatus.CREATED && !(cooled && item is WarmCamera)) {
                    item.Skip();
                }
            }
            throw new SequenceItemSkippedException("The sun is up: too late for the flats of this dawn.");
        }

        private static SequenceRootContainer? RootOf(ISequenceItem step) => ItemUtility.GetRootContainer(step.Parent) as SequenceRootContainer;
    }
}
