#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Trigger;
using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenAstroAra.Sequencer.Utility {

    public static class ItemUtility {

        /// <summary>Was this exposure actually taken? A failed, skipped or disabled one was not: the
        /// exposure-counting triggers (dither, autofocus after N) must not count it — 2026-10-16 a
        /// missing disk failed every frame at once and each one still dithered. The status alone is not
        /// enough: a loop resets the block's items to CREATED before the next pass's triggers see the
        /// last one, so a run that did not finish counts as not taken whatever the status now says.
        /// An item that has never run reads as taken, so a trigger evaluated outside a run counts as before.</summary>
        public static bool ExposureTaken(ISequenceItem item) =>
            item.Status is not (SequenceEntityStatus.FAILED or SequenceEntityStatus.SKIPPED or SequenceEntityStatus.DISABLED)
            && (item as SequenceItem.SequenceItem)?.LastRunFinished != false;

        /// <summary>The Deep Sky Object block nearest to <paramref name="container"/>, itself included. Null outside any.</summary>
        public static IDeepSkyObjectContainer? GetDeepSkyBlock(ISequenceContainer? container) {
            for (var c = container; c != null; c = c.Parent) {
                if (c is IDeepSkyObjectContainer block) {
                    return block;
                }
            }
            return null;
        }

        /// <summary>The target of the nearest Deep Sky Object block. Null outside any, and (#2501) when nobody filled in its
        /// target: the target of a block around that one is not its own.</summary>
        public static ContextCoordinates? RetrieveContextCoordinates(ISequenceContainer? parent) =>
            GetDeepSkyBlock(parent) is { } block && DeepSkyTarget(block) is { } target
                ? new ContextCoordinates(target, block.Target.PositionAngle, block.Target.DeepSkyObject.ShiftTrackingRate)
                : null;

        /// <summary>#1589 — the target the mount is on while <paramref name="block"/> runs, also in the plans Ara's client
        /// builds (a plain block with a go-to and an <see cref="AboveHorizonCondition"/>, no deep-sky container).
        /// Read from <paramref name="block"/> outward, and the nearest container that says anything decides: its last step
        /// that moved the mount (<see cref="LastMove"/>), else its own target. A go-to that is still to come says nothing: the
        /// mount is where the plan left it before. Null = the plan names no target for where the mount is.</summary>
        public static Coordinates? RetrieveTargetCoordinates(ISequenceContainer? block) {
            ISequenceContainer? inner = null;
            for (var c = block; c != null; inner = c, c = c.Parent) {
                if (LastMove(c, inner) is { } move) {
                    return move.Target is null ? null : OwnTarget(c, move.Target);
                }
                if (NextGoTo(c) is null && OwnTarget(c, null) is { } target) {
                    return target;
                }
            }
            return null;
        }

        /// <summary>#2501 — where a re-center in <paramref name="block"/> takes the mount: as <see cref="RetrieveTargetCoordinates"/>, else, after a
        /// move to another target or to none, to the target of the nearest deep-sky container that has one. The same place as a Resume
        /// (<see cref="BlockTargetCoordinates"/>). Null = the plan names no target.</summary>
        public static Coordinates? RecenterTarget(ISequenceContainer? block) {
            var target = RetrieveTargetCoordinates(block);
            for (var c = block; target is null && c is not null; c = c.Parent) {
                target = DeepSkyTarget(c);
            }
            return target;
        }

        /// <summary>The target to go back to for a block, running or still to run: the go-to that ran last in it, else the first one to
        /// come, else its horizon condition's. Null for a block without one, and for a plain block that moved the mount away
        /// from its target since (<see cref="SlewScopeToAltAz"/> for flats, a park). A deep-sky container then gives its own target
        /// (#2501): after bad weather the mount is parked, and no place would leave it there for the lights that follow.</summary>
        public static Coordinates? BlockTargetCoordinates(ISequenceContainer block) =>
            LastMove(block, null) is { } move
                ? (move.Target is null ? DeepSkyTarget(block) : OwnTarget(block, move.Target))
                : OwnTarget(block, NextGoTo(block));

        /// <summary>The block has a go-to or a filled-in horizon condition of its own.</summary>
        public static bool CarriesTarget(ISequenceContainer block) =>
            HorizonTarget(block) is not null
            || block.GetItemsSnapshot().Any(item => item.Status != SequenceEntityStatus.DISABLED && GoToTarget(item) is not null);

        /// <summary>#2406 — the go-to of a target's running block has run or runs, or the block has none: the mount is not left where
        /// something before the block took it. A go-to that a pause cut short counts, although it stands as one still to come.</summary>
        public static bool HasGoneToItsTarget(ISequenceContainer block) =>
            LastMove(block, null) is not null || NextGoToStep(block) is null or SequenceItem.SequenceItem { LastRunFinished: false };

        /// <summary>#2406 — a go-to of the running block runs, or a pause cut it short: it runs again when the run goes on.</summary>
        public static bool GoesToItsTargetNext(ISequenceContainer block) =>
            block.GetItemsSnapshot().Any(item => item is ISequenceContainer inner
                ? inner.Status == SequenceEntityStatus.RUNNING && GoesToItsTargetNext(inner)
                : GoToTarget(item) is not null && item is { Status: SequenceEntityStatus.RUNNING }
                    or SequenceItem.SequenceItem { Status: SequenceEntityStatus.CREATED, LastRunFinished: false });

        /// <summary>The coordinates a go-to step goes to; null for every other step. 0h/0° for a go-to without a place: it stays a
        /// go-to, and the coordinates that it holds do not count when it takes the target of its block.</summary>
        public static Coordinates? GoToTarget(ISequenceItem item) =>
            item is ISkyTargetStep step ? BlockTarget.Find(step) ?? new Coordinates(Angle.Zero, Angle.Zero, Epoch.J2000) : null;

        /// <summary>A container's target, with <paramref name="goTo"/> the go-to found in it. The go-to first (one in a deep-sky
        /// container has that one's target, or its own: <see cref="BlockTarget"/>), then the deep-sky container's target, then
        /// the horizon condition: the client writes the target on both, and nothing keeps them in step when one is edited.</summary>
        private static Coordinates? OwnTarget(ISequenceContainer container, Coordinates? goTo) =>
            goTo is null || IsUnset(goTo) ? DeepSkyTarget(container) ?? HorizonTarget(container) : goTo;

        private static Coordinates? DeepSkyTarget(ISequenceContainer container) =>
            container is IDeepSkyObjectContainer { Target: { InputCoordinates.Coordinates: { } target, DeepSkyObject: not null } } && !IsUnset(target) ? target : null;

        /// <summary>0h/0° is a target nobody filled in: no deep-sky object is there.</summary>
        internal static bool IsUnset(Coordinates target) => target.RA == 0 && target.Dec == 0;

        /// <summary>The target that a horizon condition of the block names. Never in a deep-sky container (#2501): the condition has a
        /// copy of that one's target, and an old copy when the container has no target now.</summary>
        private static Coordinates? HorizonTarget(ISequenceContainer block) {
            if (block is IConditionable conditionable && GetDeepSkyBlock(block) is null) {
                foreach (var condition in conditionable.GetConditionsSnapshot()) {
                    if (condition is AboveHorizonCondition { Data.Coordinates.Coordinates: { } target } && !IsUnset(target)) {
                        return target;
                    }
                }
            }
            return null;
        }

        /// <summary>A step that moved the mount. Target null: to no target (alt/az, park, home), or to one that is not the asking
        /// block's.</summary>
        private readonly record struct MountMove(Coordinates? Target);

        /// <summary>The last step in <paramref name="block"/> that moved the mount, also inside the containers in it. Only what ran
        /// counts: what stands before <paramref name="runningPart"/>, or without one what has run in this round; with
        /// nothing there, the round before. Null = this block has not moved the mount.</summary>
        private static MountMove? LastMove(ISequenceContainer block, ISequenceItem? runningPart, bool finished = false, bool onlyIfSeenToRun = false) {
            var items = block.GetItemsSnapshot().ToList();
            var end = runningPart is null ? items.Count : items.IndexOf(runningPart);
            for (var i = end - 1; i >= 0; i--) {
                if ((finished || runningPart != null || items[i].Status != SequenceEntityStatus.CREATED) && MoveOf(items[i], onlyIfSeenToRun) is { } move) {
                    return move;
                }
            }
            for (var i = items.Count - 1; !finished && block.Iterations > 0 && i >= 0; i--) {
                if (MoveOf(items[i], onlyIfSeenToRun: true) is { } move) {
                    return move;
                }
            }
            return null;
        }

        private static MountMove? MoveOf(ISequenceItem item, bool onlyIfSeenToRun) {
            if (item.Status == SequenceEntityStatus.DISABLED) {
                return null;
            }
            onlyIfSeenToRun |= item.Status == SequenceEntityStatus.SKIPPED;
            if (item is ISequenceContainer container) {
                // The round before, and the container runs again now: its steps were reset, but they did run. What asks is inside it.
                var again = onlyIfSeenToRun && container.Status == SequenceEntityStatus.RUNNING;
                var move = LastMove(container, null, finished: again || container.Status != SequenceEntityStatus.RUNNING, onlyIfSeenToRun);
                // Another target's own block: its coordinates are not the asking block's, nor are those on a step in any deep-sky container.
                return move is not null && !again && (container is IDeepSkyObjectContainer || HorizonTarget(container) is not null) ? new MountMove(null) : move;
            }
            if (onlyIfSeenToRun && (item as SequenceItem.SequenceItem)?.LastRunFinished is null) {
                return null;
            }
            return item switch {
                ISkyTargetStep step => BlockTarget.Find(step) is { } place ? new MountMove(place) : null, // without a place it fails before it moves
                SlewScopeToAltAz or ParkScope or FindHome => new MountMove(null),
                _ => null,
            };
        }

        /// <summary>The first go-to of the container that has not run yet, also inside the containers in it, but not in a deep-sky
        /// one: that go-to is for its own target.</summary>
        private static ISequenceItem? NextGoToStep(ISequenceContainer container) {
            foreach (var item in container.GetItemsSnapshot()) {
                var step = item switch {
                    { Status: SequenceEntityStatus.CREATED } and not ISequenceContainer when GoToTarget(item) is not null => item,
                    ISequenceContainer { Status: SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING } inner and not IDeepSkyObjectContainer => NextGoToStep(inner),
                    _ => null,
                };
                if (step is not null) {
                    return step;
                }
            }
            return null;
        }

        private static Coordinates? NextGoTo(ISequenceContainer container) => NextGoToStep(container) is { } step ? GoToTarget(step) : null;

        /// <summary>
        /// The target an item belongs to: the nearest DSO container's target name, else the nearest
        /// ancestor container that carries an altitude/horizon condition — which is how client-built
        /// target blocks are marked (a plain SequentialContainer named after the target, with an
        /// AboveHorizonCondition). Null outside any target. Shared by TakeExposure (so frames are
        /// filed under the target, not the imaging loop's "Imaging") and the run's live status.
        /// </summary>
        public static string? ResolveTargetName(ISequenceItem? item) {
            for (var c = item?.Parent; c != null; c = c.Parent) {
                if (c is IDeepSkyObjectContainer dso && !string.IsNullOrWhiteSpace(dso.Target?.TargetName)) {
                    return dso.Target.TargetName;
                }
                if (c is IConditionable conditionable && !string.IsNullOrWhiteSpace(c.Name)) {
                    foreach (var condition in conditionable.GetConditionsSnapshot()) {
                        if (condition is LoopForAltitudeBase) {
                            return c.Name;
                        }
                    }
                }
            }
            return null;
        }

        /// <summary>The block of the target an item belongs to, found as <see cref="ResolveTargetName"/> finds its name. Null
        /// outside any target.</summary>
        public static ISequenceContainer? GetTargetBlock(ISequenceItem? item) => GetTargetBlockFrom(item?.Parent);

        /// <summary>As <see cref="GetTargetBlock"/>, from a container that may be the target's block itself (where a trigger runs).</summary>
        public static ISequenceContainer? GetTargetBlockFrom(ISequenceContainer? container) {
            for (var c = container; c != null; c = c.Parent) {
                if (c is IDeepSkyObjectContainer
                    || (c is IConditionable conditionable && c is not ISequenceRootContainer && conditionable.GetConditionsSnapshot().Any(x => x is LoopForAltitudeBase))) {
                    return c;
                }
            }
            return null;
        }

        /// <summary>#1185 — whether <paramref name="goTo"/> points the telescope for twilight sky flats: in the order the plan
        /// runs, they come after it with no other go-to between.</summary>
        public static bool IsForSkyFlats(ISequenceItem goTo) {
            for (var at = goTo; at.Parent is { } block; at = block) {
                foreach (var later in block.GetItemsSnapshot().SkipWhile(item => item != at).Skip(1)) {
                    if (SkyFlatsBeforeAGoTo(later) is { } found) {
                        return found;
                    }
                }
                // A block with conditions starts over after its last step. It can also end there, so only a yes counts.
                if (block is IConditionable repeats && repeats.GetConditionsSnapshot().Count > 0 && SkyFlatsBeforeAGoTo(block) == true) {
                    return true;
                }
            }
            return false;
        }

        // Null: neither of the two is in there.
        private static bool? SkyFlatsBeforeAGoTo(ISequenceItem item) => item switch {
            { Status: SequenceEntityStatus.DISABLED } => null,
            SkyFlats => true,
            IGoToTargetStep => false,
            ISequenceContainer block => block.GetItemsSnapshot().Select(SkyFlatsBeforeAGoTo).FirstOrDefault(found => found is not null),
            _ => null,
        };

        public static bool IsInRootContainer(ISequenceContainer? parent) {
            return GetRootContainer(parent) != null;
        }

        /// <summary>The run's pause gate for an instruction: the nearest ancestor that hosts one. The root
        /// hosts it for items in the tree; a trigger's runner hosts a copy for the items it fires (it hangs
        /// off nothing, so the walk would otherwise end at null). Null when pause is not wired.</summary>
        public static PauseGate? GetPauseGate(ISequenceContainer? parent) {
            for (var c = parent; c != null; c = c.Parent) {
                if (c is IPauseGateHost { PauseGate: { } gate }) {
                    return gate;
                }
            }
            return null;
        }

        public static ISequenceRootContainer? GetRootContainer(ISequenceContainer? parent) {
            if (parent != null) {
                if (parent is ISequenceRootContainer rootContainer) {
                    return rootContainer;
                }
                return GetRootContainer(parent.Parent);
            } else {
                return null;
            }
        }

        /// <summary>
        /// Checks if the current context or one of its parents contains a meridian flip trigger and returns the estimated time of the flip
        /// </summary>
        /// <param name="context">current context instruction set</param>
        /// <returns></returns>
        public static DateTime GetMeridianFlipTime(ISequenceContainer? context) {
            if (context == null) { return DateTime.MinValue; }

            if (context is ITriggerable triggerable) {
                var snapshot = triggerable.GetTriggersSnapshot();
                if (snapshot?.Count > 0) {
                    var item = snapshot.FirstOrDefault(x => x is IMeridianFlipTrigger);
                    if (item != null) {
                        return ((IMeridianFlipTrigger)item).LatestFlipTime;
                    }
                }
            }
            if (context.Parent != null) {
                return GetMeridianFlipTime(context.Parent);
            } else {
                return DateTime.MinValue;
            }
        }

        /// <summary>
        /// Checks if the current context or one of its parents contains a meridian flip trigger and checks if the remaining time is enough to complete prior to the flip
        /// </summary>
        /// <param name="context">current context instruction set</param>
        /// <param name="estimatedDuration">estimated duration of the item to run</param>
        /// <returns>
        /// true: is too close and can't finish before flip
        /// false: can finish before flip or no meridian flip trigger is present
        /// </returns>
        public static bool IsTooCloseToMeridianFlip(ISequenceContainer context, TimeSpan estimatedDuration) {
            var estimatedItemFinishTime = DateTime.Now + TimeSpan.FromSeconds(estimatedDuration.TotalSeconds * 1.5);

            var flipTime = GetMeridianFlipTime(context);

            if (flipTime > DateTime.Now && estimatedItemFinishTime > flipTime) {
                return true;
            }
            return false;
        }

        public static IReadOnlyList<IDeepSkyObjectContainer> LookForTargetsDownwards(ISequenceContainer container) {
            var objects = new List<IDeepSkyObjectContainer>();

            var children = (IList<ISequenceItem>)container.GetItemsSnapshot();
            if (children != null) {
                foreach (var child in children) {
                    if (child is IDeepSkyObjectContainer skyObjectContainer) {
                        objects.Add(skyObjectContainer);
                    } else if (child is ISequenceContainer childContainer) {
                        var check = LookForTargetsDownwards(childContainer);
                        if (check != null) {
                            objects.AddRange(check);
                        }
                    }
                }
            }
            return objects;
        }

        internal sealed class RiseSetMeridian {
            public DateTime Rise;
            public DateTime Set;
            public DateTime Meridian;
            public double CurrentAltitude;
            public bool IsRising;

            public RiseSetMeridian(DateTime rise, DateTime set, DateTime meridian, double currentAltitude, bool isRising) {
                Rise = rise;
                Set = set;
                Meridian = meridian;
                CurrentAltitude = currentAltitude;
                IsRising = isRising;
            }

            public override string ToString() {
                return $"Altitude: {Math.Round(CurrentAltitude, 2)}, Rise: {Rise.ToString("t", System.Globalization.CultureInfo.InvariantCulture)}, Set: {Set.ToString("t", System.Globalization.CultureInfo.InvariantCulture)}, Meridian: {Meridian.ToString("t", System.Globalization.CultureInfo.InvariantCulture)}";
            }
        }

        // Yes, I know these are elsewhere, but keeping things local for now.  Can clean up later
        private static double Cos(double degrees) => Math.Cos(ToRadians(degrees));
        private static double Sin(double degrees) => Math.Sin(ToRadians(degrees));
        private static double ToRadians(double degrees) => degrees * Math.PI / 180.0;
        private static double ToDegrees(double radians) => radians * 180.0 / Math.PI;
        private static double ToHours(double degrees) => degrees / 15.0;

        public static double Rev(double x) => x - 360.0 * Math.Floor(x * 1.0 / 360.0);

        // Days since January 1, 2000 00:00:00 UTC
        // This is the standard for calculations of sun/moon position/times
        // It is accurate to the year 2100
        public static double ReferenceDays(DateTime n, double longitude) {
            int d = (367 * n.Year) - (7 * (n.Year + ((n.Month + 9) / 12)) / 4) + (275 * n.Month / 9) + n.Day - 730530;
            double days = d + n.TimeOfDay.TotalHours / 24.0;
            return days + longitude / 360.0;
        }

        public static double ReferenceDays(double longitude) {
            return ReferenceDays(DateTime.UtcNow, longitude);
        }

        private const int LOOP_INTERVAL = 5;  // How many minutes for each loop
        private const int NEAR_TIME = 10;  // How close before we get an exact time
        private const int NEAR_TIME_HORIZON = 60;

        internal static void Iterate(WaitLoopData data, RiseSetMeridian rsm, bool greater, bool sense, int allowance, Func<DateTime, ObserverInfo, double> getCurrentAltitude) {
            // We'll iterate (not too much) to get a better time
            data.SetApproximate(true);

            bool ns = (greater && sense) || (!greater && !sense);

            DateTime now = DateTime.Now;
            DateTime startTime, endTime;
            int interval;
            int loops = allowance / LOOP_INTERVAL;
            TimeSpan span = data.ExpectedDateTime - DateTime.Now;
            // If we're within 5 minutes, get a precise time by iterating every minute starting now
            // Otherwise, set a range for iteration and check every five minutes
            DateTime baseTime = DateTime.Now;
            if (Math.Abs(span.TotalMinutes) < NEAR_TIME) {
                interval = 1;
                startTime = baseTime;
                endTime = startTime.AddMinutes(NEAR_TIME);
                data.SetApproximate(false);
            } else {
                interval = LOOP_INTERVAL;
                baseTime = ns ? rsm.Rise : rsm.Set;
                if (baseTime < now) {
                    baseTime = baseTime.AddDays(1);
                }
                if (data.UseCustomHorizon && data.Horizon != null) {
                    // With custom horizons, we have to do significant iteration so we'll use 10 minutes as
                    // our iteration time

                    if (rsm.Rise == DateTime.MinValue) {
                        // This is the hardest case; the target doesn't fall below our lowest horizon so we
                        // can't determine beforehand a good rise/set time for boundaries
                        startTime = DateTime.Now;
                        endTime = startTime.AddHours(24);
                        baseTime = startTime;
                    } else if (ns) {
                        startTime = rsm.Rise;
                        endTime = rsm.Meridian;
                    } else {
                        startTime = rsm.Meridian;
                        endTime = rsm.Set;
                    }
                    if (startTime < now) {
                        startTime = now;
                    }
                    if (startTime > endTime) {
                        endTime = endTime.AddDays(1);
                    }
                    // We'll be +/0- 10 minutes when > an hour away, otherwise 5 minutes
                    interval = Math.Abs(span.TotalMinutes) < NEAR_TIME_HORIZON ? 5 : 10;
                } else {
                    startTime = baseTime.AddMinutes(-loops / 2 * interval);
                    endTime = baseTime.AddMinutes(loops * interval);
                }
            }

            int iterations = 0;
            while (startTime < endTime) {
                if (startTime >= now) {
                    // Get the "current" altitude at the given time and see if the condition is met at that time
                    double altitude = getCurrentAltitude(startTime, data.Observer);
                    //Console.WriteLine(data.Name + "  #" + iterations + " " + (startTime - baseTime).TotalMinutes + " -> Time: " + startTime.ToString("t") + ", Current: " + Math.Round(altitude, 2) + " Target: " + data.TargetAltitude);

                    double targetAltitude = data.TargetAltitude;
                    if (data.UseCustomHorizon) {
                        targetAltitude = data.GetTargetAltitudeWithHorizon(startTime);
                    }

                    if ((ns && (altitude >= targetAltitude)) || (!ns && (altitude < targetAltitude))) {
                        Console.WriteLine(data.Name + ": " + ++iterations + " iterations: " + (startTime - baseTime).TotalMinutes + " minutes from predicted");
                        data.TargetAltitude = targetAltitude;
                        data.ExpectedDateTime = startTime;
                        return;
                    } else {
                        iterations++;
                    }
                }
                startTime = startTime.AddMinutes(interval);
            }

            Logger.Debug(data.Name + ": CalculateExpectedTime failed after " + ++iterations + " iterations, Custom: " + data.UseCustomHorizon);
            data.ExpectedDateTime = startTime;
            data.ExpectedTime = "--";
            // If we fail, we'll just take user's provided value.  Previous usage of NaN was meaningless.
            data.TargetAltitude = data.Offset;
        }

        [Obsolete("Use the overload without the unused offset parameter.")]
        public static void CalculateExpectedTimeCommon(WaitLoopData data, double offset, bool until, int allowance, Func<DateTime, ObserverInfo, double> getCurrentAltitude) {
            CalculateExpectedTimeCommon(data, until, allowance, getCurrentAltitude);
        }

        /*
         * info: common instruction info
         * offset: is the offset for rise/set for the sun and moon
         * until: true if the instruction is "<instruction> UNTIL <altitude>" as opposed to "<instruction> IF <altitude>"
         * allowance: the amount of slop we allow when confirming time estimates, in minutes.  For DSO's this is minimal, since
         *   their RA/Dec doesn't change (just a matter of getting to the minute.  For the Sun, a bit more is needed, and for
         *   the Moon, a fair bit more since coordinates change rapidly
         * func: a function that returns the sun/moon's altitude at a given time
         * 
         * We either know that the expected time is "Now" (i.e. the condition is already met) or we will iterate to find
         * the actual time
         */
        public static void CalculateExpectedTimeCommon(WaitLoopData data, bool until, int allowance, Func<DateTime, ObserverInfo, double> getCurrentAltitude) {
            // Don't waste time on constructors
            if (data == null) { return; }
            if (data.Coordinates == null) { return; }

            Coordinates coord = data.Coordinates.Coordinates;
            if (coord.RADegrees == 0 && coord.Dec == 0) { return; }

            data.SetApproximate(false);

            double targetAltitude = data.Offset;
            if (data.UseCustomHorizon) {
                // For computing rise/set time, use minimum horizon altitude
                if (data.Horizon != null) {
                    targetAltitude = data.Horizon.GetMinAltitude();
                }
            }

            RiseSetMeridian rsm = CalculateTimeAtAltitude(coord, data.Latitude, data.Longitude, data.Elevation, targetAltitude);
            data.IsRising = rsm.IsRising;

            // Not thrilled with this exception, but don't want a more significant refactor at this point
            // For AltitudeCondition, an additional requirement is that a rising target shouldn't be considered
            // "below" the target altitude, regardless of its current altitude (i.e. we must wait until it's setting)
            bool mustSet = data.Name == "AltitudeCondition";

            if (data.UseCustomHorizon) {
                // For knowing if the condition is met NOW, target altitude must use current horizon
                targetAltitude = data.GetTargetAltitudeWithHorizon(DateTime.Now);
            }

            switch (data.Comparator) {
                case ComparisonOperator.GreaterThan:
                    if ((until && data.CurrentAltitude > targetAltitude) || (!until && data.CurrentAltitude <= targetAltitude)) {
                        data.TargetAltitude = targetAltitude;
                        data.ExpectedTime = Loc.Instance["LblNow"];
                    } else {
                        Iterate(data, rsm, greater: true, until, allowance, getCurrentAltitude);
                    }
                    return;
                default:
                    if ((until && data.CurrentAltitude <= targetAltitude && (!mustSet || (mustSet && !data.IsRising))) || (!until && data.CurrentAltitude > targetAltitude)) {
                        data.TargetAltitude = targetAltitude;
                        data.ExpectedTime = Loc.Instance["LblNow"];
                    } else {
                        Iterate(data, rsm, greater: false, until, allowance, getCurrentAltitude);
                    }
                    return;
            }
        }

        [Obsolete("Use CalculateTimeAtAltitude with elevation provided")]
        internal static RiseSetMeridian CalculateTimeAtAltitude(Coordinates coord, double latitude, double longitude, double targetAltitude) {
            return CalculateTimeAtAltitude(coord, latitude, longitude, 0, targetAltitude, DateTime.Now);
        }
        [Obsolete("Use CalculateTimeAtAltitude with elevation provided")]
        internal static RiseSetMeridian CalculateTimeAtAltitude(Coordinates coord, double latitude, double longitude, double targetAltitude, DateTime time) {
            return CalculateTimeAtAltitude(coord, latitude, longitude, 0, targetAltitude, time);
        }

        internal static RiseSetMeridian CalculateTimeAtAltitude(Coordinates coord, double latitude, double longitude, double elevation, double targetAltitude) {
            return CalculateTimeAtAltitude(coord, latitude, longitude, elevation, targetAltitude, DateTime.Now);
        }

        internal static RiseSetMeridian CalculateTimeAtAltitude(Coordinates coord, double latitude, double longitude, double elevation, double targetAltitude, DateTime time) {
            int tzoHours = new DateTimeOffset(time).Offset.Hours;
            double ra = coord.RADegrees;
            double dec = coord.Dec;
            var altaz = coord.Transform(Angle.ByDegree(latitude), Angle.ByDegree(longitude), elevation, time);
            double currentAltitude = altaz.Altitude.Degree;
            bool isRising = altaz.AltitudeSite == Core.Enums.AltitudeSite.EAST;

            // Determine when the star is in the south (meridian)
            double gmst0 = Rev(180.0 + 356.0470 + 282.9404 + (0.9856002585 + 4.70935E-5) * ReferenceDays(longitude));
            double meridian = AstroUtil.DegreesToHours(ra - gmst0 - longitude);
            double meridianLocal = meridian + tzoHours;
            if (meridianLocal < 0) meridianLocal += 24;

            //cos−1(sec(dec)sec(lat)(sin(el)−sin(dec)sin(lat)))
            double hourAngle = Math.Acos(1.0 / Cos(dec) * 1.0 / Cos(latitude) * (Sin(targetAltitude) - (Sin(dec) * Sin(latitude))));
            double hourAngleDegrees = ToDegrees(hourAngle);
            double hourAngleHours = ToHours(hourAngleDegrees);

            // If the target altitude can't be reached, just return
            if (double.IsNaN(hourAngleHours)) return new RiseSetMeridian(DateTime.MinValue, DateTime.MinValue, DateTime.Today.AddHours(meridianLocal), currentAltitude, isRising);

            double riseHours = meridian - hourAngleHours + tzoHours;
            if (riseHours < 0) riseHours += 24;
            double setHours = meridian + hourAngleHours + tzoHours;
            if (setHours < 0) setHours += 24;

            // Time the object is rising to this altitude
            DateTime risingTime = DateTime.Today.AddHours(riseHours);
            // Time the object is setting to this altitude
            DateTime settingTime = DateTime.Today.AddHours(setHours);
            if (settingTime < risingTime) settingTime = settingTime.AddHours(24);
            // Time the object transits the meridian
            DateTime meridianTime = DateTime.Today.AddHours(meridianLocal);

            return new RiseSetMeridian(risingTime, settingTime, meridianTime, currentAltitude, isRising);
        }

        [Obsolete("Use AstroUtil.GetSunPosition instead.")]
        public static Coordinates CalculateSunRADec(ObserverInfo observer) {
            double jd = AstroUtil.GetJulianDate(DateTime.Now);
            SkyPosition skyPos = AstroUtil.GetSunPosition(DateTime.Now, jd, observer);
            return new Coordinates(skyPos.RA, skyPos.Dec, Epoch.JNOW, Coordinates.RAType.Hours);
        }

        [Obsolete("Use AstroUtil.GetMoonPosition instead.")]
        public static Coordinates CalculateMoonRADec(ObserverInfo observer) {
            double jd = AstroUtil.GetJulianDate(DateTime.Now);
            SkyPosition skyPos = AstroUtil.GetMoonPosition(DateTime.Now, jd, observer);
            return new Coordinates(skyPos.RA, skyPos.Dec, Epoch.JNOW, Coordinates.RAType.Hours);
        }
    }
}