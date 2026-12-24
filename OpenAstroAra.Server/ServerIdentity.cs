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
using System;
using System.IO;
using System.Net;
using System.Reflection;

namespace OpenAstroAra.Server;

/// <summary>
/// Lightweight server-identity values returned by <c>/api/v1/server/info</c>.
/// Per PORT_PLAYBOOK.md §60.4 + §32.4. WILMA clients use this to verify the
/// daemon they discovered via mDNS is the one they connected to.
///
/// The <see cref="Uuid"/> is made on the first start and kept in the data folder
/// (<see cref="ServerIdentityFile"/>), so the app knows its rig again after a restart or an update.
/// </summary>
public static class ServerIdentity {

    private static (Guid Id, bool Saved) _id = (Guid.NewGuid(), false);

    /// <summary>Stable identifier for this daemon install.</summary>
    public static string Uuid => _id.Id.ToString();

    /// <summary>False when the next start can give another <see cref="Uuid"/>.</summary>
    public static bool UuidSaved => _id.Saved;

    /// <summary>Read the id from <paramref name="profileDir"/>, or make it. Call once at boot, before
    /// the hosted services start: mDNS advertises it. Never throws.</summary>
    internal static void Initialize(string profileDir, ILogger logger) =>
        _id = ServerIdentityFile.LoadOrCreate(profileDir, ServerIdentityFile.ReadMachineMarks(), logger);

    /// <summary>
    /// User-friendly name. Defaults to the machine hostname; profile editor (Phase 12)
    /// lets the user override via the §37 setup wizard.
    /// </summary>
    public static string Nickname => Dns.GetHostName();

    /// <summary>
    /// Product version in the SemVer display spelling (<c>1.0.0</c>, <c>1.0.0-beta.1</c>), from the
    /// root VERSION file via the build (#2093); no <c>+sha</c> suffix. <c>/server/info</c>,
    /// <c>/server/versions</c> and the mDNS TXT record report it.
    /// </summary>
    public static string Version { get; } = AraVersion.FromInformationalVersion(
        typeof(ServerIdentity).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion,
        typeof(ServerIdentity).Assembly.GetName().Version);
}