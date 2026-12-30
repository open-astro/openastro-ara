#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Interfaces {

    /// <summary>#1597 — the wire values of <see cref="MeridianFlipForecast.State"/>.</summary>
    public static class MeridianFlipStates {
        public const string DueAt = "due_at";
        public const string WaitingForExposure = "waiting_for_exposure";
        public const string Flipping = "flipping";
        public const string AutoFlipOff = "auto_flip_off";
        public const string NoneTonight = "none_tonight";
    }

    /// <summary>#1597 — when the trigger expects to fire. <c>ExpectedUtc</c> is null when no time applies.</summary>
    public sealed record MeridianFlipForecast(string State, DateTimeOffset? ExpectedUtc);

    public interface IMeridianFlipTrigger : ISequenceTrigger {
        DateTime LatestFlipTime { get; }
        DateTime EarliestFlipTime { get; }

        /// <summary>#1597 — the trigger's own decision, read ahead of time for the run status.</summary>
        MeridianFlipForecast Forecast(DateTimeOffset now);

        /// <summary>#1589 — a flip failed, the run paused for the user, and the mount has not been found
        /// connected, unparked and tracking since.</summary>
        bool FlipOwed { get; }

        /// <summary>#1589 — with <see cref="FlipOwed"/>: the mount was not parked when that flip started and
        /// was parked when it failed, so the park is the flip's own safe rest.</summary>
        bool ParkedByFailedFlip { get; }

        /// <summary>#1589 — this trigger's flip worked but guiding did not come back (at the flip, or at a later
        /// Resume that owed it), the run paused for the user, and the mount has not been found connected,
        /// unparked and tracking since. No flip is owed.</summary>
        bool GuidingLostAfterFlip { get; }

        /// <summary>#2355 — this trigger paused the run because nobody can say on which side the mount is past the meridian, and that is
        /// still so. The person's Resume is the go for the flip routine.</summary>
        bool AsksAboutTheSide { get; }

        /// <summary>#1589 — the profile's pause around the meridian (before it, after it), where the mount
        /// must not stand on the target; null when the profile sets no pause before the meridian.</summary>
        (TimeSpan Before, TimeSpan After)? MeridianPause { get; }

        /// <summary>#1589 — Resume is about to move the mount back to the target after this trigger's
        /// failed flip, or after its flip whose guiding did not come back. A guider that is guiding is stopped
        /// first, as before every go-to; the trigger then brings guiding back after the move, before the next
        /// frame, the way it does after a flip. True when a guider that was guiding was stopped.</summary>
        Task<bool> StopGuidingBeforeMountMove(CancellationToken token);

        /// <summary>#1589 — whether this trigger would flip the mount before the next frame. The same answer as
        /// <see cref="ISequenceTrigger.ShouldTrigger"/>, less guiding owed: Resume's own go-to reads it to put a
        /// flip that is still due before its plate solve, and guiding that is owed is no reason to skip that solve.</summary>
        bool FlipDueNow();

        /// <summary>#2406 — the mount points at a place that crosses the meridian before the plan's target does, as after a person moved
        /// it. A flip that is due for that place is refused: the target is still on the side the mount is on.</summary>
        bool TargetCrossesAfterTheMount();

        /// <summary>#2406 — <see cref="FlipDueNow"/>, less a flip that the go-to of <paramref name="nextItem"/> makes needless. With a
        /// go-to in <paramref name="nextItem"/> that leads close by, the flip goes to its target. For the engine alone, which runs
        /// the trigger straight after a true.</summary>
        bool FlipDueBefore(ISequenceItem? nextItem);
    }
}