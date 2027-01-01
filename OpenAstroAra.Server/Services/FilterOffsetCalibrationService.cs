#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1675 — measures each filter's focus offset: one autofocus on the reference filter, one on each picked
/// filter in slot order, a second on the reference. A filter's offset is its best position minus the mean of
/// the two reference best positions. Runs as a §65.5 background job, so the daemon owns it; the results stay
/// here until Save, Discard or the next calibration. One focus routine at a time: it refuses to start while
/// autofocus, the Bahtinov readout, guide-camera focus or a plan runs, and the autofocus endpoint refuses
/// while it runs.
/// </summary>
public sealed class FilterOffsetCalibrationService {

    /// <summary>The trigger each measurement's autofocus run record carries.</summary>
    internal const string Trigger = "offset calibration";

    private readonly IAutofocusExecutor _autofocus;
    private readonly AutofocusRunTracker _tracker;
    private readonly IBatchJobService _jobs;
    private readonly ICameraService _camera;
    private readonly IFocuserService _focuser;
    private readonly IFocuserPort _focuserPort;
    private readonly IFilterWheelService _wheel;
    private readonly IFilterWheelRole _wheelRole;
    private readonly IProfileStore _profiles;
    private readonly IProfileService _profile;
    private readonly RigOccupancy _occupancy;
    private readonly Func<long>? _emergencyStops;

    private readonly object _gate = new();
    private Run? _run;

    public FilterOffsetCalibrationService(
            IAutofocusExecutor autofocus,
            AutofocusRunTracker tracker,
            IBatchJobService jobs,
            ICameraService camera,
            IFocuserService focuser,
            IFocuserPort focuserPort,
            IFilterWheelService wheel,
            IFilterWheelRole wheelRole,
            IProfileStore profiles,
            IProfileService profile,
            RigOccupancy occupancy,
            Func<long>? emergencyStops = null) {
        _emergencyStops = emergencyStops;
        _autofocus = autofocus;
        _tracker = tracker;
        _jobs = jobs;
        _camera = camera;
        _focuser = focuser;
        _focuserPort = focuserPort;
        _wheel = wheel;
        _wheelRole = wheelRole;
        _profiles = profiles;
        _profile = profile;
        _occupancy = occupancy;
    }

    public bool IsRunning {
        get {
            lock (_gate) {
                return _run?.State == "running";
            }
        }
    }

    /// <summary>Start a calibration of <paramref name="positions"/> (null = the default picks). Throws a
    /// <see cref="RefusalException"/> with its cause when a precondition fails (409) and
    /// <see cref="ArgumentOutOfRangeException"/> for a slot the wheel does not have (400).</summary>
    public async Task<BatchJobDto> StartAsync(IReadOnlyList<int>? positions, CancellationToken ct) {
        if (IsRunning) {
            throw AlreadyCalibrating();
        }
        // #1675 — one focus routine at a time: guide-camera focus too, though it shares no device with this.
        if (_occupancy.Running(RigHolding.MainCamera | RigHolding.Focuser | RigHolding.GuideCamera) is { } holder) {
            throw new RefusalException(RefusalCatalog.AnotherRoutineRunning, $"Focus offsets can't be calibrated while {holder.Name} is running.",
                new Dictionary<string, object?> { ["routine"] = holder.Token });
        }
        var camera = await _camera.GetAsync(ct).ConfigureAwait(false);
        var focuser = await _focuser.GetAsync(ct).ConfigureAwait(false);
        var wheel = await _wheel.GetAsync(ct).ConfigureAwait(false);
        var missing = new List<(RefusalCause Cause, string Name)>();
        if (camera?.State != EquipmentConnectionState.Connected) missing.Add((RefusalCatalog.NoCamera, "camera"));
        if (focuser?.State != EquipmentConnectionState.Connected) missing.Add((RefusalCatalog.FocuserNotConnected, "focuser"));
        if (wheel?.State != EquipmentConnectionState.Connected) missing.Add((RefusalCatalog.FilterWheelNotConnected, "filter wheel"));
        if (missing.Count > 0) {
            // The first one is the cause; the sentence and `missing` name them all.
            throw new RefusalException(missing[0].Cause, $"Connect the {string.Join(" and ", missing.Select(m => m.Name))} to calibrate focus offsets.",
                new Dictionary<string, object?> { ["missing"] = missing.Select(m => m.Name.Replace(' ', '_')).ToArray() });
        }
        if (wheel!.Manual) {
            throw new RefusalException(RefusalCatalog.OffsetCalibrationManualWheel, "Calibrating focus offsets needs a motorised filter wheel; the manual filter wheel can't change filters by itself.");
        }
        if (focuser!.Capabilities is not { AbsoluteFocuser: true } caps) {
            throw new RefusalException(RefusalCatalog.OffsetCalibrationRelativeFocuser, "Calibrating focus offsets needs an absolute focuser; a relative focuser has no positions to compare.");
        }

        var slots = wheel.Slots;
        var picks = positions?.Distinct().ToList() ?? DefaultPicks(slots);
        foreach (var p in picks) {
            if (!slots.Any(s => s.Position == p)) {
                throw new ArgumentOutOfRangeException(nameof(positions), p, $"The filter wheel has no slot {p}.");
            }
        }
        var reference = ChooseReference(slots, picks, _profiles.GetAutofocusSettings().AfFilter);
        var measured = picks.Where(p => p != reference).OrderBy(p => p).ToList();
        if (reference is null || measured.Count == 0) {
            throw new RefusalException(RefusalCatalog.OffsetCalibrationNoFilter, "Pick at least one filter besides the reference filter.");
        }
        // The full CFZ: twice the half-CFZ step the Classic sweep seeds from. Null without µm/step or optics.
        var cfz = AutofocusSweepService.CfzStepSize(caps.StepSizeUm > 0 ? caps.StepSizeUm : null, _profiles.GetOpticsSettings()) * 2;

        var previous = PreviousOffsets(slots);
        var rows = slots.Where(s => s.Position == reference || measured.Contains(s.Position)).OrderBy(s => s.Position)
            .Select(s => new Row(s.Position, s.Name, previous[s.Position])).ToList();
        var run = new Run(reference.Value, rows, cfz);
        Run? last;
        lock (_gate) {
            if (_run?.State == "running") {
                throw AlreadyCalibrating();
            }
            last = _run;
            _run = run;
        }
        BatchJobDto job;
        try {
            // A per-run identity: a finishing job of the previous run is a 409, never a silent join.
            job = _jobs.Enqueue("filter_offset_calibration", run.Order.Count, Work(run), run.Id.ToString());
        } catch (BatchJobConflictException) {
            // This run has no job and would read as running for good: the last run's results stay instead.
            lock (_gate) {
                _run = last;
            }
            throw AlreadyCalibrating();
        }
        lock (_gate) {
            run.JobId = job.JobId;
        }
        return job;
    }

    private static RefusalException AlreadyCalibrating() =>
        new(RefusalCatalog.OffsetCalibrationActive, "Focus offsets can't be calibrated while an offset calibration is already running.");

    /// <summary>Stop the running calibration. False when none is running.</summary>
    public bool TryCancel() {
        Guid jobId;
        lock (_gate) {
            if (_run?.State != "running") {
                return false;
            }
            jobId = _run.JobId;
        }
        return _jobs.TryCancel(jobId);
    }

    /// <summary>Write each measured offset into the profile's filter list (the one a filter change applies) and
    /// the profile's saved offsets. Failed and skipped filters keep theirs. False when there are no finished results.</summary>
    public bool TrySave() {
        FilterOffsetCalibrationDto results;
        lock (_gate) {
            if (_run is null || _run.State == "running") {
                return false;
            }
            results = Build(_run);
        }
        lock (FilterWheelService.ProfileFiltersLock) {
            var filters = _profile.ActiveProfile?.FilterWheelSettings?.FilterWheelFilters;
            if (filters is not null) {
                foreach (var row in results.Filters) {
                    if (row is not { Status: "measured", Offset: int offset }) {
                        continue;
                    }
                    if (filters.FirstOrDefault(f => f.Position == row.Position) is { } filter) {
                        filter.FocusOffset = offset;
                    } else {
                        filters.Add(new FilterInfo(row.Name, offset, (short)row.Position));
                    }
                }
            }
        }
        // Persisted with the profile too: the list above is rebuilt from the wheel on connect after a restart.
        var measured = results.Filters.Where(r => r is { Status: "measured", Offset: int }).ToList();
        var kept = _profiles.GetFilterFocusOffsets().Offsets.Where(o => !measured.Any(r => r.Position == o.Position));
        _profiles.PutFilterFocusOffsets(new FilterFocusOffsetsDto(
            kept.Concat(measured.Select(r => new FilterFocusOffsetDto(r.Position, r.Offset!.Value))).OrderBy(o => o.Position).ToList()));
        return TryDiscard();
    }

    /// <summary>Drop the finished results. False when there are none.</summary>
    public bool TryDiscard() {
        lock (_gate) {
            if (_run is null || _run.State == "running") {
                return false;
            }
            _run = null;
            return true;
        }
    }

    public FilterOffsetCalibrationDto? Snapshot() {
        lock (_gate) {
            return _run is null ? null : Build(_run);
        }
    }

    /// <summary>Every named slot except a dark.</summary>
    internal static List<int> DefaultPicks(IReadOnlyList<FilterSlotDto> slots) =>
        slots.Where(s => s.Name.Trim().Length > 0 && !s.Name.Contains("dark", StringComparison.OrdinalIgnoreCase))
            .Select(s => s.Position).ToList();

    /// <summary>The profile's autofocus filter, else a slot named L or Lum, else the lowest pick.</summary>
    internal static int? ChooseReference(IReadOnlyList<FilterSlotDto> slots, IReadOnlyCollection<int> picks, string? afFilter) {
        FilterSlotDto? Named(Func<string, bool> match) => slots.FirstOrDefault(s => s.Name.Trim().Length > 0 && match(s.Name.Trim()));
        if (!string.IsNullOrWhiteSpace(afFilter) && Named(n => n.Equals(afFilter.Trim(), StringComparison.OrdinalIgnoreCase)) is { } af) {
            return af.Position;
        }
        if (Named(n => n.Equals("L", StringComparison.OrdinalIgnoreCase) || n.Equals("Lum", StringComparison.OrdinalIgnoreCase)) is { } l) {
            return l.Position;
        }
        return picks.Count > 0 ? picks.Min() : null;
    }

    // The offset a filter change applies today: the profile's entry wins over the device slot, as in
    // FilterWheelService.ResolveFilter.
    private Dictionary<int, int> PreviousOffsets(IReadOnlyList<FilterSlotDto> slots) {
        var offsets = slots.ToDictionary(s => s.Position, s => s.FocusOffset);
        lock (FilterWheelService.ProfileFiltersLock) {
            var filters = _profile.ActiveProfile?.FilterWheelSettings?.FilterWheelFilters;
            foreach (var f in filters ?? Enumerable.Empty<FilterInfo>()) {
                if (offsets.ContainsKey(f.Position)) {
                    offsets[f.Position] = f.FocusOffset;
                }
            }
        }
        return offsets;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Job boundary: a filter-change fault of any kind ends the calibration as failed with its reason, after the end state is restored.")]
    private Func<Action<int>, CancellationToken, Task> Work(Run run) =>
        async (tick, ct) => {
            var emergencyStops = _emergencyStops?.Invoke() ?? 0;
            // Published only at the end: the run is over when the wheel and the focuser rest again, not before.
            var ending = "failed";
            try {
                for (var i = 0; i < run.Order.Count; i++) {
                    var row = run.Rows.First(r => r.Position == run.Order[i]);
                    lock (_gate) {
                        run.CurrentPosition = row.Position;
                        run.RunIndex = i + 1;
                    }
                    var (best, rSquared, failure) = await MeasureAsync(row, ct).ConfigureAwait(false);
                    lock (_gate) {
                        if (row.Position != run.Reference) {
                            row.BestPosition = best;
                            row.RSquared = rSquared;
                            row.FailureReason = failure;
                            row.Status = best is null ? "failed" : "measured";
                        } else if (i == 0) {
                            run.ReferenceFirst = best;
                            run.ReferenceFirstRSquared = rSquared;
                            row.FailureReason = failure;
                        } else {
                            run.ReferenceSecond = best;
                            run.ReferenceSecondRSquared = rSquared;
                            row.FailureReason = run.ReferenceFirst is null ? failure : null;
                        }
                        if (row.Position == run.Reference) {
                            row.Status = (run.ReferenceFirst ?? run.ReferenceSecond) is not null ? "measured" : i == 0 ? "pending" : "failed";
                        }
                    }
                    tick(i + 1);
                }
                lock (_gate) {
                    ending = run.ReferenceFirst is null && run.ReferenceSecond is null ? "failed" : "complete";
                    if (ending == "failed") {
                        var name = run.Rows.First(r => r.Position == run.Reference).Name;
                        run.Reason = $"The reference filter {name} failed both autofocus runs: {run.Rows.First(r => r.Position == run.Reference).FailureReason}";
                    }
                }
            } catch (OperationCanceledException) {
                ending = "cancelled";
            } catch (Exception ex) {
                lock (_gate) {
                    run.Reason = ex.Message;
                }
            } finally {
                // #2500 — after an Emergency Stop nothing moves: the wheel and the focuser stay where they are.
                if ((_emergencyStops?.Invoke() ?? 0) == emergencyStops) {
                    await ReturnToReferenceAsync(run).ConfigureAwait(false);
                }
                lock (_gate) {
                    run.State = ending;
                    run.CurrentPosition = null;
                    foreach (var row in run.Rows.Where(r => r.Status == "pending")) {
                        row.Status = row.Position == run.Reference && row.FailureReason is not null ? "failed" : "skipped";
                    }
                }
            }
            // The job lands as the calibration did; a calibration with failed filters is still complete.
            if (ending == "cancelled") {
                throw new OperationCanceledException("Offset calibration was cancelled.");
            }
            if (ending == "failed") {
                throw new InvalidOperationException(run.Reason);
            }
        };

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "One filter's autofocus may throw any device or math exception; it fails that filter, not the run. Cancellation still propagates.")]
    private async Task<(int? Best, double? RSquared, string? Failure)> MeasureAsync(Row row, CancellationToken ct) {
        // #2450 — without the name: the calibration means the slot, and another slot can have the name by now.
        await _wheelRole.ChangeFilter(new FilterInfo(string.Empty, row.PreviousOffset, (short)row.Position), null, ct).ConfigureAwait(false);
        _tracker.StampNextTrigger(Trigger);
        bool ok;
        try {
            ok = await _autofocus.RunAutofocusAsync(new Progress<ApplicationStatus>(), ct).ConfigureAwait(false);
        } catch (OperationCanceledException) {
            throw;
        } catch (Exception ex) {
            return (null, null, ex.Message);
        }
        var record = _tracker.Snapshot();
        if (ok) {
            return (record.FinalPosition ?? _focuserPort.GetPosition()) is int best
                ? (best, record.Fit?.RSquared, null)
                : (null, null, "the focuser does not say where it is");
        }
        // A Cancel from the Smart Focus pane stops the autofocus in progress: the user wants the routine stopped.
        if (record.State == "cancelled") {
            throw new OperationCanceledException("Autofocus was cancelled.");
        }
        return (null, null, record.Reason is { Length: > 0 } reason ? reason : "autofocus failed");
    }

    // Once the reference has measured, every ending puts it back in place with the focuser at its latest best.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "End-state boundary: a wheel or focuser fault here must not hide the calibration's results; it is reported in the reason.")]
    private async Task ReturnToReferenceAsync(Run run) {
        int? best;
        Row reference;
        lock (_gate) {
            best = run.ReferenceSecond ?? run.ReferenceFirst;
            reference = run.Rows.First(r => r.Position == run.Reference);
        }
        if (best is not int position) {
            return;
        }
        try {
            // Connected in place of the motorised wheel meanwhile: it would wait for a hand swap, without a time limit.
            if (await _wheel.GetAsync(CancellationToken.None).ConfigureAwait(false) is { Manual: true }) {
                throw new InvalidOperationException("the manual filter wheel can't change filters by itself");
            }
            await _wheelRole.ChangeFilter(new FilterInfo(string.Empty, reference.PreviousOffset, (short)reference.Position), null, CancellationToken.None).ConfigureAwait(false);
            await _focuserPort.MoveToAsync(position, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            lock (_gate) {
                run.Reason ??= $"Could not return to the reference filter {reference.Name}: {ex.Message}";
            }
        }
    }

    private static FilterOffsetCalibrationDto Build(Run run) {
        double? baseline = (run.ReferenceFirst, run.ReferenceSecond) switch {
            (int a, int b) => (a + b) / 2.0,
            (int a, null) => a,
            (null, int b) => b,
            _ => null,
        };
        var driftChecked = run.ReferenceFirst is not null && run.ReferenceSecond is not null && run.Cfz is not null;
        var filters = run.Rows.Select(r => r.Position == run.Reference
            ? new FilterOffsetResultDto(r.Position, r.Name, r.Status,
                baseline is double b ? (int)Math.Round(b, MidpointRounding.AwayFromZero) : null,
                baseline is null ? null : 0,
                run.ReferenceFirstRSquared ?? run.ReferenceSecondRSquared, r.PreviousOffset, r.FailureReason)
            : new FilterOffsetResultDto(r.Position, r.Name, r.Status, r.BestPosition,
                r.BestPosition is int best && baseline is double bl ? (int)Math.Round(best - bl, MidpointRounding.AwayFromZero) : null,
                r.RSquared, r.PreviousOffset, r.FailureReason)).ToList();
        return new FilterOffsetCalibrationDto(
            State: run.State,
            JobId: run.JobId,
            ReferencePosition: run.Reference,
            ReferenceName: run.Rows.First(r => r.Position == run.Reference).Name,
            ReferenceFirstPosition: run.ReferenceFirst,
            ReferenceSecondPosition: run.ReferenceSecond,
            CfzSteps: run.Cfz,
            DriftChecked: driftChecked,
            DriftWarning: driftChecked && Math.Abs(run.ReferenceFirst!.Value - run.ReferenceSecond!.Value) > run.Cfz!.Value,
            CurrentPosition: run.CurrentPosition,
            RunIndex: run.RunIndex,
            RunCount: run.Order.Count,
            Reason: run.Reason,
            Filters: filters);
    }

    // Mutable run state, guarded by _gate.
    private sealed class Run {
        public Run(int reference, List<Row> rows, int? cfz) {
            Reference = reference;
            Rows = rows;
            Cfz = cfz;
            Order = [reference, .. rows.Where(r => r.Position != reference).Select(r => r.Position), reference];
        }

        public Guid Id { get; } = Guid.NewGuid();
        public int Reference { get; }
        public List<Row> Rows { get; }
        public List<int> Order { get; }
        public int? Cfz { get; }
        public Guid JobId { get; set; }
        public string State { get; set; } = "running";
        public string? Reason { get; set; }
        public int? CurrentPosition { get; set; }
        public int RunIndex { get; set; }
        public int? ReferenceFirst { get; set; }
        public int? ReferenceSecond { get; set; }
        public double? ReferenceFirstRSquared { get; set; }
        public double? ReferenceSecondRSquared { get; set; }
    }

    private sealed class Row {
        public Row(int position, string name, int previousOffset) {
            Position = position;
            Name = name;
            PreviousOffset = previousOffset;
        }

        public int Position { get; }
        public string Name { get; }
        public int PreviousOffset { get; }
        public string Status { get; set; } = "pending";
        public int? BestPosition { get; set; }
        public double? RSquared { get; set; }
        public string? FailureReason { get; set; }
    }
}
