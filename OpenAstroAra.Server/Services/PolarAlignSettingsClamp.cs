#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services;

/// <summary>§45.12 — the polar-align turn and main-camera exposure knobs, held in range wherever they are
/// read or written. The app has no control for them yet (#1736) and an older build stored any value,
/// so a stored 0° spread (the mount "did not rotate") or a 200° one (past counterweight level) must never reach
/// the routine, and a PUT of the whole document must never be refused over a field the user cannot
/// reach. One table, used by <c>PUT /profile/polar-align</c> and by every read in the service.</summary>
public static class PolarAlignSettingsClamp {
    /// <summary>The total RA spread of a measurement's three points (two turns of half of it): 20° is NINA's.</summary>
    public const double MinTurnSpreadDeg = 20.0;
    /// <summary>90° from Home is the counterweight level: never more.</summary>
    public const double MaxTurnSpreadDeg = 90.0;
    public const double DefaultTurnSpreadDeg = 60.0;
    public const double MaxCoarseExposureSeconds = 60.0;
    public const double DefaultCoarseExposureSeconds = 3.0;
    public const int MinFramesPerPoint = 1;
    public const int MaxFramesPerPoint = 5;
    public const int DefaultFramesPerPoint = 3;

    /// <summary>The same settings with the knobs in range: a non-finite or out-of-range spread is
    /// clamped (a non-finite one takes the default), a main-camera exposure that is not positive takes
    /// the default — one meaning for "no value", never "use the guide exposure on the main camera" —, the frames
    /// per point are held to 1–5, an unknown camera is the guide camera (#2082), and an unknown start mode is Home.</summary>
    public static PolarAlignSettingsDto Apply(PolarAlignSettingsDto settings) {
        ArgumentNullException.ThrowIfNull(settings);
        return settings with {
            TurnSpreadDeg = double.IsFinite(settings.TurnSpreadDeg)
                ? Math.Clamp(settings.TurnSpreadDeg, MinTurnSpreadDeg, MaxTurnSpreadDeg)
                : DefaultTurnSpreadDeg,
            CoarseExposureSeconds = double.IsFinite(settings.CoarseExposureSeconds) && settings.CoarseExposureSeconds > 0
                ? Math.Min(settings.CoarseExposureSeconds, MaxCoarseExposureSeconds)
                : DefaultCoarseExposureSeconds,
            // #2082 — 1–5 frames per point; a camera the daemon does not know is the guide camera (the PUT refuses one,
            // an older or hand-edited profile.json may still hold it).
            FramesPerPoint = Math.Clamp(settings.FramesPerPoint, MinFramesPerPoint, MaxFramesPerPoint),
            Camera = PolarAlignCameras.IsValid(settings.Camera) ? settings.Camera : PolarAlignCameras.Guide,
            // A start mode the daemon does not know (a hand-edited profile.json) is Home: the start that needs nothing new.
            StartMode = PolarAlignStartModes.IsValid(settings.StartMode) ? settings.StartMode : PolarAlignStartModes.Home,
        };
    }
}
