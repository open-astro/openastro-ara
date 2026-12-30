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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2438 — the cap that a person put on the guide scope for the guide darks: Ara asks to take it off, and a frame
    /// that is as black as behind it makes Ara ask whether it is still on. A dark sky never does.</summary>
    [TestFixture]
    public class GuideScopeCapTest {

        private static readonly DateTimeOffset Now = new(2026, 12, 30, 1, 0, 0, TimeSpan.Zero);

        // The guider takes its new darks off each frame, so little of the hot pixels stays.
        private static readonly GuideCameraFrames Covered = FakeGuideDarksRig.SmallCamera with { AfterOldDarks = 0.02 };
        private static readonly GuideCameraFrames StillCovered = Covered with { Seed = 5 };

        private InMemoryProfileStore _store = null!;
        private GuideScopeCap _cap = null!;
        private FakeGuideDarksRig _rig = null!;

        [SetUp]
        public void SetUp() {
            _store = new InMemoryProfileStore();
            _store.PutPhd2Settings(FakeGuideDarksRig.ProfileSettings());
            _cap = new GuideScopeCap(_store, () => Now);
            _rig = new FakeGuideDarksRig { Frames = Covered.Pair() };
        }

        private GuideDarksService Darks() => new(_rig, _store, () => Now, cap: _cap);

        private static async Task BuildAsync(GuideDarksService svc) {
            var started = await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
            if (started.State == GuideDarksService.WaitingCap) {
                svc.Continue();
            }
            await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);
        }

        [Test]
        public async Task After_the_darks_Ara_asks_to_take_the_cap_off_also_after_a_restart() {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            Assert.That(_cap.Token, Is.EqualTo("take_off"));
            Assert.That(new GuideScopeCap(_store).Token, Is.EqualTo("take_off"));
        }

        [Test]
        public async Task Darks_behind_a_cover_that_Ara_closes_ask_for_nothing() {
            _rig.Cover = "device";
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            Assert.That(await svc.GetAsync(CancellationToken.None).ConfigureAwait(false), Has.Property("State").EqualTo(GuideDarksService.Done));
            Assert.That(_cap.Token, Is.Null);
        }

        [Test]
        public async Task A_build_that_was_stopped_leaves_the_cap_on_too() {
            using var svc = Darks();
            _rig.OnExposure = async _ => await svc.StopAsync().ConfigureAwait(false);
            await BuildAsync(svc).ConfigureAwait(false);
            Assert.That(await svc.GetAsync(CancellationToken.None).ConfigureAwait(false), Has.Property("State").EqualTo(GuideDarksService.Stopped));
            Assert.That(_cap.Token, Is.EqualTo("take_off"));
        }

        [Test]
        public async Task A_cap_that_came_off_before_the_build_ended_is_not_asked_for() {
            using var svc = Darks();
            _rig.OnExposure = _ => {
                _rig.Frames = (Covered with { Sky = 900, Stars = 30 }).Pair();
                return Task.CompletedTask;
            };
            await BuildAsync(svc).ConfigureAwait(false);
            Assert.That(_cap.Token, Is.Null);
        }

        [Test]
        public async Task The_guide_camera_sees_only_black_behind_the_cap() {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            _rig.Frames = StillCovered.Pair();
            Assert.That(await svc.SeesOnlyBlackAsync(CancellationToken.None).ConfigureAwait(false), Is.True);
            Assert.That(_cap.Token, Is.EqualTo("take_off"));
        }

        // A dark site with nothing bright in the field: at worst Ara says nothing about the cap.
        [TestCase(1, 0.0)]
        [TestCase(2, 20.0)]
        [TestCase(0, 40.0)]
        public async Task A_dark_sky_with_few_stars_is_not_a_cap(int stars, double sky) {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            _rig.Frames = (StillCovered with { Stars = stars, Sky = sky }).Pair();
            Assert.That(await svc.SeesOnlyBlackAsync(CancellationToken.None).ConfigureAwait(false), Is.False);
        }

        [TestCase(30, 40.0)]
        [TestCase(0, 900.0)]
        public async Task Light_in_the_guide_camera_ends_the_reminder(int stars, double sky) {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            _rig.Frames = (StillCovered with { Stars = stars, Sky = sky }).Pair();
            await svc.SeesOnlyBlackAsync(CancellationToken.None).ConfigureAwait(false);
            Assert.That(_cap.Token, Is.Null);
            Assert.That(_store.GetCalibrationState().GuideScopeCap, Is.Null);
        }

        [Test]
        public async Task A_person_who_says_that_the_cap_is_off_is_asked_again_only_when_the_camera_sees_black() {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            _cap.SaidOff();
            Assert.That(_cap.Token, Is.Null);
            _rig.Frames = StillCovered.Pair();
            Assert.That(await svc.SeesOnlyBlackAsync(CancellationToken.None).ConfigureAwait(false), Is.True);
            _cap.AskIfStillOn();
            Assert.That(_cap.Token, Is.EqualTo("still_on"));
        }

        [Test]
        public async Task A_frame_at_another_gain_is_never_called_black() {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            _store.PutPhd2Settings(FakeGuideDarksRig.ProfileSettings(gain: 30));
            _rig.Frames = StillCovered.Pair();
            Assert.That(await svc.SeesOnlyBlackAsync(CancellationToken.None).ConfigureAwait(false), Is.False);
        }

        [Test]
        public async Task A_short_exposure_is_never_called_black() {
            using var svc = Darks();
            await BuildAsync(svc).ConfigureAwait(false);
            var frame = StillCovered.Pair();
            Assert.That(_cap.Look(frame.LongPixels.ToArray(), frame.Width, frame.Height, 4000), Is.EqualTo(GuideScopeView.Black));
            Assert.That(_cap.Look(frame.ShortPixels.ToArray(), frame.Width, frame.Height, 500), Is.EqualTo(GuideScopeView.Unknown));
        }

        [Test]
        public async Task Without_a_cap_from_the_darks_no_frame_is_taken() {
            using var svc = Darks();
            Assert.That(await svc.SeesOnlyBlackAsync(CancellationToken.None).ConfigureAwait(false), Is.False);
            Assert.That(_rig.Calls, Is.Empty);
        }
    }
}