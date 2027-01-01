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
using System.Collections.Generic;

namespace OpenAstroAra.Server.Contracts;

/// <summary>The Checklist's Guiding step: the tuning spot, near the meridian and the equator, as J2000 RA/Dec and
/// where it is in the sky now.</summary>
public sealed record GuidingTuneSpotDto(double RaHours, double DecDeg, double AltitudeDeg, double AzimuthDeg);

/// <summary>What the Guiding step set on its own when the Guiding Assistant finished (no Apply press): the values the
/// profile and the guider hold now. Null = the assistant did not change it. <c>DitherRaOnly</c> true = Ara turned on RA-only
/// dither for a one-way Dec mode; <c>DitherBothAxes</c> true = Ara took its RA-only dither back. <c>Undone</c> true once Undo put the earlier values back; <c>CanUndo</c> false then.
/// The guided check after the assistant (part 4) adds <c>GuidedRmsArcsec</c> (what it measured), the settle tolerance
/// (″), RA/Dec aggressiveness, the dither amount (main-camera px) and how often new plans dither; null = not changed.</summary>
public sealed record GuidingTuneAppliedDto(
    DateTimeOffset AtUtc,
    int? ExposureMs,
    double? MinMoveRaPx,
    double? MinMoveDecPx,
    string? DecGuideMode,
    bool? BacklashEnabled,
    int? BacklashPulseMs,
    string? DecAlgorithm,
    bool DitherRaOnly,
    bool CanUndo,
    bool Undone = false,
    double? GuidedRmsArcsec = null,
    double? SettleArcsec = null,
    double? RaAggressiveness = null,
    double? DecAggressiveness = null,
    double? DitherMainPx = null,
    int? DitherEveryNFrames = null,
    bool DitherBothAxes = false);

/// <summary>One thing the step found, from PHD2's own advice, for a plain line under the result. <c>Id</c>:
/// <c>guide_rate_set</c> (the mount's guide rate was outside 0.5–1× sidereal and Ara set 0.5×; <c>Value</c> = the old
/// rate, × sidereal), <c>guide_rate</c> (outside that range and the mount does not let Ara set it; <c>Value</c> = the
/// rate), <c>binning_set</c> (the guide camera now bins <c>Value</c>×<c>Value</c>: the guide image scale was under
/// 0.5″/px), <c>binning_no_darks</c> (2×2 would suit, but there are no darks for it), <c>calibration_steps_few</c> /
/// <c>calibration_steps_many</c> (<c>Value</c> = steps per direction, under 8 or over 14; <c>Suggested</c> = a
/// calibration step in ms, when the guider said its own), <c>calibration_step_set</c> (Ara set the calibration step to
/// <c>Value</c> ms before calibrating; <c>Suggested</c> = the guider's step before, when it said), <c>snr_low</c> (<c>Value</c> = the guide star's SNR, under 10).</summary>
public sealed record GuidingTuneCheckDto(string Id, double? Value = null, double? Suggested = null);

/// <summary>
/// <c>GET /equipment/guider/tuning</c> — the Checklist's Guiding step. One Start runs its parts in a row: move to the
/// tuning spot, check the guide rate and the guide camera's binning and calibrate there, then the Guiding Assistant
/// with its backlash check (skipped when it already ran on this guide rig), whose results Ara applies itself.
/// <c>State</c>: <c>idle</c> | <c>moving</c> | <c>calibrating</c> | <c>assistant</c> | <c>done</c> | <c>failed</c> |
/// <c>stopped</c>. <c>ReadyTonight</c>: calibrated tonight on this guide rig, and the assistant has run on it.
/// <c>Applied</c>: what the last run set (null when it set nothing); <c>Checks</c>: what it found.
/// <c>DarksMissing</c>: the guide darks Ara may guide with are not all built (<c>GET
/// /equipment/guider/guide-darks</c>); the card offers the build.
/// </summary>
public sealed record GuidingTuneDto(
    string State,
    bool AssistantThisRun,
    GuidingTuneSpotDto? Spot,
    string? SpotRefusal,
    GuidingTuneRecordDto? CalibratedTonight,
    GuidingTuneRecordDto? AssistantLastRun,
    bool AssistantNeeded,
    bool ReadyTonight,
    string? Error,
    GuidingAssistantStatusDto? Assistant,
    GuidingTuneAppliedDto? Applied,
    IReadOnlyList<GuidingTuneCheckDto> Checks,
    bool DarksMissing = false);

/// <summary><c>POST /equipment/guider/tuning/start</c>. <c>MoveConfirmed</c> must be true: the person pressed
/// "Move the mount" (the step moves the mount, so it never starts without that press). <c>Assistant</c>:
/// <c>auto</c> (run it when the guide rig has none yet), <c>always</c> (Run assistant) or <c>skip</c>
/// (Calibrate again).</summary>
public sealed record GuidingTuneStartRequestDto(bool MoveConfirmed = false, string? Assistant = "auto");
