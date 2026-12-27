#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>Outcome of a §29.1.4 helper invocation.</summary>
    public sealed record StorageConfigureResult(bool Success, string Code, string? Detail, string? MountPoint);

    public interface IStorageDeviceService {
        /// <summary>The root helper works on a drive now (a format, a check, a mount): the host must not go down.</summary>
        bool IsHelperRunning { get; }

        /// <summary>§29.1.1 — connected block devices that could hold ARA data,
        /// with the running system's own disk flagged (<c>SystemDiskLevel</c>).</summary>
        Task<IReadOnlyList<StorageDeviceDto>> ListAsync(CancellationToken ct);

        /// <summary>Mount (and optionally reformat — exFAT by default, ext4 on
        /// request) the device with this UUID at /media/openastroara through
        /// the root-run <c>configure-storage.sh</c> helper: on a packaged install
        /// via the <c>openastroara-storage@</c> unit, on a dev rig via sudo.</summary>
        Task<StorageConfigureResult> ConfigureAsync(string uuid, bool format, string? expectedLabel, string? filesystem, CancellationToken ct);

        /// <summary>Erase guard: the refusal (<c>refused</c> / <c>system_disk</c>) when the drive is
        /// an OS partition or another partition on the OS disk, null when it may be erased. It reads
        /// the same device list as <see cref="ListAsync"/>; the helper repeats the check as root.</summary>
        Task<StorageConfigureResult?> RefuseEraseOnOsDiskAsync(string uuid, CancellationToken ct);

        /// <summary>§29 user-triggered disk check: unmount → matching fsck
        /// (fsck.exfat / e2fsck) → remount. exFAT has no journal, so this is
        /// its recovery story after an unclean power cut.</summary>
        Task<StorageConfigureResult> CheckAsync(string uuid, CancellationToken ct);

        /// <summary>§29 safe removal: flush + unmount so the drive can be
        /// pulled without losing cached writes. The fstab entry stays — a
        /// replug automounts.</summary>
        Task<StorageConfigureResult> EjectAsync(string uuid, CancellationToken ct);

        /// <summary>Disk-to-disk copy: mount a second drive (never the store, never the
        /// OS partition) at <c>/media/openastroara-copy</c>, with no fstab entry. Success
        /// carries that path as <see cref="StorageConfigureResult.MountPoint"/>.</summary>
        Task<StorageConfigureResult> MountCopyTargetAsync(string uuid, CancellationToken ct);

        /// <summary>Flush and unmount the copy target so the drive can be pulled.
        /// Nothing mounted there is a success.</summary>
        Task<StorageConfigureResult> ReleaseCopyTargetAsync(CancellationToken ct);
    }

    /// <summary>#1135 — where the storage helper, its systemd template unit and the
    /// request/result exchange live. <see cref="Default"/> is the packaged layout; tests
    /// point all three at a temp directory and run the real wrapper script.</summary>
    internal sealed record StorageHelperPaths(string HelperPath, string HelperUnitTemplate, string RequestDirectory) {
        public static StorageHelperPaths Default { get; } = new(
            StorageDeviceService.DefaultHelperPath,
            StorageDeviceService.DefaultHelperUnitTemplate,
            StorageDeviceService.DefaultRequestDirectory);

        /// <summary>#1248 — the packaged layout, with the exchange directory overridable through
        /// <c>OPENASTROARA_STORAGE_EXCHANGE_DIR</c> so the composition-root test can watch the boot
        /// sweep run against a directory it owns. Unset (production) = <see cref="Default"/>.</summary>
        public static StorageHelperPaths FromEnvironment() {
            var dir = Environment.GetEnvironmentVariable(StorageDeviceService.ExchangeDirEnvVar);
            return string.IsNullOrWhiteSpace(dir) ? Default : Default with { RequestDirectory = dir };
        }
    }

    /// <summary>
    /// §29.1 storage configuration. Enumeration is a plain <c>lsblk -J</c> read
    /// (no privilege); every mutating operation runs
    /// <c>/opt/openastroara/scripts/configure-storage.sh</c> as root, so the
    /// script's own validation (system-disk refusal, filesystem check, label
    /// confirmation) can never be bypassed by the API. On a packaged install the
    /// daemon holds no privilege of its own: its unit runs with
    /// <c>NoNewPrivileges=true</c>, under which sudo refuses to run, so it
    /// writes a request file and asks systemd (over D-Bus, authorised by a
    /// polkit rule) to start <c>openastroara-storage@&lt;id&gt;.service</c>,
    /// which runs the helper and leaves a result file. A dev rig without the
    /// packaged unit falls back to the sudoers-scoped direct invocation.
    /// </summary>
    public sealed partial class StorageDeviceService : IStorageDeviceService {
        internal const string DefaultHelperPath = "/opt/openastroara/scripts/configure-storage.sh";
        internal const string MountPoint = "/media/openastroara";
        /// <summary>Where <c>--mount-copy</c> puts the copy target.</summary>
        internal const string CopyTargetPoint = "/media/openastroara-copy";
        /// <summary>Template unit installed by the .deb; its presence selects the
        /// request-file path over direct sudo.</summary>
        internal const string DefaultHelperUnitTemplate = "/etc/systemd/system/openastroara-storage@.service";
        /// <summary>Daemon-owned exchange directory (tmpfiles.d): <c>&lt;id&gt;.request</c>
        /// in, <c>&lt;id&gt;.result</c> out.</summary>
        internal const string DefaultRequestDirectory = "/run/openastroara/storage";
        internal const string ExchangeDirEnvVar = "OPENASTROARA_STORAGE_EXCHANGE_DIR";
        /// <summary>#1248 — the boot sweep leaves files younger than this alone: a daemon restart
        /// while a previous <c>openastroara-storage@</c> unit is still formatting would otherwise
        /// sweep before that unit writes its result (harmless — ids are unique — but the file then
        /// sat in tmpfs until reboot; now the next boot sweep takes it).</summary>
        internal static readonly TimeSpan SweepMinimumAge = TimeSpan.FromMinutes(5);

        private readonly ILogger logger;
        private readonly StorageHelperPaths paths;
        // #1135 — the external-command seam (lsblk/findmnt/sudo/systemctl). Tests swap it to
        // run the packaged wrapper script directly in place of `systemctl start`, so the
        // request/result round trip is exercised end to end without root or systemd.
        private readonly Func<string, string[], CancellationToken, Task<(int ExitCode, string Output)>> run;

        /// <summary>#1231 — "is a disk of its own mounted at the store path?" (null = unknown). lsblk's
        /// mountpoint column alone would call the SD-card partition the ARA store after a restart
        /// with no disk (systemd binds the empty directory into the namespace). Test seam.</summary>
        internal Func<bool?> StoreMounted { get; set; } = StoreMountProbe.IsStoreMounted;

        public StorageDeviceService(ILogger<StorageDeviceService> logger)
            : this(logger, StorageHelperPaths.FromEnvironment(), null) {
        }

        internal StorageDeviceService(ILogger<StorageDeviceService> logger, StorageHelperPaths paths,
                Func<string, string[], CancellationToken, Task<(int ExitCode, string Output)>>? run) {
            this.logger = logger;
            this.paths = paths;
            this.run = run ?? RunAsync;
            if (!string.Equals(paths.RequestDirectory, DefaultRequestDirectory, StringComparison.Ordinal)
                    && File.Exists(paths.HelperUnitTemplate)) {
                // #1248 r1 — the root unit still reads /run/openastroara/storage: with the exchange
                // directory moved on a packaged install every request would time out silently.
                LogExchangeDirectoryOverridden(logger, paths.RequestDirectory, DefaultRequestDirectory);
            }
            SweepStaleExchangeFiles();
        }

        internal string HelperPath => paths.HelperPath;
        internal string HelperUnitTemplate => paths.HelperUnitTemplate;
        internal string RequestDirectory => paths.RequestDirectory;

        /// <summary>
        /// #1135 — startup sweep of the exchange directory. Every request carries a fresh id and
        /// the daemon deletes its own pair after the round trip, so anything still there belongs
        /// to a request the daemon no longer awaits: a request cancelled mid-configure deleted a
        /// result that did not exist yet, and the wrapper's later rename left <c>&lt;id&gt;.result</c>
        /// in tmpfs until reboot; a request file without a unit run behind it (a crash between
        /// the write and the start) would otherwise sit there too. The directory is tmpfs, so
        /// the sweep is cheap and only runs when it exists. Internal for direct testing.
        /// </summary>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort startup housekeeping of the daemon's own tmpfs exchange; an unreadable directory or a file that vanished mid-sweep must never fail service construction (log-and-continue boundary).")]
        internal int SweepStaleExchangeFiles() {
            if (!Directory.Exists(paths.RequestDirectory)) {
                return 0;
            }
            var swept = 0;
            try {
                foreach (var file in Directory.EnumerateFiles(paths.RequestDirectory)) {
                    var ext = Path.GetExtension(file);
                    if (ext is not (".request" or ".result")) {
                        continue; // not ours — the directory is tmpfiles.d-owned, but stay narrow
                    }
                    if (DateTime.UtcNow - File.GetLastWriteTimeUtc(file) < SweepMinimumAge) {
                        continue; // a unit from before the restart may still be writing its result
                    }
                    try {
                        File.Delete(file);
                        swept++;
                    } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
                        LogStaleExchangeFileKept(logger, file, ex.Message);
                    }
                }
            } catch (Exception ex) {
                LogStaleExchangeSweepFailed(logger, ex);
                return swept;
            }
            if (swept > 0) {
                LogStaleExchangeSwept(logger, swept, paths.RequestDirectory);
            }
            return swept;
        }

        public async Task<IReadOnlyList<StorageDeviceDto>> ListAsync(CancellationToken ct) {
            if (!OperatingSystem.IsLinux()) {
                return [];
            }
            var json = await RunCaptureAsync("lsblk",
                ["-J", "-b", "-o", "NAME,PATH,UUID,SIZE,MOUNTPOINT,LABEL,FSTYPE,TYPE,RM,TRAN,PKNAME,MODEL"], ct)
                .ConfigureAwait(false);
            if (string.IsNullOrWhiteSpace(json)) {
                return [];
            }
            var systemDisks = await SystemDisksAsync(ct).ConfigureAwait(false);
            // #1231 — a probe that cannot answer (null) leaves lsblk's word standing.
            var storeMounted = StoreMounted() != false;
            try {
                return ParseDevices(json, systemDisks, storeMounted);
            } catch (JsonException ex) {
                LogEnumerateFailed(logger, ex);
                return [];
            }
        }

        /// <summary>Pure: lsblk's JSON → the candidate list. <paramref name="storeMounted"/> is the
        /// probe's verdict on the store path (#1231); without it the root partition reads as the
        /// ARA store after a restart with no disk. Internal for the unit tests (the OS guard in
        /// <see cref="ListAsync"/> keeps the live path Linux-only).</summary>
        internal static IReadOnlyList<StorageDeviceDto> ParseDevices(string json, IReadOnlySet<string> systemDisks, bool storeMounted,
                Func<string, string?>? readSysfs = null) {
            readSysfs ??= ReadSysfs;
            var devices = new List<StorageDeviceDto>();
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("blockdevices", out var roots)) {
                return [];
            }
            foreach (var disk in roots.EnumerateArray()) {
                Collect(disk, parentModel: Text(disk, "model"), systemDisks, storeMounted, readSysfs, devices);
            }
            return devices;
        }

        private static void Collect(JsonElement node, string? parentModel,
                IReadOnlySet<string> systemDisks, bool storeMounted, Func<string, string?> readSysfs, List<StorageDeviceDto> into) {
            var type = Text(node, "type");
            var path = Text(node, "path");
            var name = Text(node, "name");

            if (node.TryGetProperty("children", out var children) && children.ValueKind == JsonValueKind.Array) {
                foreach (var child in children.EnumerateArray()) {
                    Collect(child, parentModel ?? Text(node, "model"), systemDisks, storeMounted, readSysfs, into);
                }
                // A disk with partitions is never itself a candidate — the
                // partitions are what get mounted.
                if (type == "disk") {
                    return;
                }
            }
            if (type is not ("part" or "disk") || string.IsNullOrEmpty(path)) {
                return;
            }
            // Noise the user must never be offered: loop/zram pseudo-devices,
            // eMMC hardware boot partitions, and empty card-reader slots (a
            // reader with no card enumerates as a real 0-byte disk).
            if (name.StartsWith("loop", StringComparison.Ordinal)
                || name.StartsWith("zram", StringComparison.Ordinal)
                || name.Contains("boot0", StringComparison.Ordinal)
                || name.Contains("boot1", StringComparison.Ordinal)) {
                return;
            }
            var size = Number(node, "size");
            // 1 GB floor: below that it is a firmware/boot artifact, not a store.
            if (size is null or < 1_000_000_000) {
                return;
            }
            var parent = Text(node, "pkname");
            // The set holds the OS partitions and their ancestors; a partition whose parent disk is in it,
            // and that is not itself in it, is another partition on the OS disk.
            var level = systemDisks.Contains(path) ? SystemLevelOsPartition
                : !string.IsNullOrEmpty(parent) && systemDisks.Contains("/dev/" + parent) ? SystemLevelOsDiskData
                : SystemLevelNone;
            var tran = NullIfEmpty(Text(node, "tran"));

            into.Add(new StorageDeviceDto(
                Path: path,
                Uuid: NullIfEmpty(Text(node, "uuid")),
                Label: NullIfEmpty(Text(node, "label")),
                Model: NullIfEmpty(parentModel ?? Text(node, "model")),
                FileSystem: NullIfEmpty(Text(node, "fstype")),
                SizeBytes: size,
                MountPoint: NullIfEmpty(Text(node, "mountpoint")),
                Removable: Bool(node, "rm"),
                Transport: tran,
                IsSystemDisk: level != SystemLevelNone,
                // #1231 — the mountpoint column AND the probe: after a restart with no disk the root
                // partition shows the store path (systemd's self-bind) and must not be offered as the store.
                IsAraStore: storeMounted && string.Equals(Text(node, "mountpoint"), MountPoint, StringComparison.Ordinal),
                SystemDiskLevel: level,
                MediaKind: ProbeMedia(tran, type == "disk" ? name : parent, readSysfs)));
        }

        internal const string SystemLevelNone = "none";
        internal const string SystemLevelOsPartition = "os_partition";
        internal const string SystemLevelOsDiskData = "os_disk_data";

        private static string? ReadSysfs(string path) {
            try {
                return File.ReadAllText(path);
            } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
                return null;
            }
        }

        /// <summary>Media kind of a disk: sysfs <c>device/type</c> says "SD" or "MMC" (eMMC),
        /// lsblk's transport says NVMe; anything else, or a read failure, is "unknown".</summary>
        internal static string ProbeMedia(string? transport, string? disk, Func<string, string?> readSysfs) {
            if (string.Equals(transport, "nvme", StringComparison.OrdinalIgnoreCase)) {
                return "nvme";
            }
            if (string.IsNullOrEmpty(disk) || disk.Contains('/', StringComparison.Ordinal) || disk.Contains("..", StringComparison.Ordinal)) {
                return "unknown";
            }
            return readSysfs($"/sys/block/{disk}/device/type")?.Trim() switch {
                "SD" => "sd",
                "MMC" => "emmc",
                _ => "unknown",
            };
        }

        public async Task<StorageConfigureResult?> RefuseEraseOnOsDiskAsync(string uuid, CancellationToken ct) {
            // Any, not the first match: two drives can share a UUID (a cloned card).
            var onOsDisk = (await ListAsync(ct).ConfigureAwait(false)).Any(d => d.IsSystemDisk &&
                (string.Equals(d.Uuid, uuid, StringComparison.OrdinalIgnoreCase) || string.Equals(d.Path, uuid, StringComparison.Ordinal)));
            return onOsDisk ? new StorageConfigureResult(false, "refused", "system_disk", null) : null;
        }

        /// <summary>
        /// The OS-partition set: the partitions carrying / or /boot* plus every ancestor
        /// (partition → md/LVM/dm-crypt → physical disk, up to 8 hops). <see cref="ParseDevices"/>
        /// reads it in two levels: a device in the set is an OS partition, any other partition whose
        /// parent disk is in the set is OS-disk data (erase refused, mount allowed).
        /// Keep in lock-step with the helper's refuse_if_os_partition (set) and
        /// refuse_if_os_disk (base disk): a miss here offers the system disk for format.
        /// </summary>
        private async Task<IReadOnlySet<string>> SystemDisksAsync(CancellationToken ct) {
            var set = new HashSet<string>(StringComparer.Ordinal);
            foreach (var target in new[] { "/", "/boot", "/boot/firmware" }) {
                var source = (await RunCaptureAsync("findmnt", ["-no", "SOURCE", target], ct).ConfigureAwait(false))?.Trim();
                if (string.IsNullOrEmpty(source)) {
                    continue;
                }
                set.Add(source);
                // Walk partition → md/LVM/dm-crypt → disk; bounded in case a
                // cyclic PKNAME answer ever appears.
                var node = source;
                for (var hop = 0; hop < 8; hop++) {
                    var parent = (await RunCaptureAsync("lsblk", ["-no", "PKNAME", node], ct).ConfigureAwait(false))
                        ?.Trim().Split('\n')[0].Trim();
                    if (string.IsNullOrEmpty(parent)) {
                        break;
                    }
                    node = "/dev/" + parent;
                    if (!set.Add(node)) {
                        break;
                    }
                }
            }
            return set;
        }

        public async Task<StorageConfigureResult> ConfigureAsync(string uuid, bool format, string? expectedLabel, string? filesystem, CancellationToken ct) {
            ArgumentException.ThrowIfNullOrWhiteSpace(uuid);
            if (!OperatingSystem.IsLinux()) {
                return new StorageConfigureResult(false, "unsupported_platform", "Storage configuration is Linux-only.", null);
            }
            if (!File.Exists(HelperPath)) {
                return new StorageConfigureResult(false, "helper_missing",
                    $"{HelperPath} is not installed — reinstall the openastroara-server package.", null);
            }
            // exFAT is the take-the-drive-home default; ext4 the rig-resident
            // option. Anything else never reaches a command line.
            var fs = filesystem ?? "exfat";
            if (fs is not ("exfat" or "ext4")) {
                return new StorageConfigureResult(false, "bad_filesystem",
                    "Filesystem must be exfat or ext4.", null);
            }
            // An empty confirm label is legal only for the format path of a
            // drive with no label to retype — the helper still refuses unless
            // the drive's actual label is equally empty, so the retype gate
            // stays real for every labeled drive.
            if (format && expectedLabel is null) {
                return new StorageConfigureResult(false, "label_required",
                    "Reformatting requires the drive's current label as confirmation.", null);
            }
            // The request file is newline-delimited (one helper argument per
            // line), so a label carrying a line break would split into extra
            // arguments: a trailing "\n" would pass the retype gate as the bare
            // label, and a run of them trips the wrapper's argument cap into an
            // opaque failure. Not reachable from the client's single-line field.
            if (!IsSingleLine(expectedLabel)) {
                return new StorageConfigureResult(false, "bad_label",
                    "The confirmation label cannot contain line breaks.", null);
            }
            // The identifier is a filesystem UUID (strictly hex-and-dashes)
            // or, for a brand-new blank disk that has no filesystem yet, a
            // /dev/ node path. Anything else never matches a device — reject
            // it before it reaches a command line.
            if (!UuidShape().IsMatch(uuid) && !DevPathShape().IsMatch(uuid)) {
                return new StorageConfigureResult(false, "bad_uuid",
                    "That does not look like a filesystem UUID or device path.", null);
            }
            // Arguments are argv-passed one element each (no shell, no
            // re-splitting), and the helper re-validates everything it is
            // told — the API cannot talk it past its own checks.
            string[] args = format
                ? ["--format", "--fs", fs, uuid, expectedLabel!]
                : [uuid];
            var (exitCode, output) = await RunHelperAsync(args, ct).ConfigureAwait(false);
            var text = output.Trim();
            if (exitCode == 0) {
                LogConfigured(logger, uuid, format);
                return new StorageConfigureResult(true, "ok", text, MountPoint);
            }
            // "ERROR: <code> [detail]" — surface the code verbatim so the client
            // can branch (not_ext4 → offer the reformat path, etc.).
            var parts = text.StartsWith("ERROR:", StringComparison.Ordinal)
                ? text["ERROR:".Length..].Trim().Split(' ', 2)
                : [exitCode == 9 ? "usage" : "helper_failed", text];
            var code = parts[0];
            var detail = parts.Length > 1 ? parts[1] : null;
            LogConfigureFailed(logger, uuid, code, detail ?? string.Empty);
            return new StorageConfigureResult(false, code, detail, null);
        }

        public async Task<StorageConfigureResult> CheckAsync(string uuid, CancellationToken ct) {
            ArgumentException.ThrowIfNullOrWhiteSpace(uuid);
            if (!OperatingSystem.IsLinux()) {
                return new StorageConfigureResult(false, "unsupported_platform", "Storage checks are Linux-only.", null);
            }
            if (!File.Exists(HelperPath)) {
                return new StorageConfigureResult(false, "helper_missing",
                    $"{HelperPath} is not installed — reinstall the openastroara-server package.", null);
            }
            if (!UuidShape().IsMatch(uuid)) {
                return new StorageConfigureResult(false, "bad_uuid",
                    "That does not look like a filesystem UUID.", null);
            }
            var (exitCode, output) = await RunHelperAsync(["--check", uuid], ct).ConfigureAwait(false);
            var result = ParseCheckResult(exitCode, output);
            if (result.Success) {
                LogChecked(logger, uuid, result.Detail ?? string.Empty);
            } else {
                LogCheckFailed(logger, uuid, result.Code, result.Detail ?? string.Empty);
            }
            return result;
        }

        /// <summary>Pure: the helper's <c>--check</c> answer → the result. "OK &lt;where&gt; checked
        /// clean|repaired": the last word says whether fsck fixed anything, and the mount point is
        /// reported only when the store was remounted. A disk that is not the store is checked and
        /// left unmounted, and the helper then names the device instead.</summary>
        internal static StorageConfigureResult ParseCheckResult(int exitCode, string output) {
            var text = output.Trim();
            if (exitCode == 0) {
                var repaired = text.EndsWith("repaired", StringComparison.Ordinal);
                var remounted = text.StartsWith("OK " + MountPoint + " ", StringComparison.Ordinal);
                return new StorageConfigureResult(true, repaired ? "repaired" : "clean", text, remounted ? MountPoint : null);
            }
            var (code, detail) = HelperError(exitCode, text);
            return new StorageConfigureResult(false, code, detail, null);
        }

        public async Task<StorageConfigureResult> EjectAsync(string uuid, CancellationToken ct) {
            ArgumentException.ThrowIfNullOrWhiteSpace(uuid);
            if (!OperatingSystem.IsLinux()) {
                return new StorageConfigureResult(false, "unsupported_platform", "Storage eject is Linux-only.", null);
            }
            if (!File.Exists(HelperPath)) {
                return new StorageConfigureResult(false, "helper_missing",
                    $"{HelperPath} is not installed — reinstall the openastroara-server package.", null);
            }
            if (!UuidShape().IsMatch(uuid)) {
                return new StorageConfigureResult(false, "bad_uuid",
                    "That does not look like a filesystem UUID.", null);
            }
            var (exitCode, output) = await RunHelperAsync(["--eject", uuid], ct).ConfigureAwait(false);
            var text = output.Trim();
            if (exitCode == 0) {
                LogEjected(logger, uuid);
                return new StorageConfigureResult(true, "ejected", text, null);
            }
            var parts = text.StartsWith("ERROR:", StringComparison.Ordinal)
                ? text["ERROR:".Length..].Trim().Split(' ', 2)
                : [exitCode == 9 ? "usage" : "helper_failed", text];
            LogEjectFailed(logger, uuid, parts[0], parts.Length > 1 ? parts[1] : string.Empty);
            return new StorageConfigureResult(false, parts[0], parts.Length > 1 ? parts[1] : null, null);
        }

        public async Task<StorageConfigureResult> MountCopyTargetAsync(string uuid, CancellationToken ct) {
            ArgumentException.ThrowIfNullOrWhiteSpace(uuid);
            if (!OperatingSystem.IsLinux()) {
                return new StorageConfigureResult(false, "unsupported_platform", "Disk-to-disk copy is Linux-only.", null);
            }
            if (!File.Exists(HelperPath)) {
                return new StorageConfigureResult(false, "helper_missing",
                    $"{HelperPath} is not installed — reinstall the openastroara-server package.", null);
            }
            if (!UuidShape().IsMatch(uuid)) {
                return new StorageConfigureResult(false, "bad_uuid",
                    "That does not look like a filesystem UUID.", null);
            }
            var (exitCode, output) = await RunHelperAsync(["--mount-copy", uuid], ct).ConfigureAwait(false);
            var text = output.Trim();
            if (exitCode == 0) {
                LogCopyTargetMounted(logger, uuid);
                return new StorageConfigureResult(true, "ok", text, CopyTargetPoint);
            }
            var (code, detail) = HelperError(exitCode, text);
            LogCopyTargetFailed(logger, uuid, code, detail ?? string.Empty);
            return new StorageConfigureResult(false, code, detail, null);
        }

        public async Task<StorageConfigureResult> ReleaseCopyTargetAsync(CancellationToken ct) {
            if (!OperatingSystem.IsLinux()) {
                return new StorageConfigureResult(true, "released", null, null);
            }
            if (!File.Exists(HelperPath)) {
                return new StorageConfigureResult(false, "helper_missing",
                    $"{HelperPath} is not installed — reinstall the openastroara-server package.", null);
            }
            var (exitCode, output) = await RunHelperAsync(["--unmount-copy"], ct).ConfigureAwait(false);
            var text = output.Trim();
            if (exitCode == 0) {
                return new StorageConfigureResult(true, "released", text, null);
            }
            var (code, detail) = HelperError(exitCode, text);
            LogCopyTargetFailed(logger, "(release)", code, detail ?? string.Empty);
            return new StorageConfigureResult(false, code, detail, null);
        }

        /// <summary>"ERROR: &lt;code&gt; [detail]" → (code, detail); anything else is
        /// usage (exit 9) or an opaque helper failure carrying the whole text.</summary>
        private static (string Code, string? Detail) HelperError(int exitCode, string text) {
            if (!text.StartsWith("ERROR:", StringComparison.Ordinal)) {
                return (exitCode == 9 ? "usage" : "helper_failed", text);
            }
            var parts = text["ERROR:".Length..].Trim().Split(' ', 2);
            return (parts[0], parts.Length > 1 ? parts[1] : null);
        }

        [LoggerMessage(Level = LogLevel.Information, Message = "Copy target {Uuid} mounted at " + CopyTargetPoint + ".")]
        private static partial void LogCopyTargetMounted(ILogger logger, string uuid);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Copy target {Uuid}: {Code} {Detail}.")]
        private static partial void LogCopyTargetFailed(ILogger logger, string uuid, string code, string detail);

        [LoggerMessage(Level = LogLevel.Information, Message = "Storage drive {Uuid} ejected (safe to remove).")]
        private static partial void LogEjected(ILogger logger, string uuid);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Storage eject for UUID {Uuid} failed: {Code} {Detail}.")]
        private static partial void LogEjectFailed(ILogger logger, string uuid, string code, string detail);

        [LoggerMessage(Level = LogLevel.Information, Message = "Storage check for UUID {Uuid}: {Outcome}.")]
        private static partial void LogChecked(ILogger logger, string uuid, string outcome);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Storage check for UUID {Uuid} failed: {Code} {Detail}.")]
        private static partial void LogCheckFailed(ILogger logger, string uuid, string code, string detail);

        private static string Text(JsonElement node, string property) =>
            node.TryGetProperty(property, out var v) && v.ValueKind == JsonValueKind.String
                ? v.GetString() ?? string.Empty
                : string.Empty;

        private static long? Number(JsonElement node, string property) =>
            node.TryGetProperty(property, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt64(out var n)
                ? n
                : null;

        private static bool Bool(JsonElement node, string property) =>
            node.TryGetProperty(property, out var v) && v.ValueKind == JsonValueKind.True;

        private static string? NullIfEmpty(string value) => string.IsNullOrEmpty(value) ? null : value;

        /// <summary>
        /// Runs <see cref="HelperPath"/> as root with <paramref name="helperArgs"/>
        /// and returns the helper's exit code and output. Packaged install: request
        /// file → <c>systemctl start openastroara-storage@&lt;id&gt;.service</c> →
        /// result file (see <see cref="ParseHelperResult"/> for its shape). The
        /// unit itself always exits 0 once it has written a result, so a missing
        /// result means the request never ran (polkit refused, unit not loaded)
        /// and systemctl's own stderr is the best diagnostic. Dev rig with no
        /// packaged unit: <c>sudo -n</c> directly, as before.
        /// </summary>
        internal async Task<(int ExitCode, string Output)> RunHelperAsync(string[] helperArgs, CancellationToken ct) {
            if (!File.Exists(HelperUnitTemplate)) {
                return await RunToItsEndAsync("sudo", ["-n", HelperPath, .. helperArgs], ct).ConfigureAwait(false);
            }
            // The packaged unit is present, so this IS a packaged install and sudo
            // is dead under NoNewPrivileges: a missing exchange directory (cleared
            // /run, edited tmpfiles config) is repaired here when possible and is
            // otherwise a typed, diagnosable failure, never a silent sudo fallback.
            if (!Directory.Exists(RequestDirectory)) {
                try {
                    Directory.CreateDirectory(RequestDirectory);
                } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
                    return (-1, $"ERROR: exchange_missing {RequestDirectory} is missing and could not be created ({ex.Message}); run systemd-tmpfiles --create");
                }
            }
            var id = Guid.NewGuid().ToString("N");
            var requestPath = Path.Combine(RequestDirectory, id + ".request");
            var resultPath = Path.Combine(RequestDirectory, id + ".result");
            try {
                // One argument per line; the wrapper rebuilds argv from it. An
                // empty confirm label must survive as an empty line.
                await File.WriteAllTextAsync(requestPath, string.Join('\n', helperArgs) + "\n", ct).ConfigureAwait(false);
                var (exitCode, output) = await RunToItsEndAsync("systemctl", [Systemctl.NoAskPassword, "start", $"openastroara-storage@{id}.service"], ct).ConfigureAwait(false);
                if (!File.Exists(resultPath)) {
                    return (exitCode == 0 ? -1 : exitCode,
                        string.IsNullOrWhiteSpace(output) ? "storage helper unit produced no result" : output);
                }
                return ParseHelperResult(await File.ReadAllTextAsync(resultPath, ct).ConfigureAwait(false));
            } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
                // An unwritable or unreadable exchange directory (root-owned after a
                // hand-edited tmpfiles config, tmpfs full) is a helper failure like
                // any other: typed result, not a 500 out of the request pipeline.
                return (-1, $"storage request exchange failed: {ex.Message}");
            } finally {
                TryDelete(requestPath);
                TryDelete(resultPath);
            }
        }

        private int helpersRunning;

        public bool IsHelperRunning => Volatile.Read(ref helpersRunning) > 0;

        /// <summary>A cancelled request stops waiting, but the root helper goes on: it counts as running until it ends.</summary>
        private Task<(int ExitCode, string Output)> RunToItsEndAsync(string file, string[] args, CancellationToken ct) {
            return CountedAsync().WaitAsync(ct);

            async Task<(int, string)> CountedAsync() {
                Interlocked.Increment(ref helpersRunning);
                try {
                    return await run(file, args, CancellationToken.None).ConfigureAwait(false);
                } finally {
                    Interlocked.Decrement(ref helpersRunning);
                }
            }
        }

        /// <summary>
        /// Result file shape written by storage-request.sh: first line is the
        /// helper's exit code, the rest is its combined output. A malformed first
        /// line is reported as exit -1 with the whole text as output rather than
        /// being mistaken for success.
        /// </summary>
        internal static (int ExitCode, string Output) ParseHelperResult(string text) {
            var newline = text.IndexOf('\n', StringComparison.Ordinal);
            var first = (newline < 0 ? text : text[..newline]).Trim();
            var rest = newline < 0 ? string.Empty : text[(newline + 1)..];
            return int.TryParse(first, NumberStyles.Integer, CultureInfo.InvariantCulture, out var code)
                ? (code, rest)
                : (-1, text);
        }

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort cleanup of the request/result exchange files; a leftover file is harmless (unique id per request) and must never mask the helper's real outcome.")]
        private static void TryDelete(string path) {
            try {
                File.Delete(path);
            } catch (Exception) {
                // Intentionally swallowed — see justification.
            }
        }

        private async Task<string?> RunCaptureAsync(string file, string[] args, CancellationToken ct) {
            var (exitCode, output) = await run(file, args, ct).ConfigureAwait(false);
            return exitCode == 0 ? output : null;
        }

        /// <summary>True when <paramref name="value"/> can travel as one line of
        /// the request file (no CR or LF); null is the "no label" case.</summary>
        internal static bool IsSingleLine(string? value) =>
            value is null || value.AsSpan().IndexOfAny('\n', '\r') < 0;

        // \z, not $: $ also matches before a single trailing newline, which
        // would let "ABCD-1234\n" through and split it into two request lines.
        [System.Text.RegularExpressions.GeneratedRegex(@"^[0-9A-Fa-f-]{1,64}\z")]
        internal static partial System.Text.RegularExpressions.Regex UuidShape();

        [System.Text.RegularExpressions.GeneratedRegex(@"^/dev/[A-Za-z0-9]{1,32}\z")]
        internal static partial System.Text.RegularExpressions.Regex DevPathShape();

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Probing external tools is best-effort: a missing/failing lsblk|findmnt|sudo must degrade to 'no devices' or a typed failure result, never crash the request. Log-and-recover boundary.")]
        private static async Task<(int ExitCode, string Output)> RunAsync(string file, string[] args, CancellationToken ct) {
            try {
                var info = new ProcessStartInfo(file) {
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                };
                foreach (var a in args) {
                    info.ArgumentList.Add(a);
                }
                using var process = Process.Start(info);
                if (process is null) {
                    return (-1, string.Empty);
                }
                // Read both pipes before waiting (and concurrently with each
                // other): a full pipe would otherwise deadlock the wait.
                var stdoutTask = process.StandardOutput.ReadToEndAsync(ct);
                var stderrTask = process.StandardError.ReadToEndAsync(ct);
                var stdout = await stdoutTask.ConfigureAwait(false);
                var stderr = await stderrTask.ConfigureAwait(false);
                await process.WaitForExitAsync(ct).ConfigureAwait(false);
                // The helper reports its own failures on stdout ("ERROR: …").
                // Anything failing BEFORE that handling (missing binary,
                // sudoers misconfiguration) speaks only on stderr — surface
                // it rather than collapsing to a bare helper_failed.
                var output = stdout;
                if (process.ExitCode != 0 && string.IsNullOrWhiteSpace(stdout)) {
                    output = stderr;
                }
                return (process.ExitCode, output);
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception) {
                return (-1, string.Empty);
            }
        }

        [LoggerMessage(Level = LogLevel.Warning, Message = "Enumerating storage devices failed.")]
        private static partial void LogEnumerateFailed(ILogger logger, Exception ex);

        [LoggerMessage(Level = LogLevel.Information, Message = "Storage configured for UUID {Uuid} (format={Format}).")]
        private static partial void LogConfigured(ILogger logger, string uuid, bool format);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Storage configure for UUID {Uuid} failed: {Code} {Detail}.")]
        private static partial void LogConfigureFailed(ILogger logger, string uuid, string code, string detail);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Storage exchange directory is {Directory} (OPENASTROARA_STORAGE_EXCHANGE_DIR), but the root helper unit reads {Default}: storage requests will time out. This override is for tests.")]
        private static partial void LogExchangeDirectoryOverridden(ILogger logger, string directory, string @default);

        [LoggerMessage(Level = LogLevel.Information, Message = "Storage exchange: swept {Count} stale request/result file(s) from {Directory} (#1135).")]
        private static partial void LogStaleExchangeSwept(ILogger logger, int count, string directory);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Storage exchange: could not remove stale file {File}: {Reason}.")]
        private static partial void LogStaleExchangeFileKept(ILogger logger, string file, string reason);

        [LoggerMessage(Level = LogLevel.Warning, Message = "Storage exchange: startup sweep failed.")]
        private static partial void LogStaleExchangeSweepFailed(ILogger logger, Exception ex);
    }
}
