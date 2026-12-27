#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System.Text.Json.Nodes;

namespace OpenAstroAra.TestHarness.Guider;

/// <summary>
/// Builders for the PHD2 event-server notifications a guider pushes over the wire
/// (the <c>{"Event":...}</c> messages the ARA client's listener consumes). Each
/// returns a <see cref="JsonObject"/> the <see cref="FakeGuider"/> serializes and
/// frames with a newline. Only the fields the ARA client reads are populated; the
/// timestamp/host/inst envelope fields are filled with stable placeholders.
/// </summary>
public static class PhdEvents {
    private static JsonObject Base(string @event) => new() {
        ["Event"] = @event,
        ["Timestamp"] = 0.0,
        ["Host"] = "fake-guider",
        ["Inst"] = 1,
    };

    /// <summary>The greeting PHD2 sends on connect.</summary>
    public static JsonObject Version(string phdVersion = "2.6.11", string subver = "ara-fake") {
        var e = Base("Version");
        e["PHDVersion"] = phdVersion;
        e["PHDSubver"] = subver;
        e["OverlapSupport"] = true;
        e["MsgVersion"] = 1;
        return e;
    }

    /// <summary>An <c>AppState</c> notification — e.g. Stopped, Looping, Guiding, Calibrating, LostLock.</summary>
    public static JsonObject AppState(string state) {
        var e = Base("AppState");
        e["State"] = state;
        return e;
    }

    /// <summary>§42.2 structured device-fault event (openastro-guider #57) — snake_case fields.</summary>
    public static JsonObject EquipmentDisconnected(string deviceType = "camera", string reason = "USB device removed", bool reconnecting = true) {
        var e = Base("EquipmentDisconnected");
        e["device_type"] = deviceType;
        e["reason"] = reason;
        e["reconnecting"] = reconnecting;
        return e;
    }

    /// <summary>§42.2 structured device-reconnect event (openastro-guider #57).</summary>
    public static JsonObject EquipmentReconnected(string deviceType = "camera") {
        var e = Base("EquipmentReconnected");
        e["device_type"] = deviceType;
        return e;
    }

    /// <summary>The guider's quick reconnect ended without the camera; it goes on trying slowly (openastro-guider #57, #104).</summary>
    public static JsonObject EquipmentReconnectFailed(string deviceType = "camera", int attempts = 1, string reason = "the camera did not reconnect") {
        var e = Base("EquipmentReconnectFailed");
        e["device_type"] = deviceType;
        e["attempts"] = attempts;
        e["reason"] = reason;
        return e;
    }

    /// <summary>Guiding started (after calibration / on resume).</summary>
    public static JsonObject StartGuiding() => Base("StartGuiding");

    /// <summary>Guiding stopped (PHD2 sends this when a guide session ends).</summary>
    public static JsonObject GuidingStopped() => Base("GuidingStopped");

    /// <summary>Calibration started.</summary>
    public static JsonObject StartCalibration(string mount = "Mount") {
        var e = Base("StartCalibration");
        e["Mount"] = mount;
        return e;
    }

    /// <summary>Calibration finished successfully.</summary>
    public static JsonObject CalibrationComplete(string mount = "Mount") {
        var e = Base("CalibrationComplete");
        e["Mount"] = mount;
        return e;
    }

    /// <summary>One finished calibration step: its leg, how far the star moved in all, and the step number.</summary>
    public static JsonObject Calibrating(string direction, int step, double distance, string mount = "Mount") {
        var e = Base("Calibrating");
        e["Mount"] = mount;
        e["dir"] = direction;
        e["dist"] = distance;
        e["dx"] = distance;
        e["dy"] = 0.0;
        e["pos"] = new JsonArray(320.0 + distance, 240.0);
        e["step"] = step;
        e["State"] = $"{direction} step {step}, dist={distance:0.0}";
        return e;
    }

    /// <summary>The calibration failed, or someone stopped the guider during it ("Calibration manually stopped").</summary>
    public static JsonObject CalibrationFailed(string reason) {
        var e = Base("CalibrationFailed");
        e["Reason"] = reason;
        return e;
    }

    /// <summary>
    /// A single guide step. <paramref name="raDistanceRaw"/>/<paramref name="decDistanceRaw"/>
    /// are the RA/Dec raw distances (what the ARA client folds into guiding RMS);
    /// <paramref name="dx"/>/<paramref name="dy"/> are the pixel offsets (default 0 —
    /// pass them when a test needs pixel-vs-arcsec separation). <paramref name="decLimited"/> is
    /// PHD2's <c>DecLimited</c> flag: the Dec pulse was cut to the Max Dec Duration (omitted when not).
    /// </summary>
    public static JsonObject GuideStep(double raDistanceRaw, double decDistanceRaw, double dx = 0, double dy = 0,
            int? frame = null, double decDurationMs = 0, string? decDirection = null,
            double raDurationMs = 0, string? raDirection = null, bool decLimited = false) {
        var e = Base("GuideStep");
        e["dx"] = dx;
        e["dy"] = dy;
        e["RADistanceRaw"] = raDistanceRaw;
        e["DECDistanceRaw"] = decDistanceRaw;
        if (frame is int f) {
            e["Frame"] = f;
        }
        if (decDirection is not null) {
            e["DECDuration"] = decDurationMs; // PHD2 sends the length unsigned plus "North"/"South"
            e["DECDirection"] = decDirection;
        }
        if (raDirection is not null) {
            e["RADuration"] = raDurationMs;
            e["RADirection"] = raDirection;
        }
        if (decLimited) {
            e["DecLimited"] = true;
        }
        return e;
    }

    /// <summary>The guide star was lost (no longer trackable).</summary>
    public static JsonObject StarLost(int frame = 1, string status = "no star found") {
        var e = Base("StarLost");
        e["Frame"] = frame;
        e["StarMass"] = 0.0;
        e["SNR"] = 0.0;
        e["Status"] = status; // PHD2's StarLost.Status is a string (e.g. "low SNR")
        return e;
    }

    /// <summary>A guide or dither settle starts (a guiding start's follows StartGuiding, before its first GuideStep).</summary>
    public static JsonObject SettleBegin() => Base("SettleBegin");

    /// <summary>Settle progress during a dither/guide settle.</summary>
    public static JsonObject Settling(double distance, double time, double settleTime) {
        var e = Base("Settling");
        e["Distance"] = distance;
        e["Time"] = time;
        e["SettleTime"] = settleTime;
        return e;
    }

    /// <summary>Settle finished — <paramref name="status"/> 0 = success, non-zero = failed.</summary>
    public static JsonObject SettleDone(int status = 0, string? error = null) {
        var e = Base("SettleDone");
        e["Status"] = status;
        if (error is not null) {
            e["Error"] = error;
        }
        return e;
    }

    /// <summary>One frame of the looping exposures (PHD2 sends it per frame while it only loops).</summary>
    public static JsonObject LoopingExposures(int frame = 1) {
        var e = Base("LoopingExposures");
        e["Frame"] = frame;
        return e;
    }

    /// <summary>The exposures stopped (after a <c>stop_capture</c>, or a stop on the guider itself).</summary>
    public static JsonObject LoopingExposuresStopped() => Base("LoopingExposuresStopped");

    /// <summary>A guide star was chosen at this image position.</summary>
    public static JsonObject StarSelected(double x, double y) {
        var e = Base("StarSelected");
        e["X"] = x;
        e["Y"] = y;
        return e;
    }

    /// <summary>Guiding paused.</summary>
    public static JsonObject Paused() => Base("Paused");

    /// <summary>Guiding resumed.</summary>
    public static JsonObject Resumed() => Base("Resumed");

    /// <summary>A dither settle completed and guiding resumed.</summary>
    public static JsonObject GuidingDithered(double dx, double dy) {
        var e = Base("GuidingDithered");
        e["dx"] = dx;
        e["dy"] = dy;
        return e;
    }
}
