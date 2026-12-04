#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.HttpResults;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Profile;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Endpoints;
using OpenAstroAra.Server.Services;
using System.Text.Json;

namespace OpenAstroAra.Test {

    /// <summary>#1589 — a failed plate solve is tried again at once unless the user sets a wait
    /// (<c>retry_delay_sec</c>), not after NINA's 2-minute default.</summary>
    [TestFixture]
    public class PlateSolveRetryDelayTest {

        [Test]
        public void A_new_profile_retries_a_failed_solve_at_once() {
            Assert.That(new PlateSolveSettings().ReattemptDelay, Is.EqualTo(0));
        }

        [Test]
        public void The_retry_delay_in_seconds_hydrates_as_NINA_minutes() {
            var store = new InMemoryProfileStore();
            using var svc = new StoreBackedProfileService(store);

            store.PutPlateSolveSettings(ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = 90 });

            Assert.That(svc.ActiveProfile.PlateSolveSettings.ReattemptDelay, Is.EqualTo(1.5), "90 s = 1.5 min");
        }

        [Test]
        public void A_plate_solve_section_without_retry_delay_reads_0() {
            const string json = """
                {"engine": "astap", "path_or_endpoint": "", "index_download_path": "", "search_radius_deg": 30,
                 "downsample_factor": 0, "timeout_seconds": 60, "use_blind_fallback": true, "center_after_slew": true,
                 "sync_to_coordinates": true, "max_iterations": 5, "convergence_tolerance_arcsec": 60}
                """;

            var read = JsonSerializer.Deserialize<PlateSolveSettingsDto>(json, AraJsonSerializerContext.Default.Options);
            var healed = ProfileSnapshotNormalizer.Normalize(ProfileSnapshotNormalizer.Defaults with { PlateSolve = read! });

            Assert.That(healed.PlateSolve.RetryDelaySec, Is.EqualTo(0));
        }

        [Test]
        public void A_stored_negative_retry_delay_heals_to_0() {
            // A hand-edited profile.json or an imported share file: the heal leaves only a wait the PUT accepts.
            var stored = ProfileSnapshotNormalizer.Defaults with {
                PlateSolve = ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = -30 },
            };

            var healed = ProfileSnapshotNormalizer.Normalize(stored);

            Assert.That(healed.PlateSolve.RetryDelaySec, Is.EqualTo(0));
            Assert.That(ProfileEndpoints.RetryDelayRangeError(healed.PlateSolve), Is.Null);
        }

        [Test]
        public void A_plate_solve_PUT_without_retry_delay_keeps_the_stored_wait() {
            // An app older than the key saves the Plate Solving panel: the wait the user set must survive.
            var store = new InMemoryProfileStore();
            store.PutPlateSolveSettings(ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = 60 });

            var result = ProfileEndpoints.PutPlateSolveSettings(
                ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = null, MaxIterations = 7 }, store);

            Assert.That(result, Is.Not.InstanceOf<ProblemHttpResult>());
            Assert.That(store.GetPlateSolveSettings().RetryDelaySec, Is.EqualTo(60));
            Assert.That(store.GetPlateSolveSettings().MaxIterations, Is.EqualTo(7), "the rest of the save still lands");
        }

        [Test]
        public void A_stored_retry_delay_over_600_heals_to_600() {
            var stored = ProfileSnapshotNormalizer.Defaults with {
                PlateSolve = ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = 100000 },
            };

            var healed = ProfileSnapshotNormalizer.Normalize(stored);

            Assert.That(healed.PlateSolve.RetryDelaySec, Is.EqualTo(600));
            Assert.That(ProfileEndpoints.RetryDelayRangeError(healed.PlateSolve), Is.Null);
        }

        [TestCase(601)]
        [TestCase(100000)]
        public void A_retry_delay_over_600_is_refused_with_400(int seconds) {
            var store = new Mock<IProfileStore>();

            var result = ProfileEndpoints.PutPlateSolveSettings(
                ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = seconds }, store.Object);

            Assert.That(((ProblemHttpResult)result).StatusCode, Is.EqualTo(StatusCodes.Status400BadRequest));
            Assert.That(ProfileEndpoints.RetryDelayRangeError(
                ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = 600 }), Is.Null, "600 itself is allowed");
            store.Verify(s => s.PutPlateSolveSettings(It.IsAny<PlateSolveSettingsDto>()), Times.Never);
        }

        [Test]
        public void A_negative_retry_delay_is_refused_with_400() {
            var store = new Mock<IProfileStore>();

            var result = ProfileEndpoints.PutPlateSolveSettings(
                ProfileSnapshotNormalizer.Defaults.PlateSolve with { RetryDelaySec = -1 }, store.Object);

            Assert.That(result, Is.InstanceOf<ProblemHttpResult>());
            Assert.That(((ProblemHttpResult)result).StatusCode, Is.EqualTo(StatusCodes.Status400BadRequest));
            Assert.That(((ProblemHttpResult)result).ProblemDetails.Detail, Does.Contain("retry_delay_sec"));
            store.Verify(s => s.PutPlateSolveSettings(It.IsAny<PlateSolveSettingsDto>()), Times.Never);
        }
    }
}
