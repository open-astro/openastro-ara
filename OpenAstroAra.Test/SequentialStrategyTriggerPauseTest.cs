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
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — a trigger that pauses the run itself and returns (the meridian flip after a failed flip).
    /// After Resume the triggers are asked again before the item: the flip is tried again, or the run
    /// waits again, before any frame. A trigger that pauses nothing is still asked once per item.
    /// </summary>
    [TestFixture]
    public class SequentialStrategyTriggerPauseTest {

        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(5);

        private static readonly string[] HeldOnce = { "asked", "held" };
        private static readonly string[] HeldTwice = { "asked", "held", "asked", "held" };
        private static readonly string[] HeldTwiceThenTheFrame = { "asked", "held", "asked", "held", "asked", "frame" };
        private static readonly string[] AskedOnceAFrame = { "asked", "frame", "asked", "frame", "asked", "frame" };

        private sealed class Frame(List<string> record) : SequenceItem {
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                lock (record) {
                    record.Add("frame");
                }
                return Task.CompletedTask;
            }
            public override object Clone() => new Frame(record);
        }

        /// <summary>Fires at every ask; pauses the run awaiting the user the first <c>holds</c> times it runs.</summary>
        private sealed class HoldingTrigger(List<string> record, PauseGate gate, int holds) : SequenceTrigger {
            private int _runs;

            public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) {
                lock (record) {
                    record.Add("asked");
                }
                return true;
            }

            public override Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
                if (++_runs <= holds) {
                    lock (record) {
                        record.Add("held");
                    }
                    gate.RequestPause(PauseKind.AwaitingUser);
                }
                return Task.CompletedTask;
            }

            public override object Clone() => new HoldingTrigger(record, gate, holds);
        }

        private static (SequentialContainer Block, PauseGate Gate, List<string> Record, Func<Task> NextPause) Plan(int frames, int holds) {
            var record = new List<string>();
            var gate = new PauseGate();
            TaskCompletionSource entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
            gate.PauseEntered += (_, _) => entered.TrySetResult();
            var root = new SequenceRootContainer { PauseGate = gate };
            var block = new SequentialContainer();
            block.AttachNewParent(root);
            for (var i = 0; i < frames; i++) {
                block.Add(new Frame(record));
            }
            block.Add(new HoldingTrigger(record, gate, holds));
            return (block, gate, record, async () => {
                await entered.Task.WaitAsync(Soon);
                entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
            });
        }

        private static string[] Read(List<string> record) {
            lock (record) {
                return record.ToArray();
            }
        }

        [Test]
        public async Task A_trigger_that_paused_the_run_is_asked_again_after_resume_before_the_item_runs() {
            // The trigger holds the run twice (a failed flip, then a mount still parked at the next tap).
            var (block, gate, record, nextPause) = Plan(frames: 1, holds: 2);
            using var stop = new CancellationTokenSource();
            var run = block.Execute(NoProgress, stop.Token);
            try {
                await nextPause();
                Assert.That(Read(record), Is.EqualTo(HeldOnce), "the run waits before the frame");

                gate.Resume();
                await nextPause();
                Assert.That(Read(record), Is.EqualTo(HeldTwice), "asked again, and no frame before it");

                gate.Resume();
                await run.WaitAsync(Soon);
                Assert.That(Read(record), Is.EqualTo(HeldTwiceThenTheFrame));
            } finally {
                await stop.CancelAsync();
            }
        }

        [Test]
        public async Task A_trigger_that_pauses_nothing_is_asked_once_for_each_item() {
            var (block, _, record, _) = Plan(frames: 3, holds: 0);
            using var stop = new CancellationTokenSource();
            var run = block.Execute(NoProgress, stop.Token);
            try {
                await run.WaitAsync(Soon);
                Assert.That(Read(record), Is.EqualTo(AskedOnceAFrame));
            } finally {
                await stop.CancelAsync();
            }
        }
    }
}
