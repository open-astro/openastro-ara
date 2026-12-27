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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

// The calibration the guider measured itself, as Ara saw it complete. A meridian flip learns from two of these whether it
// reverses Dec on this mount; what the guider only turned over by itself does not count (#1589).
public sealed partial class GuiderService {

    private (PHD2Guider Guider, Task<MeasuredGuiderCalibration?> Read)? _measured; // guarded by _gate

    /// <summary>The guider no longer holds the calibration Ara saw complete: it was cleared, replaced or put back.</summary>
    internal void ForgetMeasuredCalibration() {
        lock (_gate) {
            _measured = null;
        }
    }

    // The guider's calibration markers, from whoever started the calibration.
    private void NoteCalibrationMarker(PHD2Guider guider, string? kind) {
        if (kind is "calibration_failed" or "calibration_started") {
            ForgetMeasuredCalibration();
        } else if (kind == "calibration_complete") {
            var side = MountPierSide?.Invoke();
            var underTheWrongSide = PierSideNotAsTheDriverSays();
            lock (_gate) {
                _calibrationUnderTheWrongSide = underTheWrongSide;
                // Read at once: the guider turns its calibration by itself later, when it guides on the other side.
                _measured = (guider, Task.Run(() => ReadMeasuredAsync(guider, side)));
            }
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Only used to learn the Dec direction at a flip: without it the next flip calibrates again. Log-and-recover.")]
    private async Task<MeasuredGuiderCalibration?> ReadMeasuredAsync(PHD2Guider guider, string? mountSide) {
        try {
            return await guider.GetCalibrationDataAsync(CancellationToken.None).ConfigureAwait(false) is { Calibrated: true } data
                ? new MeasuredGuiderCalibration(data, mountSide) : null;
        } catch (Exception ex) {
            LogMeasuredNotRead(ex.Message);
            return null;
        }
    }

    public async Task<MeasuredGuiderCalibration?> GetMeasuredCalibration(CancellationToken token) {
        Task<MeasuredGuiderCalibration?>? read;
        lock (_gate) {
            // A new connection may be to a guider that was started again: what the old one measured does not count.
            read = _measured is { } m && ReferenceEquals(m.Guider, _guider) && _state == EquipmentConnectionState.Connected ? m.Read : null;
        }
        return read is null ? null : await read.WaitAsync(token).ConfigureAwait(false);
    }

    [LoggerMessage(EventId = 6393, Level = LogLevel.Warning, Message = "The new calibration could not be read, so the next flip cannot learn the Dec direction from it: {Error}")]
    private partial void LogMeasuredNotRead(string error);
}
