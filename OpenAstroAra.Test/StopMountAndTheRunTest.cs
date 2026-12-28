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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2067 — a person presses Stop Mount while Ara brings a paused run back, on a mount that takes its time to answer the
    /// AbortSlew. The stop is their last word: no other move, no guiding, no countdown to a park, and the run waits for Resume. The
    /// sequencer, the mount service and the unattended shutdown are the real ones (<see cref="FlipNightRig"/>).</summary>
    [TestFixture]
    public class StopMountAndTheRunTest {

        private static readonly string[] JustTheAbort = { "mount abortslew" };

        private static FlipNightPlan Night(int abortTakesMs) => new(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-60)) {
            TargetBlock = true, FirstFlipConfirmed = true, UnattendedShutdown = true, Frames = 4, PauseDuringFrame = 2,
            AbortSlewTakes = TimeSpan.FromMilliseconds(abortTakesMs),
        };

        private static Task<OperationAcceptedDto> ResumeAsync(FlipNightRig night) => night.Sequencer.ResumeAsync(night.SequenceId, null, null, CancellationToken.None);

        private static Task<OperationAcceptedDto> RecenterAndRefocusAsync(FlipNightRig night, bool recenter = true, bool refocus = true) =>
            night.Sequencer.ResumeAsync(night.SequenceId, new SequenceResumeRequestDto(recenter, refocus), null, CancellationToken.None);

        private static int Recenters(FlipNightRig night) => night.Timeline.Count(e => e == "resume recentre");

        private static int Focuses(FlipNightRig night) => night.Timeline.Count(e => e == "autofocus");

        private static Task UntilAsync(Func<bool> reached, string what) =>
            Poll.UntilAsync(() => Task.FromResult(reached()), TimeSpan.FromSeconds(15), what, TimeSpan.FromMilliseconds(5));

        private static async Task NothingFollowsTheStopAsync(FlipNightRig night, SequenceRunState waits) {
            await Task.Delay(700);
            var after = night.Timeline.SkipWhile(e => e != "STOP MOUNT").Skip(1).Distinct().ToList();
            Assert.That(after, Is.SubsetOf(JustTheAbort), night.TimelineText);
            Assert.That((await night.RunStateAsync()).State, Is.EqualTo(waits));
            Assert.That(night.Mount.Slewing, Is.False);
            Assert.That(night.Mount.AtPark, Is.False);
            Assert.That(night.Shutdown!.IsCountingDown, Is.False, "its end parks the mount");
        }

        [Test]
        public async Task Stop_Mount_while_Resume_re_centers_leaves_the_mount_and_the_run_waits_for_another_Resume(
                [Values(300, 1000)] int abortTakesMs, [Values("picture", "slew")] string moment) {
            await using var night = await FlipNightRig.ConnectAsync(Night(abortTakesMs));
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var goTos = night.Mount.GoTos.Count;
            night.Mount.SlewsGoOn = true;
            Task? pressed = null;
            night.During = step => {
                if (step == "resume recentre" && moment == "picture") {
                    pressed ??= night.PressStopMountAsync();
                }
                return Task.CompletedTask;
            };

            await ResumeAsync(night);
            if (moment == "slew") {
                await UntilAsync(() => night.Mount.SlewWasSeen, "Resume's re-center to slew");
                pressed = night.PressStopMountAsync();
            }
            await night.WaitForStateAsync(SequenceRunState.Paused);
            await pressed!.WaitAsync(TimeSpan.FromSeconds(15));
            await NothingFollowsTheStopAsync(night, SequenceRunState.Paused);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(moment == "slew" ? goTos + 1 : goTos));
            Assert.That(night.Notifications.Where(n => n.Title.Contains("resumed", StringComparison.OrdinalIgnoreCase)), Is.Empty);

            (night.Mount.SlewsGoOn, night.During) = (false, null);
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(Recenters(night), Is.EqualTo(2), "it re-centers again before the next frame");
        }

        [Test]
        public async Task A_Resume_right_after_Stop_Mount_re_centers_again_while_the_first_Resume_still_ends() {
            await using var night = await FlipNightRig.ConnectAsync(Night(0));
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var frames = night.Frames.Count;
            var framesAtTheSecond = 0;
            var recenters = 0;
            night.During = async step => {
                if (step != "resume recentre") {
                    return;
                }
                if (++recenters == 1) {
                    await night.PressStopMountAsync();
                    await ResumeAsync(night);
                } else {
                    framesAtTheSecond = night.Frames.Count;
                }
            };
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(recenters, Is.EqualTo(2));
            Assert.That(framesAtTheSecond, Is.EqualTo(frames), "no frame before the mount is on the target again");
        }

        // An autofocus takes minutes and does not need the mount: only the stop can end it.
        [Test]
        public async Task Stop_Mount_while_Resume_refocuses_ends_the_refocus_and_the_next_Resume_centers_again([Values(300, 1000)] int abortTakesMs) {
            await using var night = await FlipNightRig.ConnectAsync(Night(abortTakesMs));
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var frames = night.Frames.Count;
            night.During = step => step == "autofocus" ? Task.Delay(Timeout.Infinite, night.FocusToken) : Task.CompletedTask;

            await RecenterAndRefocusAsync(night);
            await UntilAsync(() => Focuses(night) == 1, "Resume's autofocus");
            await night.PressStopMountAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            await NothingFollowsTheStopAsync(night, SequenceRunState.Paused);
            Assert.That(night.Frames, Has.Count.EqualTo(frames));
            Assert.That(night.Notifications.Where(n => n.Title.Contains("resumed", StringComparison.OrdinalIgnoreCase)), Is.Empty);

            night.During = null;
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(Recenters(night), Is.EqualTo(2), "it re-centers again before the next frame");
        }

        // An autofocus that is cut short first moves the focuser back. A Resume in those seconds counts as one that comes after them.
        [Test]
        public async Task A_Resume_right_after_Stop_Mount_centers_again_while_the_refocus_of_the_first_Resume_still_ends(
                [Values] bool recenterAgain, [Values] bool refocusAgain) {
            await using var night = await FlipNightRig.ConnectAsync(Night(0));
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var frames = night.Frames.Count;
            var framesAtTheSecond = 0;
            night.During = async step => {
                if (step == "autofocus" && Focuses(night) == 1) {
                    await night.PressStopMountAsync();
                    await RecenterAndRefocusAsync(night, recenterAgain, refocusAgain);
                } else if (step == "resume recentre" && Recenters(night) == 2) {
                    framesAtTheSecond = night.Frames.Count;
                }
            };
            await RecenterAndRefocusAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That((Recenters(night), Focuses(night)), Is.EqualTo((recenterAgain ? 2 : 1, refocusAgain ? 2 : 1)), "the newest Resume says what is done");
            if (recenterAgain) {
                Assert.That(framesAtTheSecond, Is.EqualTo(frames), "no frame before the mount is on the target again");
            }
        }

        // The run reads Running a moment before its gate opens. A stop in that moment must not be lost: the plan goes on otherwise.
        [Test]
        public async Task Stop_Mount_just_before_a_resumed_run_goes_on_keeps_it_paused([Values] bool byPerson) {
            await using var night = await FlipNightRig.ConnectAsync(Night(300) with { PauseDuringFrame = 0 });
            await night.StartAsync();
            var paused = await night.Sequencer.PauseActiveRunsAsync(CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var frames = night.Frames.Count;
            Task? pressed = null;
            night.OnEvent = e => {
                if (e == "sequence.resumed") {
                    pressed ??= night.PressStopMountAsync();
                }
            };

            if (byPerson) {
                await night.Sequencer.ResumeAsync(night.SequenceId, new SequenceResumeRequestDto(Recenter: false, Refocus: false), null, CancellationToken.None);
            } else {
                Assert.That(await night.Sequencer.ResumeRunsAsync(paused, CancellationToken.None), Is.Zero);
            }
            Assert.That(pressed, Is.Not.Null);
            await pressed!.WaitAsync(TimeSpan.FromSeconds(15));

            await NothingFollowsTheStopAsync(night, SequenceRunState.Paused);
            Assert.That(night.Frames, Has.Count.EqualTo(frames));
            Assert.That(night.Events[^1], Is.EqualTo("sequence.paused"), "the app hears that it waits");

            night.OnEvent = null;
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
        }

        [Test]
        public async Task Stop_Mount_while_the_mount_goes_back_after_a_failed_flip_starts_no_countdown_to_a_park([Values(300, 1000)] int abortTakesMs) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.NeverSwaps, TimeSpan.FromMinutes(3.5)) {
                TargetBlock = true, FirstFlipConfirmed = true, UnattendedShutdown = true, AbortSlewTakes = TimeSpan.FromMilliseconds(abortTakesMs),
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Shutdown!.IsCountingDown, Is.True, "nobody is there after the failed flip");
            night.Mount.SlewsGoOn = true;

            await ResumeAsync(night);
            await UntilAsync(() => night.Mount.SlewWasSeen, "the GoTo back to the target");
            await night.PressStopMountAsync();

            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await NothingFollowsTheStopAsync(night, SequenceRunState.PausedAwaitingUser);
        }

        // The other way round: a reaction of Ara stops the mount and nobody is there, so the countdown runs as before.
        [Test]
        public async Task A_reaction_that_stops_the_GoTo_back_after_a_failed_flip_starts_the_countdown() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.NeverSwaps, TimeSpan.FromMinutes(3.5)) {
                TargetBlock = true, FirstFlipConfirmed = true, UnattendedShutdown = true,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            night.Mount.SlewsGoOn = true;
            await ResumeAsync(night);
            await UntilAsync(() => night.Mount.SlewWasSeen, "the GoTo back to the target");
            await night.StopMountByReactionAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await UntilAsync(() => night.Shutdown!.IsCountingDown, "the countdown");
        }

        // A reaction that stops Resume's re-center and pauses nothing: the mount is not on the target, and nobody is there.
        [Test]
        public async Task A_reaction_that_stops_Resumes_re_center_holds_the_run_for_the_user() {
            await using var night = await FlipNightRig.ConnectAsync(Night(0));
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            night.Mount.SlewsGoOn = true;
            await ResumeAsync(night);
            await UntilAsync(() => night.Mount.SlewWasSeen, "Resume's re-center to slew");
            var frames = night.Frames.Count;
            await night.StopMountByReactionAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await UntilAsync(() => night.Shutdown!.IsCountingDown, "the countdown");
            Assert.That(night.Frames, Has.Count.EqualTo(frames));
        }

        // The same in Resume's autofocus. When the reaction paused the run first (the weather does), the pause stays the reaction's.
        [Test]
        public async Task A_reaction_that_stops_the_mount_ends_Resumes_refocus([Values] bool pausesTheRun) {
            await using var night = await FlipNightRig.ConnectAsync(Night(0));
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            night.During = step => step == "autofocus" ? Task.Delay(Timeout.Infinite, night.FocusToken) : Task.CompletedTask;
            await RecenterAndRefocusAsync(night);
            await UntilAsync(() => Focuses(night) == 1, "Resume's autofocus");
            var frames = night.Frames.Count;

            var paused = pausesTheRun ? await night.Sequencer.PauseActiveRunsAsync(CancellationToken.None) : [];
            await night.StopMountByReactionAsync();

            await night.WaitForStateAsync(pausesTheRun ? SequenceRunState.Paused : SequenceRunState.PausedAwaitingUser);
            if (pausesTheRun) {
                Assert.That(await night.Sequencer.DaemonPausedRunsAsync(paused, CancellationToken.None), Has.Count.EqualTo(1), "it may take the run on again");
            } else {
                await UntilAsync(() => night.Shutdown!.IsCountingDown, "the countdown");
            }
            Assert.That(night.Frames, Has.Count.EqualTo(frames));
        }

        // The person is there: a countdown that a failed flip had started ends, or its end would park the mount they work at.
        [Test]
        public async Task Stop_Mount_ends_a_countdown_that_already_ran() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.NeverSwaps, TimeSpan.FromMinutes(3.5)) {
                TargetBlock = true, FirstFlipConfirmed = true, UnattendedShutdown = true,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(night.Shutdown!.IsCountingDown, Is.True);
            await night.PressStopMountAsync();
            await UntilAsync(() => !night.Shutdown.IsCountingDown, "the countdown to end");
        }

        // A run that Ara paused itself (weather, a lost guide star) becomes the person's, however late Ara's own resume comes.
        [Test]
        public async Task Aras_own_resume_does_not_take_on_a_run_after_Stop_Mount() {
            await using var night = await FlipNightRig.ConnectAsync(Night(300) with { PauseDuringFrame = 0 });
            await night.StartAsync();
            var paused = await night.Sequencer.PauseActiveRunsAsync(CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Paused);
            Assert.That(night.Sequencer.WaitsAfterMountStop(night.SequenceId), Is.False);

            await night.PressStopMountAsync();

            Assert.That(night.Sequencer.WaitsAfterMountStop(night.SequenceId), Is.True);
            Assert.That(await night.Sequencer.DaemonPausedRunsAsync(paused, CancellationToken.None), Is.Empty);
            Assert.That(await night.Sequencer.ResumeRunsAsync(paused, CancellationToken.None), Is.Zero);
            Assert.That((await night.Sequencer.RunsNeedingTrackingAsync(CancellationToken.None)).Holdable, Is.Empty);
            Assert.That(await night.Sequencer.HoldRunsForUserAsync(paused, "tracking", "the mount stopped tracking", CancellationToken.None), Is.Zero);
            await NothingFollowsTheStopAsync(night, SequenceRunState.Paused);

            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Sequencer.WaitsAfterMountStop(night.SequenceId), Is.False);
        }
    }
}
