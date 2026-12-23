#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The angle maths of the rotator limits: which angles are allowed, and that a turn never goes through the
    /// ones that are not, however the driver picks its way round.</summary>
    [TestFixture]
    public class RotatorRangeTest {

        [TestCase(-170.5, 170.5, 0, true)]
        [TestCase(-170.5, 170.5, 170.5, true)]
        [TestCase(-170.5, 170.5, 189.5, true)] // -170.5
        [TestCase(-170.5, 170.5, 180, false)]
        [TestCase(-170.5, 170.5, 171, false)]
        [TestCase(350, 10, 0, true)]
        [TestCase(350, 10, 355, true)]
        [TestCase(350, 10, 10, true)]
        [TestCase(350, 10, 11, false)]
        [TestCase(350, 10, 180, false)]
        [TestCase(20, 200, 19, false)]
        [TestCase(20, 200, 110, true)]
        public void The_allowed_arc_runs_up_from_the_lowest_angle(double min, double max, double angle, bool allowed) {
            Assert.That(new RotatorRange(min, max).Allows(angle), Is.EqualTo(allowed));
        }

        [TestCase(null, null, true)]
        [TestCase(-170.0, 170.0, true)]
        [TestCase(350.0, 10.0, true)]
        [TestCase(-179.0, 179.0, true)]
        [TestCase(0.0, null, false)]
        [TestCase(null, 90.0, false)]
        [TestCase(10.0, 10.0, false)]
        [TestCase(0.0, 360.0, false)]
        [TestCase(-180.0, 180.0, false)]
        [TestCase(0.0, 359.0, false)]
        [TestCase(300.0, -300.0, false)]
        [TestCase(-361.0, 10.0, false)]
        [TestCase(0.0, double.NaN, false)]
        [TestCase(double.NegativeInfinity, 10.0, false)]
        public void A_pair_of_limits_is_two_angles_that_leave_a_part_of_the_circle_out(double? min, double? max, bool ok) {
            Assert.That(RotatorRange.Error(min, max), ok ? Is.Null : Is.Not.Null);
        }

        [Test]
        public void No_turn_goes_through_an_angle_that_is_left_out() {
            foreach (var (min, max) in new[] { (-179.0, 179.0), (-170.5, 170.5), (0.0, 340.0), (350.0, 10.0), (100.0, 300.0), (200.0, 100.0) }) {
                var range = new RotatorRange(min, max);
                for (var from = 0.0; from <= range.SpanDeg; from += 13) {
                    for (var to = 0.0; to <= range.SpanDeg; to += 17) {
                        using var rotator = new SimRotatorDevice(RotatorRange.Wrap(min + from));
                        var target = RotatorRange.Wrap(min + to);
                        var moves = 0;
                        for (var there = false; !there; moves++) {
                            Assert.That(moves, Is.LessThan(5), $"{min}..{max}: {from} to {to} does not arrive");
                            (var angle, there) = range.NextMove(rotator.Mechanical, target);
                            rotator.MoveMechanical((float)angle);
                        }
                        Assert.That(rotator.Mechanical, Is.EqualTo(target).Within(0.01));
                        Assert.That(rotator.Passed.Where(a => !range.Allows(a)), Is.Empty, $"{min}..{max}: {from} to {to}");
                    }
                }
            }
        }

        [Test]
        public void A_rotator_outside_the_range_comes_back_by_the_nearer_end() {
            var range = new RotatorRange(0, 300);
            Assert.That(range.NextMove(310, 290), Is.EqualTo((290.0, true)), "20 back, not 340 on");
            Assert.That(range.NextMove(350, 10), Is.EqualTo((10.0, true)), "20 on, not 340 back");
            var (first, there) = range.NextMove(310, 10); // 300 back through the range, not 60 on across the gap
            Assert.That(there, Is.False);
            Assert.That(first, Is.EqualTo(235));
        }
    }

    /// <summary>The rotator service on a profile that limits its angles: checked, refused and turned the allowed way round.
    /// Without limits it sends exactly what it always sent.</summary>
    [TestFixture]
    public class RotatorLimitsTest {

        private static readonly DiscoveredDeviceDto Device = new(
            UniqueId: "rot-1", Name: "Bench Rotator", Type: DeviceType.Rotator,
            HostName: "127.0.0.1", IpAddress: "127.0.0.1", IpPort: 11111, AlpacaDeviceNumber: 0, UseHttps: false);

        private sealed class FaultSink : IEquipmentFaultSink {
            private readonly List<EquipmentFaultEvent> _faults = new();
            public void Publish(EquipmentFaultEvent fault) { lock (_faults) { _faults.Add(fault); } }
            public List<EquipmentFaultEvent> Faults { get { lock (_faults) { return _faults.ToList(); } } }
        }

        internal static async Task<RotatorService> ConnectAsync(SimRotatorDevice rotator, IProfileStore profiles, IEquipmentFaultSink? faults = null) {
            var svc = new RotatorService(faults: faults, profiles: profiles) {
                DeviceFactory = _ => rotator,
                CommandPolicy = RotatorService.MovePolicy with { PollInterval = TimeSpan.FromMilliseconds(1), MaxPolls = 5000 },
            };
            await svc.ConnectAsync(new ConnectRequestDto(Device), null, CancellationToken.None);
            await Until(() => ((IRotatorMediator)svc).GetInfo().Connected);
            return svc;
        }

        private static async Task Until(Func<bool> done) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!done()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out");
                await Task.Delay(2);
            }
        }

        private static InMemoryProfileStore Profile(double? min = null, double? max = null) {
            var store = new InMemoryProfileStore();
            store.PutRigSetup(new RigSetupDto(RotatorMinAngleDeg: min, RotatorMaxAngleDeg: max));
            return store;
        }

        private static Task<OperationAcceptedDto> RestMove(RotatorService svc, double angle, bool sky = false) =>
            svc.MoveAsync(new RotatorMoveRequestDto(angle, sky), null, CancellationToken.None);

        private static readonly string[] TodaysMoves = ["mech 180", "sky 200", "sky 190", "mech 20", "sky 30"];

        [Test]
        public async Task Without_limits_every_move_is_the_one_call_it_always_was() {
            using var rotator = new SimRotatorDevice(10, skyOffsetDeg: 5);
            using var svc = await ConnectAsync(rotator, Profile());
            var mediator = svc;
            await mediator.MoveMechanical(180, CancellationToken.None);
            await mediator.Move(200, CancellationToken.None);
            await mediator.MoveRelative(-10, CancellationToken.None);
            await RestMove(svc, 20);
            await Until(() => rotator.Calls.Length == 4);
            await RestMove(svc, 30, sky: true);
            await Until(() => rotator.Calls.Length == 5);
            Assert.That(rotator.Calls, Is.EqualTo(TodaysMoves));
            rotator.MechanicalFails = true;
            await mediator.MoveMechanical(180, CancellationToken.None);
            Assert.That(rotator.Calls, Has.Length.EqualTo(6), "and it does not need to read the angle");
        }

        [Test]
        public async Task A_manual_move_past_the_limits_is_refused_before_anything_is_sent() {
            using var rotator = new SimRotatorDevice(0);
            using var svc = await ConnectAsync(rotator, Profile(-90, 90));
            var refusal = await Assert.ThrowsAsync<RefusalException>(() => RestMove(svc, 180));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.RotatorOutOfRange));
            Assert.That(refusal.Message, Is.EqualTo(
                "The rotator cannot turn to 180° (mechanical angle). Its limits in the profile allow -90° to 90°."));
            Assert.That(refusal.Parameters["target_deg"], Is.EqualTo(180.0));
            Assert.That(refusal.Parameters["min_deg"], Is.EqualTo(-90.0));
            Assert.That(refusal.Parameters["max_deg"], Is.EqualTo(90.0));
            Assert.That(rotator.Calls, Is.Empty);
        }

        [Test]
        public async Task A_sky_angle_is_checked_and_sent_as_the_mechanical_angle_it_means() {
            // After a Sync the sky angle is 100 ahead: sky 180 is mechanical 80 (allowed), sky 80 is mechanical 340 (not).
            using var rotator = new SimRotatorDevice(0, skyOffsetDeg: 100);
            using var svc = await ConnectAsync(rotator, Profile(0, 90));
            await RestMove(svc, 180, sky: true);
            await Until(() => rotator.Calls.Length == 1);
            Assert.That(rotator.Calls.Single(), Is.EqualTo("mech 80"));
            await Assert.ThrowsAsync<RefusalException>(() => RestMove(svc, 80, sky: true));
            Assert.That(rotator.Calls, Has.Length.EqualTo(1));
        }

        [Test]
        public async Task A_plans_moves_past_the_limits_are_refused_in_every_form() {
            using var rotator = new SimRotatorDevice(0);
            using var svc = await ConnectAsync(rotator, Profile(-90, 90));
            var mediator = svc;
            await Assert.ThrowsAsync<RotatorRangeException>(() => mediator.MoveMechanical(180, CancellationToken.None));
            await Assert.ThrowsAsync<RotatorRangeException>(() => mediator.Move(180, CancellationToken.None));
            await Assert.ThrowsAsync<RotatorRangeException>(() => mediator.MoveRelative(-100, CancellationToken.None));
            Assert.That(rotator.Calls, Is.Empty);
            Assert.That(await mediator.MoveRelative(-80, CancellationToken.None), Is.EqualTo(280).Within(0.01));
        }

        [Test]
        public async Task A_rotator_that_does_not_say_where_it_is_is_not_moved() {
            using var rotator = new SimRotatorDevice(0) { MechanicalFails = true };
            using var svc = await ConnectAsync(rotator, Profile(-90, 90));
            var refusal = await Assert.ThrowsAsync<RefusalException>(() => RestMove(svc, 10));
            Assert.That(refusal!.Cause, Is.EqualTo(RefusalCatalog.RotatorAngleUnreadable));
            await Assert.ThrowsAsync<RotatorRangeException>(() => ((IRotatorMediator)svc).MoveMechanical(10, CancellationToken.None));
            Assert.That(rotator.Calls, Is.Empty);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_turn_whose_short_way_is_left_out_goes_the_long_way_in_steps(bool manual) {
            // 160 to 200 is 40 degrees through the cable stop at 180, or 320 back through 0.
            using var rotator = new SimRotatorDevice(160);
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            if (manual) {
                await RestMove(svc, 200);
                await Until(() => Math.Abs(rotator.Mechanical - 200) < 0.01);
            } else {
                Assert.That(await ((IRotatorMediator)svc).MoveMechanical(200, CancellationToken.None), Is.EqualTo(200).Within(0.01));
            }
            Assert.That(rotator.Calls, Has.Length.EqualTo(3));
            Assert.That(rotator.Passed, Has.All.Matches<double>(new RotatorRange(-170, 170).Allows));
        }

        [Test]
        public async Task A_step_waits_until_the_one_before_it_has_stopped() {
            using var rotator = new SimRotatorDevice(160) { Moving = true };
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            var turn = ((IRotatorMediator)svc).MoveMechanical(200, CancellationToken.None);
            await Until(() => rotator.Calls.Length == 1);
            await Task.Delay(50);
            Assert.That(rotator.Calls, Has.Length.EqualTo(1));
            rotator.Moving = false;
            await turn;
            Assert.That(rotator.Calls, Has.Length.EqualTo(3));
        }

        private enum Interruption { Halt, Disconnect, Cancel, NewMove, Reverse, NewLimits }

        [TestCase(nameof(Interruption.Halt))]
        [TestCase(nameof(Interruption.Disconnect))]
        [TestCase(nameof(Interruption.Cancel))]
        [TestCase(nameof(Interruption.NewMove))]
        [TestCase(nameof(Interruption.Reverse))]
        [TestCase(nameof(Interruption.NewLimits))]
        public async Task Whatever_ends_a_turn_between_its_steps_leaves_the_rest_unsent(string how) {
            using var rotator = new SimRotatorDevice(160) { Moving = true };
            var profile = Profile(-170, 170);
            var faults = new FaultSink();
            using var svc = await ConnectAsync(rotator, profile, faults);
            using var cts = new CancellationTokenSource();
            var turn = ((IRotatorMediator)svc).MoveMechanical(200, cts.Token);
            await Until(() => rotator.Calls.Length == 1);

            switch (Enum.Parse<Interruption>(how)) {
                case Interruption.Halt: await svc.HaltAsync(null, CancellationToken.None); break;
                case Interruption.Disconnect: await svc.DisconnectAsync(null, CancellationToken.None); break;
                case Interruption.Cancel: await cts.CancelAsync(); break;
                case Interruption.NewMove: await RestMove(svc, 100); break;
                case Interruption.Reverse: await svc.SetReverseAsync(new RotatorReverseRequestDto(true), null, CancellationToken.None); break;
                case Interruption.NewLimits: profile.PutRigSetup(new RigSetupDto(RotatorMinAngleDeg: -100, RotatorMaxAngleDeg: 100)); break;
            }
            await Assert.CatchAsync(() => turn);
            rotator.Moving = false;
            await Task.Delay(50);

            var moves = rotator.Calls.Where(c => c != "halt").ToArray();
            Assert.That(moves.Length, Is.EqualTo(how == nameof(Interruption.NewMove) ? 2 : 1), string.Join(", ", moves));
            Assert.That(moves, Has.None.EqualTo("mech 200"));
            Assert.That(faults.Faults, Is.Empty, "nothing is wrong with the rotator");
        }

        [Test]
        public async Task A_stop_between_the_steps_tells_a_plan_the_angle_was_not_reached() {
            using var rotator = new SimRotatorDevice(160) { Moving = true };
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            var turn = ((IRotatorMediator)svc).MoveMechanical(200, CancellationToken.None);
            await Until(() => rotator.Calls.Length == 1);
            await svc.HaltAsync(null, CancellationToken.None);
            var ex = await Assert.ThrowsAsync<RotatorRangeException>(() => turn);
            Assert.That(ex!.Message, Is.EqualTo("The rotator was stopped before it reached 200°."));
        }

        [Test]
        public async Task A_stop_that_crosses_a_move_on_its_way_to_the_rotator_is_sent_again_after_it() {
            using var rotator = new SimRotatorDevice(0);
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            rotator.OnMove = _ => svc.HaltAsync(null, CancellationToken.None).GetAwaiter().GetResult();
            await ((IRotatorMediator)svc).MoveMechanical(90, CancellationToken.None);
            Assert.That(rotator.Calls.Last(), Is.EqualTo("halt"));
            Assert.That(rotator.Calls.Count(c => c == "halt"), Is.EqualTo(2));
        }

        [Test]
        public async Task A_refused_move_leaves_the_turn_that_is_under_way_alone() {
            using var rotator = new SimRotatorDevice(160) { Moving = true };
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            var turn = ((IRotatorMediator)svc).MoveMechanical(200, CancellationToken.None);
            await Until(() => rotator.Calls.Length == 1);
            await Assert.ThrowsAsync<RefusalException>(() => RestMove(svc, 180));
            rotator.Moving = false;
            Assert.That(await turn, Is.EqualTo(200).Within(0.01));
        }

        [Test]
        public async Task A_rotator_that_never_turns_ends_the_steps_with_a_failure() {
            using var rotator = new SimRotatorDevice(160) { Stuck = true };
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() => ((IRotatorMediator)svc).MoveMechanical(200, CancellationToken.None));
            Assert.That(ex!.Message, Does.Contain("stopped short"));
            Assert.That(rotator.Calls, Has.Length.EqualTo(12));
        }

        // §42.2: a rotator found off its angle gets the move once more. RefreshPeriod and the watch's own settle window are
        // too long for a unit test, so the repeat itself is called.
        [TestCase(80f, true, 1)]
        [TestCase(180f, true, 0)] // no longer allowed
        [TestCase(80f, false, 0)] // a sky angle, from before the limits
        [TestCase(200f, true, 0)] // allowed, but the short way there is not
        public async Task The_repeat_of_a_move_that_slipped_keeps_the_limits(float target, bool mechanical, int sent) {
            using var rotator = new SimRotatorDevice(160);
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            await svc.RecommandMoveQuietly(rotator, target, mechanical, 0, 0);
            Assert.That(rotator.Calls, Has.Length.EqualTo(sent));
        }

        [Test]
        public async Task The_repeat_of_a_move_that_slipped_is_not_sent_after_a_stop() {
            using var rotator = new SimRotatorDevice(160);
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            await svc.HaltAsync(null, CancellationToken.None);
            await svc.RecommandMoveQuietly(rotator, 80f, mechanical: true, 0, 0);
            Assert.That(rotator.Calls.Where(c => c != "halt"), Is.Empty);
        }

        [TestCase(-170, 170, 30, 30)]   // allowed and shorter
        [TestCase(-20, 175, -60, 120)]  // -60 is left out, 120 is the same framing
        [TestCase(-120, 60, 80, 260)]   // 80 is left out, -100 is the same framing
        [TestCase(0, 300, -80, 100)]    // -80 is allowed (280), but 280 of turning; 100 is shorter
        public async Task A_framing_takes_the_shorter_of_its_two_allowed_angles(double min, double max, float wanted, double angle) {
            using var rotator = new SimRotatorDevice(0);
            using var svc = await ConnectAsync(rotator, Profile(min, max));
            await ((IRotatorFraming)svc).TurnToFramingAsync(wanted, CancellationToken.None);
            Assert.That(rotator.Mechanical, Is.EqualTo(angle).Within(0.01));
        }

        [Test]
        public async Task A_framing_without_limits_keeps_the_wanted_turn() {
            using var rotator = new SimRotatorDevice(0) { MechanicalFails = true };
            using var svc = await ConnectAsync(rotator, Profile());
            await ((IRotatorFraming)svc).TurnToFramingAsync(-60, CancellationToken.None);
            Assert.That(string.Join(", ", rotator.Calls), Is.EqualTo("sky 300"));
        }

        // With Reverse on, some drivers mirror the sky angle only and some both angles. The device does not say which.
        [Test]
        public async Task A_reversed_rotator_reaches_the_sky_angle_that_was_asked(
                [Values(nameof(ReverseMirrors.Sky), nameof(ReverseMirrors.Both))] string mirrors, [Values] bool limits) {
            using var rotator = new SimRotatorDevice(20, skyOffsetDeg: 70) { Reverse = true, Mirrors = Enum.Parse<ReverseMirrors>(mirrors) };
            using var svc = await ConnectAsync(rotator, limits ? Profile(-170, 170) : Profile());
            Assert.That(rotator.Position, Is.EqualTo(50).Within(0.01));
            Assert.That(await svc.Move(80, CancellationToken.None), Is.EqualTo(80).Within(0.01));
            Assert.That(await svc.MoveRelative(20, CancellationToken.None), Is.EqualTo(100).Within(0.01));
            await RestMove(svc, 60, sky: true);
            await Until(() => Math.Abs(rotator.Position - 60) < 0.01);
            Assert.That(rotator.Passed.Select(a => rotator.Mirrors == ReverseMirrors.Both ? 360 - a : a),
                Has.All.Matches<double>(new RotatorRange(-170, 170).Allows));
        }

        [TestCase(nameof(ReverseMirrors.Sky))]
        [TestCase(nameof(ReverseMirrors.Both))]
        public async Task A_turn_by_a_mechanical_angle_also_tells_which_way_the_sky_angle_runs(string mirrors) {
            using var rotator = new SimRotatorDevice(0) { Reverse = true, Mirrors = Enum.Parse<ReverseMirrors>(mirrors) };
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            await svc.MoveMechanical(40, CancellationToken.None);
            await svc.MoveRelative(10, CancellationToken.None);
            Assert.That(string.Join(", ", rotator.Calls),
                Is.EqualTo(mirrors == nameof(ReverseMirrors.Sky) ? "mech 40, mech 30" : "mech 40, mech 50"), "no first step to find out");
        }

        [Test]
        public async Task A_reversed_rotator_is_refused_when_the_angle_is_left_out_either_way_round() {
            using var rotator = new SimRotatorDevice(0) { Reverse = true, Mirrors = ReverseMirrors.Sky };
            using var svc = await ConnectAsync(rotator, Profile(-50, 50));
            await Assert.ThrowsAsync<RefusalException>(() => RestMove(svc, 80, sky: true));
            await Assert.ThrowsAsync<RotatorRangeException>(() => svc.MoveRelative(80, CancellationToken.None));
            Assert.That(rotator.Calls, Is.Empty);
        }

        [Test]
        public async Task A_reversed_rotator_whose_angle_turns_out_to_be_left_out_stays_inside_and_says_so() {
            // +60 is mechanical 70 or -50; only -50 is allowed, and this driver mirrors both angles: it is 70.
            var faults = new FaultSink();
            using var rotator = new SimRotatorDevice(-10) { Reverse = true, Mirrors = ReverseMirrors.Both };
            using var svc = await ConnectAsync(rotator, Profile(-60, 60), faults);
            var ex = await Assert.ThrowsAsync<RotatorRangeException>(() => svc.MoveRelative(60, CancellationToken.None));
            Assert.That(ex!.Message, Does.StartWith("The rotator cannot turn to 70°"));
            Assert.That(faults.Faults, Is.Empty, "the plan pauses with the reason; nothing is wrong with the rotator");
            Assert.That(rotator.Calls, Has.Length.EqualTo(1));
            Assert.That(rotator.Passed.Select(a => 360 - a), Has.All.Matches<double>(new RotatorRange(-60, 60).Allows));
        }

        [Test]
        public async Task A_manual_turn_that_turns_out_to_be_left_out_is_reported() {
            var faults = new FaultSink();
            using var rotator = new SimRotatorDevice(-10) { Reverse = true, Mirrors = ReverseMirrors.Both };
            using var svc = await ConnectAsync(rotator, Profile(-60, 60), faults);
            await RestMove(svc, 70, sky: true); // from 10
            await Until(() => faults.Faults.Count == 1);
            Assert.That(faults.Faults.Single().Details, Does.Contain("The rotator cannot turn to 70°"));
        }

        [TestCase(nameof(ReverseMirrors.Nothing))]
        [TestCase(nameof(ReverseMirrors.Sky))]
        [TestCase(nameof(ReverseMirrors.Both))]
        public async Task A_reversed_rotator_closes_the_framing_loop(string mirrors) {
            using var rotator = new SimRotatorDevice(10) { Reverse = true, Mirrors = Enum.Parse<ReverseMirrors>(mirrors) };
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            var solves = 0;
            for (double delta; Math.Abs(delta = CenteringService.FoldRotationDelta(50, rotator.Position)) > 1; solves++) {
                Assert.That(solves, Is.LessThan(2), $"at {rotator.Position}");
                svc.Sync(rotator.Position);
                await ((IRotatorFraming)svc).TurnToFramingAsync((float)delta, CancellationToken.None);
            }
        }

        // PrimaLuceLab ARCO: 170 to 190 is 20 degrees through its own stop at 180, so it goes back 340, past both limits.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_rotator_that_goes_the_other_way_round_is_stopped_before_it_leaves_the_limits(bool manual) {
            var faults = new FaultSink();
            using var rotator = new SimRotatorDevice(170) { StopsAt180 = true, DegreesPerTick = 0.2 };
            using var svc = await ConnectAsync(rotator, Profile(90, 270), faults);
            if (manual) {
                await RestMove(svc, 190);
            } else {
                var ex = await Assert.ThrowsAsync<RotatorRangeException>(() => svc.MoveMechanical(190, CancellationToken.None));
                Assert.That(ex!.Message, Does.StartWith("The rotator did not turn the way Ara asked (170° to 190°), so Ara stopped it at"));
            }
            await Until(() => rotator.Calls.Contains("halt") && !rotator.IsMoving);
            Assert.That(rotator.Passed, Has.All.Matches<double>(new RotatorRange(90, 270).Allows));
            await Until(() => faults.Faults.Count == 1);
            Assert.That(faults.Faults.Single().Details, Does.StartWith("The rotator did not turn the way Ara asked"));
        }

        [Test]
        public async Task The_repeat_of_a_move_that_slipped_is_watched_too() {
            using var rotator = new SimRotatorDevice(170) { StopsAt180 = true, DegreesPerTick = 0.2 };
            using var svc = await ConnectAsync(rotator, Profile(90, 270));
            await svc.RecommandMoveQuietly(rotator, 190, mechanical: true, 0, 0);
            await Until(() => rotator.Calls.Contains("halt") && !rotator.IsMoving);
            Assert.That(rotator.Passed, Has.All.Matches<double>(new RotatorRange(90, 270).Allows));
        }

        [Test]
        public async Task A_cancelled_plan_leaves_the_turn_watched() {
            using var rotator = new SimRotatorDevice(170) { StopsAt180 = true, DegreesPerTick = 0.05 };
            using var svc = await ConnectAsync(rotator, Profile(90, 270));
            using var cts = new CancellationTokenSource();
            rotator.OnMove = _ => cts.Cancel();
            await Assert.CatchAsync(() => svc.MoveMechanical(190, cts.Token));
            await Until(() => rotator.Calls.Contains("halt") && !rotator.IsMoving);
            Assert.That(rotator.Passed, Has.All.Matches<double>(new RotatorRange(90, 270).Allows));
        }

        [TestCase(170, 200, -170, 170)] // the long way in steps
        [TestCase(300, 40, 0, 250)]     // starts outside, comes back in
        [TestCase(10, 100, -170, 170)]
        public async Task A_slow_turn_the_allowed_way_is_left_alone(double from, float to, double min, double max) {
            using var rotator = new SimRotatorDevice(from) { DegreesPerTick = 1 };
            using var svc = await ConnectAsync(rotator, Profile(min, max));
            Assert.That(await svc.MoveMechanical(to, CancellationToken.None), Is.EqualTo(to).Within(0.01));
            await Task.Delay(20);
            Assert.That(rotator.Calls, Does.Not.Contain("halt"));
        }

        [Test]
        public async Task One_lost_read_of_the_angle_does_not_stop_a_move() {
            using var rotator = new SimRotatorDevice(0);
            using var svc = await ConnectAsync(rotator, Profile(-170, 170));
            rotator.LostReads = 1;
            Assert.That(await svc.MoveMechanical(30, CancellationToken.None), Is.EqualTo(30).Within(0.01));
        }
    }
}
