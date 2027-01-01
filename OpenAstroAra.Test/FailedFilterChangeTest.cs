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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility.Notification;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.FilterWheel;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2450: a plan images L and then Ha, on the real Sequencer over a fake wheel, and the change to Ha fails. No Ha frame
    /// may go through the L filter.</summary>
    [TestFixture]
    public class FailedFilterChangeTest {

        private const string LightsOfL = "L through L, L through L";
        private const string AllLights = LightsOfL + ", Ha through Ha, Ha through Ha";
        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(10);

        /// <summary>A wheel that can be lost, and is back after a number of looks at it.</summary>
        private sealed class FakeWheel : IFilterWheelRole {
            private readonly object _lock = new();
            private int _looksUntilBack;
            private bool _away;
            private bool _goesAfterNextLook;

            public string In { get; private set; } = "none";
            public int Changes { get; private set; }
            public List<string> Names { get; } = ["L", "Ha"];
            public bool MayComeBack { get; set; } = true;
            /// <summary>Runs at the start of each change; it can throw, or lose the wheel.</summary>
            public Action? AtChange { get; set; }

            public void Lose(int looksUntilBack = int.MaxValue) {
                lock (_lock) {
                    _away = true;
                    _looksUntilBack = looksUntilBack;
                }
            }

            /// <summary>One more look finds it connected.</summary>
            public void LoseAfterNextLook() {
                lock (_lock) { _goesAfterNextLook = true; }
            }

            public void ComeBack() {
                lock (_lock) { _away = false; }
            }

            public FilterWheelReading GetReading() {
                lock (_lock) {
                    if (_goesAfterNextLook) {
                        (_goesAfterNextLook, _away, _looksUntilBack) = (false, true, int.MaxValue);
                        return new FilterWheelReading(true, null);
                    }
                    if (_away && --_looksUntilBack <= 0) {
                        _away = false;
                    }
                    return _away ? new FilterWheelReading(false, null, MayComeBack) : new FilterWheelReading(true, null);
                }
            }

            public Task<FilterInfo?> ChangeFilter(FilterInfo filter, IProgress<ApplicationStatus>? progress = null, CancellationToken token = default) {
                Changes++;
                AtChange?.Invoke();
                lock (_lock) {
                    if (_away) {
                        throw new EquipmentRefusedException(EquipmentRefusalCause.NotConnected, $"The filter did not change to {filter.Name}: the filter wheel is not connected.");
                    }
                }
                if (!Names.Contains(filter.Name)) {
                    throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, $"The filter did not change to {filter.Name}: no such filter.");
                }
                In = filter.Name;
                return Task.FromResult<FilterInfo?>(null);
            }
        }

        /// <summary>Lets its block go on while <paramref name="open"/> says so.</summary>
        private sealed class While(Func<bool> open) : SequenceCondition {
            public override bool Check(ISequenceItem? previousItem, ISequenceItem? nextItem) => open();
            public override object Clone() => new While(open);
        }

        /// <summary>Notes how often the plan asks it before the step that waits.</summary>
        private sealed class Asked : SequenceTrigger {
            public int BeforeTheChangeToHa { get; private set; }
            /// <summary>Runs each time the plan asks before the change to Ha.</summary>
            public Action? AtAsk { get; set; }
            public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) {
                if (nextItem is SwitchFilter { Filter.Name: "Ha" }) {
                    BeforeTheChangeToHa++;
                    AtAsk?.Invoke();
                }
                return false;
            }
            public override Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) => Task.CompletedTask;
            public override object Clone() => new Asked();
        }

        private sealed class Night : IProgress<ApplicationStatus> {
            private readonly List<string> _frames = [];
            private readonly List<string> _said = [];
            private readonly HeadlessSequencerFactory _factory;
            private readonly Func<string> _filterIn;

            public PauseGate Gate { get; } = new();
            public SequenceRootContainer Root { get; }
            public Asked Trigger { get; } = new();
            public HeadlessProfileService Profile { get; }
            /// <summary>Runs after the last L frame: what happens to the wheel before the change to Ha.</summary>
            public Action? AfterL { get; init; }
            /// <summary>Runs at the end of each frame and each flat set.</summary>
            public Func<Task>? AfterEachFrame { get; set; }
            public bool HasWheel { get; init; } = true;
            public LostDeviceWait Wait { get; init; } = new(Soon, TimeSpan.FromMilliseconds(5));
            public string Frames { get { lock (_frames) { return string.Join(", ", _frames); } } }
            public string[] Said { get { lock (_said) { return [.. _said]; } } }

            public Night(IFilterWheelRole wheel, Func<string> filterIn, HeadlessProfileService? profile = null) {
                Profile = profile ?? new HeadlessProfileService();
                _filterIn = filterIn;
                Root = new SequenceRootContainer { PauseGate = Gate };
                Root.Add(Trigger);
                var imaging = new Mock<IImagingRole>();
                imaging.Setup(i => i.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<string>()))
                    .Returns((CaptureSequence _, CancellationToken _, IProgress<ApplicationStatus>? _, string block) => Take(block));
                var flats = new Mock<IFlatCaptureExecutor>();
                flats.Setup(f => f.CaptureFlatSetAsync(It.IsAny<FlatSetRequest>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Returns(async () => {
                        await Take("flats");
                        return true;
                    });
                var camera = new Mock<ICameraRole>();
                camera.Setup(c => c.GetReading()).Returns(new CameraReading(true));
                var connections = new Mock<IEquipmentConnections>();
                connections.Setup(c => c.IsKnown(EquipmentRole.FilterWheel)).Returns(() => HasWheel);
                _factory = HeadlessSequencerFactory.WithDefaults(filterWheel: wheel, camera: camera.Object, imaging: imaging.Object,
                    profileService: Profile, equipmentConnections: connections.Object, flatCaptureExecutor: flats.Object);
            }

            private async Task Take(string what) {
                int frames;
                lock (_frames) {
                    _frames.Add($"{what} through {_filterIn()}");
                    frames = _frames.Count;
                }
                if (frames == 2) {
                    AfterL?.Invoke();
                }
                if (AfterEachFrame is { } after) {
                    await after();
                }
            }

            public SwitchFilter SwitchTo(string filter, short slot, bool inProfile = true) {
                var step = _factory.GetItem<SwitchFilter>();
                step.Filter = new FilterInfo(filter, 0, slot);
                if (inProfile) {
                    Profile.ActiveProfile.FilterWheelSettings.FilterWheelFilters.Add(step.Filter);
                }
                step.LostWheel = Wait;
                return step;
            }

            /// <summary>One filter as the app writes it: the change, then a loop of two frames.</summary>
            public SwitchFilter Add(string filter, short slot) {
                var step = SwitchTo(filter, slot);
                var block = new SequentialContainer { Name = filter + " block" };
                block.Add(step);
                var loop = new SequentialContainer { Name = filter };
                loop.Add(new LoopCondition { Iterations = 2 });
                var light = (TakeExposure)_factory.GetItem<TakeExposure>().Clone();
                light.ExposureTime = 1;
                loop.Add(light);
                block.Add(loop);
                Root.Add(block);
                return step;
            }

            public FlatPanelFlats Flats() => (FlatPanelFlats)_factory.GetItem<FlatPanelFlats>().Clone();

            public Task Start(CancellationToken token = default) => new OpenAstroAra.Sequencer.Sequencer(Root).Start(this, token);

            void IProgress<ApplicationStatus>.Report(ApplicationStatus value) {
                lock (_said) { _said.Add(value.Status ?? string.Empty); }
            }

            public async Task PausedAsync(Task run) {
                await UntilAsync(() => Gate.IsPauseRequested || run.IsCompleted, "the plan to pause");
                Assert.That(run.IsCompleted, Is.False, $"the plan went on without a pause: {Frames}");
                Assert.That(Gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            }
        }

        private static Night NightWith(FakeWheel wheel, Action? afterL = null, bool hasWheel = true, LostDeviceWait? wait = null) {
            var night = new Night(wheel, () => wheel.In) { AfterL = afterL, HasWheel = hasWheel, Wait = wait ?? new(Soon, TimeSpan.FromMilliseconds(5)) };
            night.Add("L", 0);
            return night;
        }

        private static LostDeviceWait ShortWait() => new(TimeSpan.FromMilliseconds(60), TimeSpan.FromMilliseconds(5));

        private static async Task UntilAsync(Func<bool> condition, string what) {
            var deadline = DateTime.UtcNow + Soon;
            while (!condition()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out waiting for " + what);
                await Task.Delay(5);
            }
        }

        private static bool SaysItWaits(string status) => status == "Waiting for the filter wheel to come back, to change to the Ha filter";

        [Test]
        public async Task A_wheel_that_is_back_in_time_gets_its_filter_change_and_the_plan_does_not_pause() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.Lose(looksUntilBack: 12));
            night.Add("Ha", 1);

            await night.Start().WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(AllLights));
            Assert.That(night.Gate.Pauses, Is.Zero);
            Assert.That(night.Said.Count(SaysItWaits), Is.EqualTo(1));
            Assert.That(wheel.Changes, Is.EqualTo(2), "no change is sent to a wheel that is away");
            Assert.That(night.Said.SkipWhile(s => !SaysItWaits(s)), Has.Some.EqualTo("Switching to the Ha filter"), "the line does not say any more that it waits");
            Assert.That(night.Trigger.BeforeTheChangeToHa, Is.GreaterThan(5), "a meridian flip that becomes due in the wait has its turn");
        }

        [Test]
        public async Task A_wheel_that_stays_away_pauses_the_plan_with_no_frame_and_Resume_tries_again() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.Lose(), wait: ShortWait());
            var step = night.Add("Ha", 1);

            var run = night.Start();
            await night.PausedAsync(run);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(night.Said[^1], Is.EqualTo("The filter did not change to Ha: the connection to the filter wheel was lost — check its cable and its power. Press Resume to try again"));
            Assert.That((step.Validate(), step.Issues.Count), Is.EqualTo((false, 1)), "the plan's checks still name the wheel");

            night.Gate.Resume(); // the wheel is still away: the same wait again
            await UntilAsync(() => night.Gate.Pauses == 2, "the second pause");
            Assert.That(night.Said.Count(SaysItWaits), Is.EqualTo(2));
            wheel.ComeBack();
            night.Gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(AllLights));
        }

        [Test]
        public async Task A_connected_wheel_that_fails_the_change_pauses_the_plan_after_its_attempts_and_without_the_wait() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.AtChange = () => throw new SequenceEntityFailedException("the wheel is stuck."));
            night.Add("Ha", 1).Attempts = 3;

            var run = night.Start();
            await night.PausedAsync(run);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(wheel.Changes, Is.EqualTo(1 + 3));
            Assert.That(night.Said[^1], Is.EqualTo("The filter did not change to Ha: the wheel is stuck. Press Resume to try again"));
            Assert.That(night.Said.Any(SaysItWaits), Is.False);

            wheel.AtChange = null;
            night.Gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(AllLights));
        }

        [Test]
        public async Task A_wheel_that_the_person_disconnected_pauses_the_plan_without_the_wait() {
            var wheel = new FakeWheel { MayComeBack = false };
            var night = NightWith(wheel, afterL: () => wheel.Lose());
            night.Add("Ha", 1);

            var run = night.Start();
            await night.PausedAsync(run);
            Assert.That(night.Said[^1], Is.EqualTo("The filter did not change to Ha: the filter wheel is not connected. Press Resume to try again"));
            Assert.That(night.Said.Any(SaysItWaits), Is.False);

            wheel.ComeBack();
            night.Gate.Resume();
            await run.WaitAsync(Soon);
            Assert.That(night.Frames, Is.EqualTo(AllLights));
        }

        [Test]
        public async Task A_wheel_without_the_filter_that_the_plan_names_pauses_the_plan() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel);
            night.Add("Ha", -1); // by its name only, as the flats of a night are written
            wheel.Names.Remove("Ha");

            var run = night.Start();
            await night.PausedAsync(run);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(night.Said[^1], Is.EqualTo("The filter did not change to Ha: no such filter. Press Resume to try again"));

            wheel.Names.Add("Ha");
            night.Gate.Resume();
            await run.WaitAsync(Soon);
            Assert.That(night.Frames, Is.EqualTo(AllLights));
        }

        [Test]
        public async Task A_wheel_that_is_lost_during_the_change_is_waited_for_too() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.AtChange = () => {
                wheel.AtChange = null;
                wheel.Lose(looksUntilBack: 8);
            });
            night.Add("Ha", 1);

            await night.Start().WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(AllLights));
            Assert.That(night.Gate.Pauses, Is.Zero);
        }

        [Test]
        public async Task A_wheel_that_is_lost_at_every_change_pauses_the_plan_when_the_time_of_one_wait_is_over() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.AtChange = () => wheel.Lose(looksUntilBack: 3), wait: new(TimeSpan.FromMilliseconds(150), TimeSpan.FromMilliseconds(5)));
            night.Add("Ha", 1);
            using var stop = new CancellationTokenSource();

            var run = night.Start(stop.Token);
            await night.PausedAsync(run);

            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(night.Said.Count(SaysItWaits), Is.EqualTo(1));
            await stop.CancelAsync();
            await run.WaitAsync(Soon);
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_step_that_skips_its_block_on_an_error_does_that_and_the_plan_does_not_pause(bool lost) {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, wait: ShortWait(), afterL: () => {
                if (lost) {
                    wheel.Lose();
                } else {
                    wheel.AtChange = () => throw new SequenceEntityFailedException("the wheel is stuck.");
                }
            });
            night.Add("Ha", 1).ErrorBehavior = InstructionErrorBehavior.SkipInstructionSetOnError;

            await night.Start().WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(night.Gate.Pauses, Is.Zero);
        }

        [Test]
        public async Task A_rig_with_no_filter_wheel_fails_the_step_and_the_plan_goes_on() {
            var wheel = new FakeWheel { MayComeBack = false };
            wheel.Lose();
            var night = NightWith(wheel, hasWheel: false);
            var step = night.Add("Ha", 1);

            await night.Start().WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo("L through none, L through none, Ha through none, Ha through none"));
            Assert.That((step.Status, night.Gate.Pauses), Is.EqualTo((SequenceEntityStatus.FAILED, 0)));
        }

        [Test]
        public async Task A_wheel_changed_by_hand_waits_for_the_person_with_no_time_limit_and_a_cancelled_swap_pauses() {
            var dir = Directory.CreateTempSubdirectory("failed-filter-").FullName;
            try {
                var store = new InMemoryProfileStore();
                store.PutFilterWheelLabels(new FilterWheelLabelsDto(["L", "Ha"]));
                using var wheel = new ManualFilterWheelService(profileStore: store, profileService: new HeadlessProfileService(), profileDir: dir);
                await wheel.ConnectAsync(new ConnectRequestDto(ManualFilterWheelService.Descriptor), null, CancellationToken.None);
                await wheel.ReportInstalledAsync(0, CancellationToken.None);
                var night = new Night(wheel, () => wheel.GetInstalledFilter() ?? "none") { Wait = ShortWait() };
                night.Add("L", 0);
                night.Add("Ha", 1);
                int Asks() => night.Said.Count(s => s == "Waiting for you to install the Ha filter");

                var run = night.Start();
                await UntilAsync(() => Asks() == 1, "the question");
                await Task.Delay(200); // longer than the wait for a lost wheel
                Assert.That((night.Gate.IsPauseRequested, run.IsCompleted), Is.EqualTo((false, false)));

                await wheel.CancelPendingAsync(CancellationToken.None);
                await night.PausedAsync(run);
                night.Gate.Resume();
                await UntilAsync(() => Asks() == 2, "the question again");
                await wheel.ReportInstalledAsync(1, CancellationToken.None);
                await run.WaitAsync(Soon);

                Assert.That(night.Frames, Is.EqualTo(AllLights));
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        [Test]
        public async Task The_flats_of_a_filter_wait_for_the_change_too() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.Lose(), wait: ShortWait());
            var flats = new SequentialContainer { Name = "Flats Ha" };
            flats.Add(night.SwitchTo("Ha", 1));
            flats.Add(night.Flats());
            night.Root.Add(flats);

            var run = night.Start();
            await night.PausedAsync(run);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            wheel.ComeBack();
            night.Gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(LightsOfL + ", flats through Ha"));
        }

        [Test]
        public async Task A_filter_change_in_a_parallel_block_waits_and_pauses_as_well() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.Lose(), wait: ShortWait());
            var together = new ParallelContainer();
            together.Add(night.SwitchTo("Ha", 1));
            night.Root.Add(together);
            night.Root.Add(night.Flats());

            var run = night.Start();
            await night.PausedAsync(run);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            wheel.AtChange = () => {
                wheel.AtChange = null;
                throw new SequenceEntityFailedException("the wheel is stuck.");
            };
            wheel.ComeBack();
            night.Gate.Resume();
            await UntilAsync(() => night.Gate.Pauses == 2, "the pause for the failed change");
            night.Gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(LightsOfL + ", flats through Ha"));
        }

        [Test]
        public async Task A_pause_that_begins_while_the_triggers_are_asked_gives_the_wheel_its_full_time_again() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.Lose(), wait: new(TimeSpan.FromMilliseconds(400), TimeSpan.FromMilliseconds(5)));
            night.Add("Ha", 1);
            night.Trigger.AtAsk = () => {
                if (night.Said.Any(SaysItWaits)) {
                    night.Trigger.AtAsk = null;
                    night.Gate.RequestPause();
                }
            };
            using var stop = new CancellationTokenSource();

            var run = night.Start(stop.Token);
            await UntilAsync(() => night.Gate.IsPauseRequested, "the pause");
            await Task.Delay(500); // longer than the wait lasts
            night.Gate.Resume();
            await UntilAsync(() => night.Said.Count(SaysItWaits) == 2 || night.Gate.IsPauseRequested, "the second wait");

            Assert.That(night.Gate.IsPauseRequested, Is.False);
            await stop.CancelAsync();
            await run.WaitAsync(Soon, CancellationToken.None);
        }

        [Test]
        public async Task A_Pause_ends_the_wait_and_Resume_gives_the_wheel_its_full_time_again() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.Lose(), wait: new(TimeSpan.FromMilliseconds(400), TimeSpan.FromSeconds(30)));
            night.Add("Ha", 1);
            using var stop = new CancellationTokenSource();

            var run = night.Start(stop.Token);
            await UntilAsync(() => night.Said.Any(SaysItWaits), "the wait");
            night.Gate.RequestPause();
            await Task.Delay(500); // longer than the wait lasts
            night.Gate.Resume();
            await UntilAsync(() => night.Said.Count(SaysItWaits) == 2 || night.Gate.IsPauseRequested, "the second wait");

            Assert.That(night.Gate.IsPauseRequested, Is.False);
            await stop.CancelAsync();
            await run.WaitAsync(Soon);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL), "a Stop ends the wait at once and nothing follows it");
        }

        [Test]
        public async Task A_wheel_that_is_lost_right_after_the_last_look_pauses_the_plan_after_one_wait() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: wheel.LoseAfterNextLook, wait: ShortWait());
            night.Add("Ha", 1);

            var run = night.Start();
            await night.PausedAsync(run);

            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(night.Said.Count(SaysItWaits), Is.EqualTo(1));
            Assert.That(night.Said[^1], Does.Contain("the connection to the filter wheel was lost"));
            wheel.ComeBack();
            night.Gate.Resume();
            await run.WaitAsync(Soon);
            Assert.That(night.Frames, Is.EqualTo(AllLights));
        }

        [Test]
        public async Task A_step_with_more_attempts_that_skips_on_an_error_does_not_wait_for_ever_for_a_wheel_that_is_lost_at_every_change() {
            var wheel = new FakeWheel();
            var night = NightWith(wheel, afterL: () => wheel.AtChange = () => wheel.Lose(looksUntilBack: 3), wait: ShortWait());
            var step = night.Add("Ha", 1);
            (step.Attempts, step.ErrorBehavior) = (3, InstructionErrorBehavior.SkipInstructionSetOnError);
            using var stop = new CancellationTokenSource();

            var run = night.Start(stop.Token);
            await Task.WhenAny(run, Task.Delay(Soon, CancellationToken.None));
            var ended = run.IsCompleted;
            await stop.CancelAsync();
            await run.WaitAsync(Soon, CancellationToken.None);

            Assert.That(ended, Is.True, "the step still waits");
            Assert.That(night.Frames, Is.EqualTo(LightsOfL));
            Assert.That(night.Said.Count(SaysItWaits), Is.EqualTo(1));
        }

        [Test]
        public async Task A_wait_that_the_end_of_its_block_cut_short_has_its_full_time_in_the_next_round() {
            var wheel = new FakeWheel();
            var night = new Night(wheel, () => wheel.In) { Wait = new(TimeSpan.FromMilliseconds(400), TimeSpan.FromMilliseconds(5)) };
            var open = true;
            var block = new SequentialContainer();
            block.Add(new While(() => open));
            block.Add(night.SwitchTo("Ha", 1));
            var rounds = new SequentialContainer();
            rounds.Add(new LoopCondition { Iterations = 2 });
            rounds.Add(block);
            rounds.Add(night.Flats()); // the first round's end: the block is open again, after longer than the wait lasts
            night.Root.Add(rounds);
            night.AfterEachFrame = async () => {
                await Task.Delay(500);
                open = true;
            };
            wheel.Lose();
            using var stop = new CancellationTokenSource();

            var run = night.Start(stop.Token);
            await UntilAsync(() => night.Said.Any(SaysItWaits), "the first wait");
            open = false;
            await night.PausedAsync(run);

            Assert.That(night.Said.Count(SaysItWaits), Is.EqualTo(2));
            await stop.CancelAsync();
            await run.WaitAsync(Soon, CancellationToken.None);
        }

        [Test]
        public async Task A_wheel_that_drops_off_just_before_the_change_is_waited_for_although_no_reading_shows_it_yet() {
            short slot = 0;
            FakeFilterWheelDevice Plugged() => new() { PositionScript = () => slot, OnSetPosition = p => slot = p };
            using var first = Plugged();
            using var second = Plugged();
            var device = first;
            using var wheel = new FilterWheelService { DeviceFactory = _ => device };
            var connect = new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false));
            await wheel.ConnectAsync(connect, null, CancellationToken.None);
            await UntilAsync(() => wheel.GetInstalledFilter() == "L", "the wheel's filter");
            var night = new Night(wheel, () => wheel.GetInstalledFilter() ?? "?") {
                AfterL = () => {
                    first.OnSetPosition = _ => throw new InvalidOperationException("not connected");
                    first.ReadFails = true;
                    first.Answers = false;
                },
            };
            night.Add("L", 0);
            night.Add("R", 1);

            var run = night.Start();
            await UntilAsync(() => night.Gate.IsPauseRequested || night.Said.Any(s => s.StartsWith("Waiting for the filter wheel to come back", StringComparison.Ordinal)), "the wait");
            Assert.That(night.Gate.IsPauseRequested, Is.False, night.Said[^1]);
            device = second; // the wheel is plugged in again, and the daemon connects it
            await wheel.ConnectAsync(connect, null, CancellationToken.None);
            await run.WaitAsync(Soon);

            Assert.That(night.Frames, Is.EqualTo(LightsOfL + ", R through R, R through R"));
            Assert.That(night.Gate.Pauses, Is.Zero);
        }

        [Test]
        public async Task A_wheel_that_was_lost_and_is_connected_again_before_the_old_change_fails_is_not_taken_for_a_jam() {
            short slot = 0;
            FakeFilterWheelDevice Plugged() => new() { PositionScript = () => slot, OnSetPosition = p => slot = p };
            using var first = Plugged();
            using var second = Plugged();
            using var release = new ManualResetEventSlim();
            var next = first;
            using var wheel = new FilterWheelService { DeviceFactory = _ => next, RefreshPeriod = TimeSpan.FromMilliseconds(20) };
            var device = new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false);
            await wheel.ConnectAsync(new ConnectRequestDto(device), null, CancellationToken.None);
            await UntilAsync(() => wheel.GetInstalledFilter() == "L", "the wheel's filter");
            var night = new Night(wheel, () => wheel.GetInstalledFilter() ?? "?") {
                AfterL = () => first.OnSetPosition = _ => {
                    first.Answers = false;
                    release.Wait(Soon);
                    throw new InvalidOperationException("timed out");
                },
            };
            night.Add("L", 0);
            night.Add("R", 1);

            var run = night.Start();
            await UntilAsync(() => wheel.GetReading().MayComeBack, "the loss");
            next = second;
            Assert.That(wheel.TryRecover(device), Is.True);
            await UntilAsync(() => wheel.GetInstalledFilter() == "L", "the wheel again");
            release.Set(); // the old change ends only now
            await UntilAsync(() => night.Gate.IsPauseRequested || run.IsCompleted, "the end");

            Assert.That(night.Gate.IsPauseRequested, Is.False, night.Said[^1]);
            await run.WaitAsync(Soon);
            Assert.That(night.Frames, Is.EqualTo(LightsOfL + ", R through R, R through R"));
        }

        /// <summary>A wheel that refuses a position while it turns, and turns when it connects or for the first-connect home.
        /// <paramref name="atHome"/>: it connects at rest, and the home makes it turn. Else it was lost and comes back turning.</summary>
        [TestCase(true, true)]
        [TestCase(false, true)]
        [TestCase(true, false)]
        public async Task A_healthy_wheel_that_still_turns_is_no_jam_unless_it_turns_for_ever(bool atHome, bool rests) {
            short slot = 1;
            var turning = false;
            void Set(short to) {
                if (Volatile.Read(ref turning)) {
                    throw new InvalidOperationException("the wheel is moving");
                }
                slot = to;
                Volatile.Write(ref turning, atHome && to == 0);
            }
            FakeFilterWheelDevice Plugged() => new() { PositionScript = () => Volatile.Read(ref turning) ? (short)-1 : slot, OnSetPosition = Set };
            using var first = Plugged();
            using var second = Plugged();
            var next = first;
            using var wheel = new FilterWheelService { DeviceFactory = _ => next, RefreshPeriod = TimeSpan.FromMilliseconds(20), FilterChangeSettleMaxPolls = rests ? 600 : 5 };
            var connect = new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false));
            await wheel.ConnectAsync(connect, null, CancellationToken.None);
            if (atHome) {
                await UntilAsync(() => Volatile.Read(ref turning), "the first-connect home");
            } else {
                await UntilAsync(() => slot == 0 && wheel.GetInstalledFilter() == "L", "the first-connect home");
                first.Answers = false;
                await UntilAsync(() => wheel.GetReading().MayComeBack && !wheel.GetReading().Connected, "the loss");
            }
            var night = new Night(wheel, () => wheel.GetInstalledFilter() ?? "?");
            night.Root.Add(night.SwitchTo("R", 1));
            night.Root.Add(night.Flats());
            using var stop = new CancellationTokenSource();

            var run = night.Start(stop.Token);
            if (!atHome) {
                Volatile.Write(ref turning, true);
                next = second;
                await wheel.ConnectAsync(connect, null, CancellationToken.None);
            }
            await Task.Delay(rests ? 400 : 0);
            Assert.That(night.Gate.IsPauseRequested && rests, Is.False, night.Said.LastOrDefault());
            if (rests) {
                Volatile.Write(ref turning, false);
                await run.WaitAsync(Soon);
                Assert.That((night.Frames, night.Gate.Pauses), Is.EqualTo(("flats through R", 0)));
            } else {
                await night.PausedAsync(run);
                Assert.That((night.Frames, night.Said.Any(s => s.StartsWith("Waiting for the filter wheel", StringComparison.Ordinal))), Is.EqualTo(("", false)));
                await stop.CancelAsync();
                await run.WaitAsync(Soon, CancellationToken.None);
            }
        }

        [Test]
        public async Task A_step_that_joins_a_pause_that_is_already_open_needs_only_one_Resume() {
            var wheel = new FakeWheel();
            wheel.Lose();
            var night = new Night(wheel, () => wheel.In) { Wait = new(TimeSpan.FromMilliseconds(300), TimeSpan.FromMilliseconds(5)) };
            var together = new ParallelContainer();
            together.Add(night.SwitchTo("Ha", 1));
            night.Root.Add(together);
            night.Root.Add(night.Flats());

            var run = night.Start();
            await UntilAsync(() => night.Said.Any(SaysItWaits), "the wait");
            night.Gate.RequestPause(PauseKind.AwaitingUser); // by a step beside it
            await UntilAsync(() => night.Said.Any(s => s.Contains("was lost", StringComparison.Ordinal)), "the step to join the pause");
            await Task.Delay(50);
            var waits = night.Said.Count(SaysItWaits);
            night.Gate.Resume();
            await UntilAsync(() => night.Said.Count(SaysItWaits) > waits || night.Gate.Pauses > 1, "the wait again");
            wheel.ComeBack();
            await UntilAsync(() => run.IsCompleted || night.Gate.Pauses > 1, "the end");

            Assert.That(night.Gate.Pauses, Is.EqualTo(1));
            await run.WaitAsync(Soon);
            Assert.That(night.Frames, Is.EqualTo("flats through Ha"));
        }

        /// <summary>After a start of the daemon the profile has no filters until the wheel has told them, a moment after it reads as connected.</summary>
        [TestCase("R", (short)-1, "R")]
        [TestCase("R", (short)1, "R")]
        [TestCase("Ha", (short)-1, null)]
        public async Task A_wheel_that_has_just_connected_tells_its_filters_first_and_only_a_filter_that_it_does_not_have_pauses_the_plan(string name, short position, string? gets) {
            short slot = 0;
            using var device = new FakeFilterWheelDevice { PositionScript = () => slot, OnSetPosition = p => slot = p, NamesFail = true };
            var night = await ConnectedNightAsync(device);
            night.Night.Root.Add(night.Night.SwitchTo(name, position, inProfile: false));
            using var stop = new CancellationTokenSource();

            var run = night.Night.Start(stop.Token);
            await Task.Delay(150);
            device.NamesFail = false;
            await UntilAsync(() => night.Night.Gate.IsPauseRequested || run.IsCompleted, "the end");

            Assert.That(night.Night.Gate.IsPauseRequested, Is.EqualTo(gets is null), night.Night.Said[^1]);
            if (gets is null) {
                Assert.That(night.Night.Said[^1], Is.EqualTo("The filter did not change to Ha: the filter wheel has 2 filters, and this is not one of them. Press Resume to try again"));
            } else {
                Assert.That(night.Wheel.GetInstalledFilter(), Is.EqualTo(gets));
            }
            await stop.CancelAsync();
            await run.WaitAsync(Soon, CancellationToken.None);
            night.Wheel.Dispose();
        }

        [Test]
        public async Task A_filter_that_is_found_by_its_position_only_is_named_in_the_status_as_the_wheel_names_it() {
            short slot = 0;
            using var device = new FakeFilterWheelDevice { PositionScript = () => slot, OnSetPosition = p => slot = p };
            var night = await ConnectedNightAsync(device);
            night.Night.Root.Add(night.Night.SwitchTo("Ha", 1, inProfile: false));

            await night.Night.Start().WaitAsync(Soon);

            Assert.That(night.Wheel.GetInstalledFilter(), Is.EqualTo("R"));
            Assert.That(night.Night.Said, Has.Some.EqualTo("Switching to the R filter: it is in the position that the plan gives for Ha"));
            night.Wheel.Dispose();
        }

        private sealed class Inbox : INotifierSink {
            public System.Collections.Concurrent.ConcurrentQueue<string> Warnings { get; } = new();
            public void Notify(bool isError, string? header, string message) => Warnings.Enqueue(message);
        }

        [TestCase("R", "The plan uses R, which is in the position that the plan gives for SII.")]
        [TestCase("", "The plan uses position 2, which has no name. It is the position that the plan gives for SII.")]
        public async Task A_filter_that_is_found_by_its_position_only_gives_one_lasting_notice_in_each_run(string named, string uses) {
            using var turn = await NotifierTurn.TakeAsync(); // Notifier.Use is process-global
            var inbox = new Inbox();
            Notifier.Use(inbox);
            try {
                for (var run = 1; run <= 2; run++) {
                    short slot = 0;
                    using var device = new FakeFilterWheelDevice { Names = ["L", named], PositionScript = () => slot, OnSetPosition = p => slot = p };
                    var night = await ConnectedNightAsync(device);
                    await UntilAsync(() => night.Wheel.GetInstalledFilter() == "L", "the wheel's filters");
                    var rounds = new SequentialContainer { Name = "rounds" };
                    rounds.Add(new LoopCondition { Iterations = 2 });
                    rounds.Add(night.Night.SwitchTo("SII", 1, inProfile: false));
                    rounds.Add(night.Night.SwitchTo("L", 0, inProfile: false));
                    rounds.Add(night.Night.SwitchTo("SII", 1, inProfile: false));
                    night.Night.Root.Add(rounds);

                    await night.Night.Start().WaitAsync(Soon);

                    Assert.That(inbox.Warnings.Where(w => w.Contains("SII", StringComparison.Ordinal)), Is.EqualTo(Enumerable.Repeat(
                        $"The filter wheel has no filter with the name SII. {uses}", run)), $"run {run}");
                    Assert.That(night.Night.Said, Has.Some.EqualTo(named.Length > 0 ? "Switching to the R filter: it is in the position that the plan gives for SII"
                        : "Switching to position 2, which has no name: it is the position that the plan gives for SII"));
                    night.Wheel.Dispose();
                }
            } finally {
                Notifier.Detach(inbox);
            }
        }

        private static async Task<(Night Night, FilterWheelService Wheel)> ConnectedNightAsync(FakeFilterWheelDevice device) {
            var profile = new HeadlessProfileService();
            var wheel = new FilterWheelService(profileService: profile) { DeviceFactory = _ => device, RefreshPeriod = TimeSpan.FromMilliseconds(50) };
            await wheel.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("wheel-1", "Bench Wheel", DeviceType.FilterWheel, "127.0.0.1", "127.0.0.1", 11111, 0, false)), null, CancellationToken.None);
            await UntilAsync(() => wheel.GetReading().Connected, "the wheel");
            return (new Night(wheel, () => wheel.GetInstalledFilter() ?? "?", profile), wheel);
        }
    }
}
