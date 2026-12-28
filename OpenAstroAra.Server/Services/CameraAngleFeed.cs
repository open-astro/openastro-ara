#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using OpenAstroAra.PlateSolving;
using System;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2361 — says how the main camera stands after each solve of a picture taken just now: every centering, and every picture
/// of the Rotate camera readout. The guider listens, because an off-axis guider turns with the camera. A solve of a saved
/// picture is not reported: it may be from another night.
/// </summary>
/// <param name="seen">Position angle and declination in degrees, and whether the picture was mirrored.</param>
public sealed class CameraAngleFeed(Action<double, double, bool> seen) {

    /// <summary>A failed solve says nothing.</summary>
    public void Report(PlateSolveResult? result) {
        if (result is { Success: true, Coordinates: { } at }) {
            seen(result.PositionAngle, at.Dec, result.Flipped);
        }
    }

    public void Report(RotationSolve solve) {
        ArgumentNullException.ThrowIfNull(solve);
        seen(solve.PositionAngleDeg, solve.DecDeg, solve.Flipped);
    }
}
