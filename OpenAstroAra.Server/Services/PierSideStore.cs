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
using System.IO;
using System.Text.Json;

namespace OpenAstroAra.Server.Services;

/// <summary>#2355 — where <see cref="PierSideSeen"/> is kept over a restart of the daemon.</summary>
public interface IPierSideStore {
    /// <summary>What the file holds, or null. Reads memory only.</summary>
    PierSideSeen? Read();

    /// <summary>Store <paramref name="seen"/> (null removes it). Best-effort: when it fails, <see cref="Read"/> still gives
    /// what the file holds, so the caller sees that it has to try again.</summary>
    void Store(PierSideSeen? seen);
}

/// <summary>JSON file next to the profiles, loaded once at boot. A missing or unreadable file means that nothing is known, and
/// the driver's word counts.</summary>
public sealed partial class FilePierSideStore : IPierSideStore {
    public const string FileName = "mount-pier-side.json";

    private readonly string _path;
    private readonly ILogger? _logger;
    private readonly object _gate = new();
    private PierSideSeen? _seen;
    private bool _failing;

    public FilePierSideStore(string profileDir, ILogger<FilePierSideStore>? logger = null) {
        ArgumentException.ThrowIfNullOrEmpty(profileDir);
        _path = Path.Combine(profileDir, FileName);
        _logger = logger;
        try {
            _seen = File.Exists(_path) ? JsonSerializer.Deserialize(File.ReadAllText(_path), AraJsonSerializerContext.Default.PierSideSeen) : null;
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) {
            if (_logger is not null) LogUnreadable(_logger, ex, _path);
        }
    }

    public PierSideSeen? Read() {
        lock (_gate) {
            return _seen;
        }
    }

    public void Store(PierSideSeen? seen) {
        lock (_gate) {
            try {
                if (seen is null) {
                    File.Delete(_path);
                } else {
                    Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
                    var tmp = _path + ".tmp";
                    File.WriteAllText(tmp, JsonSerializer.Serialize(seen, AraJsonSerializerContext.Default.PierSideSeen));
                    File.Move(tmp, _path, overwrite: true);
                }
                _seen = seen;
                _failing = false;
            } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
                // Each read of the mount tries again, so only the first of them is logged.
                if (_logger is not null && !_failing) LogWriteFailed(_logger, ex, _path);
                _failing = true;
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "#2355 the file with the mount's pier side at {Path} is unreadable; the driver's word counts")]
    private static partial void LogUnreadable(ILogger logger, Exception ex, string path);

    [LoggerMessage(Level = LogLevel.Warning, Message = "#2355 could not write the mount's pier side to {Path}; Ara tries again at each read of the mount. Until then a restart finds the last one")]
    private static partial void LogWriteFailed(ILogger logger, Exception ex, string path);
}