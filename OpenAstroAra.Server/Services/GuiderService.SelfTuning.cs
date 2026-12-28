#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Interfaces;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>"Ara tunes guiding" (<see cref="GuidingSelfTuner"/>): the guider service is its rig. Settled guide steps
/// feed it, and the sequencer's Dither is its only moment to change anything, before the dither is sent so the dither's
/// settle absorbs the change.</summary>
public sealed partial class GuiderService : IGuidingTuningRig {

    private GuidingSelfTuner? _selfTuner;

    /// <summary>The self-tuning; one per service.</summary>
    public GuidingSelfTuner SelfTuner {
        get {
            lock (_gate) {
                return _selfTuner ??= new GuidingSelfTuner(this, logger: _logger);
            }
        }
    }

    /// <summary>True while the main camera is exposing. Program.cs wires it to the camera; null = not exposing.</summary>
    public Func<bool>? CameraExposing { get; set; }

    /// <summary>True while a meridian flip runs. Program.cs wires it to the flip executor.</summary>
    public Func<bool>? FlipInProgress { get; set; }

    bool IGuidingTuningRig.Enabled => ReadQuietly(() => _profileStore?.GetGuiderAdvancedSettings())?.AraTunesGuiding != false;

    GuidingTuningValues? IGuidingTuningRig.Current() {
        if (ConnectedGuiderOrNull() is null) {
            return null;
        }
        var g = _profileService.ActiveProfile.GuiderSettings;
        return new GuidingTuningValues(
            g.RAAggressiveness > 0 ? g.RAAggressiveness : 0.7,
            g.DecAggressiveness > 0 ? g.DecAggressiveness : 0.7,
            g.GuideExposureMs);
    }

    (int MinMs, int MaxMs) IGuidingTuningRig.ExposureRange() {
        // The guide darks cover the profile's guide exposure range (§76.2): staying inside it keeps darks matching.
        var phd2 = ReadQuietly(() => _profileStore?.GetPhd2Settings());
        return phd2 is null ? (1000, 6000) : (phd2.GuideExposureMinMs, phd2.GuideExposureMaxMs);
    }

    string? IGuidingTuningRig.WhyNotNow() {
        PHD2GuiderState? s = null;
        lock (_gate) {
            if (!_disposed && _state == Contracts.EquipmentConnectionState.Connected && _guider is { } g) {
                s = new PHD2GuiderState(g.State, g.Settling, g.GuidingAssistantActive);
            }
        }
        return s is null ? "no guider"
            : WhyNotTuneNow(s.State, s.Settling, s.GuidingAssistant, FlipInProgress?.Invoke() == true, CameraExposing?.Invoke() == true);
    }

    /// <summary>I.5 — guiding settings change only while plainly guiding: never during calibration, the Guiding
    /// Assistant, settling, a meridian flip or an exposure. Null when a change may be made; else why not.</summary>
    internal static string? WhyNotTuneNow(string? phdState, bool settling, bool assistant, bool flipping, bool exposing) =>
        assistant ? "guiding assistant"
        : phdState == "Calibrating" ? "calibrating"
        : phdState != "Guiding" ? "not guiding"
        : settling ? "settling"
        : flipping ? "meridian flip"
        : exposing ? "exposing"
        : null;

    /// <summary>Asked before the guide exposure changes (binning, exposure ms): true when guide darks match it. Program.cs
    /// wires it to <see cref="GuideDarksService.BeforeSwitchAsync"/>; null allows the change.</summary>
    public Func<int, int, CancellationToken, Task<bool>>? GuideSwitchAllowed { get; set; }

    async Task<bool> IGuidingTuningRig.ApplyAsync(GuidingTuningValues values, CancellationToken ct) {
        var guider = ConnectedGuiderOrNull();
        if (guider is null) {
            return false;
        }
        // J — the guide exposure moves only to one the guide darks cover; else it stays and a dark build waits.
        if (values.ExposureMs != _profileService.ActiveProfile.GuiderSettings.GuideExposureMs && GuideSwitchAllowed is { } allowed) {
            // Darks of another binning are no darks: without the binning the exposure stays, and the next dither asks again.
            if (await guider.GetCameraBinningAsync(ct).ConfigureAwait(false) is not int binning
                    || !await allowed(binning, values.ExposureMs, ct).ConfigureAwait(false)) {
                return false;
            }
        }
        return await guider.ApplyLiveTuningAsync(values.RaAggressiveness, values.DecAggressiveness, values.ExposureMs, ct).ConfigureAwait(false);
    }

    private sealed record PHD2GuiderState(string State, bool Settling, bool GuidingAssistant);

    // Settled, corrected guiding only: not the dither's own move, not the assistant's uncorrected drift.
    private void FeedSelfTuner(IGuideStep step, bool settling, bool assistant) {
        if (!settling && !assistant) {
            SelfTuner.OnGuideStep(step.RADistanceRaw, step.DECDistanceRaw, step.RADuration, step.DECDuration);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The self-tuning is a nicety: a fault in it must never stop the dither. Cancellation is rethrown.")]
    private async Task SelfTuneAtDitherPointQuietlyAsync(CancellationToken token) {
        try {
            await SelfTuner.AtDitherPointAsync(token).ConfigureAwait(false);
        } catch (OperationCanceledException) when (token.IsCancellationRequested) {
            throw;
        } catch (Exception ex) {
            LogSelfTuningFailed(ex);
        }
    }

    [Microsoft.Extensions.Logging.LoggerMessage(Level = Microsoft.Extensions.Logging.LogLevel.Warning, Message = "Ara tunes guiding: the change could not be made")]
    private partial void LogSelfTuningFailed(Exception ex);
}
