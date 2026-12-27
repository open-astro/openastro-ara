#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using System;
using System.Globalization;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §58.4 / §58.6 (#1138) — the pure decisions behind the meridian-flip recovery policies the profile
/// carries: whether to re-focus after the flip (<c>meridian_refocus</c>: always / if_temp_drifted / never,
/// against <c>meridian_refocus_temp_threshold_c</c>) and how to bring the guider back
/// (<c>meridian_guider_recal</c>: auto_restore / full / skip).
/// </summary>
public static class MeridianFlipPolicy {

    public const string RefocusAlways = "always";
    public const string RefocusIfTempDrifted = "if_temp_drifted";
    public const string RefocusNever = "never";

    public const string GuiderAutoRestore = "auto_restore";
    public const string GuiderFull = "full";
    public const string GuiderSkip = "skip";

    /// <summary>The refocus mode, normalised; an unknown string reads as the spec default.</summary>
    public static string RefocusMode(string? mode) => mode?.Trim().ToLowerInvariant() switch {
        RefocusAlways => RefocusAlways,
        RefocusNever => RefocusNever,
        _ => RefocusIfTempDrifted,
    };

    /// <summary>The guider mode, normalised; an unknown string reads as the spec default.</summary>
    public static string GuiderMode(string? mode) => mode?.Trim().ToLowerInvariant() switch {
        GuiderFull => GuiderFull,
        GuiderSkip => GuiderSkip,
        _ => GuiderAutoRestore,
    };

    /// <summary>
    /// What the flip does with the guider: <c>Mode</c> (how guiding comes back when a guider is
    /// connected) and <c>Required</c> (whether the pre-flip flight check demands a connected guider).
    /// An explicit <c>meridian_guider_recal</c> decides both (required unless skip). A profile from
    /// before the mode existed keeps its old behaviour exactly: guiding is restored when a guider is
    /// connected, and the legacy <c>meridian_recal_guider</c> bool alone says whether one is required
    /// — so an unguided rig that had switched it off keeps flipping without a guider.
    /// </summary>
    public static (string Mode, bool Required) GuiderPlan(SafetyPoliciesDto? safety) {
        if (safety is null) {
            return (GuiderAutoRestore, false);
        }
        if (!string.IsNullOrWhiteSpace(safety.MeridianGuiderRecal)) {
            var mode = GuiderMode(safety.MeridianGuiderRecal);
            return (mode, mode != GuiderSkip);
        }
        return (GuiderAutoRestore, safety.MeridianRecalGuider);
    }

    /// <summary>How far (degrees) an axis may be from 0 or 180 and still count as "kept" or "turned round".</summary>
    private const double FlipAngleToleranceDeg = 30;

    /// <summary>How far (degrees) an angle read again may be from the measured one and still be the same calibration.</summary>
    private const double SameCalibrationToleranceDeg = 1;

    /// <summary>True when the guider still holds the calibration Ara saw it measure, untouched.</summary>
    public static bool IsStillThe(GuiderCalibrationData measured, GuiderCalibrationData? held) {
        ArgumentNullException.ThrowIfNull(measured);
        static bool Same(double? a, double? b) => a is { } x && b is { } y && Math.Abs(Math.IEEERemainder(x - y, 360)) <= SameCalibrationToleranceDeg;
        return held is { Calibrated: true } && Same(measured.XAngleDeg, held.XAngleDeg) && Same(measured.YAngleDeg, held.YAngleDeg);
    }

    /// <summary>
    /// #1589 — whether a meridian flip reverses Dec on this mount, from a calibration on each side of the
    /// pier. The flip turns the camera round, so RA must come out turned by 180°: anything else means the
    /// camera was rotated or a calibration is bad, and nothing is learned. The guider keeps the Dec angle
    /// unless its "Meridian flip reverses Dec" is on, so a Dec angle that turned by 180° needs it on and one
    /// that stayed needs it off. Null = the two calibrations do not say.
    /// </summary>
    public static bool? FlipReversesDec(GuiderCalibrationData? before, GuiderCalibrationData? after) {
        if (before is not { Calibrated: true, XAngleDeg: { } ra1, YAngleDeg: { } dec1 }
            || after is not { Calibrated: true, XAngleDeg: { } ra2, YAngleDeg: { } dec2 }) {
            return null;
        }
        static double Turn(double from, double to) => Math.Abs(Math.IEEERemainder(to - from, 360));
        if (Turn(ra1, ra2) < 180 - FlipAngleToleranceDeg) {
            return null;
        }
        var dec = Turn(dec1, dec2);
        return dec >= 180 - FlipAngleToleranceDeg ? true
            : dec <= FlipAngleToleranceDeg ? false
            : null;
    }

    /// <summary>
    /// Whether the flip recovery re-focuses, and why. <paramref name="lastAutofocusTemperatureC"/> is the
    /// focuser temperature at the session's last completed autofocus (null = none this session);
    /// <paramref name="focuserTemperatureC"/> the focuser's reading now (NaN/null = no probe).
    /// <c>if_temp_drifted</c>: a focuser without a temperature probe (now, or at the last autofocus —
    /// the history records NaN then) cannot report drift, so it keeps the focus it has; otherwise re-focus
    /// when the drift exceeds the threshold, or when there has been no autofocus this session at all
    /// (nothing to compare against — hours of imaging have passed). <paramref name="lastAutofocusTemperatureC"/>
    /// null = no autofocus this session, NaN = one without a temperature.
    /// </summary>
    public static (bool Refocus, string Reason) RefocusDecision(string? mode, double thresholdC, double? lastAutofocusTemperatureC, double? focuserTemperatureC) {
        switch (RefocusMode(mode)) {
            case RefocusAlways:
                return (true, "policy: always re-focus after a flip");
            case RefocusNever:
                return (false, "policy: never re-focus after a flip");
        }
        if (focuserTemperatureC is not double now || !double.IsFinite(now)) {
            return (false, "the focuser reports no temperature, so drift cannot be judged");
        }
        if (lastAutofocusTemperatureC is null) {
            return (true, "no autofocus this session to compare against");
        }
        if (lastAutofocusTemperatureC is not double last || !double.IsFinite(last)) {
            return (false, "the last autofocus recorded no focuser temperature, so drift cannot be judged");
        }
        var drift = Math.Abs(now - last);
        var threshold = thresholdC > 0 ? thresholdC : 2.0;
        return drift > threshold
            ? (true, string.Create(CultureInfo.InvariantCulture, $"focuser temperature drifted {drift:0.#} °C since the last autofocus (threshold {threshold:0.#} °C)"))
            : (false, string.Create(CultureInfo.InvariantCulture, $"focuser temperature drifted only {drift:0.#} °C since the last autofocus (threshold {threshold:0.#} °C)"));
    }
}
