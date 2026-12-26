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
/// A loopback TCP port that stays taken from the moment it is chosen until <see cref="Dispose"/>. A connect is refused as
/// long as no server listens on it; a server that starts later takes its socket from <see cref="Bind"/>, and one that
/// goes away leaves the port held. A port that is only read and let go can be in another fixture's hands by the time the
/// test uses it: "Address already in use", or a stranger that answers.
/// </summary>
/// <remarks>
/// The port of a closed listener stays in use for as long as a connection it accepted is open, so one is made here and
/// kept. A socket that is only bound would hold the port too, but macOS leaves a connect to it without an answer.
/// </remarks>
public sealed class HeldPort : IDisposable {
    private readonly Socket _caller = NewSocket();
    private readonly Socket _accepted;

    public HeldPort() {
        using var listener = NewSocket();
        listener.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        listener.Listen();
        Port = ((IPEndPoint)listener.LocalEndPoint!).Port;
        _caller.Connect(listener.LocalEndPoint);
        _accepted = listener.Accept();
    }

    public int Port { get; }

    /// <summary>A new socket on the port for a server to listen on. The caller closes it; the port stays held.</summary>
    public Socket Bind() {
        var socket = NewSocket();
        socket.Bind(new IPEndPoint(IPAddress.Loopback, Port));
        return socket;
    }

    /// <inheritdoc />
    public void Dispose() {
        _caller.Dispose();
        _accepted.Dispose();
    }

    private static Socket NewSocket() => new(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
}
