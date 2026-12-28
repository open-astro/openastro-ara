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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// An item that has to wait before it starts (<see cref="IStartsWhenReady"/>, a light for a cold sensor) waits
    /// in short pieces. After each one the triggers and the block's conditions are asked again, so a flip that
    /// became due runs before the light. The flip itself, with the real camera, is in <see cref="CoolerRecoveryTest"/>.
    /// </summary>
    [TestFixture]
    public class SequentialStrategyReadyTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(5);

        private static readonly string[] AskedBeforeEachLook = { "asked", "frame", "asked, counts frame", "wait", "asked", "wait", "asked", "frame" };
        private static readonly string[] FailsOnce = { "fails", "wait", "wait", "wait", "frame" };
        private static readonly string[] AgainAfterThePause = { "fails", "wait", "fails", "frame" };
        private static readonly string[] AgainBeforeTheSecondTry = { "fails", "frame", "fails", "frame" };
        private static readonly string[] FlipEachTime = { "flip", "wait", "flip", "wait", "flip", "frame" };
        private static readonly string[] OneFrameThenTheWait = { "frame", "wait" };
        private static readonly string[] BackToTheWait = { "asked", "frame", "asked", "wait", "asked", "frame" };

        private static readonly string[] TriggersBeforeEachTry = { "asked", "frame", "asked", "frame" };

        private readonly List<string> record = new();

        [SetUp]
        public void SetUp() => record.Clear();

        /// <summary>Has to wait <c>waits</c> times before its first run.</summary>
        private sealed class Frame(List<string> record, int waits) : SequenceItem, IStartsWhenReady {
            private int _left = waits;
            public int Runs;
            public int WaitsAfterTheFirstRun;
            public Func<CancellationToken, Task>? InTheWait;
            /// <summary>Runs at the start of the first run.</summary>
            public Action? AtTheStart;

            public async Task<bool> WaitUntilReady(IProgress<ApplicationStatus> progress, CancellationToken token) {
                if (_left == 0) {
                    return true;
                }
                _left--;
                record.Add("wait");
                if (InTheWait is { } wait) {
                    await wait(token).ConfigureAwait(false); // as the camera service does
                }
                return false;
            }

            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                Runs++;
                record.Add("frame");
                _left = WaitsAfterTheFirstRun;
                if (Runs == 1) {
                    AtTheStart?.Invoke();
                }
                return Task.CompletedTask;
            }

            public override object Clone() => new Frame(record, _left);
        }

        /// <summary>Notes every ask, and whether it names a finished frame.</summary>
        private sealed class Asked(List<string> record) : SequenceTrigger {
            public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) {
                record.Add(previousItem is null ? "asked" : "asked, counts frame");
                return false;
            }
            public override Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) => Task.CompletedTask;
            public override object Clone() => new Asked(record);
        }

        /// <summary>Always due and always fails: an autofocus after time under clouds.</summary>
        private sealed class Failing(List<string> record) : SequenceTrigger {
            public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) => true;
            public override Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
                record.Add("fails");
                throw new SequenceEntityFailedException("no stars");
            }
            public override object Clone() => new Failing(record);
        }

        private sealed class AboveHorizon(Func<bool> up) : SequenceCondition {
            public override bool Check(ISequenceItem? previousItem, ISequenceItem? nextItem) => up();
            public override object Clone() => new AboveHorizon(up);
        }

        private static (SequenceRootContainer Root, SequentialContainer Block, PauseGate Gate) Plan(params ISequenceItem[] items) {
            var gate = new PauseGate();
            var root = new SequenceRootContainer { PauseGate = gate };
            var block = new SequentialContainer();
            block.AttachNewParent(root);
            foreach (var item in items) {
                block.Add(item);
            }
            return (root, block, gate);
        }

        [Test]
        public async Task The_triggers_are_asked_before_each_look_and_count_the_finished_frame_once() {
            var (_, block, _) = Plan(new Frame(record, waits: 0), new Frame(record, waits: 2));
            block.Add(new Asked(record));

            await block.Execute(NoProgress, CancellationToken.None).WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(AskedBeforeEachLook));
        }

        [Test]
        public async Task A_trigger_that_fails_runs_once_while_the_next_item_waits() {
            var (_, block, _) = Plan(new Frame(record, waits: 3));
            block.Add(new Failing(record));

            await block.Execute(NoProgress, CancellationToken.None).WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(FailsOnce));
        }

        [Test]
        public async Task A_flip_trigger_that_ran_is_asked_again_while_the_next_item_waits() {
            // A flip can have to be tried again: it is the one trigger that is never passed over.
            var flip = new Mock<OpenAstroAra.Sequencer.Interfaces.IMeridianFlipTrigger>();
            flip.SetupGet(t => t.Status).Returns(SequenceEntityStatus.FINISHED);
            flip.Setup(t => t.ShouldTrigger(It.IsAny<ISequenceItem?>(), It.IsAny<ISequenceItem?>())).Returns(true);
            flip.Setup(t => t.Run(It.IsAny<ISequenceContainer>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => record.Add("flip")).Returns(Task.CompletedTask);
            var (_, block, _) = Plan(new Frame(record, waits: 2));
            block.Triggers.Add(flip.Object);

            await block.Execute(NoProgress, CancellationToken.None).WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(FlipEachTime));
        }

        [Test]
        public async Task A_target_that_sets_during_the_wait_ends_the_block_without_the_frame_and_no_loop_counts_it() {
            var up = true;
            var frame = new Frame(record, waits: 0) { WaitsAfterTheFirstRun = 5, InTheWait = _ => { up = false; return Task.CompletedTask; } };
            var (_, target, _) = Plan();
            var loop = new SequentialContainer();
            var frames = new LoopCondition { Iterations = 10 };
            loop.Add(frames);
            loop.Add(frame);
            target.Add(loop);
            target.Add(new AboveHorizon(() => up));

            await target.Execute(NoProgress, CancellationToken.None).WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(OneFrameThenTheWait));
            Assert.That(frames.CompletedIterations, Is.EqualTo(1), "one frame was taken");
        }

        /// <summary>A wait that ends only with its token, and tells when it began.</summary>
        private static (Func<CancellationToken, Task> Wait, Task Began) Endless() {
            var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            return (token => { began.TrySetResult(); return Task.Delay(Timeout.Infinite, token); }, began.Task);
        }

        [Test]
        public async Task A_pause_ends_the_wait_at_once_and_Resume_asks_the_item_again() {
            var (wait, began) = Endless();
            var frame = new Frame(record, waits: 1) { InTheWait = wait };
            var (_, block, gate) = Plan(frame);
            var paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            gate.PauseEntered += (_, _) => paused.TrySetResult();

            var run = block.Execute(NoProgress, CancellationToken.None);
            await began.WaitAsync(Soon);
            gate.RequestPause();
            await paused.Task.WaitAsync(Soon);
            Assert.That((frame.Runs, frame.Status), Is.EqualTo((0, SequenceEntityStatus.CREATED)));

            gate.Resume();
            await run.WaitAsync(Soon);
            Assert.That((frame.Runs, frame.Status), Is.EqualTo((1, SequenceEntityStatus.FINISHED)));
        }

        [Test]
        public async Task A_trigger_that_ran_is_asked_again_after_a_pause_in_the_wait() {
            var (wait, began) = Endless();
            var (_, block, gate) = Plan(new Frame(record, waits: 1) { InTheWait = wait });
            block.Add(new Failing(record));
            var paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            gate.PauseEntered += (_, _) => paused.TrySetResult();

            var run = block.Execute(NoProgress, CancellationToken.None);
            await began.WaitAsync(Soon);
            gate.RequestPause();
            await paused.Task.WaitAsync(Soon);
            gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(AgainAfterThePause));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_trigger_that_ran_is_asked_again_after_a_pause_in_the_light(bool cameraLost) {
            var camera = new Mock<ICameraRole>();
            camera.Setup(c => c.GetReading()).Returns(new OpenAstroAra.Sequencer.Connections.CameraReading(true));
            var (_, block, gate) = Plan();
            var imaging = new Mock<IImagingMediator>();
            var calls = 0;
            imaging.Setup(m => m.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<string>()))
                .Returns(async (CaptureSequence _, CancellationToken token, IProgress<ApplicationStatus>? _, string _) => {
                    record.Add("frame");
                    if (++calls == 1) {
                        if (cameraLost) {
                            throw new CameraUnavailableException("The camera stopped responding.");
                        }
                        gate.RequestPause(FrameInterrupt.All); // the user's Pause
                        token.ThrowIfCancellationRequested();
                    }
                    return new Mock<IExposureData>().Object;
                });
            block.Add(new TakeExposure(camera.Object, imaging.Object) { ExposureTime = 300 });
            block.Add(new Failing(record));
            var paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            gate.PauseEntered += (_, _) => paused.TrySetResult();

            var run = block.Execute(NoProgress, CancellationToken.None);
            await paused.Task.WaitAsync(Soon);
            gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(AgainBeforeTheSecondTry));
        }

        [Test]
        public async Task A_waiting_item_is_the_running_one_and_Skip_goes_past_it_at_once() {
            var (wait, began) = Endless();
            var skipped = new Frame(record, waits: 1) { InTheWait = wait };
            var after = new Frame(record, waits: 0);
            var (root, block, _) = Plan(skipped, after);

            var run = block.Execute(NoProgress, CancellationToken.None);
            await began.WaitAsync(Soon);
            Assert.That(skipped.Status, Is.EqualTo(SequenceEntityStatus.RUNNING));
            Assert.That(skipped.RunningSinceUtc, Is.Null, "the run's time left does not count down while it waits");
            root.SkipCurrentRunningItems();
            await run.WaitAsync(Soon);

            Assert.That((skipped.Runs, skipped.Status, after.Runs), Is.EqualTo((0, SequenceEntityStatus.SKIPPED, 1)));
        }

        [Test]
        public async Task A_stop_ends_the_wait_at_once() {
            var (wait, began) = Endless();
            var frame = new Frame(record, waits: 1) { InTheWait = wait };
            var (_, block, _) = Plan(frame);
            using var stop = new CancellationTokenSource();

            var run = block.Execute(NoProgress, stop.Token);
            await began.WaitAsync(Soon);
            await stop.CancelAsync();

            await Assert.CatchAsync<OperationCanceledException>(() => run.WaitAsync(Soon));
            Assert.That(frame.Runs, Is.Zero);
        }

        [Test]
        public async Task An_item_that_has_to_wait_after_all_when_it_starts_goes_back_and_did_not_fail() {
            var failures = 0;
            var frame = new Frame(record, waits: 0) {
                WaitsAfterTheFirstRun = 1,
                Attempts = 3, ErrorBehavior = InstructionErrorBehavior.AbortOnError,
                AtTheStart = () => throw new SequenceItemNotReadyException(),
            };
            var (root, block, _) = Plan(frame);
            root.FailureEvent += (_, _) => { failures++; return Task.CompletedTask; };
            block.Add(new Asked(record));

            await block.Execute(NoProgress, CancellationToken.None).WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(BackToTheWait));
            Assert.That((failures, frame.Status), Is.EqualTo((0, SequenceEntityStatus.FINISHED)));
        }

        [Test]
        public async Task A_light_the_run_paused_for_is_taken_only_after_the_triggers_were_asked_again() {
            // The camera is lost and comes back an hour later: a flip may be due by then.
            var camera = new Mock<ICameraRole>();
            camera.Setup(c => c.GetReading()).Returns(new OpenAstroAra.Sequencer.Connections.CameraReading(true));
            var imaging = new Mock<IImagingMediator>();
            var calls = 0;
            imaging.Setup(m => m.CaptureImage(It.IsAny<CaptureSequence>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<string>()))
                .Returns(() => {
                    record.Add("frame");
                    return ++calls == 1 ? throw new CameraUnavailableException("The camera stopped responding.") : Task.FromResult(new Mock<IExposureData>().Object);
                });
            var light = new TakeExposure(camera.Object, imaging.Object) { ExposureTime = 300 };
            var (_, block, gate) = Plan(light);
            block.Add(new Asked(record));
            var paused = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            gate.PauseEntered += (_, _) => paused.TrySetResult();

            var run = block.Execute(NoProgress, CancellationToken.None);
            await paused.Task.WaitAsync(Soon);
            gate.Resume();
            await run.WaitAsync(Soon);

            Assert.That(record, Is.EqualTo(TriggersBeforeEachTry));
            Assert.That(light.ExposureCount, Is.EqualTo(1));
        }
    }
}
