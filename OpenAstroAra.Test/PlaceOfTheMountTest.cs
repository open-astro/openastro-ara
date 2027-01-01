#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    // #2501 — at each light: where a drift or a dither, a flip and a Resume take the mount.
    [TestFixture]
    public class PlaceOfTheMountTest {

        private const double Own = 80, Typed = 10;

        private sealed class Light(Action<ISequenceContainer> taken) : DomeInBadWeatherEndToEndTest.Light {
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                taken(Parent!);
                return Task.CompletedTask;
            }
        }

        private sealed class NotedGoTo(ITelescopeMediator mount, Action<NotedGoTo> starts) : SlewScopeToRaDec(mount, Mock.Of<IGuiderRole>()) {
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                starts(this);
                return base.Execute(progress, token);
            }
        }

        /// <summary>Tells when its block starts. With <paramref name="rounds"/> the block runs only the times that are in it, as with a time or
        /// an altitude that has passed.</summary>
        internal sealed class BlockStart(Action<ISequenceContainer>? starts, params int[]? rounds) : SequenceCondition {
            private int _round;
            private bool _done;
            public override void SequenceBlockInitialize() {
                _round++;
                starts?.Invoke(Parent!);
            }
            public override void SequenceBlockFinished() => _done = true;
            public override void SequenceBlockTeardown() => _done = false;
            public override void ResetProgress() { }
            public override void AfterParentChanged() { }
            public override bool Check(ISequenceItem? previousItem, ISequenceItem? nextItem) => !_done && (rounds is null || rounds.Contains(_round));
            public override object Clone() => new BlockStart(starts, rounds);
        }

        private static ITelescopeMediator Mount(bool refuses = false) {
            var mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetInfo()).Returns(new TelescopeInfo { Connected = true });
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(!refuses);
            return mount.Object;
        }

        private static SlewScopeToRaDec GoTo(double? typed = null) => Aim(new SlewScopeToRaDec(Mount(), Mock.Of<IGuiderRole>()), typed);

        private static T Aim<T>(T goTo, double? typed) where T : SlewScopeToRaDec {
            goTo.Inherited = typed is null;
            if (typed is { } ra) {
                goTo.Coordinates = NestedBlocks.At(ra);
            }
            return goTo;
        }

        private static T With<T>(T block, int times, params object[] parts) where T : SequentialContainer {
            foreach (var part in parts) {
                if (part is ISequenceItem step) {
                    block.Add(step);
                } else {
                    block.Add((SequenceCondition)part);
                }
            }
            if (times > 1) {
                block.Add(new LoopCondition { Iterations = times });
            }
            return block;
        }

        private static Task RunAsync(ISequenceContainer plan) {
            var night = new SequenceRootContainer { Name = "Night" };
            night.Add(plan);
            return night.Run(new Progress<ApplicationStatus>(), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(30));
        }

        private static double? Ra(Coordinates? place) => place is null ? null : Math.Round(place.RADegrees, 3);

        // The set moves the mount in round 1. In the later rounds its condition ends it before it starts.
        [Test]
        public async Task A_go_to_that_is_skipped_in_this_round_did_not_move_the_mount([Values("drift", "flip", "Resume")] string asks) {
            SequentialContainer plan = new();
            List<double?> places = [];
            Light Light() => new(block => places.Add(Ra(asks switch {
                "drift" => ItemUtility.RecenterTarget(block),
                "flip" => ItemUtility.RetrieveTargetCoordinates(block),
                _ => ItemUtility.BlockTargetCoordinates(SequencerService.FindActiveTarget(plan)!),
            })));
            var set = With(new SequentialContainer(), 1, Light(), GoTo(Typed), Light(), new BlockStart(null, 1));
            With(plan, 1, With(NestedBlocks.Block(Own), 3, GoTo(), Light(), set, Light()));

            await RunAsync(plan);

            Assert.That(places, Is.EqualTo(new double?[] { Own, Own, Typed, Typed, Own, Own, Own, Own }));
        }

        // Before the go-to of a round the mount is where the round before left it, and that is not always where its first round left it.
        [Test]
        public async Task The_lights_before_the_go_to_of_a_round_are_where_the_round_before_left_the_mount() {
            List<double?> places = [];
            Light Light() => new(block => places.Add(Ra(ItemUtility.RecenterTarget(block))));
            var set = With(new SequentialContainer(), 1, Light(), GoTo(Typed), Light(), new BlockStart(null, 1));
            var block = With(NestedBlocks.Block(Own), 1, Light(), GoTo(), Light(), set, Light());

            await RunAsync(With(new SequentialContainer(), 3, block));

            Assert.That(places, Is.EqualTo(new double?[] { Own, Own, Own, Typed, Typed, Typed, Own, Own, Own, Own, Own }));
        }

        [Test]
        public async Task A_copy_of_a_go_to_that_ran_did_not_move_the_mount() {
            var goTo = GoTo(Typed);
            var block = With(NestedBlocks.Block(Own), 1, goTo);
            await RunAsync(block);
            Assert.That(Ra(ItemUtility.BlockTargetCoordinates(block)), Is.EqualTo(Typed));

            block.Remove(goTo);
            block.Add((ISequenceItem)goTo.Clone());

            Assert.That(ItemUtility.RetrieveTargetCoordinates(block), Is.Null, "its go-to is still to come");
        }

        /// <summary>Says where the lights belong from the order of events alone: which block started and which go-to started.</summary>
        private sealed class Reader {
            private readonly List<(ISequenceContainer[] Around, double? Place, int At)> _moves = [];
            private readonly Dictionary<ISequenceContainer, int> _started = [];
            private int _now;

            private static ISequenceContainer[] From(ISequenceContainer? inner) {
                List<ISequenceContainer> around = [];
                for (var c = inner; c is not null; c = c.Parent) {
                    around.Add(c);
                }
                return [.. around];
            }

            private static double? TargetOf(ISequenceContainer block) =>
                block is DeepSkyObjectContainer { Target.InputCoordinates.Coordinates: { } c } && (c.RA != 0 || c.Dec != 0) ? Ra(c) : null;

            private static double? TargetAround(ISequenceContainer inner) => From(inner).Select(TargetOf).FirstOrDefault(t => t is not null);

            public void Starts(ISequenceContainer block) => _started[block] = ++_now;

            public void Moves(ISequenceItem step, double? place) => _moves.Add((From(step.Parent), place, ++_now));

            public double? PlaceOf(ISequenceContainer block) {
                var around = From(block);
                foreach (var c in around) {
                    if (_started.TryGetValue(c, out var since) && _moves.FindLast(m => m.At > since && m.Around.Contains(c)) is { Around: not null } last) {
                        var anotherTarget = last.Around.TakeWhile(a => a != c).Any(a => a is DeepSkyObjectContainer && !around.Contains(a));
                        return (anotherTarget ? null : last.Place) ?? TargetAround(block);
                    }
                    if (TargetOf(c) is { } target && !GoToComes(c)) {
                        return target;
                    }
                }
                return TargetAround(block);
            }

            private static bool GoToComes(ISequenceContainer block) => block.Items.Any(i => i is ISequenceContainer c
                ? c is not DeepSkyObjectContainer && c.Status is SequenceEntityStatus.CREATED or SequenceEntityStatus.RUNNING && GoToComes(c)
                : i is SlewScopeToRaDec && i.Status == SequenceEntityStatus.CREATED);
        }

        // Plans with blocks up to four deep, in rounds: sets that run only in some rounds, and go-tos that are disabled, that the mount refuses,
        // and that come after the first lights.
        [Test]
        [SuppressMessage("Security", "CA5394:Do not use insecure randomness", Justification = "A fixed seed builds the same plans each time.")]
        public async Task Each_light_belongs_where_the_last_go_to_sent_the_mount([Range(1, 20)] int seed) {
            var random = new Random(seed);
            var reader = new Reader();
            List<(double? Belongs, double? Asked)> lights = [];
            SequentialContainer Any(int depth) {
                var deep = random.Next(2) == 0;
                double? target = deep && random.Next(4) > 0 ? random.Next(1, 360) : null;
                List<object> parts = [new BlockStart(reader.Starts, depth > 0 && random.Next(3) == 0 ? [.. Enumerable.Range(1, 9).Where(_ => random.Next(2) == 0)] : null)];
                for (var n = random.Next(3, 7); n > 0; n--) {
                    var kind = random.Next(8);
                    if (kind < 3) {
                        // Without a target around it, a go-to has coordinates of its own.
                        double? typed = target is null || random.Next(3) == 0 ? random.Next(1, 360) : null;
                        var goTo = Aim(new NotedGoTo(Mount(refuses: random.Next(8) == 0), step => reader.Moves(step, typed ?? target)), typed);
                        goTo.ErrorBehavior = random.Next(2) == 0 ? InstructionErrorBehavior.ContinueOnError : goTo.ErrorBehavior;
                        goTo.Status = random.Next(6) == 0 ? SequenceEntityStatus.DISABLED : SequenceEntityStatus.CREATED;
                        parts.Add(goTo);
                    } else if (kind < 5 && depth < 4) {
                        parts.Add(Any(depth + 1));
                    } else {
                        parts.Add(new Light(block => lights.Add((reader.PlaceOf(block), Ra(ItemUtility.RecenterTarget(block))))));
                    }
                }
                return With(deep ? NestedBlocks.Block(target) : new SequentialContainer(), random.Next(1, 4), [.. parts]);
            }
            for (var plans = 25; plans > 0; plans--) {
                await RunAsync(Any(0));
            }

            Assert.That(lights.Select(l => l.Asked), Is.EqualTo(lights.Select(l => l.Belongs)));
        }
    }
}
