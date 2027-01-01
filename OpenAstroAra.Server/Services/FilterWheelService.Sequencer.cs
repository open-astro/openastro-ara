// The device-event members satisfy the equipment mediator interface but are never raised server-side
// (the Flutter client drives state over REST/WS), so CS0067 "event is never used" is expected here
// and intentionally suppressed for the whole file — same as the other *Service.Mediator.cs partials.
#pragma warning disable CS0067

#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Alpaca.Clients;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1545 / ADR 0023 — the real <see cref="FilterWheelService"/> also serves the Sequencer's <see cref="IFilterWheelRole"/>
/// and the daemon's own <see cref="IFilterWheelPort"/>: one singleton backs the REST service and both, so a plan's
/// <c>SwitchFilter</c> drives the live wheel.
///
/// <c>SwitchFilter</c> passes on the filter that the plan asks for, and <see cref="ChangeFilter"/> finds it among the
/// wheel's own slots. The active profile (<c>FilterWheelSettings.FilterWheelFilters</c>) holds what a slot does not: the
/// autofocus settings, and the filters while no wheel is connected. So on the first slot read of each connection the
/// service imports the device's filter list into it (NINA's import-on-connect semantics): entries at positions the
/// device still has are preserved (they may
/// carry user-edited autofocus settings), entries beyond the device's slot count are removed, and
/// missing positions are added from the device's names/offsets. The instruction then reads
/// <see cref="GetReading"/> (Validate → <c>Connected</c>) and calls <see cref="ChangeFilter"/>
/// (Execute), which blocks on a bounded wait until the wheel reports the target position.
/// </summary>
public sealed partial class FilterWheelService : IFilterWheelPort {

    // ADR 0011 rule 5: the filter-change command's timeout values and terminal condition. Hard timeout = wall-clock
    // ceiling for the blocking Position write (a hung HTTP call must not pin the sequence thread); the settle
    // wait adds at most 600 x 100 ms = 60s (wheels take seconds). The motion flag is required: an unreadable
    // Position read keeps polling, and the command fails at the bound.
    internal static readonly DeviceCommandPolicy ChangePolicy = new(Contracts.DeviceType.FilterWheel,
        HardTimeout: TimeSpan.FromMinutes(1), PollInterval: TimeSpan.FromMilliseconds(100), MaxPolls: 600);

    private static readonly TimeSpan FilterChangePollInterval = TimeSpan.FromMilliseconds(100);

    // Test seam: millisecond timeouts. Production keeps ChangePolicy.
    internal DeviceCommandPolicy CommandPolicy { get; set; } = ChangePolicy;
    internal int FilterChangeSettleMaxPolls {
        get => CommandPolicy.MaxPolls;
        set => CommandPolicy = CommandPolicy with { MaxPolls = value };
    }
    // How long a wheel that failed a change may take to say that it is still there. A field of its own for the tests.
    internal TimeSpan AnswerLimit { get; set; } = TimeSpan.FromSeconds(5);
    private DeviceCommand Command => new(CommandPolicy, _faults, _logger);
    // Guards every access to the active profile's FilterWheelFilters collection within the daemon:
    // ObservableCollection is not safe for concurrent read+write, the import-on-connect mutates it
    // on the refresh thread, and GetReading/ChangeFilter iterate it on the sequence thread. Deliberately
    // separate from _gate (the import must not run inside _gate — observable-callback re-entry) and
    // never nested inside it (readers snapshot under this lock BEFORE taking _gate).
    // #1298 — static and shared with ManualFilterWheelService: both wheels write the same profile
    // collection, and a router switch can overlap an Alpaca refresh-thread import with the manual
    // wheel's sync. One lock for the one collection.
    internal static readonly object ProfileFiltersLock = new();

    // From the §32.4 cache (no blocking HTTP on the sequence thread). Live is null after Dispose: "not connected" then, not a
    // throw. A wheel that turns has no current slot, so no filter.
    public FilterWheelReading GetReading() {
        var profileSnapshot = SnapshotProfileFilters();
        lock (_gate) {
            return _lifecycle.Live is null
                ? new FilterWheelReading(Connected: false, Filter: null, _lifecycle.MayComeBack)
                : new FilterWheelReading(Connected: true,
                    _runtime.CurrentSlot is int position ? ResolveFilter(profileSnapshot, _slots, position) : null);
        }
    }

    public string? GetInstalledFilter() => GetReading().Filter?.Name;

    /// <summary>
    /// Drives the wheel to <paramref name="filter"/>'s position and blocks on a bounded wait
    /// until the device reports it (ASCOM reads <c>Position == -1</c> while rotating). An UNCONFIRMED change (jam / stalled write /
    /// dropped link) throws <see cref="SequenceEntityFailedException"/> so the instruction's §42.2
    /// retry/failure machinery engages — safe to retry, since re-issuing the same target against a
    /// wheel that did reach it settles immediately. A change that cannot be sent, or whose connection was lost,
    /// throws <see cref="EquipmentRefusedException"/> (record 0023): the frames after it would go through
    /// whatever filter is in. Genuine sequencer cancellation propagates.
    /// </summary>
    public async Task<FilterInfo?> ChangeFilter(FilterInfo filter, IProgress<ApplicationStatus>? progress = null, CancellationToken token = default) {
        ArgumentNullException.ThrowIfNull(filter);
        IFilterWheelDevice? client;
        IReadOnlyList<FilterSlotDto>? slots;
        lock (_gate) {
            client = _lifecycle.Live;
            slots = _slots;
            _focusBaseline ??= _runtime.CurrentSlot;
        }
        if (client is not null) {
            // #1066/#1079 — a sequence's SwitchFilter is a deliberate position: retire the
            // first-connect home (and any in-flight one) FIRST, before the slot-list wait below
            // and whether or not the change itself goes ahead, so the seed refresh that lands
            // during the wait can neither decide a home nor write one behind the sequence.
            // (Retiring before the wait also keeps a different wheel adopted mid-wait out of
            // it: the retire applies to the client captured at entry, never a later one.)
            RetirePendingHome();
        }
        // slots == null means the first slot read hasn't landed yet (fresh connect — a boot
        // auto-connect followed by a sequence's first SwitchFilter is the common case, #1079):
        // give the seed refresh a bounded moment to land rather than skipping the change.
        if (client is not null && slots is null) {
            slots = await WaitForSlotsAsync(client, token).ConfigureAwait(false);
        }
        if (client is null || !_lifecycle.IsLive(client)) {
            throw NoFilterChange(filter, EquipmentRefusalCause.NotConnected, "the filter wheel is not connected");
        }
        // Without the slot count a position out of range could be written to the device.
        if (slots is null) {
            throw NoFilterChange(filter, EquipmentRefusalCause.NotKnown, "the filter wheel does not say which filters it has");
        }
        if (FindSlot(slots, _savedLabels, filter) is not { } found) {
            throw NoSuchFilter(filter, slots.Count);
        }
        var target = found.Position;
        var other = AskedFilter.Other(found, filter);
        if (other is not null) {
            var what = other.Name.Length > 0 ? $"the {other.Name} filter: it is in" : $"position {target + 1}, which has no name: it is";
            progress?.Report(new ApplicationStatus { Status = $"Switching to {what} the position that the plan gives for {filter.Name}" });
        }
        lock (_gate) {
            _focusOwed = true;
        }
        // §42.2: an unconfirmed change (jam / stalled write / dropped link) throws
        // SequenceEntityFailedException from the module, so Attempts retries + instruction_failed engage.
        // Safe to retry: re-issuing the same target against a wheel that DID land settles immediately.
        try {
            await RunFilterChangeAsync(client, target, token).ConfigureAwait(false);
        } catch (SequenceEntityFailedException) {
            // #2450 — a wheel that dropped off a moment ago still reads as connected. The step waits only for one that is lost.
            await _lifecycle.TripIfSilentAsync(client, "stopped answering during a filter change", AnswerLimit, token).ConfigureAwait(false);
            if (!_lifecycle.IsLive(client)) { // also when the wheel is connected again by now: this was not a jam
                throw NoFilterChange(filter, EquipmentRefusalCause.NotConnected, "the filter wheel is not connected");
            }
            throw;
        }
        await ApplyFocusOffsetAsync(target, token).ConfigureAwait(false); // before the run's next exposure
        return other;
    }

    // Why a filter change did not go out; the hand-turned wheel says it the same way.
    internal static EquipmentRefusedException NoFilterChange(FilterInfo filter, EquipmentRefusalCause cause, string why) =>
        new(cause, $"The filter did not change to {(string.IsNullOrWhiteSpace(filter.Name) ? $"position {filter.Position + 1}" : filter.Name)}: {why}.");

    internal static EquipmentRefusedException NoSuchFilter(FilterInfo filter, int count) =>
        NoFilterChange(filter, EquipmentRefusalCause.NotSupported, $"the filter wheel has {count} filters, and this is not one of them");

    // #1667 — the wheel has landed: compensate the focuser for the filter it was on (exactly once, both paths end here).
    private async Task ApplyFocusOffsetAsync(int target, CancellationToken ct) {
        if (_focusOffset is null) {
            return;
        }
        int? from;
        IReadOnlyList<FilterSlotDto>? slots;
        lock (_gate) {
            from = _focusBaseline;
            _focusBaseline = target;
            _focusOwed = false;
            slots = _slots;
        }
        var profile = SnapshotProfileFilters();
        await _focusOffset.MoveAsync(from is int f ? ResolveFilter(profile, slots, f) : null, ResolveFilter(profile, slots, target), ct)
            .ConfigureAwait(false);
    }

    /// <summary>#1079 — the first slot read lands on the seed refresh or the next 2 s tick; wait up
    /// to <see cref="SlotsWaitBudget"/> for it (polling the cache, no device I/O of our own) so a
    /// SwitchFilter issued right after connect is honoured instead of refused.</summary>
    // #1265 — instance knob (6 s in production): bench fixtures shrink it with the refresh cadence.
    internal TimeSpan SlotsWaitBudget { get; set; } = TimeSpan.FromSeconds(6);

    private async Task<IReadOnlyList<FilterSlotDto>?> WaitForSlotsAsync(IFilterWheelDevice client, CancellationToken ct) {
        var deadline = DateTimeOffset.UtcNow + SlotsWaitBudget;
        while (DateTimeOffset.UtcNow < deadline) {
            IReadOnlyList<FilterSlotDto>? slots;
            lock (_gate) {
                if (!_lifecycle.IsLive(client)) {
                    return null;
                }
                slots = _slots;
            }
            if (slots is not null) {
                return slots;
            }
            await Task.Delay(200, ct).ConfigureAwait(false);
        }
        lock (_gate) {
            // Same liveness guard as inside the loop: a different wheel adopted in the final
            // 200 ms must not have its slot list validated against and then written to the
            // captured (now disposed) client.
            return _lifecycle.IsLive(client) ? _slots : null;
        }
    }

    // Copy-on-read under ProfileFiltersLock so iteration can never observe a concurrent import
    // mutating the observable collection. The only in-daemon writer is ImportProfileFilters (same
    // lock); the snapshot is tiny (filter count).
    private List<FilterInfo>? SnapshotProfileFilters() {
        lock (ProfileFiltersLock) {
            var filters = ProfileFilters();
            return filters is null ? null : new List<FilterInfo>(filters);
        }
    }

    // The module owns the race, the settle poll and the faults. The terminal condition is the wheel's own
    // position read (ASCOM: -1 while rotating) equal to the target. A failed read keeps the wait polling.
    // #2450 — a wheel can still turn for the first-connect home, after a connect or for a change by the person, and some refuse
    // a position then. That is no jam: the change is sent once more when the wheel rests, or fails at the bound of a change.
    private async Task RunFilterChangeAsync(IFilterWheelDevice client, short target, CancellationToken ct) {
        bool turns;
        lock (_gate) {
            _focusBaseline ??= _runtime.CurrentSlot; // it can have come since the change began
            turns = _runtime.CurrentSlot is null;
        }
        await RunAsync(() => {
            try {
                if (!turns) {
                    SendPosition(client, target);
                }
            } catch (Exception) {
                if (PollPosition(client) is not < 0) {
                    throw;
                }
                turns = true;
            }
        }, position => turns ? position >= 0 : position == target).ConfigureAwait(false);
        if (turns) {
            lock (_gate) {
                _focusBaseline ??= _runtime.CurrentSlot; // not known before
            }
            await RunAsync(() => SendPosition(client, target), position => position == target).ConfigureAwait(false);
        }

        Task RunAsync(Action call, Func<short, bool> isDone) {
            var loggedReadFailure = false;
            short? polled = null;
            return Command.RunAsync(new DeviceCommandRequest($"filter change to position {target}",
                Call: call,
                IsLive: () => _lifecycle.IsLive(client),
                CurrentDevice: () => _lifecycle.DeviceIfCurrent(client),
                Terminal: () => {
                    polled = PollPosition(client);
                    if (polled is null && !loggedReadFailure) {
                        LogPositionPollFailed();
                        loggedReadFailure = true;
                    }
                    return polled is short position ? isDone(position) : null;
                },
                Rests: () => polled >= 0), ct);
        }
    }

    // One Position read of a change that waits for the wheel (null: it failed), folded straight into the §32.4 runtime
    // cache so GetReading stays current WITHOUT a second Position read per tick. A failed read, and one from before a newer
    // change was sent, keep the prior cached runtime.
    private short? PollPosition(IFilterWheelDevice client) {
        int changes;
        lock (_gate) {
            changes = _positionChanges;
        }
        var polled = ReadPositionSafe(client);
        if (polled is short position) {
            lock (_gate) {
                if (changes == _positionChanges && _lifecycle.IsLive(client)) {
                    _positionChanges++;
                    _runtime = RuntimeAt(position);
                }
            }
        }
        return polled;
    }

    // Polls the device directly until it reports the target position (ASCOM: -1 while rotating). Only the REST
    // background change waits this way (ChangeInBackgroundAsync); the Sequencer's ChangeFilter runs through the
    // command module. Delay-before-check gives the driver one poll interval to leave the old position before the
    // first read. False on timeout / a dropped-or-superseded connection.
    private async Task<bool> WaitForPositionAsync(IFilterWheelDevice client, short target, CancellationToken ct) {
        var loggedReadFailure = false;
        for (var i = 0; i < FilterChangeSettleMaxPolls; i++) {
            await Task.Delay(FilterChangePollInterval, ct).ConfigureAwait(false);
            bool stillOurClient;
            lock (_gate) {
                stillOurClient = _lifecycle.IsLive(client);
            }
            if (!stillOurClient) {
                return false; // disconnected / superseded — the change can't be confirmed
            }
            var position = PollPosition(client);
            if (position is null) {
                if (!loggedReadFailure) {
                    LogPositionPollFailed();
                    loggedReadFailure = true;
                }
                continue; // failed read: poll again
            }
            if (position == target) {
                return true;
            }
        }
        LogFilterChangeTimedOut(target);
        // §42.4 — the §42.2 "EFW jam" row: the write dispatched fine but the wheel still isn't at
        // the target position after the full settle bound.
        PublishOpFault(client, EquipmentFaultKind.StallTimeout,
            $"filter wheel still not at position {target} after {FilterChangeSettleMaxPolls * FilterChangePollInterval.TotalSeconds:0}s");
        return false;
    }

    // §42.4 — op-channel fault publish: snapshot the device under the gate, publish off-lock
    // (EquipmentFaultHub.Publish is non-blocking and never throws into the caller). A fault may
    // only be blamed on the LIVE client — an op whose client was superseded or disposed by a user
    // disconnect/reconnect mid-call must stay a log line (the §42.3 probe owns genuine disconnects),
    // so the liveness check and the device snapshot share one critical section.
    private void PublishOpFault(IFilterWheelDevice client, EquipmentFaultKind kind, string details) {
        if (_faults is null) {
            return;
        }
        DiscoveredDeviceDto? device;
        lock (_gate) {
            if (!_lifecycle.IsCurrent(client)) {
                return;
            }
            device = _lifecycle.Device;
        }
        _faults.Publish(new EquipmentFaultEvent(Contracts.DeviceType.FilterWheel, device?.UniqueId, device?.Name,
            kind, details, DateTimeOffset.UtcNow));
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-poll read boundary: a transient Position read throws; report null ('unknown') so the wait keeps polling (and logs once) rather than faulting. CA1031's log-and-recover boundary applies.")]
    private static short? ReadPositionSafe(IFilterWheelDevice client) {
        try {
            return client.Position;
        } catch (Exception) {
            return null;
        }
    }

    private OpenAstroAra.Core.Utility.ObserveAllCollection<FilterInfo>? ProfileFilters() =>
        _profileService?.ActiveProfile?.FilterWheelSettings?.FilterWheelFilters;

    /// <summary>#2450 — the slot for a plan, with the name that it has: by a name that the wheel gives, else by the plan's position, else
    /// by a name from Settings. Nobody need have typed those, so they do not overrule a position. Null: no such filter.</summary>
    internal static FilterInfo? FindSlot(IReadOnlyList<FilterSlotDto> own, IReadOnlyList<string>? labels, FilterInfo asked) {
        var named = FiltersOf(WithNames(own, labels));
        return (AskedFilter.Find(FiltersOf(own), asked) ?? AskedFilter.Find(named, asked)) is { } found ? named[found.Position] : null;
    }

    private static FilterInfo FilterOf(FilterSlotDto slot) => new(slot.Name, slot.FocusOffset, (short)slot.Position);

    internal static List<FilterInfo> FiltersOf(IReadOnlyList<FilterSlotDto> slots) => slots.Select(FilterOf).ToList();

    // Resolves a wheel position to its FilterInfo: the active profile's entry wins (it carries the
    // user-edited autofocus settings SwitchFilter round-trips), then the device slot name, then null
    // ("unknown position"). Extracted (internal) for direct sim-free unit testing.
    internal static FilterInfo? ResolveFilter(IList<FilterInfo>? profileFilters, IReadOnlyList<FilterSlotDto>? slots, int position) {
        if (profileFilters is not null) {
            foreach (var filter in profileFilters) {
                if (filter.Position == position) {
                    return filter;
                }
            }
        }
        if (slots is not null && position >= 0 && position < slots.Count) {
            return FilterOf(slots[position]);
        }
        return null;
    }

    private void ImportProfileFilters(List<FilterSlotDto> slots) {
        // Resolve the collection reference INSIDE the lock (consistent with SnapshotProfileFilters)
        // so a concurrent ActiveProfile swap can't land the import in an orphaned collection.
        lock (ProfileFiltersLock) {
            var filters = ProfileFilters();
            if (filters is null) {
                return; // REST-only construction (unit tests): no profile to import into
            }
            SyncProfileFilters(filters, slots);
            // #1675 — a saved offset also wins over an entry this daemon run imported earlier (another profile's).
            foreach (var saved in _profileStore?.GetFilterFocusOffsets()?.Offsets ?? []) {
                if (filters.FirstOrDefault(f => f.Position == saved.Position) is { } filter) {
                    filter.FocusOffset = saved.Offset;
                }
            }
        }
        LogProfileFiltersImported(slots.Count);
    }

    /// <summary>The connected wheel's names are the truth for filter names (AlpacaBridge carries the
    /// user's own names, else "Filter N"), so mirror them into the profile's slot labels: offline
    /// sequence authoring and the planning filter-set seed then use the same names the wheel will
    /// report at run time. Writes only on a change, so a reconnect doesn't churn the profile file.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Profile-write boundary: a failed label write is logged as itself, not as the runtime read failure the caller's catch would report.")]
    internal void MirrorSlotLabels(List<FilterSlotDto> slots) {
        if (_profileStore is null) {
            return;
        }
        try {
            var current = _profileStore.GetFilterWheelLabels().Labels;
            var labels = SlotLabels(slots, current);
            if (labels is null || labels.SequenceEqual(current)) {
                return;
            }
            _profileStore.PutFilterWheelLabels(new FilterWheelLabelsDto(labels));
            LogSlotLabelsMirrored(labels.Count);
        } catch (Exception ex) {
            LogSlotLabelsMirrorFailed(ex);
        }
    }

    /// <summary>The slot labels for a device's slots, inside the labels endpoint's limits (1–32
    /// entries, 64 characters each); null when the wheel reported no slots. A slot the device leaves
    /// unnamed keeps its <paramref name="current"/> label, as <see cref="SyncProfileFilters"/> keeps
    /// the profile's filter name. Pure.</summary>
    internal static List<string>? SlotLabels(List<FilterSlotDto> slots, IReadOnlyList<string>? current = null) {
        if (slots.Count == 0) {
            return null;
        }
        var labels = new List<string>(Math.Min(slots.Count, 32));
        foreach (var slot in slots.OrderBy(s => s.Position).Take(32)) {
            var name = slot.Name.Trim();
            if (name.Length == 0 && current is not null && slot.Position >= 0 && slot.Position < current.Count) {
                name = current[slot.Position];
            }
            labels.Add(name.Length > 64 ? name[..64] : name);
        }
        return labels;
    }

    // NINA import-on-connect semantics: the device is the truth for slot COUNT and for every slot's
    // NAME; entries the profile already has at a still-valid position keep everything else (they may
    // carry user-edited autofocus exposure/binning/offsets). A slot the device leaves unnamed keeps
    // the profile's name. Extracted (internal, static) for direct sim-free unit testing.
    internal static void SyncProfileFilters(IList<FilterInfo> profileFilters, List<FilterSlotDto> slots) {
        for (var i = profileFilters.Count - 1; i >= 0; i--) {
            if (profileFilters[i].Position >= slots.Count || profileFilters[i].Position < 0) {
                profileFilters.RemoveAt(i);
            }
        }
        foreach (var slot in slots) {
            var known = false;
            foreach (var filter in profileFilters) {
                if (filter.Position == slot.Position) {
                    known = true;
                    if (!string.IsNullOrWhiteSpace(slot.Name) && filter.Name != slot.Name) {
                        filter.Name = slot.Name;
                    }
                    break;
                }
            }
            if (!known) {
                profileFilters.Add(new FilterInfo(slot.Name, slot.FocusOffset, (short)slot.Position));
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Imported {Count} filters from the connected wheel into the active profile")]
    private partial void LogProfileFiltersImported(int count);

    [LoggerMessage(Level = LogLevel.Information, Message = "Mirrored the connected wheel's {Count} filter names into the profile's slot labels")]
    private partial void LogSlotLabelsMirrored(int count);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not mirror the connected wheel's filter names into the profile's slot labels")]
    private partial void LogSlotLabelsMirrorFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "filter change to position {Position} timed out waiting for the wheel to settle")]
    private partial void LogFilterChangeTimedOut(short position);

    [LoggerMessage(Level = LogLevel.Debug, Message = "filter-wheel position poll failed during settle-wait (will keep polling)")]
    private partial void LogPositionPollFailed();
}
