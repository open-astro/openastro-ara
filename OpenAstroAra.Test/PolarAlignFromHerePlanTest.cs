#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Test {

    /// <summary>The plan of a Polar Align start from here: the whole planned turn checked against the horizon, the clearance
    /// limit and the counterweight before anything moves.</summary>
    [TestFixture]
    public class PolarAlignFromHerePlanTest {

        private static readonly SiteSettingsDto North = new("site", 45.0, -75.0, 0, "UTC", false, 0, 4, 2.0, "astronomical");
        private static readonly PolarAlignSettingsDto Settings = new(TurnSpreadDeg: 60.0);

        private static (PolarAlignService.FromHerePlan? Plan, string? Refusal) Plan(double haHours, double decDeg, PierSide side,
                AlignmentMode? mode = AlignmentMode.GermanPolar, double? clearance = null, PolarAlignSettingsDto? settings = null) {
            var (plan, refusal, _) = PolarAlignService.PlanFromHere(haHours, decDeg, side, mode, North, _ => 0.0, clearance,
                settings ?? Settings, measurements: 2);
            return (plan, refusal);
        }

        [TestCase(-5.0, -35.0, PierSide.pierWest, null, "horizon")]
        [TestCase(-2.0, 30.0, PierSide.pierEast, null, "counterweight_up_now")]
        [TestCase(0.5, 45.0, PierSide.pierEast, 70.0, "clearance")]
        public void A_refused_plan_names_what_its_turn_would_break_for_the_app_to_word(
                double haHours, double decDeg, PierSide side, double? clearance, string risks) {
            var (_, _, why) = PolarAlignService.PlanFromHere(haHours, decDeg, side, AlignmentMode.GermanPolar, North, _ => 0.0,
                clearance, Settings, measurements: 2);

            Assert.That(PolarAlignService.RisksParameter(why).Split(','), Does.Contain(risks));
        }

        [TestCase(-6.0, PierSide.pierWest, 0.0)]
        [TestCase(0.0, PierSide.pierWest, 90.0)]
        [TestCase(0.0, PierSide.pierEast, -90.0)]
        [TestCase(3.0, PierSide.pierEast, -45.0)]
        [TestCase(-2.0, PierSide.pierEast, -120.0)]
        [TestCase(-2.0, PierSide.pierUnknown, 60.0)]
        [TestCase(2.0, PierSide.pierUnknown, -60.0)]
        public void The_counterweight_angle_is_zero_at_Home_ninety_at_the_meridian_and_past_ninety_on_the_wrong_side(
                double haHours, PierSide side, double thetaDeg) {
            Assert.That(PolarAlignService.CounterweightThetaDeg(haHours, side), Is.EqualTo(thetaDeg).Within(1e-9));
        }

        [Test]
        public void East_of_the_meridian_the_default_east_turn_of_the_full_spread_is_planned() {
            var (plan, refusal) = Plan(-2.0, 30.0, PierSide.pierWest);

            Assert.That(refusal, Is.Null);
            Assert.That(plan, Is.EqualTo(new PolarAlignService.FromHerePlan(East: true, SpreadDeg: 60.0, Note: null)));
        }

        [Test]
        public void Just_west_of_the_meridian_the_turn_goes_west_so_the_counterweight_never_rises_past_level() {
            // θ = −85.5°: a turn east would take it far under −90°; a turn west and tracking lower it toward down.
            var (plan, refusal) = Plan(0.3, 20.0, PierSide.pierEast);

            Assert.That(refusal, Is.Null);
            Assert.That(plan!.East, Is.False);
            Assert.That(plan.SpreadDeg, Is.EqualTo(60.0));
        }

        [Test]
        public void Low_in_the_east_the_spread_is_cut_to_the_widest_safe_one_and_the_note_says_why() {
            // HA −4 h on the equator: about 21° up. East sinks under the horizon; west lifts the counterweight (θ 30° + 60° +
            // tracking) past level, so the turn goes west and is cut.
            var (plan, refusal) = Plan(-4.0, 0.0, PierSide.pierWest);

            Assert.That(refusal, Is.Null);
            Assert.That(plan!.East, Is.False);
            Assert.That(plan.SpreadDeg, Is.InRange(PolarAlignSettingsClamp.MinTurnSpreadDeg, 59.0));
            Assert.That(plan.Note, Does.StartWith("From here Ara turns ").And.Contain("lift the counterweight above level"));
        }

        [Test]
        public void A_turn_planned_with_room_stays_safe_from_a_start_that_far_off_its_place() {
            const double Room = PolarAlignService.ReturnRoomDeg;
            var planned = 0;
            foreach (var decDeg in new[] { -10.0, 10.0, 40.0 }) {
                for (var haHours = -5.5; haHours <= 5.5; haHours += 0.05) {
                    var side = haHours < 0 ? PierSide.pierWest : PierSide.pierEast;
                    if (PolarAlignService.PlanFromHere(haHours, decDeg, side, AlignmentMode.GermanPolar, North, _ => 0.0, 75.0,
                            Settings, measurements: 3, Room).Plan is not { } plan) {
                        continue;
                    }
                    planned++;
                    // The run's own check at its first point: the same turn, from where the mount ended up.
                    var turning = Settings with { TurnSpreadDeg = plan.SpreadDeg, EastDirection = plan.East };
                    foreach (var offDeg in new[] { -0.98 * Room, 0.0, 0.98 * Room }) {
                        var (again, refusal) = Plan(haHours + (offDeg / 15.0), decDeg, side, clearance: 75.0, settings: turning);
                        Assert.That(again, Is.EqualTo(new PolarAlignService.FromHerePlan(plan.East, plan.SpreadDeg, Note: null)),
                            $"HA {haHours:F2} h, Dec {decDeg:F0}°, {offDeg:F2}° off: {refusal ?? again?.Note}");
                    }
                }
            }
            Assert.That(planned, Is.GreaterThan(100));
        }

        [Test]
        public void A_pointing_whose_counterweight_is_already_above_level_is_refused() {
            var (plan, refusal) = Plan(-2.0, 30.0, PierSide.pierEast);

            Assert.That(plan, Is.Null);
            Assert.That(refusal, Does.Contain("counterweight is above level").And.Contain("start again"));
        }

        [Test]
        public void Under_the_horizon_no_turn_is_safe_and_the_refusal_says_why_and_where_to_point() {
            var (plan, refusal) = Plan(-5.0, -35.0, PierSide.pierWest);

            Assert.That(plan, Is.Null);
            Assert.That(refusal, Does.Contain("under your horizon").And.Contain("Point higher in the east or nearer the meridian"));
        }

        [Test]
        public void Near_the_zenith_past_the_clearance_limit_the_refusal_says_to_point_lower() {
            var (plan, refusal) = Plan(0.5, 45.0, PierSide.pierEast, clearance: 70.0);

            Assert.That(plan, Is.Null);
            Assert.That(refusal, Does.Contain("past the clearance limit").And.Contain("Point lower"));
        }

        [Test]
        public void A_fork_mount_has_no_counterweight_rule() {
            // On a German mount this side is counterweight-up and refused; a fork has none.
            var (plan, refusal) = Plan(-2.0, 30.0, PierSide.pierEast, mode: AlignmentMode.Polar);

            Assert.That(refusal, Is.Null);
            Assert.That(plan!.SpreadDeg, Is.EqualTo(60.0));
        }
    }
}
