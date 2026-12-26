#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;

namespace OpenAstroAra.Server.Services;

/// <summary>Every <c>reason</c> of <c>GET /api/v1/server/busy</c>. The list is fixed: AlpacaBridge and the app read it.</summary>
public static class RigBusyReasons {
    /// <summary>A Session: starting, running, paused, awaiting the person or aborting.</summary>
    public const string Plan = "plan";
    /// <summary>A camera takes frames, or a frame is still being saved.</summary>
    public const string Exposure = "exposure";
    public const string Guiding = "guiding";
    /// <summary>The guider calibrates, guide darks or a defect map are built, or filter offsets are calibrated.</summary>
    public const string Calibration = "calibration";
    public const string PolarAlign = "polar-align";
    public const string Slew = "slew";
    /// <summary>The mount tracks and nothing else runs. It counts for this answer only (ADR 0025 rule 8).</summary>
    public const string Tracking = "tracking";
    /// <summary>Anything else, and a reading that failed.</summary>
    public const string Other = "other";
}

/// <summary>
/// <c>GET /api/v1/server/busy</c> — may this computer be updated now? An update stops the daemon and the guider, so the
/// answer is wider than any other busy question: Rig Occupancy first (ADR 0025), then what no routine holds, and last a
/// mount that only tracks, because nothing would stop it before it meets the pier while the daemon is away. Every reading
/// is one the daemon already keeps in memory, so a device that stopped answering cannot hold the answer up.
/// </summary>
/// <param name="calibrationBuild">Whether the guider builds a dark library or a defect map, whoever asked for it: a build
/// from the calibration screens is in no routine, and the guider reads "Stopped" meanwhile.</param>
public sealed class RigBusy(RigOccupancy occupancy, ICameraService camera, IGuideCameraPort guider, Func<bool> calibrationBuild,
        ITelescopeService telescope, IServerUpdateService update, IStorageDeviceService storage) {

    /// <summary>The answer now. Never throws: a reading that fails cannot say the rig is idle, so it counts as busy.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A reading that throws cannot say the rig is idle: the answer is busy, never an error the updater has to guess about.")]
    public ServerBusyDto Read() {
        string? reason;
        try {
            reason = Reason();
        } catch (Exception) {
            reason = RigBusyReasons.Other;
        }
        return new ServerBusyDto(reason is not null, reason);
    }

    /// <summary>Whether "Restart when idle" has to wait (#1951): for everything <see cref="Read"/> counts but a mount that
    /// only tracks. That does not end by itself, and the mount tracks on for the seconds that a restart takes. A tracking
    /// mount whose Slewing read failed may slew, so it holds the restart.</summary>
    public bool HoldsRestart() => Read() is { Busy: true } busy
        && (busy.Reason != RigBusyReasons.Tracking || telescope.MotionReading.Unknown);

    private string? Reason() {
        if (occupancy.BusyReason() is { } routine) {
            return routine;
        }
        if (!camera.IsFreeToCapture(this) || camera.HasPendingFrameSaves) {
            return RigBusyReasons.Exposure;
        }
        if (guider.AppState is { } state && GuideCameraCustody.IsBusy(state)) {
            return state == "Calibrating" ? RigBusyReasons.Calibration : RigBusyReasons.Guiding;
        }
        if (calibrationBuild()) {
            return RigBusyReasons.Calibration;
        }
        var mount = telescope.MotionReading;
        if (mount.State == "slewing") {
            return RigBusyReasons.Slew;
        }
        if (update.IsApplying || storage.IsHelperRunning) {
            return RigBusyReasons.Other;
        }
        if (mount.State == "tracking") {
            return RigBusyReasons.Tracking;
        }
        // Its Slewing or Tracking read failed: Ara cannot say that the mount stands still.
        return mount.Unknown ? RigBusyReasons.Other : null;
    }
}
