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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Sequencer.Connections;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>The guider as the daemon last heard from it.</summary>
/// <param name="Guiding">It is in a guiding session: it guides, calibrates or looks for its lost star. Null: it did not say.</param>
public readonly record struct GuiderStatus(bool Connected, bool? Guiding = null);

/// <summary>
/// What the daemon's own routines (the meridian flip, Resume, the go-to and the connect) need from the guider beside the
/// Sequencer's <see cref="IGuiderRole"/> (#1545, ADR 0023 rule 9). <see cref="GuiderService"/> implements it. The commands throw
/// as the role's do.
/// </summary>
public interface IGuiderPort : IGuiderRole {
    /// <summary>The last state, without a call to the guider. It never throws.</summary>
    GuiderStatus GetStatus();

    /// <summary>#1589: a start of guiding is running, whoever asked for it: picking the star, calibrating or settling.
    /// The mount must not be moved meanwhile. It ends by itself; a calibration that stops moving on is given up.</summary>
    bool IsStartingGuiding { get; }

    /// <summary>#2067: a person stopped the mount. A start of guiding that runs ends, whoever asked for it, and the guider stops
    /// calibrating: its pulses move the mount. Guiding that runs goes on. Returns at once.</summary>
    void EndStartAfterMountStop();

    /// <summary>Connects the guider, or waits for the recovery that already does. Returns when it is connected.</summary>
    Task ConnectAsync(CancellationToken ct);

    /// <summary>#1716: guide on a new calibration. If that fails, put back the guider's saved
    /// calibration, guide on it and warn. Throws only when neither gives guiding.
    /// #2360: a calibration that no longer fits (<see cref="IGuiderRole.WhyCalibrationNoLongerFits"/>) is not put back: a new
    /// one is asked for a second time instead, unless the first answer was for good.</summary>
    /// <exception cref="GuidingNotStartedException">The guider does not guide.</exception>
    Task RecalibrateAndGuideAsync(IProgress<ApplicationStatus> progress, CancellationToken ct);

    /// <summary>The guider picks a guide star itself.</summary>
    Task AutoSelectGuideStarAsync(CancellationToken ct);

    /// <summary>#1589: the calibration the guider holds now, or null when it cannot say. The meridian flip
    /// compares the ones from the two sides of the pier.</summary>
    Task<GuiderCalibrationData?> GetCalibrationAsync(CancellationToken ct);

    /// <summary>The latest calibration Ara saw the guider measure on this connection, or null: none yet, or a later one
    /// was cleared, failed or put back. <see cref="GetCalibrationAsync"/> cannot say this: the guider turns a calibration
    /// itself when it guides on the other side of the pier, and that looks just like a measured one.</summary>
    Task<MeasuredGuiderCalibration?> GetMeasuredCalibrationAsync(CancellationToken ct);

    /// <summary>#2518: set the guider's Dec guide mode now ("auto", "north", "south" or "off", as the profile has it).</summary>
    Task SetDecGuideModeAsync(string mode, CancellationToken ct);

    /// <summary>#1589: set the guider's "Meridian flip reverses Dec" now.</summary>
    Task SetFlipReversesDecAsync(bool reverses, CancellationToken ct);
}
