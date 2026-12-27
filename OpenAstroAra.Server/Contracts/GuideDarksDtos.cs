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

/// <summary>Guide darks for one binning: the guide exposures they cover (ms) and when they were built. <c>Kept</c>: a
/// copy sits beside the guider's own dark file, so Ara can put it back when it switches to this binning (the guider
/// holds one dark file per profile, at one frame size). <c>Chosen</c> (#2321): the person chose these exposures; darks
/// are then missing only when they do not cover the profile's guide exposure, not the whole range Ara may pick from.</summary>
public sealed record GuideDarkSetDto(
    int Binning,
    int MinExposureMs,
    int MaxExposureMs,
    DateTimeOffset BuiltAtUtc,
    bool Kept = false,
    bool Chosen = false);

/// <summary>The guide darks Ara built for this profile's guide camera (profile calibration state). They match only the
/// guide camera (<c>CameraKey</c>), gain and, for a cooled camera, the cooler setpoint they were built with.
/// <c>LiveBinning</c>: the binning of the dark file the guider holds now. <c>LibraryPath</c>: the guider's dark file
/// (on the guider's computer). <c>BinTwoUnsupported</c>: the camera answered 1×1 when asked for 2×2.
/// <c>PendingBinnings</c>: binnings Ara wanted to switch to and could not for want of darks.</summary>
public sealed record GuideDarksRecordDto(
    string CameraKey,
    int Gain,
    double? CoolerSetpointC,
    IReadOnlyList<GuideDarkSetDto> Sets,
    int LiveBinning = 1,
    string? LibraryPath = null,
    bool BinTwoUnsupported = false,
    IReadOnlyList<int>? PendingBinnings = null);

/// <summary><c>GET /equipment/guider/guide-darks/match</c>: are there guide darks for this binning and exposure?
/// <c>Reason</c> when not: <c>none</c> (no guide darks yet), <c>camera</c> (another guide camera), <c>gain</c>,
/// <c>temperature</c> (another cooler setpoint), <c>old</c> (older than 90 days), <c>binning</c> (none at this
/// binning), <c>exposure</c> (this exposure is outside them), <c>not_kept</c> (built, but the guider's file holds
/// another binning and no copy was kept).</summary>
public sealed record GuideDarksMatchDto(bool Matching, string? Reason, int Binning, int ExposureMs);

/// <summary>Before Ara switches guide binning or exposure. <c>Allowed</c>: switch (the matching dark file is in
/// place). Not allowed: keep the current binning and exposure; <c>BuildScheduled</c> says a dark build for the new
/// one is now waiting (offered in the Guiding step and Rig setup).</summary>
public sealed record GuideDarksSwitchDto(bool Allowed, string? Reason, bool BuildScheduled);

/// <summary>The body of <c>POST /equipment/guider/guide-darks/build</c> (#2321), and each part of it, is optional: what
/// is left out starts at what Ara guides with. The exposures are bounds: the guider builds each exposure it offers
/// between them.</summary>
public sealed record GuideDarksBuildRequestDto(
    int? MinExposureMs = null,
    int? MaxExposureMs = null,
    IReadOnlyList<int>? Binnings = null);

/// <summary>What a guide dark build may cover (#2321), and what its time is made of: the sum of the chosen
/// <c>ExposuresMs</c> × <c>FramesPerExposure</c> + <c>PerBinningSec</c>, for each binning, + <c>LightCheckSec</c>.
/// <c>OneBinning</c>: Ara cannot keep dark files beside the guider's own (the guider runs on another computer or as
/// another user), so darks for one binning exist at a time and Ara guides at the binning they are built for.</summary>
public sealed record GuideDarksChoicesDto(
    IReadOnlyList<int> ExposuresMs,
    IReadOnlyList<int> Binnings,
    bool OneBinning,
    int FramesPerExposure,
    int PerBinningSec,
    int LightCheckSec);

/// <summary>Where a build is (#2321): the binning and exposure it takes now, that exposure's place among all of the
/// build's (<c>ExposureIndex</c> of <c>ExposureCount</c>, over every binning) and the frame of it.</summary>
public sealed record GuideDarksProgressDto(
    int Binning,
    int ExposureMs,
    int ExposureIndex,
    int ExposureCount,
    int Frame,
    int FrameCount);

/// <summary>The darks the guider itself says it has loaded (#2321), whoever built them: how many and their exposures.
/// The guider does not say at which gain or temperature they were taken.</summary>
public sealed record GuideDarksLoadedDto(int Count, int MinExposureMs, int MaxExposureMs);

/// <summary>
/// <c>GET /equipment/guider/guide-darks</c>. <c>State</c>: <c>idle</c> | <c>waiting_cap</c> (Ara asks the person to cap
/// the guide scope; Continue goes on) | <c>closing_cover</c> | <c>checking</c> (test frames for light) |
/// <c>building</c> | <c>opening_cover</c> | <c>done</c> | <c>failed</c> | <c>stopped</c>. <c>Cover</c>: <c>device</c>
/// (Ara closes and opens the cover itself) or <c>ask</c>. <c>Binnings</c>, <c>ExposureMinMs</c>/<c>ExposureMaxMs</c>:
/// what a build covers: the one that waits or runs, else the one Ara would build. <c>EstimateSec</c>: its time from its
/// exposures. <c>Missing</c>: the darks Ara may guide with are not all there (or a switch waits for them).
/// <c>MissingReason</c>: a <see cref="GuideDarksMatchDto"/> reason, <c>pending</c> (a switch waits), or
/// <c>unrecorded</c> (the guider has darks that Ara did not build, so their gain and temperature are not known).
/// <c>Step</c>/<c>Steps</c>: the binning being built. <c>Message</c>: why a build failed, or what to know about one that
/// ended, in plain words; <c>MessageReason</c> is its token, for the app's own words. <c>Stopping</c>: Stop was pressed
/// and the build still ends: <c>soon</c>, or <c>after_frame_set</c> (this guider cannot stop within the exposures it
/// takes now). <c>Loaded</c>: null when the guider does not say. From <c>Choices</c> on, the fields are new in #2321.
/// </summary>
public sealed record GuideDarksDto(
    string State,
    string Cover,
    IReadOnlyList<int> Binnings,
    int ExposureMinMs,
    int ExposureMaxMs,
    int EstimateSec,
    bool Missing,
    string? MissingReason,
    GuideDarksRecordDto? Record,
    int Step,
    int Steps,
    DateTimeOffset? StartedAtUtc,
    string? Message,
    GuideDarksChoicesDto? Choices = null,
    GuideDarksProgressDto? Progress = null,
    string? Stopping = null,
    string? MessageReason = null,
    GuideDarksLoadedDto? Loaded = null);
