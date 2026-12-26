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
using System.Collections.Concurrent;
using System.Net;

namespace OpenAstroAra.TestHarness.Net;

/// <summary>
/// Binds an <see cref="HttpListener"/> to an ephemeral loopback port. Used by the
/// bench's loopback HTTP servers (the Alpaca fault proxy, test stubs).
/// </summary>
/// <remarks>
/// <see cref="HttpListener"/> cannot bind port 0, so the port must be chosen first, and
/// <see cref="HttpListener.Close"/> binds the port once more after <see cref="HttpListener.Stop"/>
/// let it go. A <see cref="HeldPort"/> keeps the port this listener's from before the first
/// bind until after the last one: nobody can be given it, and this listener never binds a
/// port that another fixture holds. A bind can still collide with a child process that another
/// test starts at that moment (it has a copy of every open socket until its program runs), so
/// <see cref="Bind"/> then takes a fresh port, a bounded number of times.
/// </remarks>
public static class LoopbackListener {
    private const int MaxAttempts = 8;
    // EADDRINUSE as the managed HttpListener reports it (raw errno); any other teardown failure
    // still fails the test.
    private const int EaddrinuseMacOs = 48;
    private const int EaddrinuseLinux = 98;

    private static readonly ConcurrentDictionary<HttpListener, HeldPort> Held = new();

    /// <summary>
    /// Returns a started <see cref="HttpListener"/> bound to <c>http://127.0.0.1:{port}/</c>
    /// and the chosen port, retrying on a port-collision bind failure.
    /// </summary>
    public static (HttpListener Listener, int Port) Bind() {
        for (var attempt = 1; ; attempt++) {
            var port = new HeldPort();
            var listener = new HttpListener();
            listener.Prefixes.Add($"http://127.0.0.1:{port.Port}/");
            try {
                listener.Start();
                Held[listener] = port;
                return (listener, port.Port);
            } catch (HttpListenerException) when (attempt < MaxAttempts) {
                listener.Close();
                port.Dispose();
            }
        }
    }

    /// <summary>
    /// Closes a listener at teardown and lets its port go. On macOS and Linux (the managed
    /// <see cref="HttpListener"/>) <see cref="HttpListener.Stop"/> already released the endpoint, and
    /// <see cref="HttpListener.Close"/> releases it again by looking it up, which re-binds the port. The
    /// listener is finished either way, so an "Address already in use" there is not the test's failure.
    /// </summary>
    public static void Close(HttpListener listener) {
        ArgumentNullException.ThrowIfNull(listener);
        try {
            listener.Close();
        } catch (HttpListenerException ex) when (ex.ErrorCode is EaddrinuseMacOs or EaddrinuseLinux) {
            // Nothing of ours is left bound.
        } finally {
            if (Held.TryRemove(listener, out var port)) {
                port.Dispose();
            }
        }
    }
}
