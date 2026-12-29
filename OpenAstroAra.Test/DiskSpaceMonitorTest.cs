#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>§29 — pure logic of the disk-space monitor (level thresholds + path→volume resolution) +
    /// the hard-stop wiring (abort → diagnostic → notification).</summary>
    [TestFixture]
    public class DiskSpaceMonitorTest {

        private const long Gib = 1024L * 1024 * 1024;
        private static readonly string[] UnixRoots = { "/", "/media/openastroara" };
        private static readonly string[] DedicatedMountOnly = { "/media/openastroara" };
        private static readonly string[] WindowsRoots = { @"C:\", @"D:\" };
        private static readonly string[] PrefixCollisionRoots = { "/mnt/data", "/mnt/data2" };

        [Test]
        public void Evaluate_maps_free_space_to_levels_with_inclusive_low_boundaries() {
            const long low = 10 * Gib;
            const long crit = 2 * Gib;
            Assert.That(DiskSpaceMonitor.Evaluate(50 * Gib, low, crit), Is.EqualTo(DiskSpaceLevel.Ok));
            Assert.That(DiskSpaceMonitor.Evaluate(low + 1, low, crit), Is.EqualTo(DiskSpaceLevel.Ok));
            Assert.That(DiskSpaceMonitor.Evaluate(low, low, crit), Is.EqualTo(DiskSpaceLevel.Low), "≤ low trips Low");
            Assert.That(DiskSpaceMonitor.Evaluate(5 * Gib, low, crit), Is.EqualTo(DiskSpaceLevel.Low));
            Assert.That(DiskSpaceMonitor.Evaluate(crit + 1, low, crit), Is.EqualTo(DiskSpaceLevel.Low));
            Assert.That(DiskSpaceMonitor.Evaluate(crit, low, crit), Is.EqualTo(DiskSpaceLevel.Critical), "≤ critical trips Critical");
            Assert.That(DiskSpaceMonitor.Evaluate(0, low, crit), Is.EqualTo(DiskSpaceLevel.Critical));
        }

        [Test]
        public void ResolveThresholdBytes_converts_valid_gib_pairs() {
            var (low, crit) = DiskSpaceMonitor.ResolveThresholdBytes(warnGb: 20, criticalGb: 5);
            Assert.That(low, Is.EqualTo(20 * Gib));
            Assert.That(crit, Is.EqualTo(5 * Gib));
        }

        [Test]
        public void ResolveThresholdBytes_falls_back_to_defaults_on_a_bad_pair() {
            var defaults = (DiskSpaceMonitor.DefaultLowBytes, DiskSpaceMonitor.DefaultCriticalBytes);
            // Inverted (critical >= warn) — Evaluate would otherwise read Critical for almost anything.
            Assert.That(DiskSpaceMonitor.ResolveThresholdBytes(2, 10), Is.EqualTo(defaults));
            // Equal is also rejected (warn must be strictly above critical).
            Assert.That(DiskSpaceMonitor.ResolveThresholdBytes(5, 5), Is.EqualTo(defaults));
            // Non-positive critical.
            Assert.That(DiskSpaceMonitor.ResolveThresholdBytes(10, 0), Is.EqualTo(defaults));
            Assert.That(DiskSpaceMonitor.ResolveThresholdBytes(10, -1), Is.EqualTo(defaults));
            // Non-positive warn (even with a "valid"-looking critical).
            Assert.That(DiskSpaceMonitor.ResolveThresholdBytes(0, 1), Is.EqualTo(defaults));
        }

        [Test]
        public void ShouldNotify_only_on_a_strictly_worse_transition() {
            // New alert when it degrades...
            Assert.That(DiskSpaceMonitor.ShouldNotify(DiskSpaceLevel.Ok, DiskSpaceLevel.Low), Is.True);
            Assert.That(DiskSpaceMonitor.ShouldNotify(DiskSpaceLevel.Low, DiskSpaceLevel.Critical), Is.True);
            Assert.That(DiskSpaceMonitor.ShouldNotify(DiskSpaceLevel.Ok, DiskSpaceLevel.Critical), Is.True);
            // ...but not on an improvement or recovery (the diagnostic still updates; the inbox doesn't pile up).
            Assert.That(DiskSpaceMonitor.ShouldNotify(DiskSpaceLevel.Critical, DiskSpaceLevel.Low), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldNotify(DiskSpaceLevel.Low, DiskSpaceLevel.Ok), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldNotify(DiskSpaceLevel.Critical, DiskSpaceLevel.Ok), Is.False);
        }

        [Test]
        public void ShouldAbortSequence_only_for_the_abort_policy() {
            Assert.That(DiskSpaceMonitor.ShouldAbortSequence("abort"), Is.True);
            Assert.That(DiskSpaceMonitor.ShouldAbortSequence("  Abort "), Is.True, "trimmed + case-insensitive");
            // The default and anything unrecognised mean warn-only (safe).
            Assert.That(DiskSpaceMonitor.ShouldAbortSequence("warn"), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldAbortSequence("pause"), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldPauseSequence(" Pause "), Is.True, "#1185 — pause is its own policy");
            Assert.That(DiskSpaceMonitor.ShouldPauseSequence("abort"), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldStopCaptures("pause"), Is.True);
            Assert.That(DiskSpaceMonitor.ShouldStopCaptures("abort"), Is.True);
            Assert.That(DiskSpaceMonitor.ShouldStopCaptures("warn"), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldAbortSequence(""), Is.False);
            Assert.That(DiskSpaceMonitor.ShouldAbortSequence(null), Is.False);
        }

        [Test]
        public void LongestPrefixRoot_picks_the_most_specific_mount() {
            // A dedicated /media mount wins over the / root for a path under it.
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot("/media/openastroara/M42/x.fits", UnixRoots),
                Is.EqualTo("/media/openastroara"));
            // A path not under the dedicated mount falls back to /.
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot("/home/astro/x.fits", UnixRoots),
                Is.EqualTo("/"));
        }

        [Test]
        public void LongestPrefixRoot_returns_null_when_no_root_matches() {
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot("/mnt/other/x.fits", DedicatedMountOnly),
                Is.Null);
        }

        [Test]
        public void LongestPrefixRoot_respects_path_component_boundaries() {
            // "/mnt/data2/..." must NOT match the shorter "/mnt/data" mount (string-prefix but not a path prefix).
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot("/mnt/data2/images/x.fits", PrefixCollisionRoots),
                Is.EqualTo("/mnt/data2"));
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot("/mnt/data/images/x.fits", PrefixCollisionRoots),
                Is.EqualTo("/mnt/data"));
        }

        [Test]
        public void LongestPrefixRoot_handles_windows_volume_roots() {
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot(@"D:\Astro\M42\x.fits", WindowsRoots),
                Is.EqualTo(@"D:\"));
        }

        [Test]
        public void LongestPrefixRoot_can_match_case_insensitively_for_windows_drive_letters() {
            // A lowercase-drive save dir ("d:\...") must still match DriveInfo's uppercase "D:\" root when the
            // caller opts into OrdinalIgnoreCase (Windows); the default Ordinal would miss it.
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot(@"d:\Astro\x.fits", WindowsRoots),
                Is.Null, "case-sensitive default does not match a lowercase drive letter");
            Assert.That(
                DiskSpaceMonitor.LongestPrefixRoot(@"d:\Astro\x.fits", WindowsRoots, System.StringComparison.OrdinalIgnoreCase),
                Is.EqualTo(@"D:\"));
        }

        // ── §29 hard-stop wiring: Critical + abort policy → halt + auto-action diagnostic + notification ──

        private static SafetyPoliciesDto SafetyWith(string onDiskSpaceCritical) =>
            new("pause_and_park", true, 10, true, 5, true, true, "skip_target", true, "pause_and_retry", 60, true,
                onDiskSpaceCritical);

        private static NotificationsSettingsDto NotificationsWith(bool onDiskSpaceLow) =>
            new(false, false, false, "", "", false, false, false, false, false, false, onDiskSpaceLow);

        [Test]
        public async Task EmitTransition_into_Critical_with_abort_policy_halts_and_records_auto_action() {
            var profile = new Mock<IProfileStore>();
            profile.Setup(p => p.GetSafetyPolicies()).Returns(SafetyWith("abort"));
            profile.Setup(p => p.GetNotificationsSettings()).Returns(NotificationsWith(onDiskSpaceLow: true));

            var sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(2);

            DiagnosticEventDto? captured = null;
            var diagnostics = new Mock<IDiagnosticsService>();
            diagnostics.Setup(d => d.ClearOpenEventsByTypeAsync(It.IsAny<string>(), It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(0);
            diagnostics.Setup(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()))
                .Callback<DiagnosticEventDto, string?, bool?, CancellationToken>((e, _, _, _) => captured = e)
                .Returns(Task.CompletedTask);

            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);

            using var monitor = new DiskSpaceMonitor(profile.Object, diagnostics.Object, notifications.Object,
                sequencer.Object, NullLogger<DiskSpaceMonitor>.Instance);

            await monitor.EmitTransitionAsync(DiskSpaceLevel.Low, DiskSpaceLevel.Critical, 1 * Gib, "/mnt/data", CancellationToken.None);

            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            Assert.That(captured, Is.Not.Null);
            Assert.That(captured!.AutoActionTaken, Is.True, "diagnostic records that it halted the sequence");
            Assert.That(captured.AutoActionDescription, Does.Contain("halted 2"));
            Assert.That(captured.Severity, Is.EqualTo(DiagnosticHealth.Red));
            // The critical "Sequence halted" notification fires (in addition to the low-disk one).
            notifications.Verify(n => n.CreateAsync(
                It.Is<NotificationDto>(d => d.Title.Contains("Sequence halted")), It.IsAny<CancellationToken>()), Times.Once);
        }

        [Test]
        public async Task EmitTransition_into_Critical_with_pause_policy_pauses_and_records_auto_action() {
            // #1185 — the pause policy: PauseActiveRunsAsync, the diagnostic's auto-action and the critical
            // "Sequence paused" notification (r1 finding: the notification was gated on the abort count).
            var profile = new Mock<IProfileStore>();
            profile.Setup(p => p.GetSafetyPolicies()).Returns(SafetyWith("pause"));
            profile.Setup(p => p.GetNotificationsSettings()).Returns(NotificationsWith(onDiskSpaceLow: false));

            var runs = new List<Guid> { Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid() };
            var sequencer = new Mock<ISequencerService>();
            sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(runs);

            DiagnosticEventDto? captured = null;
            var diagnostics = new Mock<IDiagnosticsService>();
            diagnostics.Setup(d => d.ClearOpenEventsByTypeAsync(It.IsAny<string>(), It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(0);
            diagnostics.Setup(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()))
                .Callback<DiagnosticEventDto, string?, bool?, CancellationToken>((e, _, _, _) => captured = e)
                .Returns(Task.CompletedTask);
            var posted = new List<NotificationDto>();
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((d, _) => posted.Add(d))
                .Returns(Task.CompletedTask);

            using var monitor = new DiskSpaceMonitor(profile.Object, diagnostics.Object, notifications.Object,
                sequencer.Object, NullLogger<DiskSpaceMonitor>.Instance);

            await monitor.EmitTransitionAsync(DiskSpaceLevel.Low, DiskSpaceLevel.Critical, 1 * Gib, "/mnt/data", CancellationToken.None);

            sequencer.Verify(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Once);
            sequencer.Verify(s => s.LeaveToThePerson(runs, false), Times.Once, "nothing frees the disk but a person (#2406)");
            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never, "pause never aborts");
            Assert.That(captured, Is.Not.Null);
            Assert.That(captured!.AutoActionTaken, Is.True);
            Assert.That(captured.AutoActionDescription, Does.Contain("pause paused 3"));
            // The low-disk toggle is OFF, so the only inbox entry is the pause itself — surfaced unconditionally.
            var paused = posted.Single();
            Assert.That(paused.Title, Is.EqualTo("Sequence paused — disk critically low"));
            Assert.That(paused.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(paused.Message, Does.StartWith("Paused 3 running sequence(s)").And.Contain("set to pause"));
        }

        [Test]
        public async Task EmitTransition_into_Critical_with_warn_policy_does_not_abort() {
            var profile = new Mock<IProfileStore>();
            profile.Setup(p => p.GetSafetyPolicies()).Returns(SafetyWith("warn"));
            profile.Setup(p => p.GetNotificationsSettings()).Returns(NotificationsWith(onDiskSpaceLow: false));

            var sequencer = new Mock<ISequencerService>();
            DiagnosticEventDto? captured = null;
            var diagnostics = new Mock<IDiagnosticsService>();
            diagnostics.Setup(d => d.ClearOpenEventsByTypeAsync(It.IsAny<string>(), It.IsAny<DateTimeOffset>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(0);
            diagnostics.Setup(d => d.CreateEventAsync(It.IsAny<DiagnosticEventDto>(), It.IsAny<string?>(), It.IsAny<bool?>(), It.IsAny<CancellationToken>()))
                .Callback<DiagnosticEventDto, string?, bool?, CancellationToken>((e, _, _, _) => captured = e)
                .Returns(Task.CompletedTask);
            var notifications = new Mock<INotificationService>();

            using var monitor = new DiskSpaceMonitor(profile.Object, diagnostics.Object, notifications.Object,
                sequencer.Object, NullLogger<DiskSpaceMonitor>.Instance);

            await monitor.EmitTransitionAsync(DiskSpaceLevel.Low, DiskSpaceLevel.Critical, 1 * Gib, "/mnt/data", CancellationToken.None);

            sequencer.Verify(s => s.AbortActiveRunsAsync(It.IsAny<CancellationToken>()), Times.Never);
            Assert.That(captured!.AutoActionTaken, Is.False);
        }

        // ─── §29 — the per-frame pre-capture block decision ───

        [Test]
        public void PreCapture_blocks_only_on_critical_AND_abort_or_pause_policy() {
            // Critically low + abort → block before the shutter opens.
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(1 * Gib, 10, 2, "abort"), Is.True);
            // The 'warn' default NEVER blocks — the monitor's notification path owns reporting.
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(1 * Gib, 10, 2, "warn"), Is.False);
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(1 * Gib, 10, 2, "pause"), Is.True, "#1185 — a paused run must not keep filling the disk");
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(1 * Gib, 10, 2, null), Is.False,
                "an unset/unknown policy degrades to the safe warn-only behaviour");
            // Merely LOW (not critical) never blocks even under abort.
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(5 * Gib, 10, 2, "abort"), Is.False);
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(50 * Gib, 10, 2, "abort"), Is.False);
            // A mis-set threshold pair falls back to the 10/2 defaults, same as Evaluate.
            Assert.That(DiskSpaceMonitor.PreCaptureShouldBlock(1 * Gib, 2, 10, "abort"), Is.True,
                "inverted pair -> built-in 10/2 defaults -> 1 GiB is critical");
        }
    }
}
