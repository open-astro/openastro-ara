#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Container;
using System.Linq;

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>A go-to step that names a place on the sky, and can take over the target of the Deep Sky Object block around it.</summary>
    public interface ISkyTargetStep : IGoToTargetStep {
        /// <summary>The step goes to the target of its block; its own <see cref="Coordinates"/> are only a copy of it.</summary>
        bool Inherited { get; set; }

        InputCoordinates Coordinates { get; }
    }

    /// <summary>#2501 — where a go-to step in a Deep Sky Object block goes. Coordinates of its own win. A step that takes over
    /// the target, or that has no coordinates yet, goes to the target of the nearest block. When that block has no target
    /// either, the step fails: 0h/0° is what a new block and an older stored plan hold there, not a place to send the mount.</summary>
    internal static class BlockTarget {

        /// <summary>Copies the target of the block to a step that goes there, so whoever reads the step sees where it goes.
        /// Null: the step has coordinates of its own, or stands in no block.</summary>
        public static IDeepSkyObjectContainer? TakeOver(ISkyTargetStep step) {
            var hasItsOwn = !step.Inherited && step.Coordinates is { } own && !ItemUtility.IsUnset(own.Coordinates);
            if (hasItsOwn || ItemUtility.GetDeepSkyBlock(step.Parent) is not { } block) {
                return null;
            }
            step.Inherited = true;
            if (step.Coordinates is { } copy && block.Target?.InputCoordinates is { } target) {
                copy.Coordinates = target.Coordinates;
            }
            return block;
        }

        /// <summary>The place <paramref name="step"/> goes to now.</summary>
        /// <exception cref="SequenceEntityFailedException">The block has no target.</exception>
        public static Coordinates Of(ISkyTargetStep step) {
            if (TakeOver(step) is { } block && ItemUtility.RetrieveContextCoordinates(block) is null) {
                var name = new[] { block.Target?.TargetName, block.Name }.FirstOrDefault(n => !string.IsNullOrWhiteSpace(n)) ?? "Deep Sky Object";
                throw new SequenceEntityFailedException($"The block \"{name}\" has no target. Fill in the target of the block, then start the plan again.");
            }
            return step.Coordinates?.Coordinates ?? throw new SequenceEntityFailedException("The step has no target coordinates.");
        }
    }
}
