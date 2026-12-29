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
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.TestHarness.Polling;

/// <summary>Notices when this process gets no processor time, or its thread pool runs nothing, for longer than
/// <see cref="Shortest"/>: a frozen or overloaded test machine. A test in real time cannot tell that from a daemon that is late.</summary>
public sealed class StallWatch : IDisposable {
    /// <summary>A shorter pause is normal on a busy machine, and the tests in real time allow for it.</summary>
    public static readonly TimeSpan Shortest = TimeSpan.FromMilliseconds(250);

    private static readonly TimeSpan Look = TimeSpan.FromMilliseconds(20);

    private readonly object _gate = new();
    private readonly List<TimeSpan> _stalls = [];
    private readonly ManualResetEventSlim _stop = new();
    private readonly Thread _watcher;

    public StallWatch() {
        _watcher = new Thread(Watch) { IsBackground = true, Name = "Stall watch" };
        _watcher.Start();
    }

    /// <summary>Ends the watch and returns the stalls it saw, in their order.</summary>
    public IReadOnlyList<TimeSpan> End() {
        _stop.Set();
        _watcher.Join();
        lock (_gate) {
            return _stalls.ToArray();
        }
    }

    public void Dispose() {
        End();
        _stop.Dispose();
    }

    private void Watch() {
        var ended = false;
        while (!ended) {
            var began = Stopwatch.GetTimestamp();
            var ran = new TaskCompletionSource();
            ThreadPool.UnsafeQueueUserWorkItem(static r => r.SetResult(), ran, preferLocal: false);
            ran.Task.Wait();
            ended = _stop.Wait(Look);
            var late = Stopwatch.GetElapsedTime(began) - Look;
            if (late >= Shortest) {
                lock (_gate) {
                    _stalls.Add(late);
                }
            }
        }
    }
}
