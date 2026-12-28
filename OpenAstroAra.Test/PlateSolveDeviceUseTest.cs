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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyDome;
using OpenAstroAra.Equipment.Equipment.MyFilterWheel;
using OpenAstroAra.Equipment.Interfaces;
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

    /// <summary>What the centering loop and the capture loop ask of the mount, the dome, the filter wheel and the camera.</summary>
    [TestFixture]
    public class PlateSolveDeviceUseTest {

        private static readonly Coordinates Target = new(6.0, 45.0, Epoch.J2000, Coordinates.RAType.Hours);
        private static readonly Coordinates OneDegreeLow = new(6.0, 44.0, Epoch.J2000, Coordinates.RAType.Hours);
        private static readonly FilterInfo Lum = new("L", 0, 0);
        private static readonly FilterInfo Red = new("R", 0, 1);

        private Mock<ITelescopeMediator> _mount = null!;
        private Mock<IFilterWheelMediator> _wheel = null!;
        private Mock<IDomeMediator> _dome = null!;
        private Mock<IImagingMediator> _camera = null!;
        private Mock<IDomeFollower> _follower = null!;
        private List<Coordinates> _slews = null!;
        private List<string> _steps = null!;

        [SetUp]
        public void SetUp() {
            _slews = [];
            _steps = [];
            _mount = new();
            _mount.Setup(m => m.GetCurrentPosition()).Returns(Target);
            _mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()))
                .Callback<Coordinates, MoveAsker, CancellationToken>((to, _, _) => _slews.Add(to)).ReturnsAsync(true);
            _wheel = new();
            _wheel.Setup(w => w.ChangeFilter(It.IsAny<FilterInfo>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback<FilterInfo, IProgress<ApplicationStatus>?, CancellationToken>((filter, _, _) => _steps.Add(filter.Name))
                .ReturnsAsync((FilterInfo filter, IProgress<ApplicationStatus>? _, CancellationToken _) => filter);
            _dome = new();
            _camera = new();
            _follower = new();
            _follower.Setup(f => f.TriggerTelescopeSync(It.IsAny<CancellationToken>())).ReturnsAsync(true);
            WheelHas(null);
            DomeIs(connected: false, canTurn: false);
        }

        private void WheelHas(FilterInfo? filter) => _wheel.Setup(w => w.GetInfo()).Returns(new FilterWheelInfo { SelectedFilter = filter! });

        private void DomeIs(bool connected, bool canTurn) => _dome.Setup(d => d.GetInfo()).Returns(new DomeInfo { Connected = connected, CanSetAzimuth = canTurn });

        // One solve per entry; null is a frame that does not solve.
        private Task<PlateSolveResult> CenterAsync(FilterInfo? filter, params Coordinates?[] solves) {
            var frames = new Mock<ICaptureSolver>();
            var next = 0;
            frames.Setup(c => c.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>?>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .Callback(() => _steps.Add("solve"))
                .ReturnsAsync(() => new PlateSolveResult { Success = solves[next] is not null, Coordinates = solves[next++] });
            var solver = new CenteringSolver(Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolver>(), _camera.Object, _mount.Object, _wheel.Object, _dome.Object, _follower.Object) {
                CaptureSolver = frames.Object,
            };
            return solver.Center(new CaptureSequence { FilterType = filter },
                new CenterSolveParameter { Asker = MoveAsker.Center, Coordinates = Target, Threshold = 1.0, Attempts = 1 }, null, null, CancellationToken.None);
        }

        private Task<PlateSolveResult> CaptureAsync() {
            _camera.Setup(i => i.CaptureAndPrepareImage(It.IsAny<CaptureSequence>(), It.IsAny<PrepareImageParameters>(), It.IsAny<CancellationToken>(), It.IsAny<IProgress<ApplicationStatus>?>()))
                .Callback(() => { _steps.Add("exposure"); WheelHas(Red); })
                .ReturnsAsync(Mock.Of<IRenderedImage>());
            var images = new Mock<IImageSolver>();
            images.Setup(s => s.Solve(It.IsAny<IImageData>(), It.IsAny<PlateSolveParameter>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = Target });
            var solver = new CaptureSolver(Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolver>(), _camera.Object, _wheel.Object) { ImageSolver = images.Object };
            return solver.Solve(new CaptureSequence(), new CaptureSolverParameter { FocalLength = 448, PixelSize = 3.76, Binning = 1, Attempts = 1 }, null, null, CancellationToken.None);
        }

        [TestCase(true, true, false, 1)]
        [TestCase(true, true, true, 0)]
        [TestCase(true, false, false, 0)]
        [TestCase(false, true, false, 0)]
        public async Task A_dome_that_can_turn_and_does_not_follow_is_turned_after_the_re_slew(bool connected, bool canTurn, bool following, int turns) {
            DomeIs(connected, canTurn);
            _follower.Setup(f => f.IsFollowing).Returns(following);

            await CenterAsync(null, OneDegreeLow, Target);

            Assert.That(_slews, Has.Count.EqualTo(1));
            _follower.Verify(f => f.TriggerTelescopeSync(It.IsAny<CancellationToken>()), Times.Exactly(turns));
        }

        [Test]
        public async Task A_mount_that_was_not_synced_is_sent_past_the_target_by_the_error() {
            _mount.Setup(m => m.Sync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>())).ReturnsAsync(false);

            var result = await CenterAsync(null, OneDegreeLow, Target);

            Assert.That(result.Success, Is.True);
            Assert.That(_slews, Has.Count.EqualTo(1));
            Assert.That(_slews[0].Dec, Is.EqualTo(46.0).Within(1e-6), "one degree low, so one degree higher");
        }

        [Test]
        public async Task A_mount_that_took_the_sync_is_sent_to_the_target_itself() {
            _mount.Setup(m => m.Sync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()))
                .Callback(() => _mount.Setup(m => m.GetCurrentPosition()).Returns(OneDegreeLow)).ReturnsAsync(true);

            await CenterAsync(null, OneDegreeLow, Target);

            Assert.That(_slews, Has.Count.EqualTo(1));
            Assert.That(_slews[0].Dec, Is.EqualTo(45.0).Within(1e-6));
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_center_with_its_own_filter_puts_the_old_one_back(bool solves) {
            WheelHas(Lum);

            await CenterAsync(Red, solves ? Target : null);

            Assert.That(string.Join(" ", _steps), Is.EqualTo("R solve L"));
        }

        [Test]
        public async Task A_center_without_a_filter_leaves_the_wheel_alone() {
            WheelHas(Lum);

            await CenterAsync(null, Target);

            Assert.That(string.Join(" ", _steps), Is.EqualTo("solve"));
        }

        [Test]
        public async Task A_center_stays_solved_when_the_old_filter_does_not_come_back() {
            WheelHas(Lum);
            _wheel.Setup(w => w.ChangeFilter(Lum, It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new SequenceEntityFailedException("the wheel is stuck"));

            var result = await CenterAsync(Red, Target);

            Assert.That(result.Success, Is.True);
        }

        [Test]
        public async Task A_capture_puts_back_the_filter_that_was_in_before_it() {
            WheelHas(Lum);

            await CaptureAsync();

            Assert.That(string.Join(" ", _steps), Is.EqualTo("exposure L"));
        }

        [Test]
        public async Task A_capture_with_no_known_filter_before_it_puts_none_back() {
            await CaptureAsync();

            Assert.That(string.Join(" ", _steps), Is.EqualTo("exposure"));
        }

        [Test]
        public async Task A_capture_stays_solved_when_the_old_filter_does_not_come_back() {
            WheelHas(Lum);
            _wheel.Setup(w => w.ChangeFilter(Lum, It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new SequenceEntityFailedException("the wheel is stuck"));

            var result = await CaptureAsync();

            Assert.That(result.Success, Is.True);
        }
    }
}
