#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

namespace OpenAstroAra.Server.Contracts;

/// <summary>The Checklist's Guiding step: the tuning spot, near the meridian and the equator, as J2000 RA/Dec and
/// where it is in the sky now.</summary>
public sealed record GuidingTuneSpotDto(double RaHours, double DecDeg, double AltitudeDeg, double AzimuthDeg);

/// <summary>The guider settings the Guiding Assistant may suggest, as the profile holds them now (the "now" column
/// beside each suggestion). Null = not set in the profile. <c>DitherRaOnly</c> backs Ara's own row: with a one-way Dec mode
/// suggested (North or South), "Dither: both axes → RA only" is offered as <c>dither_ra_only</c> in Apply.</summary>
public sealed record GuidingTuneNowDto(
    int? ExposureMs,
    double? MinMoveRaPx,
    double? MinMoveDecPx,
    string? DecGuideMode,
    bool? BacklashEnabled,
    int? BacklashPulseMs,
    string? DecAlgorithm,
    bool? DitherRaOnly = null);

/// <summary>
/// <c>GET /equipment/guider/tuning</c> — the Checklist's Guiding step. One Start runs three parts in a row: move to
/// the tuning spot, calibrate the guider there, then the Guiding Assistant with its backlash check (skipped when it
/// already ran on this guide rig). <c>State</c>: <c>idle</c> | <c>moving</c> | <c>calibrating</c> |
/// <c>assistant</c> | <c>review</c> (the assistant's suggestions wait for Apply or Not now) | <c>done</c> |
/// <c>failed</c> | <c>stopped</c>. <c>ReadyTonight</c>: calibrated tonight on this guide rig, and the assistant has
/// run on it. <c>DarksMissing</c>: the guide darks Ara may guide with are not all built (<c>GET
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
    GuidingTuneNowDto Now,
    GuidingAssistantStatusDto? Assistant,
    bool DarksMissing = false);

/// <summary><c>POST /equipment/guider/tuning/start</c>. <c>MoveConfirmed</c> must be true: the person pressed
/// "Move the mount" (the step moves the mount, so it never starts without that press). <c>Assistant</c>:
/// <c>auto</c> (run it when the guide rig has none yet), <c>always</c> (Run assistant) or <c>skip</c>
/// (Calibrate again).</summary>
public sealed record GuidingTuneStartRequestDto(bool MoveConfirmed = false, string? Assistant = "auto");
