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
using OpenAstroAra.Server.Services;

namespace OpenAstroAra.Test {

    /// <summary>#1871 — the guider's reasons for a lost guide camera (its own texts, openastro-guider 3.1) as a code and a sentence.</summary>
    [TestFixture]
    public class GuideCameraLossTest {

        [TestCase("The Alpaca server reports the camera as not connected", null, "not_connected")]
        [TestCase("The Alpaca server reports the camera as not connected: ASI120MM is unplugged", null, "not_connected")]
        [TestCase("Cannot connect to the Alpaca server at 192.0.2.10:6800 (refused or unreachable)", null, "bridge_silent")]
        [TestCase("The camera failed 3 image acquisitions in a row (Alpaca error 1280: no frame)", null, "no_pictures")]
        [TestCase("After 17.0 sec the camera has not completed a 2.0 sec exposure, so it has been disconnected to prevent other problems.", null, "no_pictures")]
        [TestCase("Memory allocation error during capture", null, "unknown")]
        [TestCase("", null, "unknown")]
        [TestCase(null, null, "unknown")]
        [TestCase("the camera did not reconnect", "not_connected", "not_connected")]
        [TestCase("the camera failed its first frame after reconnecting", "not_connected", "not_connected")]
        [TestCase("the camera failed its first frame after reconnecting", "unknown", "no_pictures")]
        [TestCase("auto-reconnect throttle exhausted (3 attempts in 60 s)", "not_connected", "keeps_dropping")]
        public void The_guiders_reason_reads_as_a_code(string? reason, string? before, string expected) =>
            Assert.That(GuideCameraLoss.Of(reason, before), Is.EqualTo(expected));

        [Test]
        public void Each_code_has_its_own_sentence_without_the_guiders_jargon() {
            string[] codes = [GuideCameraLoss.NotConnected, GuideCameraLoss.NoPictures, GuideCameraLoss.BridgeSilent, GuideCameraLoss.KeepsDropping, GuideCameraLoss.Unknown];
            var sentences = System.Linq.Enumerable.ToList(System.Linq.Enumerable.Select(codes, GuideCameraLoss.Sentence));
            Assert.That(sentences, Is.Unique);
            Assert.That(sentences, Has.All.Contains("guide camera").IgnoreCase.And.None.Contains("Alpaca error").And.None.Contains("throttle"));
        }
    }
}
