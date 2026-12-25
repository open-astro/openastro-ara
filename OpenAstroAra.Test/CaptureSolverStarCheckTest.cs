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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The capture-and-solve loop looks at the stars of a frame that did not solve, as its caller asked.</summary>
    [TestFixture]
    public class CaptureSolverStarCheckTest {

        private static readonly IImageData Focused = DrawnSky.Image(DrawnSky.Frame());
        private static readonly IImageData Blurred = DrawnSky.Image(DrawnSky.Frame(discRadius: 24));
        private static readonly IImageData Empty = DrawnSky.Image(DrawnSky.Frame(stars: 0));

        private int _frames;

        // Frames as given (the last one repeats); none of them solves unless `solves`.
        private async Task<PlateSolveResult> SolveAsync(StarCheck check, IImageData[] sky, bool solves = false, Action? atSolve = null, CancellationToken token = default) {
            _frames = 0;
            var imaging = new Mock<IImagingMediator>();
            imaging.Setup(i => i.CaptureAndPrepareImage(It.IsAny<CaptureSequence>(), It.IsAny<PrepareImageParameters>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>>()))
                .ReturnsAsync(() => {
                    var frame = sky[Math.Min(_frames++, sky.Length - 1)];
                    return Mock.Of<IRenderedImage>(i => i.RawImageData == frame);
                });
            var solver = new Mock<IImageSolver>();
            solver.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => atSolve?.Invoke())
                .ReturnsAsync(() => new PlateSolveResult { Success = solves });
            var loop = new CaptureSolver(Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolver>(), imaging.Object, Mock.Of<IFilterWheelMediator>()) { ImageSolver = solver.Object };
            return await loop.Solve(new CaptureSequence(),
                new CaptureSolverParameter { FocalLength = 448, PixelSize = 3.76, Binning = 1, Attempts = 5, StarCheck = check }, null, null, token);
        }

        [Test]
        public async Task Blurred_stars_end_the_tries_at_the_first_frame() {
            var result = await SolveAsync(StarCheck.StopWhenBlurred, [Blurred]);

            Assert.That((result.Success, result.Stars, _frames), Is.EqualTo((false, FrameStars.Blurred, 1)));
        }

        [Test]
        public async Task Blurred_stars_on_a_later_frame_end_the_tries_there() {
            var result = await SolveAsync(StarCheck.StopWhenBlurred, [Focused, Blurred]);

            Assert.That((result.Stars, _frames), Is.EqualTo((FrameStars.Blurred, 2)));
        }

        [Test]
        public async Task An_empty_frame_uses_every_try_and_is_named() {
            var result = await SolveAsync(StarCheck.StopWhenBlurred, [Empty]);

            Assert.That((result.Stars, _frames), Is.EqualTo((FrameStars.HardlyAny, 5)), "a cloud may pass");
        }

        [Test]
        public async Task A_caller_that_only_wants_the_cause_keeps_every_try() {
            var result = await SolveAsync(StarCheck.NameTheCause, [Blurred]);

            Assert.That((result.Stars, _frames), Is.EqualTo((FrameStars.Blurred, 5)));
        }

        [Test]
        public async Task Without_a_star_check_nothing_changes() {
            var result = await SolveAsync(StarCheck.None, [Blurred]);

            Assert.That((result.Stars, _frames), Is.EqualTo((FrameStars.NotJudged, 5)));
        }

        [Test]
        public async Task A_solved_frame_is_not_judged() {
            var result = await SolveAsync(StarCheck.StopWhenBlurred, [Blurred], solves: true);

            Assert.That((result.Success, result.Stars, _frames), Is.EqualTo((true, FrameStars.NotJudged, 1)));
        }

        // The solver program answers "not solved" when a Stop kills it: that says nothing about the stars.
        [Test]
        public async Task A_solve_that_a_stop_ended_is_not_judged() {
            using var stop = new CancellationTokenSource();

            var result = await SolveAsync(StarCheck.StopWhenBlurred, [Blurred], atSolve: stop.Cancel, token: stop.Token)
                .ContinueWith(t => t.IsCompletedSuccessfully ? t.Result.Stars : FrameStars.NotJudged, TaskScheduler.Default);

            Assert.That(result, Is.EqualTo(FrameStars.NotJudged));
        }
    }
}
