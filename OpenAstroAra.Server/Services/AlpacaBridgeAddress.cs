#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Globalization;
using System.Linq;

namespace OpenAstroAra.Server.Services;

/// <summary>An AlpacaBridge address as a user types it: <c>host</c> or <c>host:port</c>, an IPv6 address with a port in
/// brackets. The app's setup screens read it by the same rules (<c>resolveBridgeAddress</c>).</summary>
internal static class AlpacaBridgeAddress {

    internal const int DefaultPort = 6800;

    /// <summary>Why the address cannot be used, or null when it can (null = no address).</summary>
    internal static string? Error(string? address) =>
        address is null || TryParse(address, out _, out _)
            ? null
            : $"'{address}' is not an AlpacaBridge address. Use host or host:port, for example 192.168.1.50:6800.";

    /// <summary>The host (an IPv6 address without its brackets) and the port, <see cref="DefaultPort"/> when none is typed.</summary>
    internal static bool TryParse(string address, out string host, out int port) {
        address = address.Trim();
        port = DefaultPort;
        // A bare or bracketed IPv6 address ends without a port; anything else splits at its last colon.
        var bareV6 = address.EndsWith(']') || (!address.Contains(']', StringComparison.Ordinal) && address.Count(c => c == ':') >= 2);
        var colon = bareV6 ? -1 : address.LastIndexOf(':');
        host = (colon < 0 ? address : address[..colon]).Trim();
        if (colon >= 0 && !(int.TryParse(address[(colon + 1)..], NumberStyles.None, CultureInfo.InvariantCulture, out port)
                && port is >= 1 and <= 65535)) {
            return false;
        }
        if (host.StartsWith('[') && host.EndsWith(']')) {
            host = host[1..^1];
            return Uri.CheckHostName(host) == UriHostNameType.IPv6;
        }
        return host.Length > 0 && Uri.CheckHostName(host) != UriHostNameType.Unknown;
    }
}
