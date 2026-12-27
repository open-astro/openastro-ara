#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Image.ImageAnalysis;
using System;
using System.Collections.Generic;

namespace OpenAstroAra.Server.Contracts;

/// <summary>
/// One §59.2 Smart Focus calibration sample: the absolute focuser position of a sweep probe plus the §59.3
/// <c>FocusFeatureVector</c> measured there — flattened field-by-field so the profile wire shape doesn't
/// couple to the Image-layer record (its ctor can grow; these names are the stable on-disk contract).
/// The field-by-field bridge lives HERE, in both directions (<see cref="From"/> / <see cref="ToSample"/>),
/// so a feature-vector addition means updating exactly one mapping, not every call site.
/// </summary>
public sealed record FocusCalibrationSampleDto(
    int FocuserPosition,
    int StarCount,
    double MedianHfr,
    double MedianFwhm,
    double MedianRoundness,
    double MedianPeakToBackground,
    double MedianDonutOuterDiameter,
    double MedianDonutInnerDiameter,
    double MedianRingThickness,
    double MedianDonutShadowDepth,
    // §59.3 — appended with a default so a pre-skew profile.json (or hand-built DTO) reads as 0; a flat-0
    // skew auto-fails the side-classifier's separation gate, and the next successful sweep re-records with
    // real values, so old calibrations self-heal rather than needing a migration.
    double MedianRadialSkew = 0.0,
    // #1139 — the rim-vs-core asymmetry, appended the same way: a calibration recorded before it reads 0 (no
    // separation, so the classifier never qualifies it) until the next sweep re-records.
    double MedianRimCoreAsymmetry = 0.0) {

    /// <summary>Flatten a probe's measured feature vector into the wire shape (the sweep's store path).</summary>
    public static FocusCalibrationSampleDto From(int focuserPosition, FocusFeatureVector features) {
        ArgumentNullException.ThrowIfNull(features);
        return new FocusCalibrationSampleDto(
            FocuserPosition: focuserPosition,
            StarCount: features.StarCount,
            MedianHfr: features.MedianHFR,
            MedianFwhm: features.MedianFWHM,
            MedianRoundness: features.MedianRoundness,
            MedianPeakToBackground: features.MedianPeakToBackground,
            MedianDonutOuterDiameter: features.MedianDonutOuterDiameter,
            MedianDonutInnerDiameter: features.MedianDonutInnerDiameter,
            MedianRingThickness: features.MedianRingThickness,
            MedianDonutShadowDepth: features.MedianDonutShadowDepth,
            MedianRadialSkew: features.MedianRadialSkew,
            MedianRimCoreAsymmetry: features.MedianRimCoreAsymmetry);
    }

    /// <summary>Rebuild the Image-layer sample this DTO stores — the <c>FocusInverseMap.Build</c> load path
    /// (the §59.2 one-frame runner reconstructs the map from these on a later session).</summary>
    public FocusCalibrationSample ToSample() => new(
        FocuserPosition,
        new FocusFeatureVector(
            StarCount, MedianHfr, MedianFwhm, MedianRoundness, MedianPeakToBackground,
            MedianDonutOuterDiameter, MedianDonutInnerDiameter, MedianRingThickness,
            MedianDonutShadowDepth, MedianRadialSkew, MedianRimCoreAsymmetry));
}

/// <summary>
/// §59.2/§59.3 — the Smart Focus calibration a Classic AF sweep produces, persisted in the profile so a later
/// session can predict the focuser move from a single frame (via <c>FocusInverseMap.Build</c>) instead of
/// re-running a full V-curve. Stores the RAW sweep samples, not the fitted table: rebuilding from ≤ a dozen
/// samples is trivial, the pure math type stays serialization-free, and stored samples survive future
/// feature-vector additions. Entirely daemon-owned (never client-edited); <c>null</c> at the profile level
/// means "not calibrated".
/// </summary>
/// <param name="Samples">The sweep's probe samples (absolute focuser positions; the map re-fits best focus).</param>
/// <param name="CalibratedUtc">When the calibrating sweep completed.</param>
/// <param name="FocuserTemperatureC">Focuser temperature at calibration, or null when the device reports none —
/// feeds the §59.13 <c>calibration_temp_delta_c</c> staleness gate (no reading → the gate can't fire).</param>
/// <param name="Filter">The filter the calibration ran on (recorded for diagnostics; §59.6 handles per-filter
/// differences via learned offsets, not per-filter calibration tables).</param>
/// <param name="CurveHalfWidthSteps">§59.8 — the focuser offset from best focus at which the calibrating
/// sweep's fitted HFR doubled (the V's half-width, in focuser steps); the next sweep's automatic step size is
/// sized from it. Null on a calibration recorded before this field existed or when the curve never doubled.</param>
/// <param name="InFocusHfr">The HFR the calibrating sweep MEASURED on its confirmation frame at best focus
/// (the fit's predicted minimum when no confirmation frame was usable). Smart Focus judges "already in focus"
/// against this, not against a minimum re-fitted from the samples: on 2026-10-03 a lumpy 15-point curve
/// re-fitted to 1.62 px while the sweep had measured 0.96, so every shot under 1.70 passed as focused.
/// Null on a calibration recorded before this field existed.</param>
/// <param name="BacklashUpSteps">§59.7 (#1139) — the focuser's UPWARD backlash in steps, measured by the probe the
/// calibrating sweep appends (how far short of best the focuser stops after an upward move, read off the fitted V).
/// 0 = none detected. Null when the probe could not measure (too few stars, no usable model) or on a calibration
/// recorded before this field existed. Only the upward direction matters: every other move approaches from above.
/// A verified value above 0 is kept until another such value is measured, the focuser changes or the calibration is
/// cleared, and a sequence's autofocus then does not measure again (2026-12-15).</param>
/// <param name="BacklashVerified">True when a compensated upward move (best + <see cref="BacklashUpSteps"/>) landed back
/// at the baseline HFR. Recorded for the run record. Moves are never compensated by adding steps: every landing comes
/// down from above, and <see cref="BacklashUpSteps"/> only sizes that overshoot (1.5×, never less than one sweep step;
/// <c>AutofocusSweepService.ApproachOvershoot</c>), so an under-measured value (#1385: 0 on a ZWO EAF that landed
/// ≈ 40 steps short) still leaves the one-step floor.</param>
/// <param name="InFocusBinnedHfr">The best HFR the calibrating sweep read on its 8× software-binned frames, in native
/// pixels. A frame that reads over twice this is far out of focus, whatever full resolution says of it (2026-12-25),
/// unless the field is so dense that its stars run together in the bins.
/// Null when binning lost the stars of a probe next to focus (the lowest reading left is then taken out of focus) or on a
/// calibration recorded before this field existed.</param>
public sealed record FocusCalibrationDto(
    IReadOnlyList<FocusCalibrationSampleDto> Samples,
    DateTimeOffset CalibratedUtc,
    double? FocuserTemperatureC,
    string? Filter,
    double? CurveHalfWidthSteps = null,
    double? InFocusHfr = null,
    double? BacklashUpSteps = null,
    bool? BacklashVerified = null,
    double? InFocusBinnedHfr = null);

/// <summary>The step size the next autofocus sweep would use and where it comes from (<c>GET
/// /api/v1/autofocus/step-size</c>). <c>Source</c> is <c>manual</c> (automatic sizing is off: the stored
/// value), <c>measured</c> (from the last sweep's V width), <c>cfz</c> (half the critical focus zone, from the
/// focuser's step size and the optics) or <c>default</c> (the stored value as the wide first sweep).</summary>
public sealed record AutofocusStepSizeDto(int StepSize, string Source);
