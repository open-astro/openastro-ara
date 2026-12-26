#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System.Net;
using System.Net.Sockets;

namespace OpenAstroAra.TestHarness.Net;

/// <summary>
/// A loopback TCP port that stays taken from the moment it is chosen. Nothing listens on it, so a connect is refused;
/// a server that starts later listens on <see cref="Socket"/> itself. A port that is only read and let go can be in
/// another fixture's hands by the time the test uses it: "Address already in use", or a stranger that answers.
/// </summary>
public sealed class HeldPort : IDisposable {

    public HeldPort() {
        Socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        Socket.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        Port = ((IPEndPoint)Socket.LocalEndPoint!).Port;
    }

    public int Port { get; }

    /// <summary>The bound socket. A server that calls <see cref="System.Net.Sockets.Socket.Listen()"/> on it takes the port over without a gap.</summary>
    public Socket Socket { get; }

    /// <inheritdoc />
    public void Dispose() => Socket.Dispose();
}
