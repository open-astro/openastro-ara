#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1874 — the guide logs that openastro-guider writes on the rig (<c>PHD2_GuideLog_*.txt</c>), to list and to read.
/// Read only, and only these files: the guider's debug logs, links and everything outside <paramref name="logDir"/>
/// stay out of reach. The folder is the bug report's (<see cref="BugReportSources.GuiderLogDir"/>); null on a host
/// with no guider of its own, which has no logs.
/// </summary>
public sealed class GuiderLogService(string? logDir) {
    private const string GuideLogs = "PHD2_GuideLog_*.txt";

    /// <summary>The guide logs, the one written to last first; none while the folder does not exist.</summary>
    /// <exception cref="UnauthorizedAccessException">Ara may not read the folder: never an empty list.</exception>
    public IReadOnlyList<GuiderLogDto> List() {
        if (string.IsNullOrEmpty(logDir)) {
            return [];
        }
        try {
            return [.. new DirectoryInfo(logDir).EnumerateFiles(GuideLogs, SearchOption.TopDirectoryOnly)
                // The guider's folder is not Ara's: a link in it could lead to any file Ara may read.
                .Where(f => (f.Attributes & FileAttributes.ReparsePoint) == 0)
                .Select(f => new GuiderLogDto(f.Name, f.Length, new DateTimeOffset(f.LastWriteTimeUtc, TimeSpan.Zero)))
                .OrderByDescending(f => f.ModifiedUtc)
                .ThenByDescending(f => f.Name, StringComparer.Ordinal)];
        } catch (DirectoryNotFoundException) {
            return [];
        }
    }

    /// <summary>The text of the log <paramref name="name"/> as it is now; null when it is not one of
    /// <see cref="List"/>, whose names are the only ones that open anything.</summary>
    public Stream? Open(string name) {
        if (!List().Any(f => string.Equals(f.Name, name, StringComparison.Ordinal))) {
            return null;
        }
        try {
            var file = new FileStream(Path.Combine(logDir!, name), FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            // The guider adds a line for every guide frame, also while this one is sent.
            return new LengthCappedStream(file, file.Length);
        } catch (FileNotFoundException) {
            return null; // the guider cleared it away since it was listed
        }
    }
}
