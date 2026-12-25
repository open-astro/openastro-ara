#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// What a run has published, beside what it does with it. The daemon gives a run its new state first and
    /// publishes the event that tells of it right after, on purpose: a client that hears the event and
    /// asks for the state must not read the old one. A test that waits for a state and then looks at
    /// the events must so wait for the event too. The waits for a run's state do that with
    /// <see cref="ToldAsync(SequencerService, Guid)"/>.
    /// </summary>
    internal sealed class RunEventLog(IWsBroadcaster to) : IWsBroadcaster {
        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(10);

        // By sequence: the flats after a night are a run of their own.
        private readonly ConcurrentDictionary<Guid, WsEvent> _last = new();

        public long CurrentSequence => to.CurrentSequence;

        public async Task PublishAsync(WsEvent eventType, JsonElement payload, CancellationToken ct) {
            await to.PublishAsync(eventType, payload, ct);
            // After it: what the test records is there when the wait ends.
            if (IsLifecycle(eventType)) {
                _last[Guid.Parse(payload.GetProperty("sequence_id").GetString()!)] = eventType;
            }
        }

        /// <summary>Waits until the last event of the run is the one that tells of the state it is in. At
        /// once for a run that is under way: nothing waits for that event.</summary>
        public async Task ToldAsync(SequencerService sequencer, Guid sequenceId) {
            var waited = Stopwatch.StartNew();
            while (true) {
                // The state again each time: a paused run can go on meanwhile.
                var state = (await sequencer.GetRunStateAsync(sequenceId, CancellationToken.None))?.State;
                WsEvent? last = _last.TryGetValue(sequenceId, out var e) ? e : null;
                if (Tells(last, state)) {
                    return;
                }
                if (waited.Elapsed > Soon) {
                    throw new AssertionException($"the run is {state}, and no event told of it in {Soon.TotalSeconds:0} s; the last one is {last?.ToString() ?? "none"}");
                }
                await Task.Delay(5);
            }
        }

        private static bool Tells(WsEvent? last, SequenceRunState? state) => state switch {
            SequenceRunState.Completed => last == WsEventCatalog.SequenceComplete,
            SequenceRunState.Failed => last == WsEventCatalog.SequenceFailed,
            SequenceRunState.Stopped => last == WsEventCatalog.SequenceStopped || last == WsEventCatalog.SequenceAborted,
            SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser => last == WsEventCatalog.SequencePaused,
            _ => true,
        };

        private static bool IsLifecycle(WsEvent e) => new[] {
            WsEventCatalog.SequenceStarted, WsEventCatalog.SequencePaused, WsEventCatalog.SequenceResumed, WsEventCatalog.SequenceComplete,
            WsEventCatalog.SequenceFailed, WsEventCatalog.SequenceStopped, WsEventCatalog.SequenceAborted,
        }.Contains(e);
    }
}
