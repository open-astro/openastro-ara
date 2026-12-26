#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1185 — the step that points the telescope for twilight sky flats read finished whatever the mount answered, so the flats
    /// were taken at the wrong place. A run now never goes on from a go-to the mount did not make: it pauses and says why.
    /// </summary>
    [TestFixture]
    public class SlewScopeToAltAzTest {

        private sealed class Flat : SequenceItem {
            public int Taken { get; private set; }

            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Taken++;
                return Task.CompletedTask;
            }

            public override object Clone() => new Flat();
        }

        /// <summary>Marks the block as a target's, and holds once.</summary>
        private sealed class TargetMark : LoopForAltitudeBase {
            public TargetMark() : base(new HeadlessProfileService(), useCustomHorizon: false) { }
            public override void CalculateExpectedTime() { }
            public override bool Check(ISequenceItem? previousItem, ISequenceItem? nextItem) => (Parent?.Iterations ?? 0) == 0;
            public override void AfterParentChanged() { }
            public override object Clone() => new TargetMark();
        }

        private sealed class Said : IProgress<ApplicationStatus> {
            private volatile string? _last;
            public string? Last => _last;
            public void Report(ApplicationStatus value) { if (!string.IsNullOrEmpty(value.Status)) { _last = value.Status; } }
        }

        private sealed class Mount {
            public Mock<ITelescopeMediator> Mediator { get; } = new();
            public TelescopeInfo Info { get; } = new() { Connected = true };
            public Func<Task<bool>> Answer { get; set; } = () => Task.FromResult(true);
            public List<TopocentricCoordinates> Slews { get; } = [];

            public Mount() {
                Mediator.Setup(m => m.GetInfo()).Returns(() => Info);
                Mediator.Setup(m => m.SlewToTopocentricCoordinates(It.IsAny<TopocentricCoordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                    .Returns<TopocentricCoordinates, MoveAsker, CancellationToken>((to, _, _) => {
                        Slews.Add(to);
                        return Answer();
                    });
            }
        }

        private sealed record Plan(SequenceRootContainer Root, PauseGate Gate, Flat Flat, Said Said) {
            public Task Run() => Root.Run(Said, CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10));

            public async Task UntilPaused() {
                for (var i = 0; i < 250 && !Gate.IsPauseRequested; i++) {
                    await Task.Delay(20);
                }
                Assert.That(Gate.IsPauseRequested, Is.True, "the run never paused");
                Assert.That(Gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            }
        }

        private static SlewScopeToAltAz Step(Mount mount, IGuiderMediator? guider = null, HeadlessProfileService? profile = null) =>
            new(profile ?? new HeadlessProfileService(), mount.Mediator.Object, guider ?? Mock.Of<IGuiderMediator>()) {
                Coordinates = { AzDegrees = 90, AltDegrees = 75 },
            };

        private static Plan SkyFlats(SlewScopeToAltAz step, bool inTarget = false) {
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var block = new SequentialContainer { Name = "Calibration" };
            if (inTarget) block.Add(new TargetMark());
            var flat = new Flat();
            block.Add(step);
            block.Add(flat);
            root.Add(block);
            return new Plan(root, gate, flat, new Said());
        }

        [Test]
        public async Task A_slew_the_mount_did_not_make_pauses_the_run_before_any_flat_and_Resume_tries_again() {
            var mount = new Mount();
            mount.Answer = () => Task.FromResult(mount.Slews.Count > 2);
            var plan = SkyFlats(Step(mount));

            var run = plan.Run();
            await plan.UntilPaused();
            Assert.That(plan.Flat.Taken, Is.Zero, "a flat at the wrong place");
            Assert.That(mount.Slews, Has.Count.EqualTo(2), "one more try before the pause");
            Assert.That(plan.Said.Last, Does.Contain("The mount did not make the slew").And.EndsWith("Press Resume to try again"));
            plan.Gate.Resume();
            await run;

            Assert.That(mount.Slews, Has.Count.EqualTo(3));
            Assert.That(plan.Flat.Taken, Is.EqualTo(1));
        }

        [Test]
        public async Task A_parked_mount_is_not_moved_or_unparked_and_the_pause_says_it_is_parked() {
            var mount = new Mount();
            mount.Info.AtPark = true;
            var plan = SkyFlats(Step(mount));

            var run = plan.Run();
            await plan.UntilPaused();
            Assert.That(plan.Flat.Taken, Is.Zero);
            Assert.That(mount.Slews, Is.Empty);
            mount.Mediator.Verify(m => m.UnparkTelescope(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(plan.Said.Last, Does.Contain("parked"));
            mount.Info.AtPark = false; // the user unparked it
            plan.Gate.Resume();
            await run;

            Assert.That(mount.Slews, Has.Count.EqualTo(1));
            Assert.That(plan.Flat.Taken, Is.EqualTo(1));
        }

        [Test]
        public async Task A_mount_that_is_not_connected_pauses_the_run_too() {
            var mount = new Mount();
            mount.Info.Connected = false;
            var plan = SkyFlats(Step(mount));

            var run = plan.Run();
            await plan.UntilPaused();
            Assert.That(plan.Flat.Taken, Is.Zero, "a flat wherever the telescope points");
            Assert.That(plan.Said.Last, Does.Contain("not connected"));
            mount.Info.Connected = true;
            plan.Gate.Resume();
            await run;

            Assert.That(plan.Flat.Taken, Is.EqualTo(1));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_patch_of_sky_under_the_horizon_limit_pauses_the_run(bool inTarget) {
            var mount = new Mount();
            mount.Answer = () => mount.Slews.Count > 1 ? Task.FromResult(true) : throw new TargetBelowHorizonException("The target is at 10.0°, below the 20.0° horizon limit.");
            var plan = SkyFlats(Step(mount), inTarget);

            var run = plan.Run();
            await plan.UntilPaused();
            Assert.That(plan.Flat.Taken, Is.Zero);
            Assert.That(plan.Said.Last, Does.Contain("below the 20.0° horizon limit"));
            plan.Gate.Resume();
            await run;

            Assert.That(plan.Flat.Taken, Is.EqualTo(1));
        }

        [Test]
        public async Task A_step_that_says_skip_the_set_under_the_horizon_limit_skips_it() {
            var mount = new Mount { Answer = () => throw new TargetBelowHorizonException() };
            var step = Step(mount);
            step.ErrorBehavior = InstructionErrorBehavior.SkipInstructionSetOnError;
            var plan = SkyFlats(step);

            await plan.Run();

            Assert.That(plan.Gate.IsPauseRequested, Is.False);
            Assert.That(plan.Flat.Taken, Is.Zero);
        }

        [Test]
        public async Task With_no_run_to_pause_a_failed_slew_still_takes_no_flat() {
            var mount = new Mount { Answer = () => Task.FromResult(false) };
            var plan = SkyFlats(Step(mount));
            plan.Root.PauseGate = null;

            await plan.Run();

            Assert.That(plan.Flat.Taken, Is.Zero);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task Guiding_comes_back_only_when_this_step_stopped_it(bool wasGuiding) {
            var guider = new Mock<IGuiderMediator> { CallBase = true }; // the pier-side start is a default method over StartGuiding
            guider.Setup(g => g.StopGuiding(It.IsAny<CancellationToken>())).ReturnsAsync(wasGuiding);
            guider.Setup(g => g.StartGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var plan = SkyFlats(Step(new Mount(), guider.Object));

            await plan.Run();

            guider.Verify(g => g.StartGuiding(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()), Times.Exactly(wasGuiding ? 1 : 0));
            Assert.That(plan.Flat.Taken, Is.EqualTo(1));
        }

        [Test]
        public void A_go_to_is_for_sky_flats_when_they_come_next_and_no_other_go_to_does() {
            static SequentialContainer Block(params ISequenceItem[] steps) {
                var block = new SequentialContainer();
                foreach (var step in steps) block.Add(step);
                return block;
            }
            static ISequenceItem Off(ISequenceItem step) {
                step.Status = SequenceEntityStatus.DISABLED;
                return step;
            }
            static SlewScopeToAltAz First(params ISequenceItem[] then) {
                var goTo = Step(new Mount());
                _ = Block([goTo, .. then]);
                return goTo;
            }
            static SequentialContainer Twice(SequentialContainer block) {
                block.Add(new LoopCondition { Iterations = 2 });
                return block;
            }
            var inABlock = Step(new Mount());
            _ = Block(new SkyFlats(), Block(inABlock), Block(new SkyFlats()));
            var last = Step(new Mount());
            _ = Twice(Block(new SkyFlats(), last));
            var lastInAnInnerBlock = Step(new Mount());
            _ = Twice(Block(new SkyFlats(), Block(lastInAnInnerBlock)));
            var beforeThem = Step(new Mount());
            _ = Block(Twice(Block(beforeThem, new Flat())), new SkyFlats());
            var once = Step(new Mount());
            _ = Block(new SkyFlats(), once);

            Assert.Multiple(() => {
                Assert.That(ItemUtility.IsForSkyFlats(First(new SkyFlats())), Is.True);
                Assert.That(ItemUtility.IsForSkyFlats(First(new Flat(), Block(new Flat(), new SkyFlats()))), Is.True, "in the block of a filter");
                Assert.That(ItemUtility.IsForSkyFlats(inABlock), Is.True, "in the block after its own");
                Assert.That(ItemUtility.IsForSkyFlats(First(Off(Step(new Mount())), new SkyFlats())), Is.True, "a disabled go-to never runs");
                Assert.That(ItemUtility.IsForSkyFlats(First(new FlatPanelFlats())), Is.False);
                Assert.That(ItemUtility.IsForSkyFlats(First(Step(new Mount()), new SkyFlats())), Is.False, "the next go-to is the one for the sky");
                Assert.That(ItemUtility.IsForSkyFlats(First(Off(new SkyFlats()))), Is.False);
                Assert.That(ItemUtility.IsForSkyFlats(last), Is.True, "the flats of the next round");
                Assert.That(ItemUtility.IsForSkyFlats(lastInAnInnerBlock), Is.True, "the flats of the next round of the outer block");
                Assert.That(ItemUtility.IsForSkyFlats(beforeThem), Is.True, "the flats after the last round");
                Assert.That(ItemUtility.IsForSkyFlats(once), Is.False, "the flats are over");
            });
        }

        [Test]
        public async Task With_no_site_set_the_go_to_for_sky_flats_pauses_for_that_and_not_for_the_sun() {
            var mount = new Mount { Answer = () => throw new SequenceEntityFailedException("The site has no location.") };
            var plan = SkyFlats(Step(mount));
            ((SequentialContainer)plan.Flat.Parent!).Add(new SkyFlats());

            _ = plan.Run();
            await plan.UntilPaused();

            Assert.That(plan.Said.Last, Does.Contain("The site has no location"));
        }

        [Test]
        public async Task The_site_is_the_profiles_at_the_time_of_the_slew() {
            var profile = new HeadlessProfileService();
            var mount = new Mount();
            var plan = SkyFlats(Step(mount, profile: profile));
            // The headless service raises no LocationChanged, as after a missed event.
            profile.ActiveProfile.AstrometrySettings.Latitude = 40;
            profile.ActiveProfile.AstrometrySettings.Longitude = -3;

            await plan.Run();

            Assert.Multiple(() => {
                Assert.That(mount.Slews[0].Latitude.Degree, Is.EqualTo(40).Within(1e-9));
                Assert.That(mount.Slews[0].Longitude.Degree, Is.EqualTo(-3).Within(1e-9));
                Assert.That(mount.Slews[0].Azimuth.Degree, Is.EqualTo(90).Within(1e-9));
                Assert.That(mount.Slews[0].Altitude.Degree, Is.EqualTo(75).Within(1e-9));
            });
        }
    }
}
