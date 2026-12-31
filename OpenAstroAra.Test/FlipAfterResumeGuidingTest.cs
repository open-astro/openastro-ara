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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #2449 — Resume stops guiding before it centers again, and a flip is due right after it. The flip finds the guider
    /// stopped, and guiding still comes back as the profile's "Guiding after flip" says, not as after an ordinary go-to.
    /// </summary>
    [TestFixture]
    [Category("IO")] // loopback HTTP to the fake mount
    [Category("bench")] // loopback-only, runs in the default job too
    [Parallelizable(ParallelScope.All)] // every case owns its night, and the real guider client waits in real seconds
    public class FlipAfterResumeGuidingTest {

        private const string NoStart = "stop";
        private const string FlipsStart = "stop, select star, start";

        /// <summary>One-minute frames from 3.5 minutes past the meridian, and a pause during the first one. Resume centers 4.5
        /// minutes past it, on the same side, and the focus after that takes a minute: then the flip is due.</summary>
        private static FlipNightPlan Night(string? guidingAfterFlip) => new(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
            TargetBlock = true, FirstFlipConfirmed = true, PauseDuringFrame = 1, Frames = 4, GuiderRecal = guidingAfterFlip,
            MountOwnFlipLimit = TimeSpan.FromMinutes(5),
        };

        /// <summary>Runs the night to its pause and presses Resume. <paramref name="atTheFlip"/> runs in the flip's autofocus.</summary>
        private static async Task<FlipNightRig> ResumedAsync(FlipNightPlan plan, Func<FlipNightRig, Task>? atTheFlip = null) {
            var night = await FlipNightRig.ConnectAsync(plan);
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            Assert.That(night.Guiding, Is.True, "precondition: the paused run is guided");
            var focused = 0;
            night.During = async step => {
                if (step == "autofocus" && ++focused == 1) {
                    night.Clock.Advance(TimeSpan.FromMinutes(1));
                } else if (step == "autofocus" && focused == 2 && atTheFlip is not null) {
                    await atTheFlip(night);
                    await Task.Delay(Timeout.Infinite, night.FocusToken);
                }
            };
            await ResumeAsync(night);
            return night;
        }

        private static async Task ResumeAsync(FlipNightRig night) =>
            await night.Sequencer.ResumeAsync(night.SequenceId, new SequenceResumeRequestDto(Recenter: true, Refocus: true), null, CancellationToken.None);

        /// <summary>What the guider was sent since the frame of the pause.</summary>
        private static string Guider(FlipNightRig night) =>
            string.Join(", ", night.Timeline.SkipWhile(e => e != "frame").Where(e => e.StartsWith("guider ", StringComparison.Ordinal)).Select(e => e["guider ".Length..]));

        // With the real guider client: what the guider program receives.
        [TestCase(null, true, "stop_capture, loop, find_star, guide recalibrate=false")]
        [TestCase("full", true, "stop_capture, loop, find_star, guide recalibrate=true")]
        [TestCase("skip", false, "stop_capture")]
        public async Task A_flip_right_after_the_re_center_of_a_Resume_brings_guiding_back_as_the_profile_says(string? mode, bool guided, string toTheGuider) {
            await using var night = await ResumedAsync(Night(mode) with { RealGuider = true });

            await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(night.Mount.SideOfPier, Is.EqualTo(PierSide.pierEast), "precondition: the mount flipped. " + night.TimelineText);
            Assert.That(night.Timeline.TakeWhile(e => e != "recentre"), Does.Contain("resume recentre"), "precondition: Resume centered first");
            Assert.That(Guider(night), Is.EqualTo(toTheGuider), night.TimelineText);
            Assert.That(night.Frames.Skip(1).Select(f => f.Guiding), Is.All.EqualTo(guided), night.TimelineText);
        }

        // The mount's own limit is 6 minutes past the meridian: the flip fails and parks the mount. Two minutes later it works.
        [TestCase(null, true, FlipsStart)]
        [TestCase("skip", false, NoStart)]
        public async Task A_flip_that_failed_right_after_that_re_center_still_owes_the_guiding(string? mode, bool guided, string toTheGuider) {
            await using var night = await ResumedAsync(Night(mode) with { MountOwnFlipLimit = TimeSpan.FromMinutes(6) });
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Mount.AtPark, Is.True, "precondition: the flip failed. " + night.TimelineText);

            await night.UnparkAndTrackAsync();
            night.Clock.Advance(TimeSpan.FromMinutes(2));
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(Guider(night), Is.EqualTo(toTheGuider), night.TimelineText);
            Assert.That(night.Frames.Skip(1).Select(f => f.Guiding), Is.All.EqualTo(guided), night.TimelineText);
        }

        [Test]
        public async Task A_target_that_is_skipped_during_that_flip_leaves_the_guiding_to_the_next_targets_light() {
            await using var night = await ResumedAsync(Night(null) with { MoreTargets = [new FlipNightTarget(TimeSpan.FromHours(3))] },
                rig => rig.Sequencer.SkipTargetAsync(rig.SequenceId, null, CancellationToken.None));

            await night.WaitForStateAsync(SequenceRunState.Completed);

            Assert.That(Guider(night), Is.EqualTo("stop, start"), night.TimelineText);
            Assert.That(night.Frames.Skip(1).Select(f => f.Guiding), Is.Not.Empty.And.All.True, night.TimelineText);
        }

        [Test]
        public async Task A_Stop_during_that_flip_starts_no_guiding() {
            await using var night = await ResumedAsync(Night(null), rig => rig.Sequencer.AbortAsync(rig.SequenceId, null, CancellationToken.None));

            await night.WaitForStateAsync(SequenceRunState.Stopped);

            Assert.That(Guider(night), Is.EqualTo(NoStart), night.TimelineText);
        }
    }
}
