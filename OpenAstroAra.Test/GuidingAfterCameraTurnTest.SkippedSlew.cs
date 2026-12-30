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
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2423 — the same for the two slew steps, which stop guiding while the mount moves.</summary>
    public partial class GuidingAfterCameraTurnTest {

        /// <summary>A plan with a slew step that a person ends before its first slew does.</summary>
        private sealed class SlewNight {
            private readonly TaskCompletionSource _slews = new(TaskCreationOptions.RunContinuationsAsynchronously);
            private readonly bool _altAz;

            public Night Night { get; } = new();
            public SequentialContainer Block { get; } = new() { Name = "block" };

            public SlewNight(bool altAz) {
                _altAz = altAz;
                Night.Root.Add(Block);
                Night.Slew = async token => {
                    Night.Slew = _ => Task.FromResult(true);
                    _slews.TrySetResult();
                    await Task.Delay(Timeout.Infinite, token);
                    return true;
                };
            }

            public void Plan(params ISequenceItem[] afterTheSlew) {
                Block.Add(_altAz ? Night.SlewToAltAz() : Night.SlewToTarget());
                foreach (var item in afterTheSlew) {
                    Block.Add(item);
                }
            }

            public async Task UntilItSlews() {
                Night.Start();
                await _slews.Task.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(Night.Record, Is.EqualTo("stop"));
            }
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task After_a_Skip_of_a_slew_guiding_starts_once_before_the_next_light_frame(bool altAz) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            plan.Plan(night.Frame("DARK"), night.Frame("FLAT"), night.Frame("BIAS"), night.Marker("step"), night.Frame(), night.Frame());

            await plan.UntilItSlews();
            await night.Skip();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop DARK FLAT BIAS step start LIGHT LIGHT"));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task After_a_Skip_of_a_slew_a_Stop_Guiding_step_holds_in_the_next_pass_of_a_loop(bool altAz) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            plan.Plan(night.Frame(), night.StopGuidingStep());
            plan.Block.Add(new LoopCondition { Iterations = 2 });

            await plan.UntilItSlews();
            await night.Skip();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start LIGHT stop LIGHT"));
        }

        [TestCase(false, "stop guiding")]
        [TestCase(true, "stop guiding")]
        [TestCase(false, "park")]
        [TestCase(true, "park")]
        [TestCase(false, "home")]
        [TestCase(true, "home")]
        public async Task A_step_that_ends_guiding_right_after_a_skipped_slew_keeps_it_off(bool altAz, string ends) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            plan.Plan(ends switch { "park" => night.Park(), "home" => night.Home(), _ => night.StopGuidingStep() }, night.Frame());
            plan.Block.Add(new LoopCondition { Iterations = 2 });

            await plan.UntilItSlews();
            await night.Skip();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(ends == "stop guiding" ? "stop LIGHT LIGHT" : $"stop {ends} LIGHT {ends} LIGHT"));
        }

        [TestCase(false, false)]
        [TestCase(true, false)]
        [TestCase(false, true)] // Skip, and then Stop
        [TestCase(true, true)]
        public async Task A_Stop_in_or_after_a_skipped_slew_never_starts_guiding(bool altAz, bool skippedFirst) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            plan.Plan(new Step(night.Stop.Cancel), night.Frame());

            await plan.UntilItSlews();
            if (skippedFirst) {
                await night.Skip();
            } else {
                await night.Stop.CancelAsync();
            }
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop"));
        }

        /// <summary>The mount arrives in the same moment, so the step goes on to its own start of guiding.</summary>
        [TestCase(false, false)]
        [TestCase(true, false)]
        [TestCase(false, true)]
        [TestCase(true, true)]
        public async Task A_slew_that_ends_with_the_Skip_or_the_Stop_does_not_start_guiding_itself(bool altAz, bool stop) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            night.Slew = async _ => {
                if (stop) {
                    await night.Stop.CancelAsync();
                } else {
                    night.Root.SkipCurrentRunningItems();
                }
                return true;
            };
            plan.Plan(night.Marker("step"), night.Frame());

            night.Start();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo(stop ? "stop" : "stop step start LIGHT"));
        }

        /// <summary>The guider takes a second to say that it stopped. A Skip ends that wait, and not the stop.</summary>
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_Skip_before_the_guider_says_that_it_stopped_brings_guiding_back_too(bool altAz) {
            var stops = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            night.AtTheStop = async token => { stops.TrySetResult(); await Task.Delay(Timeout.Infinite, token); };
            plan.Plan(night.Marker("step"), night.Frame());

            night.Start();
            await stops.Task.WaitAsync(TimeSpan.FromSeconds(10));
            await night.Skip();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop step start LIGHT"));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_Skip_before_the_guider_answers_starts_no_guiding_that_was_off(bool altAz) {
            var asked = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            (night.Guiding, night.GuidingStoppedUtc) = (false, DateTimeOffset.UtcNow.AddMinutes(-1)); // from the panel
            night.AtTheStop = async token => { asked.TrySetResult(); await Task.Delay(Timeout.Infinite, token); };
            plan.Plan(night.Frame());

            night.Start();
            await asked.Task.WaitAsync(TimeSpan.FromSeconds(10));
            await night.Skip();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("LIGHT"));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task After_a_Pause_and_Resume_in_a_slew_the_step_starts_guiding_again(bool altAz) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            plan.Plan(night.Marker("step"), night.Frame());

            await plan.UntilItSlews();
            night.Gate.RequestPause(PauseKind.User);
            await Task.Delay(200);
            Assert.That(night.Record, Is.EqualTo("stop"), "nothing guides while the run is paused");
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start step LIGHT"));
        }

        /// <summary>Unsafe weather pauses the run and stops the guider, here while it settles after the slew.</summary>
        [Test]
        public async Task Guiding_that_Ara_stopped_with_a_Pause_while_it_started_comes_back_after_Resume() {
            var settles = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var plan = new SlewNight(altAz: false);
            var night = plan.Night;
            night.Slew = _ => Task.FromResult(true);
            night.AtTheStart = async token => { settles.TrySetResult(); await Task.Delay(Timeout.Infinite, token); };
            plan.Plan(night.Frame());

            night.Start();
            await settles.Task.WaitAsync(TimeSpan.FromSeconds(10));
            var stoppedForTheSlew = night.GuidingStoppedUtc!.Value;
            await Task.Delay(TimeSpan.FromSeconds(3));
            night.AtTheStart = _ => Task.CompletedTask;
            night.Gate.RequestPause(PauseKind.User);
            night.GuidingStoppedUtc = stoppedForTheSlew.AddSeconds(6); // long after the slew's own stop, and right after the Pause
            night.Gate.Resume();
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop start LIGHT"));
        }

        [TestCase(false, true)]
        [TestCase(true, true)]
        [TestCase(false, false)] // Pause and Resume
        [TestCase(true, false)]
        public async Task Guiding_that_a_person_started_and_stopped_during_a_slew_stays_off(bool altAz, bool skip) {
            var plan = new SlewNight(altAz);
            var night = plan.Night;
            plan.Plan(night.Frame());

            await plan.UntilItSlews();
            night.GuidingStoppedUtc = DateTimeOffset.UtcNow.AddMinutes(1); // from the panel
            if (skip) {
                await night.Skip();
            } else {
                night.Gate.RequestPause(PauseKind.User);
                night.Gate.Resume();
            }
            await night.UntilEnd();

            Assert.That(night.Record, Is.EqualTo("stop LIGHT"));
        }
    }
}
