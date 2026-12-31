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
        /// <summary>The plan says that the step takes over the target of its block.</summary>
        bool Inherited { get; }

        InputCoordinates Coordinates { get; }
    }

    /// <summary>#2501 — where a go-to step in a Deep Sky Object block goes. Coordinates of its own win. A step that takes over
    /// the target, or that has no coordinates yet, goes to the target of the nearest block. When that block has no target
    /// either, the step fails: 0h/0° is what a new block and an older stored plan hold there, not a place to send the mount.
    /// Asked anew each time, and never written to the step: the plan keeps what its author chose.</summary>
    internal static class BlockTarget {

        /// <summary>The step takes the target of its block: it says so, or has no coordinates of its own. The client has the same
        /// rule (<c>goesToBlockTarget</c>).</summary>
        public static bool IsTakenBy(ISkyTargetStep step) =>
            step.Inherited || step.Coordinates is not { } own || ItemUtility.IsUnset(own.Coordinates);

        /// <summary>The place <paramref name="step"/> goes to now. Null: its block has no target, or it has no coordinates.</summary>
        public static Coordinates? Find(ISkyTargetStep step) =>
            IsTakenBy(step) && ItemUtility.GetDeepSkyBlock(step.Parent) is { } block
                ? ItemUtility.RetrieveContextCoordinates(block)?.Coordinates
                : step.Coordinates?.Coordinates;

        /// <summary>The Deep Sky Object block whose missing target makes <paramref name="step"/> fail; null when the step has a place, or
        /// is in no block. Nothing else in that block may run: its lights would show whatever the mount points at.</summary>
        public static IDeepSkyObjectContainer? BlockLeftWithoutTarget(ISkyTargetStep step) =>
            Find(step) is null ? ItemUtility.GetDeepSkyBlock(step.Parent) : null;

        /// <summary>As <see cref="Find"/>, for the step that runs.</summary>
        /// <exception cref="SequenceEntityFailedException">There is no place to go to.</exception>
        public static Coordinates Of(ISkyTargetStep step) {
            if (Find(step) is { } target) {
                return target;
            }
            if (BlockLeftWithoutTarget(step) is not { } block) {
                throw new SequenceEntityFailedException("The step has no target coordinates.");
            }
            var name = new[] { block.Target?.TargetName, block.Name }.FirstOrDefault(n => !string.IsNullOrWhiteSpace(n)) ?? "Deep Sky Object";
            throw new SequenceEntityFailedException($"The block \"{name}\" has no target. Fill in the target of the block, then start the plan again.");
        }
    }
}
