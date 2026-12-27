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
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace OpenAstroAra.Server;

/// <summary>What tells a machine from another that runs a copy of its data; null where it has no such thing or does
/// not show it now. <paramref name="Board"/> comes from the board's serial number, the only thing a copied disk image
/// does not bring along. <paramref name="System"/> comes from the id of the installed system, which tells a copied data
/// folder but not a copied disk; a PC has nothing else. Both are hashes: nobody needs the number itself.</summary>
internal readonly record struct MachineMarks(string? Board, string? System);

/// <summary>
/// Keeps <see cref="ServerIdentity.Uuid"/> across daemon starts, in <c>server.uuid</c> of the data folder:
/// the id on the first line, then the marks of the machine it belongs to, one a line.
///
/// <para>Two rigs must never share an id, since the app takes them for one. A data folder or a whole disk image
/// copied to another board brings the first rig's file along, so an id whose marks are another machine's is
/// replaced by a new one; the first rig keeps its own. The same holds for a disk moved to a new board: an app
/// that reads the id asks once which rig to use. Ara's own backups do not contain this file.</para>
///
/// <para>Nothing here stops the daemon: an id that cannot be written holds until the next start.</para>
/// </summary>
internal static partial class ServerIdentityFile {

    internal const string FileName = "server.uuid";
    private const string BoardMark = "board:";
    private const string SystemMark = "system:";

    /// <summary>The id of this rig. <c>Saved</c> is true only when the next start on this machine gives the same one.</summary>
    /// <param name="machine">This machine's: <see cref="ReadMachineMarks"/>.</param>
    public static (Guid Id, bool Saved) LoadOrCreate(string dataDir, MachineMarks machine, ILogger logger) {
        var path = Path.Combine(dataDir, FileName);
        string[]? lines;
        try {
            lines = File.ReadAllLines(path);
        } catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException) {
            lines = null;
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            // It may well hold a good id: leave it for the next start.
            LogUnreadable(logger, ex, path);
            return (Guid.NewGuid(), false);
        }

        if (lines?.Length > 0 && Guid.TryParse(lines[0], out var id) && id != Guid.Empty) {
            var madeOn = new MachineMarks(Line(lines, BoardMark), Line(lines, SystemMark));
            if (!IsAnother(madeOn, machine)) {
                // A mark that this machine does not show now stays known.
                var known = new MachineMarks(machine.Board ?? madeOn.Board, machine.System ?? madeOn.System);
                if (known != madeOn && Write(path, id, known) is { } ex) {
                    LogMarksNotWritten(logger, ex, path);
                }
                // With the board's mark hidden this can be a copied disk, which gets its own id once it shows.
                return (id, machine.Board is not null || madeOn.Board is null);
            }
            LogCopied(logger, id);
        } else if (lines is not null) {
            LogDamaged(logger, path);
        }

        id = Guid.NewGuid();
        var failure = Write(path, id, machine);
        if (failure is not null) {
            LogNotWritten(logger, failure, path);
        }
        return (id, failure is null);
    }

    public static MachineMarks ReadMachineMarks() =>
        MarksOf(ReadOrNull("/proc/device-tree/serial-number"), ReadOrNull("/etc/machine-id"));

    internal static MachineMarks MarksOf(string? boardSerial, string? machineId) => new(
        Clean(boardSerial) is { } board ? BoardMark + Hash(board) : null,
        Clean(machineId) is { } system ? SystemMark + Hash(system) : null);

    // Only marks of one kind can differ, and the board says more than the system. With none in common the id stays:
    // a board may not show its serial number at one start, or only after a system update.
    private static bool IsAnother(MachineMarks madeOn, MachineMarks now) =>
        madeOn.Board is not null && now.Board is not null ? madeOn.Board != now.Board
        : madeOn.System is not null && now.System is not null && madeOn.System != now.System;

    private static string? Line(string[] lines, string mark) =>
        lines.Skip(1).FirstOrDefault(l => l.StartsWith(mark, StringComparison.Ordinal));

    // Some boards report a serial number of zeros only.
    private static string? Clean(string? raw) {
        var text = raw?.Trim('\0', ' ', '\r', '\n', '\t');
        return string.IsNullOrEmpty(text) || text.All(c => c == '0') ? null : text;
    }

    private static string Hash(string text) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(text)).AsSpan(0, 8));

    private static string? ReadOrNull(string path) {
        try {
            return File.ReadAllText(path);
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            return null;
        }
    }

    // Null when it is on disk, else why not.
    private static Exception? Write(string path, Guid id, MachineMarks machine) {
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var lines = new[] { id.ToString(), machine.Board, machine.System }.Where(l => l is not null);
            FileProfileRepository.WriteAllTextDurable(path + ".tmp", path, string.Concat(lines.Select(l => l + "\n")));
            return null;
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            return ex;
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "The server id file at {Path} cannot be read and is left alone; this id holds until the daemon restarts")]
    private static partial void LogUnreadable(ILogger logger, Exception ex, string path);

    [LoggerMessage(Level = LogLevel.Warning, Message = "The server id file at {Path} is damaged; making a new id")]
    private static partial void LogDamaged(ILogger logger, string path);

    [LoggerMessage(Level = LogLevel.Information, Message = "The server id {Id} was made on another machine (a copied disk or data folder); making a new id for this one")]
    private static partial void LogCopied(ILogger logger, Guid id);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not save the server id at {Path}; this id holds until the daemon restarts")]
    private static partial void LogNotWritten(ILogger logger, Exception ex, string path);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not note this machine in the server id file at {Path}; the id stays")]
    private static partial void LogMarksNotWritten(ILogger logger, Exception ex, string path);
}
