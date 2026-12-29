#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>Coarse free-space level for the image save volume.</summary>
    public enum DiskSpaceLevel {
        /// <summary>Plenty of room.</summary>
        Ok,
        /// <summary>Getting tight — warn (Yellow).</summary>
        Low,
        /// <summary>About to run out — critical (Red).</summary>
        Critical,
    }

    /// <summary>
    /// §29 — periodically checks free space on the configured image save volume and surfaces a §51 diagnostic
    /// (+ the §54 <c>OnDiskSpaceLow</c> notification when the user has it enabled) when it runs low, so a long
    /// unattended session doesn't silently die on a full disk. It only <em>warns</em> — it never blocks or
    /// aborts a capture, and never deletes anything. Issues are opened on a downward transition and cleared on
    /// recovery (one open issue at a time). Thresholds are absolute free space (what determines whether the next
    /// frames fit) and come from the profile's §29 storage settings (<c>MinFreeDiskWarnGb</c> /
    /// <c>MinFreeDiskCriticalGb</c>, read live each tick), falling back to 10 GiB (Low) / 2 GiB (Critical) when
    /// the stored pair is non-positive or inverted.
    /// </summary>
    public sealed partial class DiskSpaceMonitor : BackgroundService {

        public const long DefaultLowBytes = 10L * 1024 * 1024 * 1024;      // 10 GiB
        public const long DefaultCriticalBytes = 2L * 1024 * 1024 * 1024;  //  2 GiB
        public const string EventType = "storage.disk_space";

        private static readonly TimeSpan DefaultInterval = TimeSpan.FromSeconds(60);

        private readonly IProfileStore _profileStore;
        private readonly IDiagnosticsService _diagnostics;
        private readonly INotificationService _notifications;
        private readonly ISequencerService _sequencer;
        private readonly ILogger<DiskSpaceMonitor> _logger;
        private readonly TimeSpan _interval;
        private DiskSpaceLevel _last = DiskSpaceLevel.Ok;

        public DiskSpaceMonitor(
            IProfileStore profileStore,
            IDiagnosticsService diagnostics,
            INotificationService notifications,
            ISequencerService sequencer,
            ILogger<DiskSpaceMonitor> logger,
            TimeSpan? interval = null) {
            _profileStore = profileStore;
            _diagnostics = diagnostics;
            _notifications = notifications;
            _sequencer = sequencer;
            _logger = logger;
            _interval = interval ?? DefaultInterval;
        }

        /// <summary>Map free bytes to a level. Boundaries are inclusive on the low side (≤ threshold trips it).</summary>
        public static DiskSpaceLevel Evaluate(long freeBytes, long lowBytes, long criticalBytes)
            => freeBytes <= criticalBytes ? DiskSpaceLevel.Critical
             : freeBytes <= lowBytes ? DiskSpaceLevel.Low
             : DiskSpaceLevel.Ok;

        /// <summary>
        /// Convert the profile's whole-GiB warn/critical free-space thresholds to bytes. A non-positive or
        /// inverted pair (critical ≥ warn — which <see cref="Evaluate"/> would read as "Critical for almost any
        /// value", since it tests the critical arm first) is rejected in favour of the built-in 10/2 GiB
        /// defaults, so a mis-set profile degrades to sane behaviour instead of crying Critical constantly.
        /// </summary>
        public static (long LowBytes, long CriticalBytes) ResolveThresholdBytes(int warnGb, int criticalGb) {
            // Both must be ≥ 1 GiB and warn strictly above critical; otherwise fall back to the defaults.
            if (warnGb < 1 || criticalGb < 1 || warnGb <= criticalGb) {
                return (DefaultLowBytes, DefaultCriticalBytes);
            }
            const long gib = 1024L * 1024 * 1024;
            return (warnGb * gib, criticalGb * gib);
        }

        /// <summary>
        /// Whether a transition warrants a <em>new</em> low-disk notification: only when it got strictly worse
        /// (Ok→Low, Low→Critical). Recovery and a Critical→Low improvement don't notify (the user was already
        /// alerted at the worse level), so an oscillating disk doesn't pile up inbox entries. The diagnostic,
        /// by contrast, always updates to reflect the current level.
        /// </summary>
        public static bool ShouldNotify(DiskSpaceLevel previous, DiskSpaceLevel current)
            => current != DiskSpaceLevel.Ok && current > previous;

        /// <summary>
        /// Whether the §29 <c>OnDiskSpaceCritical</c> safety policy says to halt the running sequence ("abort").
        /// Anything else — including the "warn" default, "pause", an unknown value, or null — is not an abort, so
        /// a mis-set policy degrades to the safe behaviour.
        /// </summary>
        public static bool ShouldAbortSequence(string? onDiskSpaceCritical)
            => string.Equals(onDiskSpaceCritical?.Trim(), "abort", StringComparison.OrdinalIgnoreCase);

        /// <summary>#1185 — the "pause" policy: suspend the running sequence (the §35 safety pause, resumable
        /// once space is freed) instead of aborting it. Blocked on a no-op pause before; pause is real now.</summary>
        public static bool ShouldPauseSequence(string? onDiskSpaceCritical)
            => string.Equals(onDiskSpaceCritical?.Trim(), "pause", StringComparison.OrdinalIgnoreCase);

        /// <summary>Abort or pause: either way a critical volume stops new frames.</summary>
        public static bool ShouldStopCaptures(string? onDiskSpaceCritical)
            => ShouldAbortSequence(onDiskSpaceCritical) || ShouldPauseSequence(onDiskSpaceCritical);

        /// <summary>
        /// Of the mounted volume roots, the one that actually contains <paramref name="fullPath"/> — the longest
        /// root that is a prefix of the path (so a dedicated <c>/media/openastroara</c> mount wins over the
        /// <c>/</c> root). Returns null when none match (e.g. the save mount isn't present yet). Pure, so the
        /// cross-platform path→volume choice is unit-testable without real drives.
        /// </summary>
        public static string? LongestPrefixRoot(
            string fullPath, IEnumerable<string> driveRoots, StringComparison comparison = StringComparison.Ordinal) {
            string? best = null;
            var bestLen = -1;
            foreach (var root in driveRoots) {
                if (root.Length > bestLen && IsUnderRoot(fullPath, root, comparison)) {
                    best = root;
                    bestLen = root.Length;
                }
            }
            return best;
        }

        private static bool IsSeparator(char c) => c == '/' || c == '\\';

        // A prefix match only counts on a path-component boundary, so a "/mnt/data" mount doesn't swallow a
        // "/mnt/data2" path. A root that already ends on a separator ("/" or "D:\") bounds on its own; otherwise
        // the char right after the matched prefix must be a separator. Both separator styles are accepted so the
        // pure helper is deterministic across hosts (it's tested with Windows-style roots on a Unix CI box). The
        // caller picks the comparison: case-insensitive on Windows (DriveInfo uppercases "D:\" but a user's save
        // dir may be "d:\..."), case-sensitive elsewhere (POSIX paths are case-sensitive).
        private static bool IsUnderRoot(string fullPath, string root, StringComparison comparison) {
            if (root.Length == 0 || !fullPath.StartsWith(root, comparison)) {
                return false;
            }
            return fullPath.Length == root.Length
                || IsSeparator(root[^1])
                || IsSeparator(fullPath[root.Length]);
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort monitor loop: a profile read, DriveInfo probe, or diagnostics/notification write can throw arbitrary IO/driver exceptions — each tick is logged and skipped so a transient failure never tears down the daemon's hosted services.")]
        protected override async Task ExecuteAsync(CancellationToken stoppingToken) {
            // Startup reconciliation: clear any disk-space event orphaned by a prior run. We've emitted nothing
            // yet (_last == Ok), so this only touches a stale event — if the disk is still low, the first tick's
            // Ok→Low transition re-opens it; if it recovered while we were down, it stays cleared.
            try {
                await _diagnostics.ClearOpenEventsByTypeAsync(EventType, DateTimeOffset.UtcNow, stoppingToken);
            } catch (OperationCanceledException) {
                return;
            } catch (Exception ex) {
                LogCheckFailed(ex);
            }

            using var timer = new PeriodicTimer(_interval);
            while (!stoppingToken.IsCancellationRequested) {
                try {
                    await CheckOnceAsync(stoppingToken);
                } catch (OperationCanceledException) {
                    break;
                } catch (Exception ex) {
                    LogCheckFailed(ex);
                }
                try {
                    if (!await timer.WaitForNextTickAsync(stoppingToken)) {
                        break;
                    }
                } catch (OperationCanceledException) {
                    break;
                }
            }
        }

        private async Task CheckOnceAsync(CancellationToken ct) {
            var storage = _profileStore.GetStorageSettings();
            var saveDir = storage.SaveDirectory;
            if (string.IsNullOrWhiteSpace(saveDir)) {
                return;
            }
            var freeBytes = TryGetFreeBytes(saveDir);
            if (freeBytes is null) {
                return; // volume not resolvable yet (e.g. the save mount isn't attached) — don't false-alarm
            }

            // Thresholds come from the profile (live), so a settings change takes effect on the next tick.
            var (lowBytes, criticalBytes) = ResolveThresholdBytes(storage.MinFreeDiskWarnGb, storage.MinFreeDiskCriticalGb);
            var level = Evaluate(freeBytes.Value, lowBytes, criticalBytes);
            if (level == _last) {
                return; // only act on transitions, so a sustained low disk doesn't re-fire every tick
            }
            await EmitTransitionAsync(_last, level, freeBytes.Value, saveDir, ct);
            // Commit the new level only after a successful emit: if EmitTransitionAsync throws partway (e.g. the
            // clear succeeds but CreateEventAsync hits a transient DB error), _last stays put so the next tick
            // re-detects the transition and retries instead of silently swallowing it.
            _last = level;
        }

        /// <summary>§29 — the free-space decision for the per-frame pre-capture check: block the
        /// capture only when the volume is CRITICALLY low AND the profile's policy is "abort"
        /// (an exposure that can't be saved is wasted sky time). The "warn" default never blocks
        /// — the monitor's own notification path owns telling the user. Pure.</summary>
        public static bool PreCaptureShouldBlock(long freeBytes, int warnGb, int criticalGb, string? onDiskSpaceCritical) {
            var (lowBytes, criticalBytes) = ResolveThresholdBytes(warnGb, criticalGb);
            return Evaluate(freeBytes, lowBytes, criticalBytes) == DiskSpaceLevel.Critical
                && ShouldStopCaptures(onDiskSpaceCritical);
        }

        // internal (not private): the §29 per-frame pre-capture check in CameraService probes the
        // same save volume the monitor watches, with the same longest-prefix root resolution.
        /// <summary>Free + total bytes of the volume holding <paramref name="saveDir"/> —
        /// the §29 storage panel's real numbers (replaces a hardcoded placeholder).</summary>
        internal static (long Free, long Total)? TryGetSpace(string saveDir) => TryGetSpace(saveDir, StoreMountProbe.IsStoreMounted);

        /// <summary>#1231 — a save directory under the §29 store path whose disk is NOT mounted (the
        /// systemd self-bind of the empty directory, or a disk unplugged under it) has no volume to
        /// report: <c>DriveInfo</c> would hand back the ROOT disk's free space as the store's. Null,
        /// like a mount that is not there yet. A probe that cannot answer (null) trusts DriveInfo.</summary>
        internal static bool StoreEjectedFor(string fullPath, Func<bool?> storeMounted) {
            const string mount = StoreMountProbe.MountPoint;
            var underStore = fullPath == mount || fullPath.StartsWith(mount + "/", StringComparison.Ordinal);
            return underStore && storeMounted() == false;
        }

        internal static (long Free, long Total)? TryGetSpace(string saveDir, Func<bool?> storeMounted) {
            var comparison = OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
            var full = Path.GetFullPath(saveDir);
            if (StoreEjectedFor(full, storeMounted)) {
                return null;
            }
            var drives = DriveInfo.GetDrives().Where(IsReadySafe).ToList();
            var root = LongestPrefixRoot(full, drives.Select(d => d.RootDirectory.FullName), comparison);
            if (root is null) {
                return null;
            }
            try {
                var drive = drives.First(d => string.Equals(d.RootDirectory.FullName, root, comparison));
                return (drive.AvailableFreeSpace, drive.TotalSize);
            } catch (IOException) {
                return null;
            }

            static bool IsReadySafe(DriveInfo d) {
                try {
                    return d.IsReady;
                } catch (IOException) {
                    return false;
                } catch (UnauthorizedAccessException) {
                    return false;
                }
            }
        }

        internal static long? TryGetFreeBytes(string saveDir) => TryGetFreeBytes(saveDir, StoreMountProbe.IsStoreMounted);

        internal static long? TryGetFreeBytes(string saveDir, Func<bool?> storeMounted) {
            // Windows drive letters are case-insensitive (DriveInfo uppercases "D:\" but the save dir may be
            // "d:\..."); POSIX paths are case-sensitive. Match both the prefix test and the drive lookup the same way.
            var comparison = OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
            var full = Path.GetFullPath(saveDir);
            if (StoreEjectedFor(full, storeMounted)) {
                return null; // #1231 — not the root disk's number dressed up as the store's
            }
            var drives = DriveInfo.GetDrives().Where(IsReady).ToList();
            var root = LongestPrefixRoot(full, drives.Select(d => d.RootDirectory.FullName), comparison);
            if (root is null) {
                return null;
            }
            try {
                return drives.First(d => string.Equals(d.RootDirectory.FullName, root, comparison)).AvailableFreeSpace;
            } catch (IOException) {
                return null; // the volume went away between the IsReady probe and the read — honor the Try* contract
            }

            static bool IsReady(DriveInfo d) {
                try {
                    return d.IsReady;
                } catch (IOException) {
                    return false;
                }
            }
        }

        // internal (not private) so the wiring — abort or pause → diagnostic AutoActionTaken → notifications — is
        // directly testable with stubbed services, without needing a real low-disk volume.
        internal async Task EmitTransitionAsync(
            DiskSpaceLevel previous, DiskSpaceLevel level, long freeBytes, string saveDir, CancellationToken ct) {
            var now = DateTimeOffset.UtcNow;
            // Close whatever issue the previous level had opened before opening the new one — keeps a single
            // open disk-space issue and resolves it on recovery.
            await _diagnostics.ClearOpenEventsByTypeAsync(EventType, now, ct);

            var freeGb = freeBytes / (1024.0 * 1024.0 * 1024.0);
            if (level == DiskSpaceLevel.Ok) {
                LogRecovered(freeGb, saveDir);
                return;
            }

            var (health, severity, words) = level == DiskSpaceLevel.Critical
                ? (DiagnosticHealth.Red, NotificationSeverity.Critical, "critically low")
                : (DiagnosticHealth.Yellow, NotificationSeverity.Warning, "low");
            var description = $"Disk space {words}: {freeGb:F1} GB free on the image save volume ({saveDir}).";
            const string recommendedAction = "Free up space or change the save directory before capturing more frames.";
            LogLowSpace(words, previous, level, freeGb, saveDir);

            // §29 hard-stop policy: on entering Critical with OnDiskSpaceCritical=abort, halt any running
            // sequence; with =pause (#1185), suspend it — either way first, so the diagnostic below can record
            // the auto-action accurately. The "warn" default does neither.
            // `previous != Critical` keeps the gate self-contained (act only on ENTERING Critical) even though
            // CheckOnceAsync already only calls this on a level change. If the user hit Abort just before this
            // fires, abortedRuns will be 0 (the run is already Aborting) — correct: they stopped it themselves,
            // so no auto-action is recorded and no duplicate "Sequence halted" notification fires.
            var abortedRuns = 0;
            var pausedRuns = 0;
            var policy = _profileStore.GetSafetyPolicies().OnDiskSpaceCritical;
            if (level == DiskSpaceLevel.Critical && previous != DiskSpaceLevel.Critical) {
                if (ShouldAbortSequence(policy)) {
                    abortedRuns = await _sequencer.AbortActiveRunsAsync(ct);
                    if (abortedRuns > 0) {
                        LogAbortedSequences(abortedRuns, freeGb, saveDir);
                    } else {
                        LogAbortPolicyNoRuns(freeGb, saveDir);
                    }
                } else if (ShouldPauseSequence(policy)) {
                    // #1185 — the §35 safety pause: the run suspends at the next instruction boundary and
                    // the pre-capture check refuses new frames; freeing space and resuming picks it back up.
                    var paused = await _sequencer.PauseActiveRunsAsync(ct);
                    _sequencer.LeaveToThePerson(paused, alsoAdoptable: false);
                    pausedRuns = paused.Count;
                    if (pausedRuns > 0) {
                        LogPausedSequences(pausedRuns, freeGb, saveDir);
                    }
                }
            }
            var haltedRuns = abortedRuns + pausedRuns;
            var haltVerb = abortedRuns > 0 ? "abort halted" : "pause paused";

            await _diagnostics.CreateEventAsync(
                new DiagnosticEventDto(
                    Id: Guid.NewGuid(),
                    EventType: EventType,
                    Severity: health,
                    Description: description,
                    DetectedUtc: now,
                    ClearedUtc: null,
                    AutoActionTaken: haltedRuns > 0,
                    AutoActionDescription: haltedRuns > 0
                        ? $"OnDiskSpaceCritical={haltVerb} {haltedRuns} running sequence(s)."
                        : null),
                recommendedAction,
                autoCorrectible: false,
                ct);

            // The §54 inbox entry is gated on the user's OnDiskSpaceLow trigger toggle + a strictly-worse
            // transition (see ShouldNotify) so an oscillating disk doesn't accumulate entries; the diagnostic
            // above is not gated either way (it always reflects the current level).
            if (ShouldNotify(previous, level) && _profileStore.GetNotificationsSettings().OnDiskSpaceLow) {
                await _notifications.CreateAsync(
                    new NotificationDto(
                        Id: Guid.NewGuid(),
                        PostedUtc: now,
                        Severity: severity,
                        Category: NotificationCategory.Storage,
                        Title: "Low disk space",
                        Message: description,
                        Read: false,
                        Dismissed: false,
                        DismissedUtc: null,
                        Payload: null,
                        RelatedEntityType: NotificationConditions.RelatedEntityType,
                        RelatedEntityId: EventType),
                    ct);
            }

            // The abort/pause itself is surfaced unconditionally (the user explicitly opted into halting), not
            // gated on the OnDiskSpaceLow toggle.
            if (haltedRuns > 0) {
                await _notifications.CreateAsync(
                    new NotificationDto(
                        Id: Guid.NewGuid(),
                        PostedUtc: now,
                        Severity: NotificationSeverity.Critical,
                        Category: NotificationCategory.Storage,
                        Title: abortedRuns > 0 ? "Sequence halted — disk critically low" : "Sequence paused — disk critically low",
                        Message: $"{(abortedRuns > 0 ? "Aborted" : "Paused")} {haltedRuns} running sequence(s): {freeGb:F1} GB free on {saveDir} (your OnDiskSpaceCritical policy is set to {(abortedRuns > 0 ? "abort" : "pause")}).",
                        Read: false,
                        Dismissed: false,
                        DismissedUtc: null,
                        Payload: null,
                        RelatedEntityType: NotificationConditions.RelatedEntityType,
                        RelatedEntityId: EventType),
                    ct);
            }
        }

        [LoggerMessage(Level = LogLevel.Warning, Message = "Disk-space check failed; will retry next tick.")]
        private partial void LogCheckFailed(Exception ex);

        [LoggerMessage(Level = LogLevel.Information, Message = "Disk space recovered: {FreeGb} GB free on {SaveDir}.")]
        private partial void LogRecovered(double freeGb, string saveDir);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Disk space {Words} ({Previous}->{Level}): {FreeGb} GB free on {SaveDir}.")]
        private partial void LogLowSpace(string words, DiskSpaceLevel previous, DiskSpaceLevel level, double freeGb, string saveDir);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Disk critically low ({FreeGb} GB on {SaveDir}); OnDiskSpaceCritical=pause paused {Count} running sequence(s) — free space, then resume.")]
        private partial void LogPausedSequences(int count, double freeGb, string saveDir);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Disk critically low ({FreeGb} GB on {SaveDir}); OnDiskSpaceCritical=abort halted {Count} running sequence(s).")]
        private partial void LogAbortedSequences(int count, double freeGb, string saveDir);

        [LoggerMessage(Level = LogLevel.Information, Message = "Disk critically low ({FreeGb} GB on {SaveDir}); OnDiskSpaceCritical=abort, but no sequence was running to halt.")]
        private partial void LogAbortPolicyNoRuns(double freeGb, string saveDir);
    }
}
