#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>How a ladder step ended. <see cref="Cancelled"/> is only a warm-up the caller abandoned; <see cref="CutShort"/>
/// one that Ara can do no more about (the camera refused to go on with it, and its cooler is off, or Ara lost contact with the
/// camera): the camera may go, but it may still be cold.</summary>
public enum LadderOutcome { Done, Skipped, Failed, Cancelled, CutShort }

/// <summary>One step's outcome and its sentence for the summary notification (ends with a space).</summary>
public readonly record struct LadderStep(LadderOutcome Outcome, string Text);

/// <summary>Where the mount stood when <see cref="ShutdownLadder.RestMountAsync"/> ended.</summary>
public enum MountRest {
    /// <summary>The mount is parked.</summary>
    Parked,
    /// <summary>The mount cannot park or did not, and tracking was switched off.</summary>
    TrackingOff,
    /// <summary>No mount, an unreadable one, or a move that failed: the mount may still be moving.</summary>
    Unknown,
    /// <summary>No mount is chosen or the person disconnected it: there is nothing Ara could stop.</summary>
    NoMount,
}

/// <summary>The mount step's result: its <see cref="Step"/> and where the mount <see cref="Rest"/>s.</summary>
public readonly record struct MountRestResult(LadderStep Step, MountRest Rest);

/// <summary>The devices <see cref="ShutdownLadder.DisconnectAsync"/> takes down before the camera.</summary>
public enum AncillaryDevice { FilterWheel, Focuser, Rotator, FlatPanel }

/// <summary>
/// §58.12 — the steps that put a rig to bed, shared by <see cref="UnattendedShutdownService"/> and
/// End Night (#1901): stop the guider, park the mount (or stop tracking), disconnect the
/// filter wheel, focuser, rotator and flat panel, warm the cooler and switch it off, then disconnect
/// the camera. Each step is best-effort: it never throws and says in its <see cref="LadderStep"/> how
/// it ended. The caller owns the order, the boundaries between steps and the summary.
/// </summary>
public sealed partial class ShutdownLadder {

    /// <summary>The set-point the warm-up ramps toward. +10 °C is a safely
    /// "warm" TEC target for any climate; the cooler turns OFF once reached, so
    /// the sensor finishes settling to true ambient passively. On a night colder than
    /// that the sensor stops short of it, and <see cref="AsWarmAsTheNight"/> ends the ramp there.</summary>
    internal const double WarmTargetC = 10.0;

    private readonly IProfileStore? _profiles;
    private readonly IGuiderRole? _guider;
    private readonly ITelescopeMediator? _telescope;
    private readonly ICameraService? _camera;
    private readonly IFilterWheelService? _filterWheel;
    private readonly IFocuserService? _focuser;
    private readonly IRotatorService? _rotator;
    private readonly IFlatDeviceService? _flatDevice;
    private readonly RigOccupancy? _occupancy;
    // #2143 — the routine this ladder runs for (End Night's ladder): its own step does not stop it.
    private readonly string? _routine;
    private readonly ILogger _logger;

    // ─── test seams (the ClientSessionService knob pattern) ───
    /// <summary>Time scale for the warm-up loop: the set-point steps ramp °C
    /// once per (1 minute / scale). Production stays 1.0 — the camera sees the
    /// profile's true °C/min; tests raise it to compress minutes into ms.</summary>
    internal double WarmTimeScale { get; set; } = 1.0;
    /// <summary>Hard cap on the whole warm-up, per §58.12 step 5.</summary>
    internal TimeSpan WarmHardCap { get; set; } = TimeSpan.FromMinutes(30);
    /// <summary>Cap on the park attempt (mirrors §58.9 SafeRest's bound).</summary>
    internal TimeSpan ParkTimeout { get; set; } = TimeSpan.FromSeconds(90);
    /// <summary>Cap on the Find Home attempt.</summary>
    internal TimeSpan FindHomeTimeout { get; set; } = TimeSpan.FromSeconds(120);
    /// <summary>#2066, #2142 — cap on ending each routine before the Find Home or park (polar alignment's own end is
    /// bounded too, under a minute for a run stuck in a hung call). Past it the step goes on: the mount refuses the move
    /// while polar alignment still holds it, and the park step stops tracking instead.</summary>
    internal TimeSpan RoutineStopTimeout { get; set; } = TimeSpan.FromSeconds(60);
    /// <summary>Cap on <see cref="StopTrackingAsync"/>'s read-back. The mount's status is read every 2 s, and the first 5
    /// reads after a tracking write prove nothing (<see cref="MountTrackingWatch"/>), so a healthy mount takes about 12 s.</summary>
    internal TimeSpan TrackingOffTimeout { get; set; } = TimeSpan.FromSeconds(60);
    /// <summary>How often the read-back looks.</summary>
    internal TimeSpan TrackingOffPoll { get; set; } = TimeSpan.FromMilliseconds(250);

    public ShutdownLadder(
            IProfileStore? profiles = null,
            IGuiderRole? guider = null,
            ITelescopeMediator? telescope = null,
            ICameraService? camera = null,
            IFilterWheelService? filterWheel = null,
            IFocuserService? focuser = null,
            IRotatorService? rotator = null,
            IFlatDeviceService? flatDevice = null,
            ILogger? logger = null,
            RigOccupancy? occupancy = null,
            string? routine = null) {
        _profiles = profiles;
        _guider = guider;
        _telescope = telescope;
        _camera = camera;
        _filterWheel = filterWheel;
        _focuser = focuser;
        _rotator = rotator;
        _flatDevice = flatDevice;
        _occupancy = occupancy;
        _routine = routine;
        _logger = logger ?? NullLogger.Instance;
    }

    /// <summary>#2066 (ARA-2), #2142 — the mount steps' first move: every routine in <see cref="RigOccupancy"/> ends
    /// through its own stop, the mount's holders first. A running polar alignment holds the mount, and the mediator refuses
    /// a Find Home or park while it does: it ends through its takeover (it stops its motor, leaves the mount to this step
    /// and gives the mount back). A Center is cancelled, so it does not re-slew. Each stop is bounded by
    /// <see cref="RoutineStopTimeout"/>; a stop that does not return within it, or throws, is logged and the step goes on.</summary>
    public async Task EndRoutinesFirstAsync() {
        if (_occupancy is null) {
            return;
        }
        foreach (var stop in await _occupancy.StopAsync(RigHolding.Any, MountStopReasons.Shutdown, RoutineStopTimeout, except: _routine).ConfigureAwait(false)) {
            if (!stop.Stopped) {
                LogStepFailed(stop.FailedRung, stop.Fault!);
            }
        }
    }

    /// <summary>Stop the guider. The reading is only an optimization to skip a
    /// disconnected guider — if the read itself throws, the state is
    /// UNKNOWN and the stop is still attempted (an unknown guider quietly
    /// correcting a safe-rested mount is the failure mode, not a wasted
    /// no-op stop call).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown.")]
    public async Task<LadderStep> StopGuidingAsync() {
        if (_guider is null) return new(LadderOutcome.Skipped, string.Empty);
        bool? guiderConnected = null;
        try {
            guiderConnected = _guider.GetReading().Connected;
        } catch (Exception ex) {
            LogStepFailed("guider-info", ex);
        }
        if (guiderConnected == false) return new(LadderOutcome.Skipped, string.Empty);
        try {
            await _guider.StopGuidingAsync(CancellationToken.None).ConfigureAwait(false);
            return new(LadderOutcome.Done, "Guider stopped. ");
        } catch (Exception ex) {
            LogStepFailed("stop-guider", ex);
            return new(LadderOutcome.Failed, "Guider stop FAILED. ");
        }
    }

    /// <summary>Find Home, for a connected, unparked mount that can. A parked mount refuses the move
    /// and is already home; a mount that cannot find home is skipped.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown.")]
    public async Task<LadderStep> FindHomeAsync() {
        if (_telescope is null) return new(LadderOutcome.Skipped, string.Empty);
        try {
            var mount = _telescope.GetInfo();
            if (!mount.Connected || !mount.CanFindHome || mount.AtPark) return new(LadderOutcome.Skipped, string.Empty);
            await EndRoutinesFirstAsync().ConfigureAwait(false);
            using var cts = new CancellationTokenSource(FindHomeTimeout);
            var found = await _telescope.FindHome(new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(), MoveAsker.Shutdown, cts.Token).ConfigureAwait(false);
            return found
                ? new(LadderOutcome.Done, "Mount found home. ")
                : new(LadderOutcome.Failed, "Mount did not find home. ");
        } catch (Exception ex) {
            LogStepFailed("find-home", ex);
            return new(LadderOutcome.Failed, "Mount find-home FAILED. ");
        }
    }

    /// <summary>Park the mount (or stop tracking). Same moves as §58.9 SafeRest, including its two-stage
    /// shape: the park attempt gets its OWN catch so a park that fails by THROWING (the 90 s timeout
    /// cancels the token) still falls through to the tracking-stop — a tracking, unattended
    /// mount is the exact outcome this feature exists to prevent. Both moves are idempotent when safe
    /// rest already ran.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown.")]
    public async Task<MountRestResult> RestMountAsync() {
        if (_telescope is null) return new(new(LadderOutcome.Skipped, string.Empty), MountRest.Unknown);
        try {
            OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo? mount = null;
            try {
                mount = _telescope.GetInfo();
            } catch (Exception ex) {
                LogStepFailed("mount-info", ex);
            }
            if (mount is null) {
                // State unreadable — the one thing still worth trying blind
                // is the tracking stop: an unattended TRACKING mount is the
                // outcome this feature exists to prevent, and a stop sent
                // to a parked/disconnected mount is a harmless no-op.
                _telescope.SetTrackingEnabled(false);
                return new(new(LadderOutcome.Failed, "Mount state unreadable — tracking stop attempted. "), MountRest.Unknown);
            }
            if (mount.Connected) {
                await EndRoutinesFirstAsync().ConfigureAwait(false);
            }
            if (mount.CanPark && !mount.AtPark) {
                var parked = false;
                try {
                    parked = await ParkOnceAsync().ConfigureAwait(false);
                } catch (Exception ex) {
                    LogStepFailed("park-mount", ex);
                }
                if (parked) {
                    return new(new(LadderOutcome.Done, "Mount parked. "), MountRest.Parked);
                }
                var stopped = _telescope.SetTrackingEnabled(false);
                return new(new(LadderOutcome.Failed, "Park failed — tracking stopped instead. "),
                    stopped ? MountRest.TrackingOff : MountRest.Unknown);
            }
            if (mount.AtPark) {
                return new(new(LadderOutcome.Done, "Mount already parked. "), MountRest.Parked);
            }
            if (mount.Connected) {
                var stopped = _telescope.SetTrackingEnabled(false);
                return new(new(LadderOutcome.Done, "Mount cannot park — tracking stopped. "),
                    stopped ? MountRest.TrackingOff : MountRest.Unknown);
            }
            return new(new(LadderOutcome.Skipped, string.Empty), MountRest.Unknown);
        } catch (Exception ex) {
            LogStepFailed("mount-rest", ex);
            return new(new(LadderOutcome.Failed, "Mount park/tracking-stop FAILED. "), MountRest.Unknown);
        }
    }

    /// <summary>The Find Home a person chose for this shutdown: unlike <see cref="FindHomeAsync"/>, a mount that cannot
    /// do it fails the step. A parked mount stays parked: it is at rest already, and it would refuse the move.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A fault is the step's answer (Failed): the caller stops the shutdown on it.")]
    public async Task<LadderStep> SendHomeAsync() {
        try {
            var mount = _telescope?.GetInfo();
            if (mount is not { Connected: true }) return new(LadderOutcome.Failed, "The mount is not connected, so it was not sent Home. ");
            if (mount.AtPark) return new(LadderOutcome.Done, "Mount already parked: it stays there. ");
            if (!mount.CanFindHome) return new(LadderOutcome.Failed, "The mount cannot find Home. ");
        } catch (Exception ex) {
            LogStepFailed("mount-info", ex);
            return new(LadderOutcome.Failed, "Mount state unreadable: it was not sent Home. ");
        }
        return await FindHomeAsync().ConfigureAwait(false);
    }

    /// <summary>The park a person chose for this shutdown: unlike <see cref="RestMountAsync"/>, a park that does not
    /// happen fails the step, with no stop of the tracking in its place (<see cref="StopTrackingAsync"/> follows).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A fault is the step's answer (Failed): the caller stops the shutdown on it.")]
    public async Task<LadderStep> ParkMountAsync() {
        if (_telescope is null) return new(LadderOutcome.Failed, "The mount is not connected, so it was not parked. ");
        try {
            var mount = _telescope.GetInfo();
            if (!mount.Connected) return new(LadderOutcome.Failed, "The mount is not connected, so it was not parked. ");
            if (mount.AtPark) return new(LadderOutcome.Done, "Mount already parked. ");
            if (!mount.CanPark) return new(LadderOutcome.Failed, "The mount cannot park. ");
            await EndRoutinesFirstAsync().ConfigureAwait(false);
            return await ParkOnceAsync().ConfigureAwait(false)
                ? new(LadderOutcome.Done, "Mount parked. ")
                : new(LadderOutcome.Failed, "The mount did not park. ");
        } catch (Exception ex) {
            LogStepFailed("park-mount", ex);
            return new(LadderOutcome.Failed, "The mount did not park. ");
        }
    }

    private async Task<bool> ParkOnceAsync() {
        // #1589 — counted as a park, as the app's park is (the mediator park alone is not): Resume after a
        // failed flip then knows this park is not the flip's own and does not undo it.
        (_telescope as ITelescopeService)?.FenceMotion(MountStopReasons.Park);
        using var parkCts = new CancellationTokenSource(ParkTimeout);
        var progress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>();
        return await _telescope!.ParkTelescope(progress, MoveAsker.Shutdown, parkCts.Token).ConfigureAwait(false);
    }

    /// <summary>Stops the mount where it is and switches its tracking off, with no move: a slew under way is aborted.
    /// Done only once the mount itself says so: reads of "not tracking" count from after the write's grace window, because a
    /// driver can echo the value it was just given. A mount that reads tracking again is told again, until
    /// <see cref="TrackingOffTimeout"/>. A mount Ara lost contact with is a failure; with none chosen, or one the person
    /// disconnected, there is nothing to stop (<see cref="MountRest.NoMount"/>).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A fault is the step's answer (Failed, Unknown): the caller keeps the host on.")]
    public async Task<MountRestResult> StopTrackingAsync(CancellationToken abandon) {
        if (_telescope is null) return new(new(LadderOutcome.Skipped, "No mount is connected. "), MountRest.NoMount);
        try {
            var service = _telescope as ITelescopeService;
            if (!_telescope.GetInfo().Connected) {
                var device = service is null ? null : await service.GetAsync(CancellationToken.None).ConfigureAwait(false);
                return device is null or { State: EquipmentConnectionState.Disconnected }
                    ? new(new(LadderOutcome.Skipped, "No mount is connected. "), MountRest.NoMount)
                    : new(new(LadderOutcome.Failed, "Ara has no contact with the mount, so tracking is not confirmed off. "), MountRest.Unknown);
            }
            await EndRoutinesFirstAsync().ConfigureAwait(false);
            if (_telescope.GetInfo() is { AtPark: true, TrackingEnabled: false }) {
                return new(new(LadderOutcome.Done, "Mount parked, not tracking. "), MountRest.Parked);
            }
            // A GoTo on its way to the mount now is refused, and one it already runs is ended.
            service?.FenceMotion(MountStopReasons.Shutdown);
            if (service is not null && _telescope.GetInfo().Slewing) {
                await service.AbortSlewAsync(MountStopReasons.Shutdown, CancellationToken.None).ConfigureAwait(false);
            }
            // Off the worker's own thread: the write blocks on the driver.
            await Task.Run(() => _telescope.SetTrackingEnabled(false), CancellationToken.None).ConfigureAwait(false);
            var waited = System.Diagnostics.Stopwatch.StartNew();
            while (waited.Elapsed < TrackingOffTimeout) {
                var mount = _telescope.GetInfo();
                if (!mount.Connected) break;
                if (mount is { AtPark: true, TrackingEnabled: false }) {
                    return new(new(LadderOutcome.Done, "Mount parked, not tracking. "), MountRest.Parked);
                }
                if (service?.TrackingOffTicks > 0) {
                    return new(new(LadderOutcome.Done, "Tracking is off. "), MountRest.TrackingOff);
                }
                if (service?.TrackingConfirmedTicks > 0) {
                    await Task.Run(() => _telescope.SetTrackingEnabled(false), CancellationToken.None).ConfigureAwait(false);
                }
                await Task.Delay(TrackingOffPoll, abandon).ConfigureAwait(false);
            }
        } catch (OperationCanceledException) when (abandon.IsCancellationRequested) {
            return new(new(LadderOutcome.Cancelled, "Cancelled while tracking was going off. "), MountRest.Unknown);
        } catch (Exception ex) {
            LogStepFailed("tracking-off", ex);
        }
        return new(new(LadderOutcome.Failed, "Tracking is not confirmed off. "), MountRest.Unknown);
    }

    /// <summary>The last look before the host goes down: false when a connected mount tracks or moves again (a plan that
    /// did not end, another app). A mount that went away since tracking was confirmed off is at rest as far as Ara can know.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A fault reads as 'not at rest': the caller stops tracking again and confirms it.")]
    public bool MountStillAtRest() {
        try {
            return _telescope?.GetInfo() is not { Connected: true } mount || (!mount.Slewing && !mount.TrackingEnabled);
        } catch (Exception ex) {
            LogStepFailed("mount-info", ex);
            return false;
        }
    }

    /// <summary>Disconnect one ancillary device. The camera deliberately waits for the warm-up.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown.")]
    public async Task<LadderStep> DisconnectAsync(AncillaryDevice device) {
        var (name, disconnect) = device switch {
            AncillaryDevice.FilterWheel => ("Filter wheel", _filterWheel is null ? null : (Func<CancellationToken, Task<OperationAcceptedDto>>)(ct => _filterWheel.DisconnectAsync(null, ct))),
            AncillaryDevice.Focuser => ("Focuser", _focuser is null ? null : ct => _focuser.DisconnectAsync(null, ct)),
            AncillaryDevice.Rotator => ("Rotator", _rotator is null ? null : ct => _rotator.DisconnectAsync(null, ct)),
            _ => ("Flat panel", _flatDevice is null ? null : ct => _flatDevice.DisconnectAsync(null, ct)),
        };
        if (disconnect is null) return new(LadderOutcome.Skipped, string.Empty);
        try {
            await disconnect(CancellationToken.None).ConfigureAwait(false);
            return new(LadderOutcome.Done, $"{name} disconnected. ");
        } catch (Exception ex) {
            LogStepFailed($"disconnect-{name.ToLowerInvariant()}", ex);
            return new(LadderOutcome.Failed, $"{name} disconnect FAILED. ");
        }
    }

    /// <summary>
    /// §58.12 step "warm cooler": step the set-point from the current CCD
    /// temperature toward <see cref="WarmTargetC"/> at the profile's
    /// <c>CoolerRampCPerMin</c> (default 1 °C/min), then switch the cooler off.
    /// Bounded by <see cref="WarmHardCap"/>, and over sooner once the sensor is as warm as
    /// the night (<see cref="AsWarmAsTheNight"/>). A camera with the cooler already
    /// off (or no readable temperature) skips the ramp entirely. An abandon during the
    /// (long) ramp leaves the cooler ON at its current set-point and answers
    /// <see cref="LadderOutcome.Cancelled"/>; an exception answers <see cref="LadderOutcome.Failed"/>.
    /// In both cases the caller leaves the camera connected. A refused ramp step switches the cooler off early and
    /// answers <see cref="LadderOutcome.CutShort"/>, and so does a camera that Ara lost contact with.
    /// </summary>
    /// <param name="minutesLeft">Told after each ramp step how many minutes the ramp still takes at most.</param>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown.")]
    public async Task<LadderStep> WarmCoolerAsync(CancellationToken abandon, Action<int>? minutesLeft = null) {
        if (_camera is null) return new(LadderOutcome.Skipped, string.Empty);
        try {
            return await WarmAsync(_camera, minutesLeft, abandon).ConfigureAwait(false);
        } catch (Exception ex) {
            LogStepFailed("camera", ex);
            return new(LadderOutcome.Failed, "Camera warm-up/disconnect FAILED. ");
        }
    }

    /// <summary>Disconnect the camera — only AFTER the warm-up, per §58.12 (a disconnect mid-warm-up
    /// strands the TEC cold and the sensor warms violently when power drops).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort by design: a fault in one step must not stop the rest of the shutdown.")]
    public async Task<LadderStep> DisconnectCameraAsync() {
        if (_camera is null) return new(LadderOutcome.Skipped, string.Empty);
        try {
            await _camera.DisconnectAsync(null, CancellationToken.None).ConfigureAwait(false);
            return new(LadderOutcome.Done, "Camera disconnected. ");
        } catch (Exception ex) {
            LogStepFailed("camera", ex);
            return new(LadderOutcome.Failed, "Camera warm-up/disconnect FAILED. ");
        }
    }

    /// <summary>#1901 — whether the warm-up has nothing left to do: a cooler can only cool, so on a night colder than
    /// <see cref="WarmTargetC"/> the sensor stops at the outside temperature while the set-point climbs on. That is so once
    /// the set-point is <see cref="SetpointAheadC"/> above the sensor and the sensor got no warmer for
    /// <see cref="CameraService.CoolingStallTimeout"/> of ramp time with the cooler idle all along. A cooler that still
    /// works holds the sensor back itself, so its sensor only lags. A cooler whose power cannot be read counts as idle once
    /// the sensor has warmed at all: before that, a sensor that stands still may be a cold one that has not begun to.
    /// Some drivers report 0 % while the cooler still works, so the sensor must also stand still itself
    /// (<see cref="SteadyC"/>): one that still gets colder, or still creeps up, is not at the outside temperature.</summary>
    private sealed class AsWarmAsTheNight(double startTemp) {
        private const double SetpointAheadC = 2.0;
        private const double SteadyC = 0.25; // what a sensor at rest may waver
        private double _warmest = startTemp;
        private double _restingAt = startTemp;
        private bool _warmed;
        private TimeSpan _still;

        /// <summary>One look at the camera, <paramref name="elapsed"/> of ramp time after the last one.</summary>
        public bool Look(double sensor, double? coolerPowerPct, double setpoint, TimeSpan elapsed) {
            if (sensor - _warmest >= CameraService.CoolingProgressC) {
                _warmest = _restingAt = sensor;
                _warmed = true;
                _still = TimeSpan.Zero;
                return false;
            }
            if (Math.Abs(sensor - _restingAt) > SteadyC) {
                _restingAt = sensor;
                _still = TimeSpan.Zero;
                return false;
            }
            var idle = CameraService.Saturated(coolerPowerPct, cooling: false) && (_warmed || coolerPowerPct is not null);
            _still = idle ? _still + elapsed : TimeSpan.Zero;
            return _still >= CameraService.CoolingStallTimeout && setpoint - sensor >= SetpointAheadC;
        }
    }

    /// <summary>The camera's reading during the warm-up; null when there is none, which says nothing about the sensor.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A failed look at the camera must not end the warm-up: the ramp goes on to its target without it.")]
    private async Task<CameraStateDto?> ReadWarmingAsync(ICameraService camera) {
        try {
            var dto = await camera.GetAsync(CancellationToken.None).ConfigureAwait(false);
            return dto is { State: EquipmentConnectionState.Connected } ? dto.Runtime : null;
        } catch (Exception ex) {
            LogStepFailed("camera-read", ex);
            return null;
        }
    }

    private const int WarmStartLooks = 6;
    private static readonly TimeSpan WarmStartLookEvery = TimeSpan.FromSeconds(10);

    // A cooler whose state could not be read counts as on when Ara switched it on.
    private static bool MayBeCooling(ICameraService camera, CameraDto? dto) =>
        dto?.Runtime is { CoolerOn: true } || (dto?.Runtime is { CoolerStateKnown: false } && camera.CoolerCommandedOn);

    // Where the warm-up starts: at the sensor's temperature, or at the set-point, where a running cooler holds the sensor.
    private static double? WarmStart(CameraDto? dto) => dto?.Runtime.CcdTemperature ?? dto?.Runtime.CoolerSetpointC;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A ramp step that throws (interlock refusal, driver rejection) is logged and cuts the ramp short so the final cooler-off still runs; the profile read is best-effort.")]
    private async Task<LadderStep> WarmAsync(ICameraService camera, Action<int>? minutesLeft, CancellationToken abandon) {
        var dto = await camera.GetAsync(CancellationToken.None).ConfigureAwait(false);
        // One failed read must not end in a cold sensor without power: look again before that is decided.
        for (var look = 0; look < WarmStartLooks && MayBeCooling(camera, dto) && WarmStart(dto) is null; look++) {
            try {
                await Task.Delay(WarmStartLookEvery / WarmTimeScale, abandon).ConfigureAwait(false);
            } catch (OperationCanceledException) {
                return new(LadderOutcome.Cancelled, "Cooler warm-up abandoned before it began — cooler left ON. ");
            }
            dto = await camera.GetAsync(CancellationToken.None).ConfigureAwait(false);
        }
        if (dto is { State: EquipmentConnectionState.Error or EquipmentConnectionState.Connecting }) {
            return new(LadderOutcome.CutShort, "Ara has no contact with the camera: it was not warmed up and may still be cold. ");
        }
        if (!MayBeCooling(camera, dto)) {
            // Nothing to warm. A cooler that stopped by itself is switched off, or Ara would switch it on again.
            if (camera.CoolerCommandedOn) await camera.SetCoolerAsync(false, null, CancellationToken.None).ConfigureAwait(false);
            return new(LadderOutcome.Skipped, string.Empty);
        }
        if (WarmStart(dto) is not double startTemp || startTemp >= WarmTargetC) {
            // Nothing to ramp from (or already warm): just cut
            // the cooler — with the TEC near ambient there's no thermal shock.
            await camera.SetCoolerAsync(false, null, CancellationToken.None).ConfigureAwait(false);
            return new(LadderOutcome.Done, "Cooler switched off. ");
        }

        var temperatureRead = dto?.Runtime.CcdTemperature is not null;

        double rampPerMin = 1.0;
        try {
            var ramp = _profiles?.GetImagingDefaults().CoolerRampCPerMin;
            if (ramp is > 0) rampPerMin = ramp.Value;
        } catch (Exception ex) {
            LogPolicyReadFailed(ex);
        }
        // One ramp-°C step per scaled minute: the slope the hardware sees is
        // exactly the profile's °C/min at scale 1; a test scale only shortens
        // the sleeps, never changes the per-step temperature delta.
        var stepC = rampPerMin;
        var stepSleep = TimeSpan.FromMinutes(1.0 / WarmTimeScale);
        var setpoint = startTemp;
        var started = DateTimeOffset.UtcNow;
        var stepFailed = false;
        var night = new AsWarmAsTheNight(startTemp);
        double? asWarmAs = null;
        while (setpoint < WarmTargetC && DateTimeOffset.UtcNow - started < WarmHardCap) {
            setpoint = Math.Min(WarmTargetC, setpoint + stepC);
            try {
                await camera.SetCoolerAsync(true, setpoint, CancellationToken.None).ConfigureAwait(false);
            } catch (Exception ex) {
                // A ramp step that the camera service refuses (the #1076 fan interlock: fan
                // write failed with the cooler state unreadable) or that the driver rejects must
                // never skip the final cooler-off below — that is the step that matters
                // overnight. Log it, stop stepping, and fall through to the cut-off.
                LogRampStepFailed(setpoint, ex);
                stepFailed = true;
                break;
            }
            if (setpoint >= WarmTargetC) break;
            var untilCap = (WarmHardCap - (DateTimeOffset.UtcNow - started)).TotalMinutes * WarmTimeScale;
            minutesLeft?.Invoke(Math.Max(1, (int)Math.Ceiling(Math.Min((WarmTargetC - setpoint) / stepC, untilCap))));
            try {
                await Task.Delay(stepSleep, abandon).ConfigureAwait(false);
            } catch (OperationCanceledException) {
                // The caller abandoned mid-ramp: leave the cooler ON at the current
                // set-point (a returning user may resume imaging — cutting their cooling is
                // the race the abandon signal prevents) and keep the camera connected.
                return new(LadderOutcome.Cancelled, $"Cooler warm-up abandoned at {setpoint:F0}°C set-point — cooler left ON. ");
            }
            if (await ReadWarmingAsync(camera).ConfigureAwait(false) is { CcdTemperature: double sensor } reading
                    && night.Look(sensor, reading.CoolerPowerPct, setpoint, TimeSpan.FromMinutes(1))) {
                asWarmAs = sensor;
                break;
            }
        }
        await camera.SetCoolerAsync(false, null, CancellationToken.None).ConfigureAwait(false);
        // Be honest about WHICH condition ended the ramp: a hard-cap exit cut
        // the cooler off short of the target — the abrupt-ish cutoff the ramp
        // exists to soften — and the morning summary must not read like a
        // completed warm-up (the sensor may still have been cold at power cut).
        var text = stepFailed
            ? $"Cooler warm-up step to {setpoint:F0}°C FAILED — cooler switched off early. "
            : asWarmAs is double reached
                ? AsWarmAsTheNightText(WholeDegrees(startTemp), WholeDegrees(reached), warmed: reached > startTemp)
            : setpoint >= WarmTargetC && !temperatureRead
                ? $"Cooler warmed slowly from its {startTemp:F0}°C setting and switched off; the sensor's temperature could not be read. "
            : setpoint >= WarmTargetC
                ? $"Cooler warmed from {startTemp:F0}°C and switched off. "
                : $"Cooler warm-up HIT THE {WarmHardCap.TotalMinutes:F0}-minute cap at {setpoint:F0}°C set-point (target {WarmTargetC:F0}°C) — switched off early. ";
        return new(stepFailed ? LadderOutcome.CutShort : LadderOutcome.Done, text);
    }

    // "F0" alone writes a temperature just below freezing as "-0"; adding zero drops that sign.
    private static string WholeDegrees(double celsius) =>
        $"{Math.Round(celsius, MidpointRounding.AwayFromZero) + 0.0:F0}";

    // A sensor that was as warm as the night from the start did not warm "from -12°C to -12°C".
    private static string AsWarmAsTheNightText(string from, string to, bool warmed) =>
        warmed && from != to
            ? $"Cooler warmed from {from}°C to {to}°C, as warm as the night is, and switched off. "
            : $"The camera was already as warm as the night ({to}°C), and its cooler was switched off. ";

    [LoggerMessage(Level = LogLevel.Warning, Message = "SHUTDOWN_LADDER cooler warm-up step to {Setpoint}°C failed; cutting the cooler off early")]
    private partial void LogRampStepFailed(double setpoint, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "SHUTDOWN_LADDER profile read failed — using the default ramp")]
    private partial void LogPolicyReadFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "SHUTDOWN_LADDER step {Step} failed")]
    private partial void LogStepFailed(string step, Exception ex);
}