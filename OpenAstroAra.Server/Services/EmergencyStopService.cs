// Copyright (c) OpenAstroTech contributors.
// Derived from N.I.N.A. — Nighttime Imaging 'N' Astronomy (MPL-2.0).
// SPDX-License-Identifier: MPL-2.0

using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §35.3 emergency stop — the one-button "make everything stop moving NOW"
/// path behind <c>POST /api/v1/server/emergency-stop</c>. First, before any rung, the stop is latched in the mount's
/// stop count (#2066): Polar Align and every queued GoTo or Park that read it before treat it as a stop at once, so none
/// can start a move or turn tracking on while the rungs below run. Rungs, in order:
/// turn the dome's follow-the-mount off (#1689), then abort active sequence runs (so a still-running instruction can't
/// start a fresh exposure or slew behind the stop), then stop the mount where it is, stop the Polar Aligner, halt the rotator
/// where it is (aborting a run only stops the sequencer waiting on its move,
/// #1671), abort the in-flight exposure, stop every routine in <see cref="RigOccupancy"/> (#2142, #2143: the mount's
/// holders first — polar alignment, told to leave the mount to this ladder, Center, End Night and the Guiding step — then
/// filter-offset calibration, autofocus, the camera loops, Live View and a storage copy; a guide dark build has no stop and goes on), stop guiding,
/// stop the mount and the Polar Aligner again if a routine that holds the mount was running, switch the flat panel's light off, and switch the camera's cooler off.
/// Beside those rungs, from the mount's stop on, the dome stops (#2500, <see cref="IDomePort.StopForEmergencyAsync"/>): a dome
/// that turns and a shutter that opens; one that closes finishes, a roof only over a parked mount. The focuser and the flat panel's cover are halted where they
/// are in the same way, and the focuser once more after a routine that holds it. No rung waits for these three, only the result does. Every rung is best-effort — a
/// dead device must never block the remaining rungs — and the result reports honestly what each rung did.
/// The <c>safety.emergency_stop</c> WS event fires up-front so WILMA can
/// show the stop banner while the daemon works.
/// </summary>
public sealed partial class EmergencyStopService {
    private enum RungOutcome { Done, Failed, NotAvailable }

    private readonly ICameraService? _camera;
    private readonly Func<ISequencerService?>? _sequencerResolver;
    private readonly IGuiderService? _guider;
    private readonly ITelescopeService? _telescope;
    private readonly IFlatDeviceService? _flatDevice;
    private readonly IRotatorService? _rotator;
    private readonly RigOccupancy? _occupancy;
    private readonly INotificationService? _notifications;
    private readonly IWsBroadcaster? _ws;
    // #1689 — Func<>: the follower is registered after this service.
    private readonly Func<DomeFollower?>? _domeFollower;
    private readonly IPolarAlignerService? _polarAligner;
    private readonly IDomePort? _dome;
    private readonly IFocuserService? _focuser;
    internal bool KnowsDome => _dome is not null;
    internal bool KnowsFocuser => _focuser is not null;
    internal const string ShutterNotClosedTitle = "Emergency stop — the dome shutter did not close";
    private readonly ILogger<EmergencyStopService> _logger;

    // Single-flight: a panicked double-press must not queue a second full
    // pass (each rung is idempotent, but a second abort volley just adds
    // noise while the first is mid-flight). 0 = idle, 1 = a stop is running.
    private int _running;
    private long _stops;

    /// <summary>Counts the stops, each before its first rung: a routine whose last step must not run after a stop compares
    /// it there (the host poweroff, #1901), for this ladder ends the routines only after the device rungs.</summary>
    public long StopCount => Interlocked.Read(ref _stops);

    // A HUNG driver (as opposed to one that throws) must degrade to Failed
    // instead of stalling the ladder behind it and wedging the single-flight
    // gate for the rest of the session — abort_exposure in particular blocks
    // on the real Alpaca HTTP call, unlike the 202-style rungs. 10 s per rung
    // puts the worst-case ladder at 13 rungs plus one per Rig Occupancy routine
    // (abort runs, 8 single rungs, two mount passes of two; 12 routines with a
    // stop today, #2143), 250 s on a healthy pool. The rungs of the dome, the focuser and the cover run beside them (#2500).
    // #1985 — the window covers the connected probe and the action's synchronous prefix too.
    // Both run on a dedicated thread, so a probe that never completes or a prefix that blocks
    // holds neither the caller nor the ladder, and a rung whose work completes synchronously
    // needs no pool thread. On a starved pool, the work after a rung's first incomplete await
    // and the timeout timer both wait for a pool thread, so the bound stretches by the pool's
    // thread-injection delay: the worst case is a rung reported Failed late, never a hang.
    // Internal knob so tests can compress it.
    internal TimeSpan RungTimeout { get; set; } = TimeSpan.FromSeconds(10);

    /// <summary>Test seam: a limit for each rung by its name, so that a test about one hung rung ends that one alone. Never
    /// set in the daemon: every rung has <see cref="RungTimeout"/>.</summary>
    internal Func<string, TimeSpan>? RungTimeoutFor { get; set; }

    private TimeSpan TimeoutOf(string rung) => RungTimeoutFor?.Invoke(rung) ?? RungTimeout;

    public EmergencyStopService(
            ICameraService? camera = null,
            Func<ISequencerService?>? sequencerResolver = null,
            IGuiderService? guider = null,
            ITelescopeService? telescope = null,
            IFlatDeviceService? flatDevice = null,
            INotificationService? notifications = null,
            IWsBroadcaster? ws = null,
            ILogger<EmergencyStopService>? logger = null,
            IRotatorService? rotator = null,
            RigOccupancy? occupancy = null,
            Func<DomeFollower?>? domeFollower = null,
            IPolarAlignerService? polarAligner = null,
            IDomePort? dome = null,
            IFocuserService? focuser = null) {
        _dome = dome;
        _focuser = focuser;
        _domeFollower = domeFollower;
        _polarAligner = polarAligner;
        _camera = camera;
        _sequencerResolver = sequencerResolver;
        _guider = guider;
        _telescope = telescope;
        _flatDevice = flatDevice;
        _rotator = rotator;
        _occupancy = occupancy;
        _notifications = notifications;
        _ws = ws;
        _logger = logger ?? NullLogger<EmergencyStopService>.Instance;
    }

    /// <summary>
    /// Runs the full stop ladder. Deliberately takes no CancellationToken:
    /// the HTTP caller disconnecting must not cancel a half-finished stop.
    /// </summary>
    public async Task<EmergencyStopResultDto> ExecuteAsync() {
        if (Interlocked.CompareExchange(ref _running, 1, 0) != 0) {
            LogAlreadyRunning();
            return new EmergencyStopResultDto(
                AlreadyInProgress: true,
                RunsAborted: 0,
                ExposureAborted: false,
                GuidingStopped: false,
                MountStopped: false,
                FlatPanelLightOff: false,
                FailedRungs: Array.Empty<string>());
        }
        try {
            return await ExecuteCoreAsync().ConfigureAwait(false);
        } finally {
            Volatile.Write(ref _running, 0);
        }
    }

    private async Task<EmergencyStopResultDto> ExecuteCoreAsync() {
        Interlocked.Increment(ref _stops);
        LogTriggered();
        // #2066 — step 0, before the event and every rung: latch the stop. A rung below can take up to 10 s (the dome, the
        // run abort); a polar alignment between two turns would otherwise start its next turn, or turn tracking on, meanwhile.
        FenceMountQuietly();
        // Fires BEFORE the rungs so the client can alarm while the daemon works
        // — same contract as the §35.4 safety.unsafe event.
        await PublishAsync(WsEventCatalog.SafetyEmergencyStop, new JsonObject()).ConfigureAwait(false);

        // Failed = attempted but faulted; a device that isn't connected at all
        // is NOT a failure (a rig without a flat panel must not yell about it).
        var failedRungs = new List<string>();

        // #1689 — first: following the mount off, so the follower does not turn the dome once the mount's slew
        // is aborted (it reads a slew that ended as "the mount arrived"). A settings write, not a device call:
        // a failure is logged by the rung and is not a failed_rungs token.
        var follower = _domeFollower?.Invoke();
        await RungAsync("dome follow off", null,
            follower is null ? null : _ => { follower.TurnOff("emergency stop"); return Task.CompletedTask; }).ConfigureAwait(false);

        var (runsAborted, abortRunsOutcome) = await AbortRunsQuietlyAsync().ConfigureAwait(false);
        if (abortRunsOutcome is RungOutcome.Failed) { failedRungs.Add("abort_runs"); }
        // §35.3 step 3: stop where it is, next after the runs so no hung rung below can hold the mount up.
        // Never a park, home or slew: if the slew or park code is what went wrong, parking would repeat
        // it. Two rungs so a hung abort still gets the tracking write.
        Func<Task<bool>>? mountCanMove = _telescope is null ? null : async () => (await _telescope.GetAsync(CancellationToken.None).ConfigureAwait(false)) is { State: EquipmentConnectionState.Connected } mount && mount.Runtime?.Parked != true;
        var mountFaulted = false;
        async Task<bool> StopMountAsync(string pass) {
            var abortSlew = await RungAsync($"abort mount slew ({pass})", mountCanMove,
                _telescope is null ? null : ct => _telescope.AbortSlewAsync(ct)).ConfigureAwait(false);
            var trackingOff = await RungAsync($"mount tracking off ({pass})", mountCanMove,
                _telescope is null ? null : ct => _telescope.SetTrackingAsync(false, ct)).ConfigureAwait(false);
            mountFaulted |= abortSlew is RungOutcome.Failed || trackingOff is RungOutcome.Failed;
            return abortSlew is RungOutcome.Done && trackingOff is RungOutcome.Done;
        }
        var mountStoppedFirst = await StopMountAsync("first").ConfigureAwait(false);
        // #2500 — after the mount's stop, and not awaited here: a dome that hangs must not hold a rung back.
        var domeStop = StopDomeAsync(Task.FromResult(default(DomeEmergencyStop)), "first");
        // Halt sends no target, so what moves just stops. Aborting a run only stops the wait for its move, as with the rotator.
        var focuserStop = HaltBesideAsync("halt focuser", _focuser is null ? null : _focuser.StopForEmergency);
        var coverStop = HaltBesideAsync("halt flat cover", _flatDevice is null ? null : _flatDevice.StopCoverForEmergency);
        // #1973 — the Polar Aligner moves the mount's polar axis: stopped right after the mount.
        var alignerOutcome = await RungAsync("stop polar aligner",
            _polarAligner is null ? null : () => Task.FromResult(_polarAligner.IsPresent),
            _polarAligner is null ? null : async ct => await _polarAligner.StopAsync(null, ct).ConfigureAwait(false)).ConfigureAwait(false);
        if (alignerOutcome is RungOutcome.Failed) { failedRungs.Add("stop_polar_aligner"); }
        // Left where it stops (§35.3 step 4): Halt sends no target, so a turning rotator just stops.
        var rotatorOutcome = await RungAsync("halt rotator",
            _rotator is null ? null : async () => (await _rotator.GetAsync(CancellationToken.None).ConfigureAwait(false))?.State == EquipmentConnectionState.Connected,
            _rotator is null ? null : async ct => await _rotator.HaltAsync(null, ct).ConfigureAwait(false)).ConfigureAwait(false);
        if (rotatorOutcome is RungOutcome.Failed) { failedRungs.Add("halt_rotator"); }
        var exposureOutcome = await RungAsync("abort exposure",
            _camera is null ? null : async () => (await _camera.GetAsync(CancellationToken.None).ConfigureAwait(false))?.State == EquipmentConnectionState.Connected,
            _camera is null ? null : ct => _camera.AbortExposureAsync(ct)).ConfigureAwait(false);
        if (exposureOutcome is RungOutcome.Failed) { failedRungs.Add("abort_exposure"); }
        // #2142 — every routine the register knows, by its own stop, each bounded like a rung. Only a routine that runs
        // (its own reading): a stray Stop would clear a finished polar alignment's result.
        var routineStops = await StopRoutinesQuietlyAsync().ConfigureAwait(false);
        foreach (var stop in routineStops.Where(s => !s.Stopped)) {
            LogRoutineNotStopped(stop.Name, stop.Fault);
            if (!failedRungs.Contains(stop.FailedRung)) { failedRungs.Add(stop.FailedRung); }
        }
        var guidingOutcome = await RungAsync("stop guiding",
            _guider is null ? null : async () => (await _guider.GetAsync(CancellationToken.None).ConfigureAwait(false))?.State == EquipmentConnectionState.Connected,
            _guider is null ? null : async ct => await _guider.StopGuidingAsync(null, ct).ConfigureAwait(false)).ConfigureAwait(false);
        if (guidingOutcome is RungOutcome.Failed) { failedRungs.Add("stop_guiding"); }
        // A routine that holds the mount (polar alignment, Center, the Guiding step) can move it and turn tracking on until its stop lands, and
        // polar alignment drives the Polar Aligner: both are stopped again (#2066 — the routine leaves the mount's stop to
        // this ladder).
        if (routineStops.Any(s => (s.Holds & RigHolding.Mount) != 0)) {
            // Center turns the dome with the mount, so a turn can have come after the first stop.
            domeStop = StopDomeAsync(domeStop, "again");
            await StopMountAsync("again").ConfigureAwait(false);
            var alignerAgain = await RungAsync("stop polar aligner (again)",
                _polarAligner is null ? null : () => Task.FromResult(_polarAligner.IsPresent),
                _polarAligner is null ? null : async ct => await _polarAligner.StopAsync(null, ct).ConfigureAwait(false)).ConfigureAwait(false);
            if (alignerAgain is RungOutcome.Failed && !failedRungs.Contains("stop_polar_aligner")) { failedRungs.Add("stop_polar_aligner"); }
        }
        // A routine that holds the focuser (autofocus) can have sent it off again until its own stop landed.
        if (routineStops.Any(s => (s.Holds & RigHolding.Focuser) != 0)) {
            focuserStop = HaltAgainAsync(focuserStop, "halt focuser (again)", _focuser is null ? null : _focuser.StopForEmergency);
        }
        if (mountFaulted) { failedRungs.Add("stop_mount"); }
        var flatOutcome = await RungAsync("flat panel light off",
            _flatDevice is null ? null : async () => (await _flatDevice.GetAsync(CancellationToken.None).ConfigureAwait(false))?.State == EquipmentConnectionState.Connected,
            _flatDevice is null ? null : async ct => await _flatDevice.ApplyFlatPanelAsync(new FlatPanelRequestDto(LightOn: false), null, ct).ConfigureAwait(false)).ConfigureAwait(false);
        if (flatOutcome is RungOutcome.Failed) { failedRungs.Add("flat_panel_light_off"); }
        // A camera whose cooler is already off has nothing to switch off (not a failure), unless Ara had it
        // on and it stopped by itself: Ara would switch that one on again.
        var coolerOutcome = await RungAsync("cooler off",
            _camera is null ? null : async () => (await _camera.GetAsync(CancellationToken.None).ConfigureAwait(false)) is { State: EquipmentConnectionState.Connected } camera && (camera.Runtime is { CoolerOn: true } || _camera.CoolerCommandedOn),
            _camera is null ? null : ct => _camera.SetCoolerAsync(false, null, ct)).ConfigureAwait(false);
        if (coolerOutcome is RungOutcome.Failed) { failedRungs.Add("cooler_off"); }
        var coolerOff = coolerOutcome is RungOutcome.Done;
        var dome = await domeStop.ConfigureAwait(false);
        failedRungs.AddRange(dome.Failed ?? []);
        var focuser = await focuserStop.ConfigureAwait(false);
        if (focuser.Failed) { failedRungs.Add("halt_focuser"); }
        var cover = await coverStop.ConfigureAwait(false);
        if (cover.Failed) { failedRungs.Add("halt_flat_cover"); }

        var exposureAborted = exposureOutcome is RungOutcome.Done;
        var guidingStopped = guidingOutcome is RungOutcome.Done;
        var mountStopped = mountStoppedFirst && !mountFaulted;
        var flatLightOff = flatOutcome is RungOutcome.Done;

        LogCompleted(runsAborted, exposureAborted, guidingStopped, mountStopped, flatLightOff);

        var failedRungsJson = new JsonArray();
        foreach (var rung in failedRungs) { failedRungsJson.Add(rung); }
        await PublishAsync(WsEventCatalog.SafetyActionTaken, new JsonObject {
            ["action"] = "emergency_stop",
            ["runs_aborted"] = runsAborted,
            ["exposure_aborted"] = exposureAborted,
            ["guiding_stopped"] = guidingStopped,
            ["mount_stopped"] = mountStopped,
            ["flat_panel_light_off"] = flatLightOff,
            ["cooler_off"] = coolerOff,
            ["dome_stopped"] = dome.Stopped,
            ["dome_shutter_closes"] = dome.ShutterCloses,
            ["focuser_stopped"] = focuser.Stopped,
            ["flat_cover_stopped"] = cover.Stopped,
            ["failed_rungs"] = failedRungsJson,
        }).ConfigureAwait(false);

        await NotifyQuietlyAsync(
            "Emergency stop executed",
            (runsAborted > 0 ? $"{runsAborted} running sequence(s) aborted, " : "No sequence was running, ")
            + (exposureAborted ? "the in-flight exposure was aborted, " : string.Empty)
            + (guidingStopped ? "guiding was stopped, " : string.Empty)
            + (mountStopped ? "the mount was stopped" : "the mount was not stopped")
            + (dome.Stopped ? ", the dome was stopped" : string.Empty)
            + (dome.ShutterCloses ? ", the dome shutter goes on closing" : string.Empty)
            + (failedRungs.Contains(DomeEmergencyStop.RoofLeftOpen) ? ", the closing roof stays part way open because the mount is not known to be parked" : string.Empty)
            + (focuser.Stopped ? ", the focuser was stopped" : string.Empty)
            + (cover.Stopped ? ", the flat panel cover was stopped" : string.Empty)
            + (flatLightOff ? ", and the flat panel light was switched off" : string.Empty)
            + (coolerOff ? "; the camera's cooler was switched off" : string.Empty) + "."
            + (failedRungs.Count > 0
                ? $" ATTENTION: {failedRungs.Count} step(s) FAILED ({string.Join(", ", failedRungs)}) — check the rig manually."
                : string.Empty)).ConfigureAwait(false);

        return new EmergencyStopResultDto(
            AlreadyInProgress: false,
            RunsAborted: runsAborted,
            ExposureAborted: exposureAborted,
            GuidingStopped: guidingStopped,
            MountStopped: mountStopped,
            FlatPanelLightOff: flatLightOff,
            FailedRungs: failedRungs,
            CoolerOff: coolerOff,
            DomeStopped: dome.Stopped,
            DomeShutterCloses: dome.ShutterCloses,
            FocuserStopped: focuser.Stopped,
            FlatCoverStopped: cover.Stopped);
    }

    /// <summary>The focuser's or the cover's rung. <paramref name="halt"/> says whether the device moved and took the stop.</summary>
    private async Task<(bool Stopped, bool Failed)> HaltBesideAsync(string rung, Func<bool>? halt) {
        var stopped = false;
        var outcome = await RungAsync(rung, null, halt is null ? null : _ => { stopped = halt(); return Task.CompletedTask; }).ConfigureAwait(false);
        return outcome is RungOutcome.Failed ? (false, true) : (stopped, false); // a rung that ran out of time can still set it
    }

    /// <summary>After <paramref name="before"/>, not beside it. What the later stop says of the device counts.</summary>
    private async Task<(bool Stopped, bool Failed)> HaltAgainAsync(Task<(bool Stopped, bool Failed)> before, string rung, Func<bool>? halt) {
        var first = await before.ConfigureAwait(false);
        var again = await HaltBesideAsync(rung, halt).ConfigureAwait(false);
        return (first.Stopped || again.Stopped, again.Failed);
    }

    /// <summary>The dome's rung, after <paramref name="before"/>, with what both did together.</summary>
    private async Task<DomeEmergencyStop> StopDomeAsync(Task<DomeEmergencyStop> before, string pass) {
        var first = await before.ConfigureAwait(false);
        DomeEmergencyStop answer = default;
        var outcome = await RungAsync($"stop dome ({pass})",
            _dome is null ? null : () => Task.FromResult(_dome.GetStatus().Connected),
            _dome is null ? null : async ct => {
                var done = await _dome.StopForEmergencyAsync(MountParkedAsync).ConfigureAwait(false);
                if (done.Closed is { } closed) {
                    _ = TellIfNotClosedAsync(closed); // also when this rung ran out of time meanwhile
                }
                answer = done;
            }).ConfigureAwait(false);
        // A rung that ran out of time can still write its answer: not awaited, so not used.
        var stop = outcome is RungOutcome.Failed ? new DomeEmergencyStop(Failed: [DomeEmergencyStop.StopFailed]) : answer;
        var failed = (first.Failed ?? []).Union(stop.Failed ?? []).ToList();
        if (failed.Contains(DomeEmergencyStop.RoofLeftOpen)) {
            failed.Remove(DomeEmergencyStop.ShutterNotKnown); // the second look finds it part way
        }
        return new DomeEmergencyStop(first.Stopped || stop.Stopped,
            // The later look at the shutter counts, unless there was none.
            outcome is RungOutcome.Done ? stop.ShutterCloses : first.ShutterCloses,
            failed);
    }

    private Task<bool?> MountParkedAsync() => _telescope?.ReadParkedNowAsync(CancellationToken.None) ?? Task.FromResult<bool?>(null);

    private async Task TellIfNotClosedAsync(Task<bool> closed) {
        if (await closed.ConfigureAwait(false)) {
            return;
        }
        // The dome's own condition: the app that pressed the stop hides a second notice about the stop itself.
        await NotifyQuietlyAsync(ShutterNotClosedTitle,
            "The dome was turning while its shutter closed. Ara stopped both and sent the close again, but the shutter did not report that it is closed. It may be open. Go to the rig and close it by hand.",
            NotificationConditions.Fault(DeviceType.Dome)).ConfigureAwait(false);
    }

    /// <summary>#2066 — step 0: counts the stop in the mount's stop count, in memory, with no device call (nothing here can hang).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort latch: a fault must never block the rungs; the first mount pass still aborts the slew. Logged, never rethrown.")]
    private void FenceMountQuietly() {
        try {
            _telescope?.FenceMotion(MountStopReasons.EmergencyStop);
        } catch (Exception ex) {
            LogRungFailed("latch the stop", ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: the register never throws, but a fault here must not block the rungs behind it; logged, never rethrown.")]
    private async Task<IReadOnlyList<RoutineStop>> StopRoutinesQuietlyAsync() {
        if (_occupancy is null) {
            return [];
        }
        try {
            return await _occupancy.StopAsync(RigHolding.Any, MountStopReasons.EmergencyStop, TimeoutOf("stop routines")).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("stop routines", ex);
            return [];
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: the run abort must never block the hardware rungs behind it; logged, never rethrown.")]
    private async Task<(int Aborted, RungOutcome Outcome)> AbortRunsQuietlyAsync() {
        try {
            var sequencer = _sequencerResolver?.Invoke();
            if (sequencer is null) {
                return (0, RungOutcome.NotAvailable);
            }
            // Same hung-component guard as the device rungs: the abort only
            // touches in-memory run state today, but "no single dead
            // component may wedge this button" must hold for every rung.
            var work = RunOnOwnThread(() => sequencer.AbortActiveRunsAsync(CancellationToken.None));
            // WaitAsync, not WhenAny + Task.Delay: no 10 s timer left running (CA2027); a fault surfaces at `await work`.
            // The (Task) cast is required: SuppressThrowing throws ArgumentOutOfRangeException on a Task<T>.
            var timeout = TimeoutOf("abort runs");
            await ((Task)work).WaitAsync(timeout).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            if (!work.IsCompleted) {
                LogRungTimedOut("abort runs", timeout.TotalSeconds);
                ObserveQuietly("abort runs", work);
                return (0, RungOutcome.Failed);
            }
            return (await work.ConfigureAwait(false), RungOutcome.Done);
        } catch (Exception ex) {
            LogRungFailed("abort runs", ex);
            return (0, RungOutcome.Failed);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort rung: a dead device must never block the remaining rungs; the result DTO carries the honest false, logged, never rethrown.")]
    private async Task<RungOutcome> RungAsync(string rung, Func<Task<bool>>? connectedProbe, Func<CancellationToken, Task>? action) {
        if (action is null) {
            return RungOutcome.NotAvailable;
        }
        try {
            // #1985 — probe and action run on a dedicated thread inside ONE RungTimeout window, so a probe
            // that never completes, or an action that blocks its caller before its first await,
            // cannot hold the ladder (on a starved pool the window can stretch; see RungTimeout).
            // A registered-but-disconnected device is a routine state (a rig
            // without a flat panel, an idle guider), NOT a failure — probing
            // the cached connection state first keeps it out of failed_rungs,
            // where the service's own "is not connected" throw would land it.
            // A disconnect racing the probe still throws below and reads
            // Failed — a device dying mid-stop deserves the loud path.
            // CancellationToken.None deliberately: the caller disconnecting
            // must not cancel a half-finished stop.
            var work = RunOnOwnThread(async () => {
                if (connectedProbe is not null && !await connectedProbe().ConfigureAwait(false)) {
                    return RungOutcome.NotAvailable;
                }
                await action(CancellationToken.None).ConfigureAwait(false);
                return RungOutcome.Done;
            });
            var timeout = TimeoutOf(rung);
            await ((Task)work).WaitAsync(timeout).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            if (!work.IsCompleted) {
                LogRungTimedOut(rung, timeout.TotalSeconds);
                ObserveQuietly(rung, work);
                return RungOutcome.Failed;
            }
            return await work.ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed(rung, ex);
            return RungOutcome.Failed;
        }
    }

    // A dedicated thread, not Task.Run: the probe and the synchronous prefix start at once without
    // waiting for a pool thread, and a blocking prefix does not hold the caller. Only work up to the
    // first incomplete await runs here; its continuation runs on the pool (see RungTimeout).
    private static Task<T> RunOnOwnThread<T>(Func<Task<T>> body) =>
        Task.Factory.StartNew(body, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default).Unwrap();

    /// <summary>
    /// A timed-out rung's task keeps running (there is no way to cancel a
    /// hung driver call) — log its eventual fault instead of leaving an
    /// unobserved task exception.
    /// </summary>
    private void ObserveQuietly(string rung, Task work) {
        _ = work.ContinueWith(
            t => LogRungFailed(rung, t.Exception!.GetBaseException()),
            CancellationToken.None,
            TaskContinuationOptions.OnlyOnFaulted,
            TaskScheduler.Default);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The event is advisory; a WS fault must not fail the stop itself. Logged, never rethrown.")]
    private async Task PublishAsync(WsEvent eventType, JsonObject payload) {
        if (_ws is null) {
            return;
        }
        try {
            // ToJsonString()+Parse (not JsonSerializer.SerializeToElement) is the
            // AOT-safe JsonElement construction — matches GuiderService/SequencerService.
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(eventType, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogWsPublishFailed(eventType, ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The notification is advisory; a store fault must not fail the stop itself. Logged, never rethrown.")]
    private async Task NotifyQuietlyAsync(string title, string message, string condition = NotificationConditions.EmergencyStop) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: NotificationSeverity.Critical,
                Category: NotificationCategory.Safety,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: NotificationConditions.RelatedEntityType,
                RelatedEntityId: condition), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogRungFailed("notify", ex);
        }
    }

    [LoggerMessage(EventId = 3531, Level = LogLevel.Critical, Message = "§35.3 emergency stop triggered")]
    private partial void LogTriggered();

    [LoggerMessage(EventId = 3532, Level = LogLevel.Information, Message = "§35.3 emergency stop already in progress — second trigger ignored")]
    private partial void LogAlreadyRunning();

    [LoggerMessage(EventId = 3533, Level = LogLevel.Information,
        Message = "§35.3 emergency stop completed: runsAborted={RunsAborted} exposureAborted={ExposureAborted} guidingStopped={GuidingStopped} mountStopped={MountStopped} flatLightOff={FlatLightOff}")]
    private partial void LogCompleted(int runsAborted, bool exposureAborted, bool guidingStopped, bool mountStopped, bool flatLightOff);

    [LoggerMessage(EventId = 3534, Level = LogLevel.Warning, Message = "§35.3 emergency stop rung '{Rung}' failed")]
    private partial void LogRungFailed(string rung, Exception exception);

    [LoggerMessage(EventId = 3536, Level = LogLevel.Warning, Message = "§35.3 emergency stop rung '{Rung}' timed out after {TimeoutSeconds}s — treating as failed; the ladder continues")]
    private partial void LogRungTimedOut(string rung, double timeoutSeconds);

    [LoggerMessage(EventId = 3537, Level = LogLevel.Warning, Message = "§35.3 emergency stop: {Routine} did not confirm its stop — the ladder continues")]
    private partial void LogRoutineNotStopped(string routine, Exception? exception);

    [LoggerMessage(EventId = 3535, Level = LogLevel.Warning, Message = "§35.3 WS publish of {EventType} failed")]
    private partial void LogWsPublishFailed(string eventType, Exception exception);
}