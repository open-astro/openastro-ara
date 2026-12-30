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
using Microsoft.Extensions.Logging.Abstractions;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;

namespace OpenAstroAra.Server.Services;

/// <summary>What a look through the guide scope says about its cap.</summary>
public enum GuideScopeView {
    /// <summary>It does not say: Ara knows of no cap, or there is a faint star, or the frame cannot be compared.</summary>
    Unknown,
    /// <summary>The frame has nothing that was not there with the cap on.</summary>
    Black,
    /// <summary>Light or stars: the cap is off.</summary>
    Light,
}

/// <summary>
/// The cap that a person put on the guide scope for the guide darks (#2438). Ara asks to take it off until the guide camera
/// sees light or the person says that it is off, and a routine that found no guide star asks whether it is still on.
///
/// The question is never a guess from a dark frame alone. It needs a cap that was put on for the darks with no light seen
/// since, and a frame that is as dark as the covered frame of that evening and has no star at all. One star, or a sky
/// that lifts the frame by half of its own noise, is enough not to ask.
/// </summary>
public sealed partial class GuideScopeCap {

    /// <summary>What a failed start of guiding says when the guide camera sees only black. The app knows the first sentence
    /// and says it in its own language.</summary>
    public const string Question = "Is the cap still on the guide scope? The guide camera sees only black";

    /// <summary>A shorter exposure shows no sky at a dark site, so it is never called black (ms).</summary>
    internal const int ShortestLookMs = 1000;

    /// <summary>A frame is black up to this far above the covered one (times the noise of one pixel). The level is the middle of
    /// all pixels, so a very dark sky moves it too.</summary>
    private const double BlackSigma = 0.5;

    private readonly IProfileStore? _store;
    private readonly Func<DateTimeOffset> _clock;
    private readonly ILogger _logger;
    private readonly object _gate = new();
    // What the profile holds. The guider status and each guide focus frame ask for it, and a read of the profile would wait
    // while the profile is written to the disk.
    private volatile GuideScopeCapDto? _known;
    private volatile bool _asks;

    public GuideScopeCap(IProfileStore? store, Func<DateTimeOffset>? clock = null, ILogger<GuideScopeCap>? logger = null) {
        _store = store;
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
        _logger = (ILogger?)logger ?? NullLogger.Instance;
        if (store is not null) {
            store.Changed += (_, _) => ReadProfile(); // also when another profile is chosen
            ReadProfile();
        }
    }

    /// <summary>Ara knows what a covered frame of this evening looks like, and saw no light since. The person may have said that
    /// the cap is off.</summary>
    internal bool CanLook => _known is { Width: > 0 };

    /// <summary>For the app: <c>take_off</c> while Ara asks to take the cap off, <c>still_on</c> when guiding did not start and
    /// the guide camera saw only black, else null.</summary>
    public string? Token => _known is not { } cap ? null : _asks ? "still_on" : cap.SaidOff ? null : "take_off";

    /// <summary>The guide camera sees nothing behind the person's cap. <paramref name="covered"/> is what it looks like, as the
    /// guider sends its frames from now on; null when that is not known, and Ara then only reminds.</summary>
    internal void PutOn(GuideDarksTestFrames? covered) {
        _asks = false;
        var settings = Settings();
        var cap = new GuideScopeCapDto(_clock(), GuideDarksRules.CameraKey(settings), settings?.GuideCameraGain ?? 0);
        if (covered is not null) {
            var (shortLevel, _) = GuideDarksLightCheck.LevelOf(covered.ShortPixels.Span);
            var (longLevel, noise) = GuideDarksLightCheck.LevelOf(covered.LongPixels.Span);
            cap = cap with { Width = covered.Width, Height = covered.Height, ShortLevel = shortLevel, LongLevel = longLevel, Noise = noise };
        }
        Write(cap);
    }

    /// <summary>The person says that the cap is off.</summary>
    public void SaidOff() {
        _asks = false;
        if (_known is { SaidOff: false } cap) {
            Write(cap with { SaidOff = true });
        }
    }

    /// <summary>The guide camera saw the sky, so the cap is off.</summary>
    public void SawLight() {
        _asks = false;
        if (_known is not null) {
            Write(null);
            LogOff();
        }
    }

    /// <summary>Guiding did not start, and the guide camera sees only black: the app asks whether the cap is still on.</summary>
    internal void AskIfStillOn() => _asks = true;

    /// <summary>One guide camera frame.</summary>
    internal GuideScopeView Look(ushort[] pixels, int width, int height, int exposureMs) =>
        CanLook ? Look(new GuideDarksTestFrames(pixels, pixels, width, height), exposureMs) : GuideScopeView.Unknown;

    /// <summary>The two frames of the light check, or one frame twice; <paramref name="longMs"/> is the exposure of the long
    /// one.</summary>
    internal GuideScopeView Look(GuideDarksTestFrames frames, int longMs) {
        ArgumentNullException.ThrowIfNull(frames);
        if (_known is not { } cap) {
            return GuideScopeView.Unknown;
        }
        var above = Above(cap, frames, longMs);
        if (above > GuideDarksLightCheck.LitSigma * cap.Noise) {
            SawLight();
            return GuideScopeView.Light;
        }
        var reading = GuideDarksLightCheck.Judge(frames);
        if (reading.Seen is not null) {
            SawLight();
            return GuideScopeView.Light;
        }
        return above <= BlackSigma * cap.Noise && longMs >= ShortestLookMs && reading.Stars + reading.SoftStars == 0
            ? GuideScopeView.Black : GuideScopeView.Unknown;
    }

    /// <summary>How far the long frame's level is above the covered one at that exposure; null when the two cannot be compared:
    /// another camera, gain or binning.</summary>
    private double? Above(GuideScopeCapDto cap, GuideDarksTestFrames frames, int longMs) {
        var settings = Settings();
        if (cap.Width != frames.Width || cap.Height != frames.Height || cap.Gain != (settings?.GuideCameraGain ?? 0)
                || cap.CameraKey != GuideDarksRules.CameraKey(settings)) {
            return null;
        }
        const double span = GuideDarksRules.LightCheckLongMs - GuideDarksRules.LightCheckShortMs;
        var covered = cap.ShortLevel + (cap.LongLevel - cap.ShortLevel) * (longMs - GuideDarksRules.LightCheckShortMs) / span;
        return GuideDarksLightCheck.LevelOf(frames.LongPixels.Span).Median - covered;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types", Justification = "A profile read fault reads as not known.")]
    private Phd2SettingsDto? Settings() {
        try {
            return _store?.GetPhd2Settings();
        } catch (Exception) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types", Justification = "A profile read fault reads as no cap.")]
    private void ReadProfile() {
        lock (_gate) { // two changes at once: the last one to read has the newest
            try {
                _known = _store?.GetCalibrationState().GuideScopeCap;
            } catch (Exception) {
                _known = null;
            }
        }
    }

    // Not under the lock: the store writes to the disk and then tells everyone who listens.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A profile-store fault only loses the reminder.")]
    private void Write(GuideScopeCapDto? cap) {
        _known = cap;
        try {
            _store?.PutCalibrationState(_store.GetCalibrationState() with { GuideScopeCap = cap });
        } catch (Exception ex) {
            LogNotKept(ex);
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide scope: the guide camera sees light again, so the cap is off")]
    private partial void LogOff();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide scope: the state of the cap could not be kept in the profile")]
    private partial void LogNotKept(Exception ex);
}
