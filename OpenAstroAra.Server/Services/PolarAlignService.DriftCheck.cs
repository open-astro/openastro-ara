#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The drift cross-check: the Guiding step's Guiding Assistant (10 minutes near Dec 0 and the meridian) measures a
    /// polar error from the star's Dec drift (<see cref="GuidingTuneRecordDto.DriftPolarErrorArcmin"/>). It is shown beside
    /// Polar Align's own result with a plain verdict: drift also holds backlash creep, flexure and refraction, so it often
    /// reads higher. Only runs of 10 minutes or more are kept (<see cref="GuidingTuneService.MinDriftSeconds"/>): a
    /// two-minute drift is never shown as a polar alignment result. The guider gives no uncertainty, so Ara gives a rough
    /// one, <see cref="DriftSigmaArcmin"/>, and says it is rough.
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The least rough 1σ Ara gives a drift-based polar error (arcmin).</summary>
        internal const double MinDriftSigmaArcmin = 0.5;

        /// <summary>The rough 1σ of a drift-based polar error, as a fraction of it.</summary>
        internal const double DriftSigmaFraction = 0.3;

        /// <summary>Ara's rough 1σ of a drift-based polar error: max(0.5′, 30% of it).</summary>
        internal static double DriftSigmaArcmin(double errorArcmin) => Math.Max(MinDriftSigmaArcmin, DriftSigmaFraction * Math.Abs(errorArcmin));

        /// <summary>The drift cross-check from the stored Guiding Assistant record, against the Polar Align result shown
        /// (<paramref name="compared"/>: its total error, its 1σ when known, and when it was measured). Null without a kept
        /// drift. They disagree when they are further apart than twice their combined 1σ; a lower bound disagrees only when
        /// the drift is the larger.</summary>
        internal static PolarAlignDriftCheckDto? DriftCheckFrom(GuidingTuneRecordDto? record,
                (double ErrorArcmin, double? SigmaArcmin, DateTimeOffset At)? compared) {
            if (record is not { DriftPolarErrorArcmin: double drift, DriftSeconds: double seconds }
                    || !double.IsFinite(drift) || drift < 0 || seconds < GuidingTuneService.MinDriftSeconds) {
                return null;
            }
            var lowerBound = record.DriftPolarLowerBound == true;
            var sigma = DriftSigmaArcmin(drift);
            var at = record.DriftAtUtc ?? record.AtUtc;
            string? agreement = null;
            bool? after = null;
            if (compared is var (error, alignSigma, alignedAt)) {
                var margin = 2.0 * Math.Sqrt((sigma * sigma) + ((alignSigma ?? 0.0) * (alignSigma ?? 0.0)));
                agreement = drift - error > margin ? PolarAlignDriftAgreement.DriftHigher
                    : !lowerBound && error - drift > margin ? PolarAlignDriftAgreement.DriftLower
                    : PolarAlignDriftAgreement.Agrees;
                after = at >= alignedAt;
            }
            return new PolarAlignDriftCheckDto(
                ErrorArcmin: Math.Round(drift, 2),
                LowerBound: lowerBound,
                SigmaArcmin: Math.Round(sigma, 2),
                Rough: true,
                MeasuredUtc: at,
                Seconds: seconds,
                DecDeg: record.DriftDecDeg ?? record.DecDeg,
                Agreement: agreement,
                ComparedErrorArcmin: compared?.ErrorArcmin is double e ? Math.Round(e, 2) : null,
                ComparedSigmaArcmin: compared?.SigmaArcmin is double s ? Math.Round(s, 2) : null,
                AfterAlignment: after);
        }

        /// <summary>The stored Guiding Assistant record, read outside <c>_gate</c>; null when the store cannot say.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A read for the status: a profile-store fault leaves the cross-check out, never the status.")]
        private GuidingTuneRecordDto? ReadAssistantRecord() {
            try {
                return _profileStore.GetCalibrationState().GuidingAssistant;
            } catch (Exception) {
                return null;
            }
        }

        /// <summary>Caller holds <c>_gate</c>. The cross-check against the result the status shows: the verdict, else the
        /// last result.</summary>
        private PolarAlignDriftCheckDto? DriftCheckLocked(GuidingTuneRecordDto? record) {
            (double, double?, DateTimeOffset)? compared = _checkResult is { } c
                ? (c.TotalErrorArcmin, c.TotalSigmaArcmin, c.MeasuredAt)
                : _lastResult is { } l ? (l.ErrorArcmin, null, l.CompletedUtc) : null;
            return DriftCheckFrom(record, compared);
        }
    }
}
