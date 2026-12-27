#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceStateClasses;
using System;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2067 — reads a mount's state in one answer (<paramref name="readState"/>, ASCOM DeviceState), or, where that takes too long,
/// the few values a check of a stop needs one by one (<paramref name="readValues"/>). One state can take a driver ten questions to
/// the mount, one after the other: 8 to 15 s where each reply takes 1 s, and the stops wait in the same line.
/// <para>The single values carry no time stamp, and a stamp is what tells an old position, served again while the link to the mount
/// stalls, from a new one. So they are asked for only of a driver whose stamp never could tell that, as it is no more than the time
/// of the answer (<see cref="LearnStampAsync"/>). Every other driver is asked for its state however long it takes.</para>
/// </summary>
internal sealed class MountStateReader(Func<TelescopeState?> readState, Func<TelescopeState> readValues) {

    /// <summary>A whole state that takes longer than this is slow: one takes 2 to 3 s where the mount answers in 0.3 s.</summary>
    internal TimeSpan SlowStateAfter { get; set; } = TimeSpan.FromSeconds(3);

    /// <summary>A refresh of the mount (some ten questions) that took less than this says that the driver answers at once.</summary>
    internal TimeSpan QuickRefresh { get; set; } = TimeSpan.FromSeconds(1);

    private const int StampStates = 5;
    private const int StampLooks = 2;
    private const int StampTries = 10;
    private static readonly TimeSpan StampPause = TimeSpan.FromMilliseconds(10);

    /// <summary>Two stamps this close are one sample's: a driver that works the stamp out from the sample's age gives one sample
    /// stamps a millisecond apart. Of a state asked for within twice this after the last one, it says nothing.</summary>
    private static readonly TimeSpan SameStamp = TimeSpan.FromMilliseconds(4);

    /// <summary>The five states that tell what a stamp is must be in within this: see <see cref="LearnStampAsync"/>.</summary>
    internal TimeSpan StampStatesWithin { get; set; } = TimeSpan.FromMilliseconds(300);

    private readonly object _gate = new(); // the fields down to _learning
    private bool _stampIsTheAnswers; // the stamp is the time of the answer, whenever the mount was sampled
    private bool _stampKnown;
    private (DateTime Stamp, long In)? _last; // the last state's stamp, and when that state was in
    private int _looks;
    private int _tries;
    private bool _learning;
    private volatile bool _stateIsSlow;

    /// <summary>The daemon's own refresh of the mount took this long, and it asks about as much as a state does. After a quick one
    /// the driver's stamp is looked at. After a slow one a state is slow too: the first check of a run need not find that out.</summary>
    public void RefreshTook(TimeSpan took) {
        if (took < QuickRefresh) {
            _ = LearnStampAsync();
        } else if (took > SlowStateAfter && StampIsTheAnswers) {
            _stateIsSlow = true;
        }
    }

    /// <summary>Learns whether the driver's stamp is only the time of its answer: five states are asked for right after each other,
    /// and each one's stamp is newer than the last one's. A driver that answers from what it polled gives one poll's stamp to more
    /// than one of them, unless it polls ten times a second: they are all in within <see cref="StampStatesWithin"/>. On a slow link,
    /// or from a slow mount, they are not, and say nothing: there a poll may fall into each request. It takes two such looks, at two
    /// calls, and up to ten calls are made use of. One stamp seen twice, then or at any later state, settles that the driver polls,
    /// until the next connect. The stamps are compared with each other only, never with this box's clock.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A state that fails here teaches nothing: the driver goes on being read by its whole state.")]
    public Task LearnStampAsync() {
        lock (_gate) {
            if (_stampKnown || _learning) {
                return Task.CompletedTask;
            }
            _learning = true;
        }
        return Task.Run(async () => {
            var passed = false;
            try {
                passed = await LookAtStampsAsync().ConfigureAwait(false);
            } catch (Exception) {
                // as states that came too late
            }
            lock (_gate) {
                _learning = false;
                if (!_stampKnown) {
                    _looks += passed ? 1 : 0;
                    _stampIsTheAnswers = _looks == StampLooks;
                    _stampKnown = _stampIsTheAnswers || ++_tries >= StampTries;
                }
            }
        });
    }

    private async Task<bool> LookAtStampsAsync() {
        var began = Stopwatch.GetTimestamp();
        for (var i = 0; i < StampStates; i++) {
            await Task.Delay(StampPause).ConfigureAwait(false);
            var asked = Stopwatch.GetTimestamp();
            if (!StampMovedOn(readState(), asked) || Stopwatch.GetElapsedTime(began) > StampStatesWithin) {
                return false;
            }
        }
        return true;
    }

    /// <summary>Notes the stamp of a state that was asked for at <paramref name="asked"/>. False when it has none, the last state's
    /// again, or an older one (the driver's clock was set back).</summary>
    private bool StampMovedOn(TelescopeState? state, long asked) {
        var stamp = state?.TimeStamp is { } given && given > DateTime.UnixEpoch ? given : (DateTime?)null;
        lock (_gate) {
            var since = stamp - _last?.Stamp;
            var told = _last is { } last && Stopwatch.GetElapsedTime(last.In, asked) >= SameStamp * 2;
            if (stamp is null || (told && since?.Duration() < SameStamp)) {
                (_stampIsTheAnswers, _stampKnown) = (false, true);
            }
            _last = stamp is { } s ? (s, Stopwatch.GetTimestamp()) : null;
            return (!_stampKnown || _stampIsTheAnswers) && !(since < TimeSpan.Zero);
        }
    }

    private bool StampIsTheAnswers {
        get {
            lock (_gate) {
                return _stampIsTheAnswers;
            }
        }
    }

    /// <summary>The state; or, once one was slow and until the next connect, the single values with no time stamp
    /// (<paramref name="valuesAlone"/>), from a driver whose stamp said no more.</summary>
    public TelescopeState? Read(out bool valuesAlone) {
        valuesAlone = false;
        if (!StampIsTheAnswers) {
            return readState();
        }
        if (_stateIsSlow) {
            valuesAlone = true;
            return readValues();
        }
        var asked = Stopwatch.GetTimestamp();
        var state = Task.Run(readState);
        if (Task.WaitAny([state], SlowStateAfter) == 0) {
            var whole = state.GetAwaiter().GetResult();
            _ = StampMovedOn(whole, asked);
            return whole;
        }
        // That state is on its way and cannot be called back. Whichever is in first is this reading.
        _stateIsSlow = true;
        var values = Task.Run(TelescopeState? () => readValues());
        var first = Task.WhenAny(state, values).GetAwaiter().GetResult();
        var other = first == state ? values : state;
        _ = other.ContinueWith(t => t.Exception, CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
        var taken = first.IsFaulted ? other : first;
        valuesAlone = taken == values;
        return taken.GetAwaiter().GetResult();
    }
}
