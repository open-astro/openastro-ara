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

    // #2344, guarded by _gate; not kept across a daemon restart.
    private double? _cameraAskedAtDeg; // a run asked a person to turn the camera from here, and nobody looked since
    private bool _cameraTurned; // the camera was turned since the calibration

    /// <inheritdoc/>
    public void CameraTurnAsked(double positionAngleDeg) {
        lock (_gate) {
            _cameraAskedAtDeg ??= positionAngleDeg;
        }
    }

    /// <inheritdoc/>
    public void CameraAngleSeen(double positionAngleDeg) {
        lock (_gate) {
            if (_cameraAskedAtDeg is not { } asked) {
                return; // nobody was asked to turn it
            }
            // Half a turn is the mount on the other side of the pier.
            _cameraTurned |= Math.Abs(CameraTurns.Fold(asked, positionAngleDeg)) > RotatorTurnedDeg;
            _cameraAskedAtDeg = null;
        }
    }

    private bool CameraTurnedByHand() {
        lock (_gate) {
            return _cameraTurned || _cameraAskedAtDeg is not null;
        }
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

    /// <summary><see cref="CalibrationTonightStale"/>: the camera was turned by hand. No calibration in the guider fits
    /// then, one of another night neither.</summary>
    private const string StaleByCamera = "camera";

    /// <summary><see cref="CalibrationTonightStale"/>: no calibration tonight. The one reason that says nothing against an
    /// earlier calibration.</summary>
    private const string NoneTonight = "none";

    /// <summary>Why tonight's calibration may not be reused, or null when it may. "camera" = an off-axis guider turned with
    /// a camera that a run asked a person to turn (#2344); "none" = no calibration tonight;
    /// "rig" = the guide camera, guide optics or guider mount changed since; "rotator" = an off-axis guider's rotator
    /// turned since.</summary>
    internal string? CalibrationTonightStale() {
        if (CameraTurnedByHand() && IsOffAxisGuider()) {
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
            if (WhyCalibrationNoLongerFits is not { } why || GetInfo().Guiding) { // guiding that runs all the same is not cut off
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
    /// rotator's angle. Kept in the profile so a daemon restart keeps it.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only loses the note across a restart; the calibration itself worked.")]
    internal void RecordCalibratedTonight(bool keep = true) {
        try {
            var record = new GuidingTuneRecordDto(CalibrationNightClock(), CurrentRigKey(),
                DecDeg: MountPointing?.Invoke()?.DecDeg is double dec ? Math.Round(dec, 1) : null,
                RotatorDeg: RotatorMechanicalDeg?.Invoke());
            var mayStillTurn = RunWaitsForTheCamera?.Invoke() == true; // then the run's next look at the angle decides
            lock (_gate) {
                _tonight = record;
                _cameraTurned = false;
                if (!mayStillTurn) {
                    _cameraAskedAtDeg = null;
                }
            }
            if (keep) {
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

    [LoggerMessage(EventId = 6391, Level = LogLevel.Warning,
        Message = "Tonight's guider calibration could not be kept in the profile; after a restart the next start calibrates again")]
    private partial void LogTonightCalibrationNotKept(Exception ex);

    [LoggerMessage(EventId = 6392, Level = LogLevel.Information,
        Message = "Tonight's guider calibration is not reused ({Reason}): calibrating again")]
    private partial void LogCalibrationTonightStale(string reason);
}
