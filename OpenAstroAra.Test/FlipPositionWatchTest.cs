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
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;

namespace OpenAstroAra.Test {

    /// <summary>#2436 — a mount that slews and gives no position (a Celestron CGX while it looks for its home switches) is not
    /// a mount that stands still. Each sample is at a second the test names: nothing here waits.</summary>
    [TestFixture]
    public class FlipPositionWatchTest {

        private readonly List<string> _log = new();
        private FlipPositionWatch _watch = null!;

        [SetUp]
        public void SetUp() {
            _log.Clear();
            _watch = new FlipPositionWatch(stallWindow: TimeSpan.FromSeconds(15), noPositionLimit: TimeSpan.FromSeconds(120), _log.Add);
        }

        private string? At(int second, double raHours, double decDeg = 20, bool slewing = true) => _watch.Observe(
            new TelescopeInfo { Connected = true, Slewing = slewing, RightAscension = raHours, Declination = decDeg }, TimeSpan.FromSeconds(second));

        private string? NoPositionAt(int second, bool slewing = true) => At(second, double.NaN, double.NaN, slewing);

        [Test]
        public void A_mount_that_stands_still_at_a_position_it_reports_is_stalled() {
            Assert.That(At(5, raHours: 6), Is.Null);
            Assert.That(At(15, raHours: 6.00005), Is.Null, "jitter in the last decimals is no movement");
            Assert.That(At(20, raHours: 6), Does.Contain("stalled slew"));
        }

        [Test]
        public void A_mount_that_moves_on_either_axis_is_not_stalled() {
            for (var second = 5; second <= 60; second += 5) {
                Assert.That(At(second, raHours: 6, decDeg: 20 + second), Is.Null);
            }
            for (var second = 65; second <= 120; second += 5) {
                Assert.That(At(second, raHours: second / 10.0, decDeg: 80), Is.Null);
            }
        }

        [TestCase(double.NaN, double.NaN)]
        [TestCase(double.NaN, 20)]
        [TestCase(6, double.NaN)]
        public void A_mount_that_slews_without_a_position_is_stopped_at_the_limit_of_its_own(double raHours, double decDeg) {
            for (var second = 5; second < 125; second += 5) {
                Assert.That(At(second, raHours, decDeg), Is.Null, $"at {second} s");
            }
            Assert.That(At(125, raHours, decDeg), Does.Contain("given no position for 120s"));
        }

        [Test]
        public void The_time_without_a_position_does_not_count_when_the_same_position_comes_back() {
            At(5, raHours: 6);
            At(15, raHours: 6);
            for (var second = 20; second <= 60; second += 5) {
                Assert.That(NoPositionAt(second), Is.Null);
            }
            Assert.That(At(65, raHours: 6), Is.Null);
            Assert.That(At(75, raHours: 6), Is.Null, "10 s at this position");
            Assert.That(At(80, raHours: 6), Does.Contain("stalled slew"), "a real stall after the search still ends the flip");
        }

        [Test]
        public void Without_a_position_and_without_a_slew_only_the_stall_window_is_left() {
            for (var second = 5; second <= 60; second += 5) {
                Assert.That(NoPositionAt(second), Is.Null);
            }
            Assert.That(NoPositionAt(70, slewing: false), Is.Null);
            Assert.That(NoPositionAt(75, slewing: false), Does.Contain("has not said for 15s that it slews"));
        }

        [Test]
        public void The_log_says_once_that_the_position_is_gone_and_once_that_it_is_back() {
            At(5, raHours: 6);
            for (var second = 10; second <= 45; second += 5) {
                NoPositionAt(second);
            }
            Assert.That(_log, Has.Count.EqualTo(1));
            Assert.That(_log[0], Does.Contain("gives no position"));

            At(50, raHours: 7);
            At(55, raHours: 8);
            Assert.That(_log, Has.Count.EqualTo(2));
            Assert.That(_log[1], Does.Contain("its position again, after 40s"));
        }
    }
}