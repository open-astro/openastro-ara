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
using OpenAstroAra.Equipment.Equipment.MyDome;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Interfaces;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1589 — a solve farther from the target than <see cref="CenterSolveParameter.MaxSolveOffsetDeg"/>
    /// is refused before the sync: a wrong solve synced into the mount would spoil its pointing.</summary>
    [TestFixture]
    public class CenteringSolverOffsetBoundTest {

        private static readonly Coordinates Target = new(6.0, 45.0, Epoch.J2000, Coordinates.RAType.Hours);
        private static readonly Coordinates ThirtyDegreesOff = new(6.0, 15.0, Epoch.J2000, Coordinates.RAType.Hours);

        private Mock<ITelescopeMediator> mount = null!;
        private CenteringSolver solver = null!;

        [SetUp]
        public void SetUp() {
            mount = new Mock<ITelescopeMediator>();
            mount.Setup(m => m.GetCurrentPosition()).Returns(Target);
            mount.Setup(m => m.Sync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            mount.Setup(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>())).ReturnsAsync(true);
            var dome = new Mock<IDomeMediator>();
            dome.Setup(d => d.GetInfo()).Returns(new DomeInfo { Connected = false });
            // The first solve is 30° off; the second lands on the target.
            var captureSolver = new Mock<ICaptureSolver>();
            captureSolver.SetupSequence(c => c.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>?>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = ThirtyDegreesOff })
                .ReturnsAsync(new PlateSolveResult { Success = true, Coordinates = Target });
            solver = new CenteringSolver(Mock.Of<IPlateSolver>(), Mock.Of<IPlateSolver>(), Mock.Of<IImagingMediator>(),
                mount.Object, Mock.Of<IFilterWheelMediator>(), dome.Object, Mock.Of<IDomeFollower>()) {
                CaptureSolver = captureSolver.Object,
            };
        }

        [Test]
        public async Task A_solve_beyond_the_bound_is_refused_without_a_sync_or_slew() {
            var parameter = new CenterSolveParameter { Asker = MoveAsker.Center, Coordinates = Target, Threshold = 1.0, Attempts = 1, MaxSolveOffsetDeg = 2.0 };

            var result = await solver.Center(new CaptureSequence(), parameter, null, null, CancellationToken.None);

            var centred = result as CenteringSolveResult;
            Assert.That(centred, Is.Not.Null);
            Assert.That(centred!.Success, Is.False);
            Assert.That(centred.OffsetRefused, Is.True);
            Assert.That(centred.RefusedOffsetDeg, Is.EqualTo(30.0).Within(0.01));
            mount.Verify(m => m.Sync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
            mount.Verify(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        private void Solves(params Coordinates?[] solves) {
            var captureSolver = new Mock<ICaptureSolver>();
            var next = 0;
            captureSolver.Setup(c => c.Solve(It.IsAny<CaptureSequence>(), It.IsAny<CaptureSolverParameter>(),
                    It.IsAny<IProgress<PlateSolveProgress>?>(), It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(() => {
                    var at = solves[next++];
                    return new PlateSolveResult { Success = at != null, Coordinates = at };
                });
            solver.CaptureSolver = captureSolver.Object;
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_far_solve_the_next_frame_does_not_confirm_moves_nothing(bool secondSolves) {
            Solves(ThirtyDegreesOff, secondSolves ? Target : null);
            var parameter = new CenterSolveParameter { Asker = MoveAsker.Center, Coordinates = Target, Threshold = 1.0, Attempts = 1 };

            var result = await solver.Center(new CaptureSequence(), parameter, null, null, CancellationToken.None);

            Assert.That(result.Success, Is.False);
            Assert.That(((CenteringSolveResult)result).OffsetRefused, Is.True);
            Assert.That(((CenteringSolveResult)result).RefusedOffsetDeg, Is.Null, "the distance from the target is not why");
            mount.Verify(m => m.Sync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Never);
            mount.Verify(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        // #2067 — the mount was stopped while the picture was taken: the re-slew is asked for, and does not go out.
        [Test]
        public async Task A_mount_that_must_not_move_gets_no_re_slew() {
            var parameter = new CenterSolveParameter {
                Asker = MoveAsker.Center, Coordinates = Target, Threshold = 1.0, Attempts = 1, BeforeSlew = () => throw new MountStoppedException(),
            };
            Solves(ThirtyDegreesOff, ThirtyDegreesOff, Target);

            await Assert.ThatAsync(() => solver.Center(new CaptureSequence(), parameter, null, null, CancellationToken.None),
                Throws.InstanceOf<MountStoppedException>());

            mount.Verify(m => m.SlewToCoordinatesAsync(It.IsAny<Coordinates>(), It.IsAny<MoveAsker>(), It.IsAny<CancellationToken>()), Times.Never);
        }

        [Test]
        public async Task Without_a_bound_a_far_solve_is_still_synced() {
            Solves(ThirtyDegreesOff, ThirtyDegreesOff, Target); // the second frame confirms it, the third is after the slew
            var parameter = new CenterSolveParameter { Asker = MoveAsker.Center, Coordinates = Target, Threshold = 1.0, Attempts = 1 };

            var result = await solver.Center(new CaptureSequence(), parameter, null, null, CancellationToken.None);

            Assert.That(result.Success, Is.True);
            Assert.That(((CenteringSolveResult)result).OffsetRefused, Is.False);
            mount.Verify(m => m.Sync(It.IsAny<Coordinates>(), It.IsAny<CancellationToken>()), Times.Once);
        }
    }
}
