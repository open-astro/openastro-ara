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
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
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
        private static readonly string[] AbortThenGuiderStop = { "mount abortslew", "guider stop" };
        private static readonly string[] DitherThenTheFlip = { "guider dither", "guider stop" };
        private static readonly bool[] FlippedAfterTwo = { false, false, true, true };
        private static readonly string[] ParkedAfterTheFlip = { MeridianFlipExecutor.StoppedByAraAfterFlipTitle };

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
                [Values] bool recenterAgain, [Values] bool refocusAgain, [Values] bool skipsTheTarget) {
            await using var night = await FlipNightRig.ConnectAsync(Night(0) with { MoreTargets = [new(TimeSpan.FromHours(1))] });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            var frames = night.Frames.Count;
            var framesAtTheSecond = 0;
            night.During = async step => {
                if (step == "autofocus" && Focuses(night) == 1) {
                    await night.PressStopMountAsync();
                    if (skipsTheTarget) {
                        await night.Sequencer.SkipTargetAsync(night.SequenceId, null, CancellationToken.None);
                    }
                    await RecenterAndRefocusAsync(night, recenterAgain, refocusAgain);
                } else if (step == "resume recentre" && Recenters(night) == 2) {
                    framesAtTheSecond = night.Frames.Count;
                }
            };
            await RecenterAndRefocusAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            if (skipsTheTarget) {
                Assert.That((Recenters(night), Focuses(night)), Is.EqualTo((1, 1)), "not back to the target the person skipped: " + night.TimelineText);
                return;
            }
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

        // Ara holds the run for the user (the mount stopped tracking), and the person presses Stop Mount before that hold lands.
        [Test]
        public async Task A_hold_that_lands_after_Stop_Mount_starts_no_countdown([Values("guider dither", "autofocus")] string during, [Values] bool stops) {
            await using var night = await FlipNightRig.ConnectAsync(Night(0) with { DitherEvery = 1, PauseDuringFrame = during == "autofocus" ? 2 : 0 });
            var held = false;
            night.During = async step => {
                if (step == during && !held) {
                    held = true;
                    await night.Sequencer.HoldRunsForUserAsync([night.SequenceId], "tracking_lost", "the mount stopped tracking", CancellationToken.None);
                    if (stops) {
                        await night.PressStopMountAsync();
                    }
                }
            };
            await night.StartAsync();
            if (during == "autofocus") {
                await night.WaitForStateAsync(SequenceRunState.Paused);
                await RecenterAndRefocusAsync(night, recenter: false);
            }

            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await Task.Delay(300);
            Assert.That(night.Shutdown!.IsCountingDown, Is.EqualTo(!stops), "its end parks the mount");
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

        // Guiding wants a person's Resume too: the panel's start of it is no sign that nobody is there.
        [Test]
        public async Task Guiding_started_on_the_panel_after_Stop_Mount_starts_no_countdown([Values] bool guiding) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.NeverSwaps, TimeSpan.FromMinutes(3.5)) {
                TargetBlock = true, FirstFlipConfirmed = true, UnattendedShutdown = true,
            });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await night.PressStopMountAsync();
            await UntilAsync(() => !night.Shutdown!.IsCountingDown, "the countdown to end");

            await night.Sequencer.PanelGuidingStartEndedAsync(guiding, CancellationToken.None);

            Assert.That(night.Shutdown!.IsCountingDown, Is.False, "its end parks the mount");
        }

        [Test]
        public async Task Bad_weather_does_not_count_a_run_that_waits_after_Stop_Mount_as_one_it_paused() {
            await using var night = await FlipNightRig.ConnectAsync(Night(0) with { PauseDuringFrame = 0 });
            await night.StartAsync();
            await night.Sequencer.PauseActiveRunsAsync(adoptable: true, CancellationToken.None); // the guide star is lost
            await night.WaitForStateAsync(SequenceRunState.Paused);
            Assert.That(await night.Sequencer.PauseActiveRunsAsync(CancellationToken.None), Has.Count.EqualTo(1), "the weather takes such a pause over");
            await night.Sequencer.PauseActiveRunsAsync(adoptable: true, CancellationToken.None);

            await night.PressStopMountAsync();

            Assert.That(await night.Sequencer.PauseActiveRunsAsync(CancellationToken.None), Is.Empty);
        }

        // The stop cuts a step between two frames right where a meridian flip is due. The flip runs through a person's Pause, and
        // it is asked for next: after their Stop Mount it has to wait as well.
        [Test]
        public async Task Stop_Mount_in_a_dither_holds_the_flip_that_is_due_next_until_Resume() {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                FirstFlipConfirmed = true, UnattendedShutdown = true, DitherEvery = 1, Frames = 4,
            });
            var dithers = 0;
            night.During = step => step == "guider dither" && ++dithers == 2 ? night.PressStopMountAsync() : Task.CompletedTask;

            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            await NothingFollowsTheStopAsync(night, SequenceRunState.Paused);
            Assert.That(night.Mount.GoTos, Is.Empty);

            var before = night.Timeline.Count;
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Timeline.Skip(before).Take(2), Is.EqualTo(DitherThenTheFlip), "neither is lost: " + night.TimelineText);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), night.TimelineText);
            Assert.That(night.Frames.Select(f => f.Side == PierSide.pierEast), Is.EqualTo(FlippedAfterTwo));
        }

        private static FlipNightPlan FlipNight() => new(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
            TargetBlock = true, MountOwnFlipLimit = TimeSpan.FromMinutes(5), FirstFlipConfirmed = true, UnattendedShutdown = true,
        };

        // Guiding is owed from the flip that the first Stop Mount ended. The next one comes while Ara starts it again after Resume.
        private static async Task ResumeAndStopWhileGuidingComesBackAsync(FlipNightRig night, Func<Task> stop, bool startFails = false,
                SequenceRunState then = SequenceRunState.PausedAwaitingUser) {
            night.During = step => step == "autofocus" ? night.PressStopMountAsync() : Task.CompletedTask;
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            night.During = async step => {
                if (step == "guider start") {
                    await stop();
                    stopped.TrySetResult();
                }
            };
            night.GuiderStartFails = startFails;
            await ResumeAsync(night);
            await stopped.Task.WaitAsync(TimeSpan.FromSeconds(15));
            await night.WaitForStateAsync(then);
        }

        // One Resume is enough, also when it comes before the guider has answered.
        [Test]
        public async Task Stop_Mount_while_guiding_comes_back_after_Resume_ends_that_start_and_starts_no_countdown(
                [Values] bool startFails, [Values] bool resumesAtOnce) {
            await using var night = await FlipNightRig.ConnectAsync(FlipNight());
            if (resumesAtOnce) {
                await ResumeAndStopWhileGuidingComesBackAsync(night, async () => {
                    await night.PressStopMountAsync();
                    (night.During, night.GuiderStartFails) = (null, false);
                    await ResumeAsync(night);
                }, startFails, SequenceRunState.Completed);
            } else {
                await ResumeAndStopWhileGuidingComesBackAsync(night, () => night.PressStopMountAsync(), startFails);
                await Task.Delay(300); // nothing follows

                Assert.That(night.Timeline.Reverse().TakeWhile(e => e != "STOP MOUNT"), Is.EquivalentTo(AbortThenGuiderStop), night.TimelineText);
                Assert.That(night.Guiding, Is.False);
                Assert.That(night.Shutdown!.IsCountingDown, Is.False, "its end parks the mount");

                (night.During, night.GuiderStartFails) = (null, false);
                await ResumeAsync(night);
                await night.WaitForStateAsync(SequenceRunState.Completed);
            }
            Assert.That(night.Notifications.Select(n => n.Title), Has.None.EqualTo(MeridianFlipExecutor.GuidingNotRestartedTitle));
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True, "guiding stays owed");
        }

        [Test]
        public async Task A_reaction_that_stops_the_mount_while_guiding_comes_back_keeps_the_alert_and_the_countdown() {
            await using var night = await FlipNightRig.ConnectAsync(FlipNight());
            await ResumeAndStopWhileGuidingComesBackAsync(night, night.StopMountByReactionAsync);

            await UntilAsync(() => night.Shutdown!.IsCountingDown, "the countdown");
            Assert.That(night.Notifications.Select(n => n.Title), Has.One.EqualTo(MeridianFlipExecutor.GuidingNotRestartedTitle));
        }

        // Ara parks or stops the mount during the plan's own GoTo and leaves the plan running (a safety policy that only parks).
        [Test]
        public async Task A_reaction_that_ends_a_plans_GoTo_holds_the_run_for_the_user_with_the_countdown([Values] bool parks) {
            await using var night = await FlipNightRig.ConnectAsync(Night(0) with { PauseDuringFrame = 0 });
            night.Mount.SlewsGoOn = true;
            await night.StartAsync();
            await UntilAsync(() => night.Mount.SlewWasSeen, "the plan's GoTo to be under way");

            await (parks ? night.ParkForSafetyAsync() : night.StopMountByReactionAsync());

            var waits = await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            Assert.That(waits.CurrentInstructionDescription, Does.Contain("Ara parked or stopped the mount"));
            await UntilAsync(() => night.Shutdown!.IsCountingDown, "the countdown");
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "no second try: " + night.TimelineText);
            Assert.That(night.Frames, Is.Empty);
        }

        // The flip and its re-center are done when the weather comes: nothing failed, and the weather's own pause ends by itself.
        // It can come again while the guiding that the flip owes comes back, and it stops the guider before it parks.
        [Test]
        public async Task Bad_weather_in_the_autofocus_after_a_flip_keeps_its_own_pause_and_the_run_goes_on_by_itself(
                [Values] bool guided, [Values("once", "again", "again, guider first")] string weather) {
            await using var night = await FlipNightRig.ConnectAsync(new FlipNightPlan(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(3.5)) {
                FirstFlipConfirmed = true, UnattendedShutdown = true, Guiding = guided,
            });
            IReadOnlyList<Guid> paused = [];
            async Task WeatherAsync(bool parks) {
                paused = await night.Sequencer.PauseActiveRunsAsync(CancellationToken.None);
                if (parks) {
                    await night.ParkForSafetyAsync();
                }
            }
            async Task ItsPauseStaysAsync() {
                var waits = await night.WaitForAsync(s => s.State is SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser, "the run to pause");
                await Task.Delay(300); // nothing follows
                Assert.That(waits.State, Is.EqualTo(SequenceRunState.Paused));
                Assert.That(night.Shutdown!.IsCountingDown, Is.False);
                Assert.That(night.Notifications, Is.Empty);
            }
            async Task SafeAgainAsync() {
                await night.UnparkAndTrackAsync();
                Assert.That(await night.Sequencer.ResumeRunsAsync(paused, CancellationToken.None), Is.EqualTo(1));
            }
            night.During = step => step == "autofocus" ? WeatherAsync(parks: true) : Task.CompletedTask;

            await night.StartAsync();
            await ItsPauseStaysAsync();
            Assert.That(night.Timeline[^1], Is.EqualTo("mount park"), night.TimelineText);

            night.During = null;
            if (guided && weather != "once") {
                var guiderFirst = weather != "again";
                night.GuiderStartFails = guiderFirst;
                night.During = step => step == "guider start" ? WeatherAsync(parks: !guiderFirst) : Task.CompletedTask;
                await SafeAgainAsync();
                await UntilAsync(() => night.Timeline.Contains("guider start"), "guiding to come back");
                await ItsPauseStaysAsync();
                (night.GuiderStartFails, night.During) = (false, null);
                if (guiderFirst) {
                    await night.ParkForSafetyAsync();
                }
            }
            await SafeAgainAsync();
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Mount.GoTos, Has.Count.EqualTo(1), "one flip: " + night.TimelineText);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.EqualTo(guided));
        }

        // The same with a reaction that pauses nothing: the run waits for the user, and also at the next Resume while the mount is parked.
        [Test]
        public async Task A_park_by_Ara_in_the_autofocus_after_a_flip_holds_the_run_until_the_mount_is_unparked([Values] bool guided) {
            await using var night = await FlipNightRig.ConnectAsync(FlipNight() with { Guiding = guided });
            night.During = step => step == "autofocus" ? night.ParkForSafetyAsync() : Task.CompletedTask;
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.PausedAwaitingUser);
            await UntilAsync(() => night.Shutdown!.IsCountingDown, "the countdown");
            var frames = night.Frames.Count;
            Assert.That(night.Notifications.Select(n => n.Title), Is.EqualTo(ParkedAfterTheFlip));

            night.During = null;
            await ResumeAsync(night);
            await Task.Delay(300);
            Assert.That((await night.RunStateAsync()).State, Is.EqualTo(SequenceRunState.PausedAwaitingUser));
            Assert.That(night.Frames, Has.Count.EqualTo(frames));

            await night.UnparkAndTrackAsync();
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.EqualTo(guided));
        }

        private static FlipNightPlan CalibratingNight() => new(FakeGemBehaviour.Physical, TimeSpan.FromMinutes(-60)) {
            RealGuider = true, Guiding = false, StartsGuiding = true, FirstFlipConfirmed = true, UnattendedShutdown = true, Frames = 2,
        };

        // A calibration moves the mount with its pulses.
        // In a parallel block nothing cancels the step: the guider's start answers a second later, also when Resume came already.
        [Test]
        public async Task Stop_Mount_while_the_plan_starts_guiding_ends_the_calibration_and_Resume_calibrates_again(
                [Values] bool inParallel, [Values] bool resumesAtOnce) {
            await using var night = await FlipNightRig.ConnectAsync(CalibratingNight() with { StartsGuidingInParallel = inParallel });
            night.Guider!.HoldCalibration = true;
            await night.StartAsync();
            await UntilAsync(() => night.Guider.State == FakeNightGuider.Calibrating, "the calibration");

            await night.PressStopMountAsync();

            if (!resumesAtOnce) {
                await UntilAsync(() => night.Guider.State == FakeNightGuider.Stopped, "the guider to stop");
                var waits = await night.WaitForStateAsync(SequenceRunState.Paused);
                await Task.Delay(300);
                Assert.That(night.Shutdown!.IsCountingDown, Is.False, "its end parks the mount");
                Assert.That(waits.CurrentInstructionDescription, Does.Not.Contain("check the guider"), "it refused nothing");
            }
            night.Guider.HoldCalibration = false;
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Shutdown!.IsCountingDown, Is.False);
            Assert.That(night.Frames.Select(f => f.Guiding), Is.All.True);
        }

        [Test]
        public async Task A_plain_Pause_while_the_plan_starts_guiding_lets_the_calibration_finish() {
            await using var night = await FlipNightRig.ConnectAsync(CalibratingNight());
            night.Guider!.HoldCalibration = true;
            await night.StartAsync();
            await UntilAsync(() => night.Guider.State == FakeNightGuider.Calibrating, "the calibration");

            await night.Sequencer.PauseAsync(night.SequenceId, null, CancellationToken.None);
            await night.WaitForStateAsync(SequenceRunState.Paused);
            await Task.Delay(700);
            Assert.That(night.Guider.State, Is.EqualTo(FakeNightGuider.Calibrating));

            night.FinishTheGuidersCalibration();
            await ResumeAsync(night);
            await night.WaitForStateAsync(SequenceRunState.Completed);
            Assert.That(night.Guider.Commands, Has.None.EqualTo("stop_capture"));
        }

        [Test]
        public async Task Stop_Mount_leaves_guiding_that_runs() {
            await using var night = await FlipNightRig.ConnectAsync(CalibratingNight() with { Guiding = true, StartsGuiding = false, PauseDuringFrame = 1 });
            await night.StartAsync();
            await night.WaitForStateAsync(SequenceRunState.Paused);
            await night.PressStopMountAsync();
            await Task.Delay(700);
            Assert.That(night.Guider!.IsGuiding, Is.True);
            Assert.That(night.Guider.Commands, Is.Empty);
        }
    }
}
