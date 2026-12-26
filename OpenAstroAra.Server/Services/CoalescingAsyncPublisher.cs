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
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Single-flight, trailing-coalesce pump for a high-rate fire-and-forget publish
/// (the §60.9 "progress-emit back-pressure" guard): <see cref="Poke"/> as often as
/// you like — at most ONE publish runs at a time, a burst of pokes while one is in
/// flight collapses into ONE trailing publish, and every poke is guaranteed to be
/// followed by a publish that started at-or-after it (the consumer reads current
/// state at publish time, so the trailing publish carries the freshest snapshot —
/// intermediate snapshots are deliberately droppable).
///
/// <para>Unlike a time debounce, the first poke publishes immediately (no added
/// latency at low rates) and back-pressure only engages while the transport is
/// actually the bottleneck. The publish delegate must not throw — wrap transports
/// that can (the sequencer's <c>EmitAsync</c> already swallows all failures); a
/// throw escaping the delegate would kill the pump, so it is caught and dropped
/// here as a second line of defence.</para>
/// </summary>
public sealed class CoalescingAsyncPublisher {
    private readonly Func<Task> _publish;

    // One lock for the three, so a poke and the pump's end cannot pass each other. They were
    // separate flags once: a processor may read the next flag before its write of the last one
    // is seen, and a poke in that gap was left with no pump. The drain then waited for ever,
    // and a finished run stayed "running". Never held while a publish runs.
    private readonly object _gate = new();
    private bool _pending;                  // a poke arrived that no publish has consumed yet
    private bool _sealed;                   // no further publishes accepted (terminal ordering)
    private TaskCompletionSource? _running; // there while a pump runs; completed when it ends

    public CoalescingAsyncPublisher(Func<Task> publish) {
        _publish = publish ?? throw new ArgumentNullException(nameof(publish));
    }

    /// <summary>Request a publish. Safe from any thread. NOTE: the pump executes
    /// inline on the calling thread up to the delegate's first await — keep the
    /// delegate's synchronous prefix cheap (the sequencer's EmitAsync only builds
    /// a small JSON payload before its first await).</summary>
    public void Poke() {
        lock (_gate) {
            if (_sealed) {
                // A late tick (Progress<T> queues callbacks to the thread pool, so ticks
                // can land after the run has ended — the #648 lesson) must not race a
                // publish past the terminal event.
                return;
            }
            _pending = true;
            if (_running is not null) {
                return; // it looks at _pending once more before it ends
            }
            _running = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        }
        _ = PumpAsync();
    }

    /// <summary>Stop accepting pokes, then wait until any in-flight/trailing publish
    /// has fully completed. Call before emitting an ordered terminal event so a
    /// coalesced progress publish can never arrive after it. Late pokes (queued
    /// Progress&lt;T&gt; callbacks landing post-run) become no-ops.</summary>
    public Task SealAndDrainAsync() {
        lock (_gate) {
            _sealed = true;
            return _running?.Task ?? Task.CompletedTask;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget pump boundary: the publish delegate is documented as non-throwing (the sequencer's EmitAsync swallows its own failures), so anything escaping here is already a contract breach — and letting it fault this thread-pool task would kill the pump and starve every later poke of its publish. CA1031's log-and-recover boundary applies; recovery IS the next loop iteration.")]
    private async Task PumpAsync() {
        while (TakePokeOrEnd()) {
            try {
                await _publish().ConfigureAwait(false);
            } catch {
                // Second line of defence (see class doc): the pump must survive a
                // throwing delegate — the NEXT poke still gets its publish.
            }
        }
    }

    /// <summary>The pump's next step: true with a poke to publish; false when there is none, and
    /// the pump is over.</summary>
    private bool TakePokeOrEnd() {
        TaskCompletionSource? ended;
        lock (_gate) {
            if (_pending) {
                _pending = false;
                return true;
            }
            ended = _running;
            _running = null;
        }
        ended?.SetResult();
        return false;
    }
}
