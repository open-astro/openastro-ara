#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Interfaces;
using System;
using System.Collections.Generic;
using System.Threading;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Guiding per light frame and the live RMS window's lifetime.
/// <list type="bullet">
/// <item>Every guide step also feeds the recordings of the frames being exposed (<see cref="IFrameGuidingRecorder"/>)
/// and the sequencer's handle-based RMS recordings (<see cref="StartRMSRecording"/>).</item>
/// <item>The live RMS window (the last 200 settled steps) starts over when guiding starts on a new target, so the
/// strip does not mix the last target's guiding into this one's. It also starts over on a reconnect.</item>
/// </list>
/// </summary>
public sealed partial class GuiderService : IFrameGuidingRecorder {

    /// <summary>A guiding start this far (degrees) from the last one is on a new target. A dither or a flip's
    /// resume stays on the same RA/Dec; a mosaic panel or the next target is further away.</summary>
    internal const double NewTargetSeparationDeg = 0.5;

    private readonly GuidingFrameRecorder _frameRecorder = new();
    private readonly Dictionary<Guid, RMS> _mediatorRms = new();
    private (double RaHours, double DecDeg)? _lastGuidingStartRaDec;

    /// <summary>The mount's RA (hours) and Dec (degrees), or null when it is not connected. Program.cs wires it to
    /// the telescope; it tells a guiding start on a new target from a restart on the same one.</summary>
    public Func<(double RaHours, double DecDeg)?>? MountRaDec { get; set; }

    public Guid StartFrameRecording() => _frameRecorder.Start();

    public GuidingFrameStats? StopFrameRecording(Guid handle) => _frameRecorder.Stop(handle);

    private int _nextFrameStartedUnsettled;

    /// <summary>Marks the next light frame as started unsettled (the dither's settle ran out), or clears the mark.</summary>
    internal void MarkNextFrameStartedUnsettled(bool unsettled) =>
        Interlocked.Exchange(ref _nextFrameStartedUnsettled, unsettled ? 1 : 0);

    public bool TakeStartedUnsettled() => Interlocked.Exchange(ref _nextFrameStartedUnsettled, 0) == 1;

    // Mediator-side recordings (NINA's handle API): pixel errors with the guider's scale, measured around the mean.
    public Guid StartRMSRecording() {
        var handle = Guid.NewGuid();
        var rms = new RMS();
        var scale = MediatorGuider()?.PixelScale ?? 0;
        if (scale > 0) {
            rms.SetScale(scale);
        }
        lock (_mediatorRms) {
            _mediatorRms[handle] = rms;
        }
        return handle;
    }

    public RMS GetRMSRecording(Guid handle) {
        lock (_mediatorRms) {
            return _mediatorRms.TryGetValue(handle, out var rms) ? rms : new RMS();
        }
    }

    public RMS StopRMSRecording(Guid handle) {
        lock (_mediatorRms) {
            return _mediatorRms.Remove(handle, out var rms) ? rms : new RMS();
        }
    }

    private readonly List<Action<double, double, double, double>> _settledStepTaps = new();

    /// <summary>The Guiding step's guided check: every settled, corrected guide step (not settling, not the Guiding
    /// Assistant) as RA/Dec error in arc-seconds and the RA/Dec pulse in ms, until disposed. Steps without a pixel
    /// scale are left out: they have no arc-second value.</summary>
    internal IDisposable TapSettledGuideSteps(Action<double, double, double, double> onStep) {
        lock (_settledStepTaps) {
            _settledStepTaps.Add(onStep);
        }
        return new StepTap(this, onStep);
    }

    private sealed class StepTap(GuiderService owner, Action<double, double, double, double> onStep) : IDisposable {
        public void Dispose() {
            lock (owner._settledStepTaps) {
                owner._settledStepTaps.Remove(onStep);
            }
        }
    }

    // Called from OnGuideStep outside _gate.
    private void FeedSettledStepTaps(IGuideStep step, double pixelScale, bool settling, bool assistant) {
        if (settling || assistant || !(pixelScale > 0) || !double.IsFinite(step.RADistanceRaw) || !double.IsFinite(step.DECDistanceRaw)) {
            return;
        }
        Action<double, double, double, double>[] taps;
        lock (_settledStepTaps) {
            if (_settledStepTaps.Count == 0) {
                return;
            }
            taps = _settledStepTaps.ToArray();
        }
        var raPulse = double.IsFinite(step.RADuration) ? step.RADuration : 0;
        var decPulse = double.IsFinite(step.DECDuration) ? step.DECDuration : 0;
        foreach (var tap in taps) {
            tap(step.RADistanceRaw * pixelScale, step.DECDistanceRaw * pixelScale, raPulse, decPulse);
        }
    }

    /// <summary>The main camera's image scale (″/px) from the profile's pixel size and focal length; null when unknown.</summary>
    internal double? MainImageScaleArcsec() {
        var profile = _profileService.ActiveProfile;
        return OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuidingUnits.ImageScale(
            profile.CameraSettings.PixelSize, profile.TelescopeSettings.FocalLength);
    }

    // Called from OnGuideStep outside _gate.
    internal void FeedFrameRecordings(IGuideStep step, double pixelScale) {
        _frameRecorder.Add(step.RADistanceRaw, step.DECDistanceRaw, pixelScale);
        if (!double.IsFinite(step.RADistanceRaw) || !double.IsFinite(step.DECDistanceRaw)) {
            return;
        }
        lock (_mediatorRms) {
            foreach (var rms in _mediatorRms.Values) {
                rms.AddDataPoint(step.RADistanceRaw, step.DECDistanceRaw);
            }
        }
    }

    /// <summary>True when a guiding start at <paramref name="now"/> is on another target than the one at
    /// <paramref name="previous"/>. An unknown position on either side is not a new target: the window is kept.</summary>
    internal static bool IsNewTarget((double RaHours, double DecDeg)? previous, (double RaHours, double DecDeg)? now) {
        if (previous is not { } a || now is not { } b) {
            return false;
        }
        var ra1 = a.RaHours * 15 * Math.PI / 180;
        var ra2 = b.RaHours * 15 * Math.PI / 180;
        var d1 = a.DecDeg * Math.PI / 180;
        var d2 = b.DecDeg * Math.PI / 180;
        var cos = Math.Sin(d1) * Math.Sin(d2) + Math.Cos(d1) * Math.Cos(d2) * Math.Cos(ra1 - ra2);
        var sepDeg = Math.Acos(Math.Clamp(cos, -1, 1)) * 180 / Math.PI;
        return sepDeg > NewTargetSeparationDeg;
    }

    /// <summary>Every guiding start comes through here: on a new target the live RMS window starts over.</summary>
    internal void NoteGuidingStartForRmsWindow() {
        var now = MountRaDec?.Invoke();
        lock (_gate) {
            if (IsNewTarget(_lastGuidingStartRaDec, now)) {
                _guideSteps.Clear();
            }
            if (now is not null) {
                _lastGuidingStartRaDec = now;
            }
        }
    }

    /// <summary>One settled guide step into the live RMS window (raw pixels), keeping the newest 200.</summary>
    internal void AddToRmsWindow(double raPx, double decPx) {
        lock (_gate) {
            AddToRmsWindowLocked(raPx, decPx);
        }
    }

    private void AddToRmsWindowLocked(double raPx, double decPx) {
        _guideSteps.Enqueue((raPx, decPx));
        while (_guideSteps.Count > MaxGuideStepWindow) {
            _guideSteps.Dequeue();
        }
    }

    /// <summary>The live RMS over the window, raw pixels.</summary>
    internal (double? Total, double? Ra, double? Dec) CurrentRmsPx() {
        lock (_gate) {
            return ComputeRms(_guideSteps);
        }
    }
}
