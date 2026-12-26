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
using System.Net;

namespace OpenAstroAra.TestHarness.Net;

/// <summary>
/// Binds an <see cref="HttpListener"/> to an ephemeral loopback port. Used by the
/// bench's loopback HTTP servers (the Alpaca fault proxy, test stubs).
/// </summary>
/// <remarks>
/// <see cref="HttpListener"/> cannot bind port 0, so the port must be chosen first. A <see cref="HeldPort"/> keeps it this
/// listener's until the listener is up: nobody can be given it in between. The start can still collide with a child
/// process that another test starts at that moment (it has a copy of every open socket until its program runs), so
/// <see cref="Bind"/> then takes a fresh port, a bounded number of times.
/// </remarks>
public static class LoopbackListener {
    private const int MaxAttempts = 8;

    /// <summary>
    /// Returns a started <see cref="HttpListener"/> bound to <c>http://127.0.0.1:{port}/</c>
    /// and the chosen port, retrying on a port-collision bind failure.
    /// </summary>
    public static (HttpListener Listener, int Port) Bind() {
        for (var attempt = 1; ; attempt++) {
            using var port = new HeldPort();
            var listener = new HttpListener();
            listener.Prefixes.Add($"http://127.0.0.1:{port.Port}/");
            try {
                listener.Start();
                return (listener, port.Port);
            } catch (HttpListenerException) when (attempt < MaxAttempts) {
                Close(listener);
                listener.Close(); // ended already: this only tells the analyzer so
            }
        }
    }

    /// <summary>
    /// Ends a listener: its port is free and its pending accept throws <see cref="ObjectDisposedException"/>. A fake calls
    /// this alone, without <see cref="HttpListener.Stop"/> before it.
    /// </summary>
    /// <remarks>
    /// <see cref="HttpListener.Abort"/>, not <see cref="HttpListener.Close"/>: on macOS and Linux (the managed listener) a
    /// Close of a listener that is not started, after a Stop or a failed Start, binds the port once more. It failed by
    /// chance then: "Address already in use" when somebody else had the port, and an <see cref="ArgumentNullException"/>
    /// from inside the runtime when a client dialed at that moment.
    /// </remarks>
    public static void Close(HttpListener listener) {
        ArgumentNullException.ThrowIfNull(listener);
        listener.Abort();
    }
}
