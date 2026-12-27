#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §52.1 — remembers the last device a user connected per device type so the
/// daemon can re-establish it on boot (see <see cref="EquipmentAutoConnectService"/>).
/// The client's device selection is in-memory only, and the daemon's connection
/// state is in-memory only, so nothing else survives a restart; this store is the
/// missing link that lets auto-connect-on-boot know <em>which</em> device to talk to.
/// </summary>
public interface IEquipmentSelectionStore {
    /// <summary>Record (upsert) the device most recently connected. Single-instance types keep one
    /// entry per group (newest wins; FlatDevice and CoverCalibrator are one group);
    /// <see cref="DeviceType.Switch"/> is multi-instance so each switch is remembered independently
    /// (keyed by its endpoint). Best-effort: a write failure is
    /// logged and swallowed so it never fails the connect that triggered it.</summary>
    Task RememberAsync(DiscoveredDeviceDto device, CancellationToken ct);

    /// <summary>Every remembered device — one per single-instance group (the later entry in file
    /// order when an older file holds two), plus each remembered switch.
    /// Each entry carries its own <see cref="DiscoveredDeviceDto.Type"/> and Alpaca device number.
    /// Empty when nothing has been connected yet.</summary>
    Task<IReadOnlyList<DiscoveredDeviceDto>> GetAllAsync(CancellationToken ct);

    /// <summary>What <see cref="GetAllAsync"/> returns, with the profile it belongs to, for a reader that must tell "no
    /// devices" from "could not be read".</summary>
    /// <exception cref="RememberedEquipmentUnreadableException">The list exists and cannot be read.</exception>
    Task<RememberedEquipmentDto> ReadRememberedAsync(CancellationToken ct);

    /// <summary>Drop every remembered entry for <paramref name="type"/> (all switches for
    /// <see cref="DeviceType.Switch"/>; FlatDevice and CoverCalibrator count as one group).
    /// Lets a client clear a stale selection — e.g. hardware the user no longer has — so
    /// auto-connect-on-boot stops attempting (and erroring on) it. Idempotent: returns the
    /// number of entries removed (0 when nothing was remembered).</summary>
    Task<int> ForgetAsync(DeviceType type, CancellationToken ct);

    /// <summary>Drop the remembered entry for ONE switch (by its Alpaca UniqueId) so removing a
    /// stuck switch also stops auto-connect-on-boot resurrecting it. Idempotent; returns the
    /// number of entries removed.</summary>
    Task<int> ForgetSwitchAsync(string uniqueId, CancellationToken ct);

    /// <summary>Replace the entry remembered at <paramref name="from"/>'s endpoint with <paramref name="moved"/>
    /// in one write: a device found at a new address (its own bridge, as localhost) drops only the old
    /// address's entry, never another server's device that shares its UniqueId. Best-effort like
    /// <see cref="RememberAsync"/>.</summary>
    Task RelocateAsync(DiscoveredDeviceDto from, DiscoveredDeviceDto moved, CancellationToken ct);
}

/// <summary>The active profile's list of remembered devices exists and cannot be read (damaged, or no access).</summary>
public sealed class RememberedEquipmentUnreadableException : Exception {
    public RememberedEquipmentUnreadableException() : this("The list of remembered devices could not be read.") { }
    public RememberedEquipmentUnreadableException(string message) : base(message) { }
    public RememberedEquipmentUnreadableException(string message, Exception inner) : base(message, inner) { }
}

/// <summary>
/// File-backed <see cref="IEquipmentSelectionStore"/>: one file per profile (#1710) under
/// <c>{profileDir}/profiles</c>, reading and writing the active profile's, mapping a per-device key → the last <see cref="DiscoveredDeviceDto"/> connected for it
/// (device-type name for single-instance types, one entry per group; <c>Switch:{endpoint}</c> per switch).
/// Writes are atomic (temp file + rename) and serialized by a semaphore so two concurrent connects
/// can't tear the file. Mirrors the <see cref="ClientSettingsService"/> persistence pattern.
/// </summary>
public sealed partial class EquipmentSelectionStore : IEquipmentSelectionStore, IDisposable {

    internal const string FileName = "equipment-selection.json";

    /// <summary>The file holding one profile's remembered devices, beside that profile's own file.</summary>
    internal static string ProfileFile(string profilesDir, Guid id) => Path.Combine(profilesDir, $"{id:N}.equipment.json");

    private static readonly JsonSerializerOptions JsonOptions = new() {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() },
    };

    // The server-wide file: today's home only while no profile exists; otherwise migrated away.
    private readonly string _legacyPath;
    private readonly string _profilesDir;
    private readonly Func<Guid?>? _activeProfile;
    private readonly ILogger<EquipmentSelectionStore> _logger;
    private readonly SemaphoreSlim _gate = new(1, 1);

    // "Is this address this machine?" — injectable so the store's localhost rule is testable on any box.
    // Null: the real machine, its name and addresses read once per store operation.
    private readonly Func<string?, bool>? _isThisMachine;

    public EquipmentSelectionStore(string profileDir, ILogger<EquipmentSelectionStore> logger, Func<string?, bool>? isThisMachine = null, Func<Guid?>? activeProfile = null) {
        ArgumentException.ThrowIfNullOrEmpty(profileDir);
        _legacyPath = Path.Combine(profileDir, FileName);
        _profilesDir = Path.Combine(profileDir, "profiles");
        _activeProfile = activeProfile;
        _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        _isThisMachine = isThisMachine;
    }

    public async Task RememberAsync(DiscoveredDeviceDto device, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(device);
        // A device on this machine's own Alpaca server is remembered as localhost: the one address
        // that survives a move between the hotspot, the field router and the home LAN.
        device = HostLocality.LocalizeDevice(device, _isThisMachine ?? HostLocality.ThisMachineSnapshot());
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        // Atomic replace: write a temp sibling then move over the target so a
        // crash mid-write can never leave a half-written selection file.
        var path = PathLocked();
        var tmp = path + ".tmp";
        try {
            var map = await ReadLocked(path, ct).ConfigureAwait(false);
            if (device.Type == DeviceType.Switch) {
                // Switch is multi-instance: drop any legacy single-switch entry (keyed by the
                // bare type name from before multi-switch) so it doesn't double up with the
                // device-number-keyed entries this and later remembers write.
                map.Remove(DeviceType.Switch.ToString());
            }
            else {
                RemoveGroup(map, device.Type);
            }
            map[KeyFor(device)] = device;
            var json = JsonSerializer.Serialize(map, JsonOptions);
            await File.WriteAllTextAsync(tmp, json, Encoding.UTF8, ct).ConfigureAwait(false);
            File.Move(tmp, path, overwrite: true);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            SafeDeleteTmp(tmp);
            throw;
        }
#pragma warning disable CA1031 // best-effort persistence must not fail the connect that triggered it
        catch (Exception ex) {
            SafeDeleteTmp(tmp); // don't leave an orphaned .tmp if the write/move failed mid-way
            LogWriteFailed(ex, device.Type);
        }
#pragma warning restore CA1031
        finally {
            _gate.Release();
        }
    }

    public async Task RelocateAsync(DiscoveredDeviceDto from, DiscoveredDeviceDto moved, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(from);
        ArgumentNullException.ThrowIfNull(moved);
        var to = HostLocality.LocalizeDevice(moved, _isThisMachine ?? HostLocality.ThisMachineSnapshot());
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        var path = PathLocked();
        var tmp = path + ".tmp";
        try {
            var map = await ReadLocked(path, ct).ConfigureAwait(false);
            var oldEndpoint = DiscoveredDeviceEndpoint.KeyOf(from);
            if (from.Type == DeviceType.Switch) {
                // Only the old address's entry: another server's switch with the same UniqueId stays.
                foreach (var key in map.Where(kv => Canonical(kv.Value.Type) == Canonical(from.Type)
                                                 && DiscoveredDeviceEndpoint.KeyOf(kv.Value) == oldEndpoint)
                                       .Select(kv => kv.Key).ToList()) {
                    map.Remove(key);
                }
            } else {
                RemoveGroup(map, from.Type);
            }
            map[KeyFor(to)] = to;
            var json = JsonSerializer.Serialize(map, JsonOptions);
            await File.WriteAllTextAsync(tmp, json, Encoding.UTF8, ct).ConfigureAwait(false);
            File.Move(tmp, path, overwrite: true);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            SafeDeleteTmp(tmp);
            throw;
        }
#pragma warning disable CA1031 // best-effort persistence must not fail the connect that triggered it
        catch (Exception ex) {
            SafeDeleteTmp(tmp);
            LogWriteFailed(ex, to.Type);
        }
#pragma warning restore CA1031
        finally {
            _gate.Release();
        }
    }

    public async Task<int> ForgetSwitchAsync(string uniqueId, CancellationToken ct) {
        ArgumentException.ThrowIfNullOrEmpty(uniqueId);
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        var path = PathLocked();
        var tmp = path + ".tmp";
        try {
            var map = await ReadLocked(path, ct).ConfigureAwait(false);
            // Match by the entry's UniqueId (the /switch/{id} address), not the storage key —
            // legacy files keyed switches differently and ReadLocked re-keys on load.
            var doomed = map.Where(kv => Canonical(kv.Value.Type) == Canonical(DeviceType.Switch)
                                         && string.Equals(kv.Value.UniqueId, uniqueId, StringComparison.Ordinal))
                            .Select(kv => kv.Key)
                            .ToList();
            if (doomed.Count == 0) {
                return 0;
            }
            foreach (var key in doomed) {
                map.Remove(key);
            }
            var json = JsonSerializer.Serialize(map, JsonOptions);
            await File.WriteAllTextAsync(tmp, json, Encoding.UTF8, ct).ConfigureAwait(false);
            File.Move(tmp, path, overwrite: true);
            return doomed.Count;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            SafeDeleteTmp(tmp);
            throw;
        }
        catch (IOException) {
            SafeDeleteTmp(tmp);
            throw;
        }
        finally {
            _gate.Release();
        }
    }

    public async Task<int> ForgetAsync(DeviceType type, CancellationToken ct) {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        var path = PathLocked();
        var tmp = path + ".tmp";
        try {
            var map = await ReadLocked(path, ct).ConfigureAwait(false);
            // Match by the ENTRY's device type (not the raw key) so legacy/alias keys and
            // every Switch:{number} entry are all caught; FlatDevice and CoverCalibrator
            // are the same physical device under two tokens, so they forget together.
            var doomed = map.Where(kv => Canonical(kv.Value.Type) == Canonical(type))
                            .Select(kv => kv.Key)
                            .ToList();
            if (doomed.Count == 0) {
                return 0;
            }
            foreach (var key in doomed) {
                map.Remove(key);
            }
            var json = JsonSerializer.Serialize(map, JsonOptions);
            await File.WriteAllTextAsync(tmp, json, Encoding.UTF8, ct).ConfigureAwait(false);
            File.Move(tmp, path, overwrite: true);
            return doomed.Count;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) {
            SafeDeleteTmp(tmp);
            throw;
        }
        catch (IOException) {
            SafeDeleteTmp(tmp); // don't leave an orphaned .tmp if the write/move failed mid-way
            throw;
        }
        finally {
            _gate.Release();
        }
    }

    // FlatDevice/CoverCalibrator collapse — shared definition on DeviceTypeExtensions.
    private static DeviceType Canonical(DeviceType t) => t.Canonical();

    // Single-instance types hold one entry per canonical group: drop every entry of it, any key.
    private static void RemoveGroup(Dictionary<string, DiscoveredDeviceDto> map, DeviceType type) {
        foreach (var key in map.Where(kv => Canonical(kv.Value.Type) == Canonical(type))
                               .Select(kv => kv.Key).ToList()) {
            map.Remove(key);
        }
    }

    // Best-effort removal of the temp file after a failed atomic write.
    private static void SafeDeleteTmp(string tmp) {
        try {
            if (File.Exists(tmp)) {
                File.Delete(tmp);
            }
        } catch (IOException) {
            // leave it — the next successful write's overwrite move reclaims it
        } catch (UnauthorizedAccessException) {
            // same — best-effort cleanup only
        }
    }

    public async Task<IReadOnlyList<DiscoveredDeviceDto>> GetAllAsync(CancellationToken ct) {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        Dictionary<string, DiscoveredDeviceDto> raw;
        try {
            raw = await ReadLocked(PathLocked(), ct).ConfigureAwait(false);
        } finally {
            _gate.Release();
        }
        return OneEntryPerDevice(raw);
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Whatever stopped the read (no access, damaged JSON, a null entry), the answer is the same: could not be read, never an empty list. Cancellation is rethrown.")]
    public async Task<RememberedEquipmentDto> ReadRememberedAsync(CancellationToken ct) {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try {
            var profile = _activeProfile?.Invoke();
            var path = PathLocked(profile);
            Dictionary<string, DiscoveredDeviceDto> raw;
            try {
                raw = await ParseLocked(path, ct).ConfigureAwait(false) ?? throw new RememberedEquipmentUnreadableException();
            } catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException) {
                // No file = nothing was ever remembered, but not when the server-wide list is still there: PathLocked could
                // not hand it to the profile, so the profile's devices are in it.
                if (profile is not null && File.Exists(_legacyPath)) {
                    throw;
                }
                raw = new Dictionary<string, DiscoveredDeviceDto>();
            }
            return new RememberedEquipmentDto(profile, OneEntryPerDevice(raw));
        } catch (Exception ex) when (ex is not OperationCanceledException and not RememberedEquipmentUnreadableException) {
            LogReadUnreadable(ex);
            throw new RememberedEquipmentUnreadableException("The list of remembered devices could not be read.", ex);
        } finally {
            _gate.Release();
        }
    }

    private static List<DiscoveredDeviceDto> OneEntryPerDevice(Dictionary<string, DiscoveredDeviceDto> raw) {
        // Re-key every value by its canonical KeyFor so a first-boot-after-upgrade read collapses a
        // legacy bare "Switch" entry (written before multi-switch) with the new "Switch:{number}"
        // entry for the same switch — otherwise auto-connect would attempt the same switch twice.
        // The entry whose raw key already equals its canonical key (the post-upgrade "Switch:0")
        // wins over a legacy alias, independent of dictionary iteration order: once an exact-keyed
        // entry is seen for a canonical key it locks it, and a non-canonical alias never overwrites
        // an exact one. (A canonical key is unique in the source dict, so at most one entry is exact
        // per key.) A single-instance group is keyed by its canonical token and the later entry in file
        // order wins: this version never writes two, so a second one came from an older daemon, whose
        // newer write is appended after the earlier key.
        var canonical = new Dictionary<string, DiscoveredDeviceDto>();
        var lockedByExactKey = new HashSet<string>();
        foreach (var (rawKey, device) in raw) {
            if (device.Type != DeviceType.Switch) {
                canonical[Canonical(device.Type).ToString()] = device;
                continue;
            }
            var key = KeyFor(device);
            if (lockedByExactKey.Contains(key)) {
                continue; // the canonical entry already won this key
            }
            canonical[key] = device;
            if (rawKey == key) {
                lockedByExactKey.Add(key);
            }
        }
        return canonical.Values.ToList();
    }

    // Upsert/dedup key: single-instance types collapse to one entry per group (Remember/Relocate clear
    // the group first, so the token key is the device's own type);
    // Switch is multi-instance, so each switch is kept independently by its PHYSICAL endpoint
    // (host:port + device number — globally unique, unlike the bare device number, and stable
    // unlike the UniqueId, which bridges have been observed renaming across versions). Legacy
    // "Switch"/"Switch:{number}" keys are non-canonical aliases; GetAll's re-key migrates them.
    private static string KeyFor(DiscoveredDeviceDto device) =>
        device.Type == DeviceType.Switch
            ? $"{DeviceType.Switch}:{DiscoveredDeviceEndpoint.KeyOf(device)}"
            : device.Type.ToString();

    // Caller holds _gate. The active profile's file; the server-wide file only while no profile exists.
    private string PathLocked() => PathLocked(_activeProfile?.Invoke());

    private string PathLocked(Guid? profile) {
        if (profile is not Guid id) {
            return _legacyPath;
        }
        var path = ProfileFile(_profilesDir, id);
        MigrateLegacyLocked(path);
        return path;
    }

    // #1710 — the first profile to be active once a server-wide list exists takes that list; a list the
    // profile already has wins. The old file is renamed, not deleted, so a rollback can put it back.
    private void MigrateLegacyLocked(string path) {
        if (!File.Exists(_legacyPath)) {
            return;
        }
        var tmp = path + ".tmp";
        try {
            Directory.CreateDirectory(_profilesDir);
            if (!File.Exists(path)) {
                File.Copy(_legacyPath, tmp, overwrite: true);
                File.Move(tmp, path);
            }
            File.Move(_legacyPath, _legacyPath + ".migrated", overwrite: true);
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            SafeDeleteTmp(tmp);
            LogMigrationFailed(ex);
        }
    }

    // Caller holds _gate.
    private async Task<Dictionary<string, DiscoveredDeviceDto>> ReadLocked(string path, CancellationToken ct) {
        try {
            return await ParseLocked(path, ct).ConfigureAwait(false) ?? new Dictionary<string, DiscoveredDeviceDto>();
        } catch (FileNotFoundException) {
            return new Dictionary<string, DiscoveredDeviceDto>();
        } catch (DirectoryNotFoundException) {
            return new Dictionary<string, DiscoveredDeviceDto>();
        } catch (JsonException ex) {
            // A corrupt file shouldn't wedge connect/boot — start fresh, but say so.
            LogReadCorrupt(ex);
            return new Dictionary<string, DiscoveredDeviceDto>();
        }
    }

    // Caller holds _gate. Null for a file that holds no list ("null"); throws for one that is missing or damaged.
    private async Task<Dictionary<string, DiscoveredDeviceDto>?> ParseLocked(string path, CancellationToken ct) {
        var text = await File.ReadAllTextAsync(path, ct).ConfigureAwait(false);
        var map = JsonSerializer.Deserialize<Dictionary<string, DiscoveredDeviceDto>>(text, JsonOptions);
        if (map is null) {
            return null;
        }
        // A file written before the localhost rule (or on another network) migrates on read: every
        // entry naming one of this machine's addresses is dialled as localhost from now on.
        // A switch is keyed by its endpoint, so a localized entry moves to its localhost key; one already
        // there wins, and the old-address key is dropped so no writer can carry the same switch twice.
        var isThisMachine = _isThisMachine ?? HostLocality.ThisMachineSnapshot();
        foreach (var key in map.Keys.ToList()) {
            var local = HostLocality.LocalizeDevice(map[key], isThisMachine);
            if (ReferenceEquals(local, map[key])) {
                continue;
            }
            map.Remove(key);
            map.TryAdd(KeyFor(local), local);
        }
        return map;
    }

    public void Dispose() => _gate.Dispose();

    [LoggerMessage(Level = LogLevel.Warning, Message = "The list of remembered devices could not be read.")]
    private partial void LogReadUnreadable(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning,
        Message = "Failed to persist the connected {DeviceType} device for auto-connect-on-boot.")]
    private partial void LogWriteFailed(Exception ex, DeviceType deviceType);

    [LoggerMessage(Level = LogLevel.Warning,
        Message = "Could not move equipment-selection.json to the active profile; it stays in place and is retried.")]
    private partial void LogMigrationFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning,
        Message = "equipment-selection.json was unreadable JSON; ignoring it (auto-connect starts fresh).")]
    private partial void LogReadCorrupt(Exception ex);
}
