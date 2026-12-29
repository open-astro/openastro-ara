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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Profile;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;

namespace OpenAstroAra.Server.Services;

/// <summary>The guide rig a calibration or a Guiding Assistant run was made on: the guide camera, the guide optics
/// and the guider's mount. When any of them changes, the night's calibration and the assistant's measurement no
/// longer describe the rig. Pure.</summary>
public static class GuidingRigKey {

    public static string Of(Phd2SettingsDto? phd2) {
        if (phd2 is null) {
            return string.Empty;
        }
        // The Alpaca UniqueID names the camera when there is one: its "Alpaca Camera [host:port/N]" choice string
        // changes when AlpacaBridge renumbers its devices, and the camera does not.
        var camera = string.IsNullOrWhiteSpace(phd2.GuiderCameraAlpacaUniqueId)
            ? (phd2.GuiderCamera ?? string.Empty).Trim()
            : "uid:" + phd2.GuiderCameraAlpacaUniqueId.Trim();
        return string.Join("|",
            camera,
            (phd2.GuiderCameraId ?? string.Empty).Trim(),
            phd2.GuideFocalLength.ToString(CultureInfo.InvariantCulture),
            phd2.GuidePixelSize.ToString("0.###", CultureInfo.InvariantCulture),
            GuiderSettings.NormalizeSetupType(phd2.GuiderSetupType),
            (phd2.GuiderMount ?? string.Empty).Trim(),
            (phd2.GuiderAuxMount ?? string.Empty).Trim());
    }
}

/// <summary>
/// The Checklist's Guiding step (2026-12-18): the guider calibrates once a night, near the meridian and the
/// equator, and every target that night reuses it (the guider reads the mount's Dec and side of the pier). Ara
/// calibrates again by itself only when the guide rig changed, an off-axis guider turned (with its rotator, or
/// with a camera turned by hand), or the calibration is from the other side of the pier while nobody knows yet
/// whether a flip reverses Dec on this mount.
/// </summary>
public sealed partial class GuiderService {

    /// <summary>An off-axis guider that turned more than this since the calibration, with its rotator or with a camera
    /// turned by hand: calibrate again.</summary>
    internal const double RotatorTurnedDeg = 1.0;

    /// <summary>The rotator's mechanical angle, or null without a connected rotator. Program.cs wires it.</summary>
    public Func<double?>? RotatorMechanicalDeg { get; set; }

    /// <summary>A run waits for a person to turn the camera (#2344). Program.cs wires it.</summary>
    public Func<bool>? RunWaitsForTheCamera { get; set; }

    private GuidingTuneRecordDto? _tonight; // guarded by _gate
    private bool _tonightKept = true; // guarded by _gate: false = _tonight is not in the profile yet

    // #2344, guarded by _gate; not kept across a daemon restart. The angles in the profile are (#2361).
    private double? _cameraAskedAtDeg; // a run asked a person to turn the camera from here, and nobody looked since
    private bool _cameraTurned; // the camera was turned after a run asked for it, since the calibration
    private CameraAngleDto? _mirroredLook; // the last look, when it was mirrored against the one in the profile

    // Looks at one field that differ less than this are the same look: not worth a profile write.
    private const double SameLookDeg = 0.1;
    private const double SameFieldDeg = 1;

    // Beyond this declination a look says little (Turned: 6° and more).
    private const double NearThePoleDeg = 80;

    /// <inheritdoc/>
    public void CameraTurnAsked(double positionAngleDeg) {
        lock (_gate) {
            _cameraAskedAtDeg ??= positionAngleDeg;
        }
    }

    /// <summary>#2361 — a plate solve saw how the main camera stands (<see cref="CameraAngleFeed"/>). Kept in the profile
    /// for an off-axis guider, so that a turn is also noticed on another night and after a daemon restart.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Beside a centering or the Rotate camera readout, which must not fail because this note could not be kept.")]
    public void CameraAngleSeen(double positionAngleDeg, double decDeg, bool mirrored) {
        if (!double.IsFinite(positionAngleDeg) || !double.IsFinite(decDeg)) {
            return;
        }
        try {
            var seen = new CameraAngleDto(Math.Round(AstroUtil.EuclidianModulus(positionAngleDeg, 360), 2), Math.Round(decDeg, 1), mirrored);
            var last = _profileStore?.GetCalibrationState().CameraAngle;
            var mayStillTurn = RunWaitsForTheCamera?.Invoke() == true; // the look after Resume decides
            lock (_gate) {
                // No turn mirrors a picture. One such look is a wrong solve; two that agree are another camera or light path.
                if (last is not null && last.Mirrored != mirrored) {
                    var again = _mirroredLook is { } before && !Turned(before, seen);
                    _mirroredLook = seen;
                    if (!again) {
                        return;
                    }
                }
                _mirroredLook = null;
                if (_cameraAskedAtDeg is { } asked) {
                    // Half a turn is the mount on the other side of the pier.
                    _cameraTurned |= Math.Abs(CameraTurns.Fold(asked, positionAngleDeg)) > RotatorTurnedDeg;
                    if (!mayStillTurn) {
                        _cameraAskedAtDeg = null;
                    }
                }
            }
            // At the pole itself every angle would pass: such a look is none.
            if (_profileStore is null || !IsOffAxisGuider() || TurnLimitDeg(seen.DecDeg) >= 90) {
                return;
            }
            var turned = CameraTurnedSinceCalibration(seen, last); // also for a look that is not kept
            var kept = last is null || !SaysNothingNew(last, seen);
            if (kept) {
                _profileStore.PutCalibrationState(_profileStore.GetCalibrationState() with { CameraAngle = seen });
            }
            if (turned && (ForgetTheCalibrationsAngle() || kept)) {
                LogCameraTurned(seen.PositionAngleDeg);
            }
        } catch (Exception ex) {
            LogCameraAngleNotKept(ex);
        }
    }

    // The same look again, or one near the pole that agrees with a better one: that one is kept.
    private static bool SaysNothingNew(CameraAngleDto last, CameraAngleDto seen) =>
        (last.Mirrored == seen.Mirrored
            && Math.Abs(last.DecDeg - seen.DecDeg) <= SameFieldDeg
            && Math.Abs(CameraTurns.Fold(last.PositionAngleDeg, seen.PositionAngleDeg)) <= SameLookDeg)
        || (Math.Abs(seen.DecDeg) > NearThePoleDeg && Math.Abs(last.DecDeg) <= NearThePoleDeg && !Turned(last, seen));

    // The calibration has the angle of the last look before it, which can be from another night: the camera may have been
    // turned between that look and the calibration. So once a look disagrees, nobody knows the calibration's own angle, and
    // a camera turned back to the old one does not make it fit again. False when it had none.
    private bool ForgetTheCalibrationsAngle() {
        var had = false;
        lock (_gate) {
            if (_tonight is { CameraAngle: not null } tonight) {
                _tonight = tonight with { CameraAngle = null };
                had = true;
            }
        }
        if (_profileStore?.GetCalibrationState() is { GuiderCalibration: { CameraAngle: not null } kept } state) {
            _profileStore.PutCalibrationState(state with { GuiderCalibration = kept with { CameraAngle = null } });
            had = true;
        }
        return had;
    }

    /// <summary>Whether an off-axis guider turned between two looks at the main camera: by more than
    /// <see cref="RotatorTurnedDeg"/>, where half a turn is the mount on the other side of the pier. The limit grows toward
    /// the pole with 1/cos(dec): there a telescope that is not square to its mount (0.5° on both sides of the pier), or a small
    /// polar error, turns the solved angle by that much with nobody at the camera. Pure.</summary>
    internal static bool Turned(CameraAngleDto then, CameraAngleDto now) {
        var dec = Math.Max(Math.Abs(then.DecDeg), Math.Abs(now.DecDeg));
        return then.Mirrored != now.Mirrored
            || Math.Abs(CameraTurns.Fold(then.PositionAngleDeg, now.PositionAngleDeg)) > TurnLimitDeg(dec);
    }

    private static double TurnLimitDeg(double decDeg) => RotatorTurnedDeg / Math.Cos(decDeg * Math.PI / 180);

    /// <summary>#2361 — the last look at the camera does not match the calibration the guider made last, tonight's or an
    /// earlier night's. A calibration without a known angle counts as not matching: nobody can say whether the camera turned
    /// before the first look, or it did not match before. That calibrates once, because the new calibration then has an
    /// angle. Without any look (no plate solver, or no solve that worked) nothing is known and nothing changes. A connected
    /// rotator says itself how far it turned.</summary>
    /// <param name="seen">The look to compare, before it is kept; null = the last one that was kept.</param>
    /// <param name="before">The look that was kept before <paramref name="seen"/>.</param>
    private bool CameraTurnedSinceCalibration(CameraAngleDto? seen = null, CameraAngleDto? before = null) {
        var state = ReadQuietly(() => _profileStore?.GetCalibrationState());
        GuidingTuneRecordDto? calibration;
        lock (_gate) {
            calibration = _tonight;
        }
        calibration ??= state?.GuiderCalibration;
        if (calibration is null || (seen ?? state?.CameraAngle) is not { } now
                || (calibration.RotatorDeg is not null && RotatorMechanicalDeg?.Invoke() is not null)) {
            return false;
        }
        return calibration.CameraAngle is not { } then || Turned(then, now)
            // The calibration's look was near the pole and says little. A better one came after it, and the camera turned since that one.
            || (Math.Abs(then.DecDeg) > NearThePoleDeg && before is not null && Math.Abs(before.DecDeg) <= NearThePoleDeg && Turned(before, now));
    }

    private bool CameraTurnedByHand() {
        lock (_gate) {
            if (_cameraTurned || _cameraAskedAtDeg is not null) {
                return true;
            }
        }
        return CameraTurnedSinceCalibration();
    }

    /// <summary>The guide rig as the profile names it now.</summary>
    internal string CurrentRigKey() => GuidingRigKey.Of(ReadQuietly(() => _profileStore?.GetPhd2Settings()));

    private bool IsOffAxisGuider() =>
        GuiderSettings.UsesGuideCameraRotator(ReadQuietly(() => _profileStore?.GetPhd2Settings())?.GuiderSetupType);

    /// <summary>Tonight's calibration, or null when there is none tonight. After a daemon restart it is read back
    /// from the profile, where <see cref="RecordCalibratedTonight"/> keeps it.</summary>
    public GuidingTuneRecordDto? CalibrationTonight() {
        var night = PreflightChecklistService.NightStart(CalibrationNightClock());
        GuidingTuneRecordDto? record;
        lock (_gate) {
            record = _tonight;
        }
        record ??= ReadQuietly(() => _profileStore?.GetCalibrationState().GuiderCalibration);
        return record is not null && PreflightChecklistService.NightStart(record.AtUtc) == night ? record : null;
    }

    /// <summary><see cref="CalibrationTonightStale"/>: the camera was turned, or may have been. No calibration in the guider
    /// fits then, one of another night neither.</summary>
    private const string StaleByCamera = "camera";

    /// <summary><see cref="CalibrationTonightStale"/>: no calibration tonight. The one reason that says nothing against an
    /// earlier calibration.</summary>
    private const string NoneTonight = "none";

    /// <summary>Why tonight's calibration may not be reused, or null when it may. "camera" = an off-axis guider turned with
    /// the camera: a run asked a person to turn it (#2344), or a plate solve saw it at another angle (#2361); "none" = no
    /// calibration tonight;
    /// "rig" = the guide camera, guide optics or guider mount changed since; "rotator" = an off-axis guider's rotator
    /// turned since.</summary>
    internal string? CalibrationTonightStale() {
        if (IsOffAxisGuider() && CameraTurnedByHand()) {
            return StaleByCamera;
        }
        if (CalibrationTonight() is not { } record) {
            return NoneTonight;
        }
        if (!string.Equals(record.RigKey, CurrentRigKey(), StringComparison.Ordinal)) {
            return "rig";
        }
        if (IsOffAxisGuider() && record.RotatorDeg is double then && RotatorMechanicalDeg?.Invoke() is double now
                && AngleBetweenDeg(then, now) > RotatorTurnedDeg) {
            return "rotator";
        }
        return null;
    }

    /// <inheritdoc/>
    public string? WhyCalibrationNoLongerFits => CalibrationTonightStale() switch {
        StaleByCamera => "the camera was turned, or may have been",
        "rig" => "the guide camera, the guide scope or the mount was changed",
        "rotator" => "the rotator turned",
        _ => null,
    };

    /// <summary>#2360 — a start failed and the guider's calibration no longer fits. The guider erases it only once it
    /// calibrates, so after a start that found no star it still holds it, and would guide on it when nobody knows the
    /// reason any more (another night, a restart of the Ara server). Cleared, the next start has to calibrate. Best
    /// effort: while the reason stands, Ara's own starts calibrate anyway.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The start failed already and its reason is what the caller needs: a guider that does not answer here is logged.")]
    private async Task DropCalibrationThatNoLongerFitsAsync() {
        try {
            if (WhyCalibrationNoLongerFits is not { } why || GetStatus().Guiding == true) { // guiding that runs all the same is not cut off
                return;
            }
            // Not on the start's token: a run that was stopped leaves the same calibration behind.
            var cleared = await ClearCalibration(CancellationToken.None).ConfigureAwait(false);
            LogCalibrationDropped(why, cleared);
            // "It is guiding on its earlier calibration" is over too.
            await RecordCalibrationOutcomeQuietlyAsync(failed: false).ConfigureAwait(false);
        } catch (Exception ex) {
            LogCalibrationNotDropped(ex);
        }
    }

    [LoggerMessage(EventId = 6395, Level = LogLevel.Warning,
        Message = "Guiding did not start, and the guider's calibration no longer fits, because {Reason}: it is not used again (cleared in the guider: {Cleared})")]
    private partial void LogCalibrationDropped(string reason, bool cleared);

    [LoggerMessage(EventId = 6396, Level = LogLevel.Warning,
        Message = "The guider's calibration no longer fits and could not be cleared; the next start calibrates again")]
    private partial void LogCalibrationNotDropped(Exception ex);

    internal static double AngleBetweenDeg(double a, double b) {
        var d = Math.Abs((a - b) % 360.0);
        return d > 180 ? 360 - d : d;
    }

    /// <summary>Note a calibration that just completed: tonight's, on this guide rig, at the mount's Dec, with the
    /// rotator's angle and the camera's. Kept in the profile so a daemon restart keeps it.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only loses the note across a restart; the calibration itself worked.")]
    internal void RecordCalibratedTonight(bool keep = true) {
        try {
            var record = new GuidingTuneRecordDto(CalibrationNightClock(), CurrentRigKey(),
                DecDeg: MountPointing?.Invoke()?.DecDeg is double dec ? Math.Round(dec, 1) : null,
                RotatorDeg: RotatorMechanicalDeg?.Invoke(),
                CameraAngle: ReadQuietly(() => _profileStore?.GetCalibrationState())?.CameraAngle);
            var mayStillTurn = RunWaitsForTheCamera?.Invoke() == true; // then the run's next look at the angle decides
            lock (_gate) {
                _tonight = record with { UnderWrongPierSide = _calibrationUnderTheWrongSide };
                _tonightKept = false;
                _cameraTurned = false;
                if (!mayStillTurn) {
                    _cameraAskedAtDeg = null;
                }
            }
            if (keep) {
                KeepTonightsCalibration();
            }
        } catch (Exception ex) {
            LogTonightCalibrationNotKept(ex);
        }
    }

    /// <summary>#2355 — the guider guides on a calibration that no start of Ara's waited for: a person started it in the guider.
    /// Not while a start runs, which keeps it itself at its end.</summary>
    private void KeepCalibrationOnceGuiding() {
        lock (_gate) {
            if (_tonightKept) {
                return;
            }
        }
        if (!IsStartingGuiding) {
            _ = Task.Run(KeepTonightsCalibration); // a file write: off the guider's event thread
        }
    }

    /// <summary>Put tonight's calibration in the profile, when it is not there yet. After a start that ended: a guider without
    /// a calibration makes one by itself, and Ara only saw it complete.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only loses the note across a restart; guiding runs.")]
    private void KeepTonightsCalibration() {
        try {
            GuidingTuneRecordDto? record;
            lock (_gate) {
                record = _tonightKept ? null : _tonight;
                _tonightKept = true;
            }
            if (record is not null) {
                _profileStore?.PutCalibrationState(_profileStore.GetCalibrationState() with { GuiderCalibration = record });
            }
        } catch (Exception ex) {
            LogTonightCalibrationNotKept(ex);
        }
    }

    /// <summary>#1589: whether a flip reverses Dec on this mount is not known yet, so a calibration from the other
    /// side of the pier cannot be flipped safely. True without a profile store.</summary>
    private bool FlipDecDirectionUnknown() =>
        ReadQuietly(() => _profileStore?.GetGuiderAdvancedSettings())?.CalFlipRequiresDecFlip is null;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A read only: a profile-store fault reads as 'not known', which calibrates again: the safe side.")]
    private static T? ReadQuietly<T>(Func<T?> read) where T : class {
        try {
            return read();
        } catch (Exception) {
            return null;
        }
    }

    [LoggerMessage(EventId = 6388, Level = LogLevel.Information,
        Message = "The camera is at {PositionAngle}° and was not when the guider calibrated, or nobody knows: the next start of guiding calibrates again")]
    private partial void LogCameraTurned(double positionAngle);

    [LoggerMessage(EventId = 6389, Level = LogLevel.Warning,
        Message = "The camera's angle could not be kept: a turn of an off-axis guider may not be noticed")]
    private partial void LogCameraAngleNotKept(Exception ex);

    [LoggerMessage(EventId = 6391, Level = LogLevel.Warning,
        Message = "Tonight's guider calibration could not be kept in the profile; after a restart the next start calibrates again")]
    private partial void LogTonightCalibrationNotKept(Exception ex);

    [LoggerMessage(EventId = 6392, Level = LogLevel.Information,
        Message = "Tonight's guider calibration is not reused ({Reason}): calibrating again")]
    private partial void LogCalibrationTonightStale(string reason);
}
