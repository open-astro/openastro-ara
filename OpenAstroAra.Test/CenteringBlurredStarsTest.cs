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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>What the centering service does when the picture it took has blurred stars, for each of its callers.</summary>
    [TestFixture]
    public class CenteringBlurredStarsTest {

        private static readonly Coordinates Target = new(Angle.ByHours(5), Angle.ByDegree(20), Epoch.J2000);
        private static readonly IProgress<ApplicationStatus> NoProgress = new Progress<ApplicationStatus>();
        private static readonly PlateSolveResult Solved = new() { Success = true, Coordinates = Target };
        private static readonly string[] CentreFocusCentre = ["centre", "focus", "centre"];
        private static readonly string[] CentreOnly = ["centre"];
        private static readonly string[] CentreFocus = ["centre", "focus"];

        private static PlateSolveResult Unsolved(FrameStars stars) => new() { Success = false, Stars = stars };

        private sealed class Rig : IDisposable {
            private readonly Queue<PlateSolveResult> _centres;

            public Mock<IAutofocusExecutor> Autofocus { get; } = new();
            public List<string> Calls { get; } = new();
            public List<CaptureSolverParameter> Seen { get; } = new();
            public PlateSolveResult RotationSolve { get; init; } = new() { Success = true };
            public Action? AtSolve { get; init; }
            public AutofocusRunTracker AutofocusRuns { get; } = new();
            public Mock<IPlateSolveMount> Mount { get; } = new();
            public CenteringService Service { get; }
            public List<(double Angle, double Dec, bool Mirrored)> CameraAngles { get; } = new();

            public Rig(RigOccupancy? occupancy = null, params PlateSolveResult[] centres) {
                _centres = new(centres);
                Autofocus.SetupGet(a => a.CurrentFocus).Returns(new FocusPlace(1000, null));
                Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .Callback(() => Calls.Add("focus")).ReturnsAsync(true);
                var settings = Mock.Of<IPlateSolveSettings>(s => s.ExposureTime == 5 && s.Binning == 1 && s.NumberOfAttempts == 5 && s.RotationTolerance == 1);
                var profile = new Mock<IProfileService>();
                profile.SetupGet(p => p.ActiveProfile.PlateSolveSettings).Returns(settings);
                profile.SetupGet(p => p.ActiveProfile.TelescopeSettings.FocalLength).Returns(448);
                profile.SetupGet(p => p.ActiveProfile.CameraSettings.PixelSize).Returns(3.76);
                Mount.Setup(t => t.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
                var centering = new Mock<ICenteringSolver>();
                centering.Setup(s => s.Center(It.IsAny<CaptureSequence>(), It.IsAny<CenterSolveParameter>(),
                        It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync((CaptureSequence _, CenterSolveParameter p, IProgress<PlateSolveProgress>? _, IProgress<ApplicationStatus>? _, CancellationToken _) => {
                        Calls.Add("centre");
                        Seen.Add(p);
                        AtSolve?.Invoke();
                        return _centres.Dequeue();
                    });
                var rotation = new Mock<ICaptureSolver>();
                rotation.Setup(s => s.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                        It.IsAny<IProgress<PlateSolveProgress>>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                    .ReturnsAsync((CaptureSequence _, CaptureSolverParameter p, IProgress<PlateSolveProgress>? _, IProgress<ApplicationStatus>? _, CancellationToken _) => {
                        Seen.Add(p);
                        AtSolve?.Invoke();
                        return RotationSolve;
                    });
                var factory = new Mock<IPlateSolverFactory>();
                factory.Setup(f => f.GetPlateSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
                factory.Setup(f => f.GetBlindSolver(It.IsAny<IPlateSolveSettings>())).Returns(Mock.Of<IPlateSolver>());
                factory.Setup(f => f.GetCaptureSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolveCamera>(), It.IsAny<IPlateSolveFilterWheel>()))
                    .Returns(rotation.Object);
                factory.Setup(f => f.GetCenteringSolver(It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolver>(), It.IsAny<IPlateSolveCamera>(),
                        It.IsAny<IPlateSolveMount>(), It.IsAny<IPlateSolveFilterWheel>(), It.IsAny<IPlateSolveDome>(), It.IsAny<IDomeFollower>()))
                    .Returns(centering.Object);
                Service = new CenteringService(profile.Object, factory.Object, Mock.Of<IPlateSolveCamera>(), Mount.Object, Mock.Of<IMountMotionControl>(), Mock.Of<IPlateSolveFilterWheel>(),
                    Mock.Of<IPlateSolveDome>(), Mock.Of<IDomeFollower>(), Mock.Of<IRotatorMediator>(), autofocus: Autofocus.Object, occupancy: occupancy, autofocusRuns: AutofocusRuns,
                    cameraAngles: new CameraAngleFeed((angle, dec, mirrored) => CameraAngles.Add((angle, dec, mirrored))));
            }

            public Task<PlateSolveResult> CenterForTheUserAsync(CancellationToken token = default) =>
                Service.CenterOnTarget(Target, new CenterOptions(RefocusWhenBlurred: true), null, null, token);

            public void Dispose() => Service.Dispose();
        }

        // ─── a sequence's steps ───

        [TestCase(FrameStars.Blurred)]
        [TestCase(FrameStars.HardlyAny)]
        [TestCase(FrameStars.Usable)]
        public async Task A_steps_failed_centre_carries_what_the_stars_say_and_focuses_nothing(FrameStars stars) {
            using var rig = new Rig(centres: Unsolved(stars));

            var result = await rig.Service.CenterAsync(Target, NoProgress, CancellationToken.None);

            Assert.That(result, Is.EqualTo(new CenteringResult(CenteringStep.Centre, stars)));
            Assert.That(rig.Calls, Is.EqualTo(CentreOnly), "the step decides about an autofocus, not the service");
        }

        [Test]
        public async Task Both_solves_of_a_step_stop_at_blurred_stars_and_leave_the_message_to_the_step() {
            using var rig = new Rig(centres: Solved);

            await rig.Service.CenterAndRotateAsync(Target, 0, NoProgress, CancellationToken.None);

            Assert.That(rig.Seen, Has.Count.EqualTo(2), "the rotation solve and the centre");
            Assert.That(rig.Seen, Has.All.Matches<CaptureSolverParameter>(p => p is { StarCheck: StarCheck.StopWhenBlurred, QuietWhenUnsolved: true, Attempts: 5 }));
        }

        [Test]
        public async Task A_rotation_solve_that_fails_carries_what_the_stars_say() {
            using var rig = new Rig { RotationSolve = Unsolved(FrameStars.Blurred) };

            var result = await rig.Service.CenterAndRotateAsync(Target, 0, NoProgress, CancellationToken.None);

            Assert.That(result, Is.EqualTo(new CenteringResult(CenteringStep.Rotate, FrameStars.Blurred)));
        }

        [Test]
        public async Task Pictures_that_match_the_sky_but_never_settle_are_told_from_pictures_that_do_not_match() {
            using var rig = new Rig(centres: new PlateSolveResult { Success = false, Coordinates = Target });

            var result = await rig.Service.CenterAsync(Target, NoProgress, CancellationToken.None);

            Assert.That(result, Is.EqualTo(new CenteringResult(CenteringStep.Centre, PictureMatched: true)));
        }

        // After the autofocus: the mount stands at the target, and a go-to's slews are counted.
        [TestCase(false)]
        [TestCase(true)]
        public async Task Centering_again_takes_its_pictures_without_a_slew(bool rotate) {
            using var rig = new Rig(centres: Solved);

            var result = await rig.Service.CenterAgainAsync(Target, rotate ? 0 : null, NoProgress, CancellationToken.None);

            Assert.That((result.Success, rig.Seen.Count), Is.EqualTo((true, rotate ? 2 : 1)), "the rotation solve comes first");
            Assert.That(rig.Seen, Has.All.Matches<CaptureSolverParameter>(p => p!.StarCheck == StarCheck.StopWhenBlurred));
            rig.Mount.Verify(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        // The solver program answers "not solved" when a Stop kills it.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_step_stopped_during_its_solve_ends_cancelled_not_failed(bool rotate) {
            using var stop = new CancellationTokenSource();
            using var rig = new Rig(centres: Unsolved(FrameStars.NotJudged)) { AtSolve = stop.Cancel, RotationSolve = Unsolved(FrameStars.NotJudged) };

            await Assert.CatchAsync<OperationCanceledException>(() => rotate
                ? rig.Service.CenterAndRotateAsync(Target, 0, NoProgress, stop.Token)
                : rig.Service.CenterAsync(Target, NoProgress, stop.Token));
        }

        // ─── the re-centre after a resume, a safety pause, a lost star, a long guiding gap ───

        [Test]
        public async Task A_runs_recentre_ends_at_the_first_blurred_picture_and_focuses_nothing() {
            using var rig = new Rig(centres: Unsolved(FrameStars.Blurred));

            var result = await new TargetRecenter(() => rig.Service).RecenterAsync(Target, TimeSpan.FromMinutes(5), CancellationToken.None);

            Assert.That(result.Outcome, Is.EqualTo(TargetRecenterOutcome.Failed));
            Assert.That(rig.Calls, Is.EqualTo(CentreOnly), "the go-to that follows decides about an autofocus");
            Assert.That((rig.Seen[0].StarCheck, rig.Seen[0].QuietWhenUnsolved), Is.EqualTo((StarCheck.StopWhenBlurred, false)), "a dither's re-centre tells nobody itself");
        }

        // ─── the re-centre after a meridian flip, without and with its safety check ───

        [Test]
        public async Task The_flips_recentre_keeps_every_try_and_focuses_nothing() {
            using var rig = new Rig(null, Unsolved(FrameStars.Blurred), Unsolved(FrameStars.Blurred));

            var plain = await rig.Service.CenterOnTarget(Target, null, null, CancellationToken.None);
            var flip = await rig.Service.CenterOnTarget(Target, new CenterOptions(Attempts: 5, MaxSolveOffsetDeg: 2), null, null, CancellationToken.None);

            Assert.That((plain.Stars, flip.Stars), Is.EqualTo((FrameStars.Blurred, FrameStars.Blurred)));
            Assert.That(rig.Seen, Has.All.Matches<CaptureSolverParameter>(p => p!.StarCheck == StarCheck.NameTheCause));
            Assert.That(rig.Calls, Has.None.EqualTo("focus"));
            Assert.That((rig.Seen[0].QuietWhenUnsolved, rig.Seen[1].QuietWhenUnsolved), Is.EqualTo((true, true)), "the flip tells the user itself, with and without its safety check");
        }

        // ─── how the camera stands (#2361) ───

        [TestCase("a step", true, 1)]
        [TestCase("a step with a rotator", true, 1)]
        [TestCase("the user or the flip", true, 1)]
        [TestCase("a step", false, 0)]
        [TestCase("the user or the flip", false, 0)]
        public async Task Every_centering_that_worked_says_how_the_camera_stands(string who, bool works, int reports) {
            var solve = new PlateSolveResult { Success = works, Coordinates = Target, PositionAngle = 33, Flipped = true };
            using var rig = new Rig(centres: solve);

            await (who switch {
                "a step" => rig.Service.CenterAsync(Target, NoProgress, CancellationToken.None),
                "a step with a rotator" => rig.Service.CenterAndRotateAsync(Target, 0, NoProgress, CancellationToken.None),
                _ => (Task)rig.Service.CenterOnTarget(Target, null, null, CancellationToken.None),
            });

            Assert.That(rig.CameraAngles, Is.EqualTo(Enumerable.Repeat((33d, 20d, true), reports)).AsCollection);
        }

        // ─── a Center the user asked for ───

        [Test]
        public async Task A_users_Center_with_blurred_stars_focuses_once_and_tries_again() {
            using var rig = new Rig(null, Unsolved(FrameStars.Blurred), Solved);

            var result = await rig.CenterForTheUserAsync();

            Assert.That(result.Success, Is.True);
            Assert.That(rig.Calls, Is.EqualTo(CentreFocusCentre));
            Assert.That(rig.Seen, Has.All.Matches<CaptureSolverParameter>(p => p!.StarCheck == StarCheck.StopWhenBlurred));
        }

        [Test]
        public async Task The_autofocus_of_a_users_Center_is_recorded_as_the_users() {
            using var rig = new Rig(null, Unsolved(FrameStars.Blurred), Solved);
            using var run = new CancellationTokenSource();
            rig.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => rig.AutofocusRuns.Begin("classic", 1000, 9, null, null, run)).ReturnsAsync(true);

            await rig.CenterForTheUserAsync();

            Assert.That(rig.AutofocusRuns.Snapshot().Trigger, Is.EqualTo("manual"));
        }

        [Test]
        public async Task A_users_Center_still_blurred_after_the_autofocus_ends() {
            using var rig = new Rig(null, Unsolved(FrameStars.Blurred), Unsolved(FrameStars.Blurred));

            var result = await rig.CenterForTheUserAsync();

            Assert.That((result.Success, result.Stars), Is.EqualTo((false, FrameStars.Blurred)));
            Assert.That(rig.Calls, Is.EqualTo(CentreFocusCentre), "one autofocus, not a loop");
        }

        [TestCase(FrameStars.Usable)]
        [TestCase(FrameStars.HardlyAny)]
        public async Task A_users_Center_that_fails_for_another_reason_focuses_nothing(FrameStars stars) {
            using var rig = new Rig(centres: Unsolved(stars));

            await rig.CenterForTheUserAsync();

            Assert.That(rig.Calls, Is.EqualTo(CentreOnly));
        }

        [Test]
        public async Task A_users_Center_without_a_focuser_ends_at_the_first_blurred_picture() {
            using var rig = new Rig(centres: Unsolved(FrameStars.Blurred));
            rig.Autofocus.SetupGet(a => a.CurrentFocus).Returns((FocusPlace?)null);

            var result = await rig.CenterForTheUserAsync();

            Assert.That(result.Stars, Is.EqualTo(FrameStars.Blurred));
            Assert.That(rig.Calls, Is.EqualTo(CentreOnly));
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task An_autofocus_that_fails_leaves_the_Center_failed_with_its_own_reason(bool throws) {
            using var rig = new Rig(centres: Unsolved(FrameStars.Blurred));
            var autofocus = rig.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Callback(() => rig.Calls.Add("focus"));
            if (throws) {
                autofocus.ThrowsAsync(new InvalidOperationException("focuser gone"));
            } else {
                autofocus.ReturnsAsync(false);
            }

            var result = await rig.CenterForTheUserAsync();

            Assert.That(result.Stars, Is.EqualTo(FrameStars.Blurred));
            Assert.That(rig.Calls, Is.EqualTo(CentreFocus));
        }

        // The register lists the Center itself too: it must not keep its own autofocus from running.
        [TestCase("centering", RigHolding.Mount | RigHolding.MainCamera, true)]
        [TestCase("a sequence", RigHolding.Any, false)]
        [TestCase("Live View", RigHolding.MainCamera, false)]
        [TestCase("a disk-to-disk copy", RigHolding.Disk, true)]
        public async Task A_users_Center_focuses_only_when_nothing_else_has_the_focuser_or_the_camera(string running, RigHolding holds, bool focuses) {
            using var rig = new Rig(new RigOccupancy().Register(running, holds, () => true), Unsolved(FrameStars.Blurred), Solved);

            await rig.CenterForTheUserAsync();

            Assert.That(rig.Calls.Contains("focus"), Is.EqualTo(focuses));
        }

        [Test]
        public async Task A_stop_during_the_autofocus_ends_the_Center_without_another_try() {
            using var stop = new CancellationTokenSource();
            using var rig = new Rig(centres: Unsolved(FrameStars.Blurred));
            rig.Autofocus.Setup(a => a.RunAutofocusAsync(It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .Returns(async (IProgress<ApplicationStatus> _, CancellationToken token) => {
                    await stop.CancelAsync();
                    token.ThrowIfCancellationRequested();
                    return true;
                });

            await Assert.CatchAsync<OperationCanceledException>(() => rig.CenterForTheUserAsync(stop.Token));

            Assert.That(rig.Calls, Is.EqualTo(CentreOnly));
        }
    }
}
