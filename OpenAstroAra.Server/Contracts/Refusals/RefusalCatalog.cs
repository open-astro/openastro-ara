#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts.Refusals;

/// <summary>
/// A declared refusal (ADR 0022): the rig declining a request for a reason the user can fix. Only
/// <see cref="RefusalCatalog"/> creates one, so a module cannot refuse with an undeclared string. The
/// token travels as the problem's <c>reason</c>; <see cref="Title"/> is the human title and never a token.
/// </summary>
public readonly record struct RefusalCause {
    public string Token { get; }
    public int Status { get; }
    public string Title { get; }
    /// <summary>The extension names a refusal of this cause may carry (snake_case).</summary>
    public IReadOnlyList<string> ParameterNames { get; }
    internal RefusalCause(string token, int status, string title, params string[] parameterNames) {
        Token = token;
        Status = status;
        Title = title;
        ParameterNames = parameterNames;
    }
    public override string ToString() => Token;
}

/// <summary>Every declared <see cref="RefusalCause"/>, once (ADR 0022). The <c>RefusalReason</c> schema in
/// <c>openapi.yaml</c> is built from <see cref="All"/>; the client's <c>RefusalCause</c> enum must equal it.</summary>
public static class RefusalCatalog {
    // Slice 1: the pointing endpoints (Check, solve a frame, Center).
    public static readonly RefusalCause NoCamera = new("no-camera", 409, "No camera is connected", "missing");
    public static readonly RefusalCause CameraBusy = new("camera-busy", 409, "The camera is busy");
    public static readonly RefusalCause GateStuck = new("gate-stuck", 409, "The camera's capture gate is stuck");
    public static readonly RefusalCause CenterInProgress = new("center-in-progress", 409, "Another centring is running", "job_id");
    public static readonly RefusalCause OpticsNotSet = new("optics-not-set", 422, "Optics not set", "missing");
    public static readonly RefusalCause SolverNotSet = new("solver-not-set", 422, "The plate solver is not set up");
    public static readonly RefusalCause CaptureSettingsUnsupported = new("capture-settings-unsupported", 422, "The camera cannot take that exposure");
    public static readonly RefusalCause StorageUnavailable = new("storage-unavailable", 409, "The storage disk is missing");

    // The drive is there and critically full, under a policy that then stops imaging (#1847): not the same as a missing one.
    public static readonly RefusalCause StorageFull = new("storage-full", 409, "The storage disk is full", "free_gb");
    // The Bahtinov readout runs, so the mask is on: no plan and no autofocus sweep through it (#1299).
    public static readonly RefusalCause BahtinovFocusActive = new("bahtinov-focus-active", 409, "The Bahtinov focus readout is running");
    // A skip of the whole target while the plan is on none: not running, in its own start or end steps, or between two.
    public static readonly RefusalCause NoTargetInHand = new("no-target-in-hand", 409, "The plan is not on a target");
    // Resume of a run the bad weather paused, while the dome does not read fully open (#1901). Ara never opens it.
    // `dome` is what the rig reads: closed, not_fully_open or not_seen; or still_unsafe while the conditions read unsafe.
    public static readonly RefusalCause DomeNotOpen = new("dome-not-open", 409, "The dome is not open", "dome");
    // "Use the angle the camera has now" for a run that does not ask about the camera's angle (#2344): it went on, or another
    // device answered first.
    public static readonly RefusalCause CameraTurnNotAsked = new("camera-turn-not-asked", 409, "The plan does not wait for the camera to be turned");
    // Take One on a daemon that runs without its frame catalog: a frame could not be filed, so none is taken.
    public static readonly RefusalCause FrameCatalogUnavailable = new("frame-catalog-unavailable", 409, "The rig cannot file frames");

    // One focus routine at a time (#1675): autofocus, guide-camera focus, the Bahtinov readout and a second calibration
    // are refused while a focus offset calibration runs, also between its autofocus runs.
    public static readonly RefusalCause OffsetCalibrationActive = new("offset-calibration-active", 409, "A focus offset calibration is running");
    // The other way round: a plan or another routine holds a camera or the focuser. `routine` names it (RunningRoutine.Token,
    // or `guiding` for guiding by itself; `guide_darks_put_back` is no build but the end of an earlier one).
    public static readonly RefusalCause AnotherRoutineRunning = new("another-routine-running", 409, "Another routine is running", "routine");
    // A guide dark build (#2321) while the guider does not say the guide camera's binning: it gives no answer, or its camera is
    // not connected. The build could then change the binning in use.
    public static readonly RefusalCause GuideBinningUnknown = new("guide-binning-unknown", 409, "The guide camera's binning is not known");
    // A calibration needs a camera, a focuser and a filter wheel. The first that is not connected is the cause; `missing` (of
    // no-camera too) lists them all: camera, focuser, filter_wheel. A filter change without its wheel and a focuser
    // command without its focuser (#2366) have no `missing`.
    public static readonly RefusalCause FocuserNotConnected = new("focuser-not-connected", 409, "No focuser is connected", "missing");
    public static readonly RefusalCause FilterWheelNotConnected = new("filter-wheel-not-connected", 409, "No filter wheel is connected", "missing");
    // What a focus offset calibration cannot run with: a wheel turned by hand, a focuser without positions, one filter alone.
    public static readonly RefusalCause OffsetCalibrationManualWheel = new("offset-calibration-manual-wheel", 409, "The filter wheel is a manual one");
    public static readonly RefusalCause OffsetCalibrationRelativeFocuser = new("offset-calibration-relative-focuser", 409, "The focuser is a relative one");
    public static readonly RefusalCause OffsetCalibrationNoFilter = new("offset-calibration-no-filter", 409, "No filter to calibrate");
    // A cancel with no calibration running, and a save or discard with none finished (or its results saved or dropped already).
    public static readonly RefusalCause OffsetCalibrationNotRunning = new("offset-calibration-not-running", 409, "No focus offset calibration is running");
    public static readonly RefusalCause OffsetCalibrationNoResults = new("offset-calibration-no-results", 409, "No finished focus offset calibration");
    // A cancel with no autofocus running, whoever would have started it.
    public static readonly RefusalCause AutofocusNotRunning = new("autofocus-not-running", 409, "No autofocus is running");

    // "This filter is in" and "Cancel swap" are for the wheel turned by hand (#1298): another wheel is the selected one, or none.
    public static readonly RefusalCause NotManualFilterWheel = new("not-manual-filter-wheel", 409, "The manual filter wheel is not in use");
    // The manual wheel's filters are the profile's filter labels, and there are none.
    public static readonly RefusalCause ManualWheelNoFilters = new("manual-wheel-no-filters", 409, "The manual filter wheel has no filters");
    // The connected guider's own camera as the main camera: two programs on one sensor break guiding. ?force=true overrides.
    public static readonly RefusalCause GuideCameraInUse = new("guide-camera-in-use", 409, "The guider is using that camera");

    // Slice 2: a GoTo under the profile's horizon limit (#2044).
    public static readonly RefusalCause BelowHorizonLimit = new("below-horizon-limit", 409, "The target is below the horizon limit", "altitude_deg", "limit_deg");

    // Slice 2: a GoTo below the pole that would turn the counterweight past its limit (#2073).
    public static readonly RefusalCause CounterweightLimit = new("counterweight-limit", 409, "The target would turn the counterweight past its limit", "hour_angle_hours", "counterweight_angle_deg", "limit_deg");
    // A GoTo, Sync, Center or polar alignment before the mount's clock is set from the synced rig clock and checked (#2071).
    public static readonly RefusalCause MountClockNotVerified = new("mount-clock-not-verified", 409, "Mount clock not verified");

    // #2367 — a GoTo, or a sync that names its epoch, while the mount's coordinate system (J2000 or JNOW) cannot be read: the
    // place cannot be put in the mount's frame without a guess.
    public static readonly RefusalCause MountFrameUnknown = new("mount-frame-unknown", 409, "The mount's coordinate system is not known");

    // Slice 2: End Night (#1901).
    public static readonly RefusalCause EndNightInProgress = new("end-night-in-progress", 409, "End Night is already running");
    // #1185 — one plan at a time: another plan's run is not over (starting, running, paused, waiting for the person or
    // stopping). The parameters name it, so the app can say which one to stop.
    public static readonly RefusalCause AnotherPlanRunning = new("another-plan-running", 409, "Another plan is running",
        "running_sequence_id", "running_sequence_name", "running_state");
    // #1901 — the host's poweroff or restart was asked for, and the package's helper for it is not on this host.
    public static readonly RefusalCause HostActionUnavailable = new("host-action-unavailable", 409, "The rig's computer cannot do that from the app");
    // #1901 — an update installs, or a drive is formatted or checked: the host must not go down in the middle of it.
    public static readonly RefusalCause HostBusy = new("host-busy", 409, "The rig's computer is installing an update or working on a drive");

    // Slice 2: a mount whose reported position is not trusted after a power loss (#2070).
    public static readonly RefusalCause MountPositionUnverified = new("mount-position-unverified", 409, "The mount's position is unverified", "position_unverified_reason", "home_is_sensor_search");

    // Polar Align never unparks the mount: unpark it and send it Home first.
    public static readonly RefusalCause PolarAlignMountParked = new("polar-align-mount-parked", 409, "The mount is parked");
    // Polar Align starts from the mount's Home position: a mount that can find Home by itself and is not there is refused.
    // Send it Home first, then start again.
    public static readonly RefusalCause PolarAlignNotHome = new("polar-align-not-home", 409, "The mount is not at Home");
    // A start from here (polar_align.start_mode "here") whose planned RA turns are not safe from where the mount points:
    // under the horizon, past the clearance limit, or the counterweight above level, even at the narrowest turn. The
    // detail says why and where to point instead; point there and start again.
    public static readonly RefusalCause PolarAlignNotSafeHere = new("polar-align-not-safe-here", 409, "Polar Align cannot turn the mount safely from here", "risks");
    // #2066 — Polar Align holds the mount's motion owner for its whole run (its solves and the adjust loop included): a GoTo,
    // a sync, Center, Park or Home meanwhile is refused, a REST Park or Home whose checks were still running when it took the
    // mount too. A pad move is refused only while a turn runs (or its stop is not confirmed yet). Stop Polar Align first. A
    // pad stop (rate 0) and Stop Mount are never refused; the safety, fault and shutdown parks end Polar Align first.
    public static readonly RefusalCause PolarAlignMovingMount = new("polar-align-moving-mount", 409, "Polar alignment is moving the mount");
    // Another routine holds the mount's motion owner, or the guider guides or calibrates: Polar Align would turn the
    // mount beside another motion. Let it end, or stop guiding, and start again.
    public static readonly RefusalCause PolarAlignMountBusy = new("polar-align-mount-busy", 409, "The mount or the guider is busy");

    // #1589 — the user confirms a profile's meridian flip only after one ran to the end.
    public static readonly RefusalCause FirstFlipNotCompleted = new("first-flip-not-completed", 409, "No completed meridian flip to confirm");

    // #1589 — a GoTo to a target at or above the profile's clearance limit (clearance_limit_enabled on): the camera
    // or rotator could reach the pier or tripod there.
    public static readonly RefusalCause AboveClearanceLimit = new("above-clearance-limit", 409, "The target is above the clearance limit", "altitude_deg", "limit_deg");

    // #2173 — the plate-solve check of the mount's position while it is trusted already (or not read yet): nothing to check.
    public static readonly RefusalCause PoseCheckNotNeeded = new("pose-check-not-needed", 409, "The mount's position is not unverified");
    // #2173 — the plate-solve check's Sync with no current mismatch offer (no check_id, a stale one, or another mount session):
    // check the position again, then tap Sync.
    public static readonly RefusalCause PoseSyncNotOffered = new("pose-sync-not-offered", 409, "No plate-solve Sync is on offer");
    // #2173 — the plate-solve check with no mount connected.
    public static readonly RefusalCause MountNotConnected = new("mount-not-connected", 409, "No mount is connected");

    // A rotator move past the profile's rotator limits (rotator_min_angle_deg, rotator_max_angle_deg). All angles are mechanical.
    public static readonly RefusalCause RotatorOutOfRange = new("rotator-out-of-range", 409, "The rotator cannot turn to that angle", "target_deg", "min_deg", "max_deg");
    // The profile limits the rotator, and the rotator does not report where it is: Ara cannot keep it inside them.
    public static readonly RefusalCause RotatorAngleUnreadable = new("rotator-angle-unreadable", 409, "The rotator's angle cannot be read");
    // #2366 — a move, a reverse, a sync or a halt with no rotator connected.
    public static readonly RefusalCause RotatorNotConnected = new("rotator-not-connected", 409, "No rotator is connected");
    // #2366 — a cover, light or brightness command with no flat panel connected.
    public static readonly RefusalCause FlatPanelNotConnected = new("flat-panel-not-connected", 409, "No flat panel is connected");
    // #2366 — a command of the dome, or turning "follow the mount" on, with no dome connected.
    public static readonly RefusalCause DomeNotConnected = new("dome-not-connected", 409, "No dome is connected");

    // #2500 — a stop that the driver does not offer (ASCOM: Halt and HaltCover may say NotImplemented).
    public static readonly RefusalCause FocuserCannotStop = new("focuser-cannot-stop", 409, "This focuser cannot be stopped");
    public static readonly RefusalCause FlatCoverCannotStop = new("flat-cover-cannot-stop", 409, "This cover cannot be stopped");

    public static readonly IReadOnlyList<RefusalCause> All = [
        NoCamera, CameraBusy, GateStuck, CenterInProgress, OpticsNotSet, SolverNotSet, CaptureSettingsUnsupported, StorageUnavailable,
        EndNightInProgress, AnotherPlanRunning, BelowHorizonLimit, MountPositionUnverified, CounterweightLimit,
        PolarAlignMountParked, PolarAlignNotHome, PolarAlignNotSafeHere, PolarAlignMovingMount, PolarAlignMountBusy,
        FirstFlipNotCompleted, MountClockNotVerified,
        AboveClearanceLimit,
        PoseCheckNotNeeded, PoseSyncNotOffered, MountNotConnected, HostActionUnavailable, HostBusy,
        RotatorOutOfRange, RotatorAngleUnreadable,
        StorageFull, BahtinovFocusActive, NoTargetInHand, CameraTurnNotAsked, FrameCatalogUnavailable,
        OffsetCalibrationActive, AnotherRoutineRunning, FocuserNotConnected, FilterWheelNotConnected,
        OffsetCalibrationManualWheel, OffsetCalibrationRelativeFocuser, OffsetCalibrationNoFilter,
        OffsetCalibrationNotRunning, OffsetCalibrationNoResults, AutofocusNotRunning,
        NotManualFilterWheel, ManualWheelNoFilters, GuideCameraInUse,
        DomeNotOpen, GuideBinningUnknown, MountFrameUnknown,
        RotatorNotConnected, FlatPanelNotConnected, DomeNotConnected,
        FocuserCannotStop, FlatCoverCannotStop,
    ];
}
