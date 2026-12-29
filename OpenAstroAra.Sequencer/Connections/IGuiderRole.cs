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
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>What the guider says now. The default value is not connected.</summary>
/// <param name="Connected">The guider is connected.</param>
/// <param name="GuidingStoppedUtc">When the guider last said that guiding stopped; null while it guides, and when it never did.
/// A long gap means that the mount drifted on tracking alone, and the target is centered again first.</param>
public readonly record struct GuiderReading(bool Connected, DateTimeOffset? GuidingStoppedUtc = null);

/// <summary>How a dither that the guider made ended.</summary>
/// <param name="SettleError">Null: the guider settled. Otherwise why it did not, in its own words.</param>
/// <param name="StartsUnsettled">The guider had a second settle time and is still outside the tolerance, so the next frame starts
/// unsettled.</param>
public readonly record struct DitherResult(string? SettleError = null, bool StartsUnsettled = false);

/// <summary>The guider was asked to guide and does not guide.</summary>
[System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1032:Implement standard exception constructors",
    Justification = "Made from the guider's answer only; the standard ctors would lose whether the start may be asked for again.")]
public sealed class GuidingNotStartedException : SequenceEntityFailedException {
    public GuidingNotStartedException(string? reason, bool endedForGood)
        : base(string.IsNullOrWhiteSpace(reason) ? "the guider did not start guiding" : reason) {
        Reason = string.IsNullOrWhiteSpace(reason) ? null : reason;
        EndedForGood = endedForGood;
    }

    /// <summary>The guider's own words; null when it gave none.</summary>
    public string? Reason { get; }

    /// <summary>True when to ask again at once cannot help: the calibration ran and failed, or Ara stopped the start.</summary>
    public bool EndedForGood { get; }
}

/// <summary>
/// The Sequencer's one view of the guider (#1545, ADR 0023); the Server's <c>GuiderService</c> implements it.
/// Each command throws: <see cref="EquipmentRefusedException"/> when nothing was sent, with the cause;
/// <see cref="SequenceEntityFailedException"/> when the guider refused or failed it, with its words;
/// <see cref="OperationCanceledException"/> when the token was cancelled.
/// </summary>
public interface IGuiderRole {
    /// <summary>The current reading, without a call to the guider. It never throws.</summary>
    GuiderReading GetReading();

    /// <summary>Starts guiding and returns when the guider guides and its settle ended. Every start of a run, and every restart,
    /// comes through here. Without <paramref name="forceCalibration"/> the guider's calibration is used again while it fits:
    /// not after the guide rig changed or an off-axis guider turned (#2360), and not one from the other side of the pier
    /// before Ara knows whether a flip reverses Dec on this mount (#1589).</summary>
    /// <exception cref="GuidingNotStartedException">The guider does not guide.</exception>
    Task StartGuidingAsync(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken ct);

    /// <summary>#1716: as <see cref="StartGuidingAsync"/>, but the first start of the night (a night starts at local noon)
    /// calibrates. If that fails, the guider's saved calibration is put back and used, with a warning.</summary>
    /// <exception cref="GuidingNotStartedException">The guider does not guide.</exception>
    Task StartGuidingCalibratedTonightAsync(IProgress<ApplicationStatus> progress, CancellationToken ct);

    /// <summary>Stops guiding. True: the guider guided or calibrated, and is stopped. False: there was nothing to stop.</summary>
    Task<bool> StopGuidingAsync(CancellationToken ct);

    /// <summary>Dithers and returns when the settle ended, also when the guider did not settle: that is in the result, because the
    /// next frame starts all the same (#1894). It is refused with <see cref="EquipmentRefusalCause.NotGuiding"/>, with
    /// <see cref="EquipmentRefusalCause.NotKnown"/> when the guider did not say whether it guides, and with
    /// <see cref="EquipmentRefusalCause.Busy"/> while it calibrates or somebody paused it.</summary>
    Task<DitherResult> DitherAsync(CancellationToken ct);

    /// <summary>#2360: why the calibration the guider made earlier tonight must not be used any more, in plain words that
    /// follow "because" ("the rotator turned"). Null when it may be used, and when there is none of tonight.</summary>
    string? WhyCalibrationNoLongerFits { get; }

    /// <summary>#2344: a run asks a person to turn the camera, which stands at this position angle now. An off-axis
    /// guider turns with it, so the calibration no longer counts until a plate solve shows that nobody turned
    /// it.</summary>
    void CameraTurnAsked(double positionAngleDeg);
}
