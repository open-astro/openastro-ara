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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>2026-12-03 review — a mount that stops tracking holds only the runs that still need it: a
    /// LIGHT frame ahead. Ara's own darks and flats plans never turn tracking off, so a stop during them must
    /// not hold the run or sound the alarm.</summary>
    [TestFixture]
    public class SequencerTrackingNeedTest {

        private sealed class Frame : SequenceItem, IExposureItem {
            public double ExposureTime { get; set; } = 1;
            public int Gain { get; set; }
            public int Offset { get; set; }
            public string ImageType { get; set; } = "LIGHT";
            public BinningMode Binning { get; set; } = new(1, 1);
            public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) => Task.CompletedTask;
            public override object Clone() => new Frame { ImageType = ImageType };
        }

        private static Frame Exposure(string type, SequenceEntityStatus status = SequenceEntityStatus.CREATED) =>
            new() { ImageType = type, Status = status };

        private static SequentialContainer Block(SequenceEntityStatus status, params ISequenceItem[] items) {
            var block = new SequentialContainer { Status = status };
            foreach (var item in items) {
                block.Add(item);
            }
            return block;
        }

        [Test]
        public void NeedsTracking_is_false_for_a_darks_or_flats_plan() {
            var root = Block(SequenceEntityStatus.RUNNING,
                Exposure("DARK", SequenceEntityStatus.RUNNING), Exposure("BIAS"), Exposure("FLAT"), Exposure("DARKFLAT"));

            Assert.That(SequencerService.NeedsTracking(root), Is.False, "a stopped mount spoils no dark or flat");

            root.Add(Exposure("LIGHT"));
            Assert.That(SequencerService.NeedsTracking(root), Is.True, "a LIGHT frame is still ahead");
        }

        [Test]
        public void NeedsTracking_counts_a_finished_light_a_running_loop_takes_again() {
            var lights = Block(SequenceEntityStatus.RUNNING, Exposure("", SequenceEntityStatus.FINISHED)); // blank type is LIGHT
            lights.Add(new LoopCondition { Iterations = 60 });
            var root = Block(SequenceEntityStatus.RUNNING, lights);

            Assert.That(SequencerService.NeedsTracking(root), Is.True, "the loop takes the frame again");

            lights.Status = SequenceEntityStatus.FINISHED;
            root.Add(Exposure("DARK", SequenceEntityStatus.RUNNING));
            Assert.That(SequencerService.NeedsTracking(root), Is.False, "the lights are done; only darks are left");
        }
    }
}
