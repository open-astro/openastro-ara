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
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The check's fourth point. Three points always lie on one circle, so a check of three cannot show that the mount
    /// slipped between two of them (2026-12-25: one point 20″ off its place moved the result by 5′, unseen). The check after
    /// Done therefore covers the same sweep, the same way round and to the same end, in three turns of a third each instead of
    /// two of a half, with one more point on the way. Four points lie on one circle only when the mount turned about its axis
    /// and nothing else; how far they miss it goes into the stated uncertainty (<see cref="TurnMisfit"/>), and a large miss is
    /// told (<see cref="PolarAlignCheckResultDto.TurnNotClean"/>). The tube turns no further than with three points: only the
    /// time grows, by one point and one settle, and with it what tracking adds. Where that does not fit
    /// (<see cref="CheckPointsAsync"/>) the check runs with three points, as a repeat test does.
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The most time a fourth point may add to the check: its photos, the settle and the motor commands. Not in it is
        /// how much longer than the settle a slow link takes to show that the mount stands still. Settable for tests.</summary>
        internal TimeSpan FourthPointBudget { get; set; } = TimeSpan.FromSeconds(20);

        // What the motor commands and the stop of one more turn take, beyond its settle.
        private const double TurnCommandSeconds = 1.0;

        /// <summary>The check says the mount did not turn cleanly when the points miss one circle by this much at least …</summary>
        internal const double NotCleanMisfitArcsec = 6.0;

        /// <summary>… by this many times what the solves' own noise explains …</summary>
        internal const double NotCleanSigmaFactor = 3.0;

        /// <summary>… and the miss is worth this much of the result (1σ, arcminutes).</summary>
        internal const double NotCleanEffectArcmin = 1.0;

        // The points of the check: known when it begins (NoteCheckPoints). Guarded by _gate.
        private int _checkSolvesTotal = 3;

        /// <summary>4, or 3 when a fourth point does not fit: it would take longer than <see cref="FourthPointBudget"/> (judged by
        /// how long the align measurement's points took, and once more by the check's own first point:
        /// <see cref="FourthPointTooSlow"/>), the points would be too close together (a camera almost on the axis),
        /// or its tracking could take the mount past a limit the other turns obey: the counterweight above level, and from
        /// here the horizon and the clearance limit too, over the check's own sweep from where the mount points now.</summary>
        /// <param name="turnDeg">Each turn of a check of three points, signed.</param>
        private async Task<int> CheckPointsAsync(PolarAlignSettingsDto settings, SiteSettingsDto site, double turnDeg, bool findsHome, RunEnd end, int gen, CancellationToken ct) {
            var why = await FourthPointRefusedAsync(settings, site, turnDeg, findsHome, end, gen, ct).ConfigureAwait(false);
            LogCheckPoints(why is null ? 4 : 3, why ?? "a fourth point fits");
            return why is null ? 4 : 3;
        }

        private async Task<string?> FourthPointRefusedAsync(PolarAlignSettingsDto settings, SiteSettingsDto site, double turnDeg, bool findsHome, RunEnd end, int gen, CancellationToken ct) {
            if (FourthPointTooSlow(end.PointSeconds)) {
                return "it would take too long";
            }
            // The turns are two thirds as long, and so is the way between two points.
            if (!(end.PointsApartArcsec * 2.0 / 3.0 >= 2.0 * MinPointSeparationArcsec)) {
                return "the camera looks almost down the mount axis";
            }
            var spreadDeg = Math.Abs(IsFromHere(settings) ? _turnedDeg : 2.0 * turnDeg);
            if (!IsFromHere(settings)) {
                // From Home the check is the first measurement; on a mount that cannot find Home the align ones tracked before it.
                var tracking = TrackingAllowanceDeg(settings, spreadDeg, findsHome ? 1 : (end.Plan?.Aligns ?? 1) + 1, points: 4);
                return spreadDeg + tracking <= CounterweightLevelDeg ? null : "its tracking could lift the counterweight above level";
            }
            if (await ReadLivePointingAsync(site, gen, ct).ConfigureAwait(false) is not { } here) {
                return "the mount did not say where it points";
            }
            var risk = TurnRisk(here.HaHours, here.DecDeg, CounterweightThetaDeg(here.HaHours, here.Side),
                CounterweightGuard.HasCounterweight(_motionControl.MountAlignmentMode), east: turnDeg > 0, spreadDeg, site,
                az => HorizonGuard.HorizonLimitDeg(_profileStore, site, az),
                ClearanceGuard.LimitDeg(_profileStore.GetSafetyPolicies()), MeasurementSecondsEstimate(settings, spreadDeg, points: 4));
            return risk == FromHereRisk.None ? null : $"its tracking {RiskPhrase(risk)}";
        }

        /// <summary>Whether one more point, when a point takes <paramref name="pointSeconds"/>, breaks <see cref="FourthPointBudget"/>.</summary>
        private bool FourthPointTooSlow(double pointSeconds) =>
            !(pointSeconds + AxisSettle.TotalSeconds + TurnCommandSeconds <= FourthPointBudget.TotalSeconds);

        /// <summary>The points of a check whose first one took <paramref name="firstPointSeconds"/>: a sky or a mount that has got
        /// worse since the align measurement, so that points need their photos retaken, makes a fourth too slow after all. The
        /// mount has not turned yet, so three points still share the sweep evenly.</summary>
        private int CheckPointsAfterTheFirst(int gen, int points, double firstPointSeconds) {
            if (points == 3 || !FourthPointTooSlow(firstPointSeconds)) {
                return points;
            }
            LogCheckPoints(3, "the first point took too long for a fourth");
            NoteCheckPoints(gen, 3);
            return 3;
        }

        private void NoteCheckPoints(int gen, int points) {
            lock (_gate) {
                if (_generation == gen) {
                    _checkSolvesTotal = points;
                }
            }
        }

        /// <summary>
        /// How far the points of a check miss one circle. <c>MisfitArcsec</c> is the length of their distances from it. Four
        /// points and a circle leave one thing free, so those distances always share one pattern, and their own sizes say how
        /// much of each point's noise shows up in it: <c>NoiseArcsec</c> is what the solves' σ alone would give (1σ), and
        /// <c>ExtraArcsec</c> the scatter per point that explains the rest, to add to each point's σ.
        /// </summary>
        internal static (double MisfitArcsec, double NoiseArcsec, double ExtraArcsec) TurnMisfit(
                IReadOnlyList<double> offCircleArcsec, IReadOnlyList<double> pointSigmaArcsec) {
            ArgumentNullException.ThrowIfNull(offCircleArcsec);
            ArgumentNullException.ThrowIfNull(pointSigmaArcsec);
            var squares = offCircleArcsec.Sum(e => e * e);
            if (squares <= 0.0) {
                return (0.0, 0.0, 0.0);
            }
            var noise = offCircleArcsec.Zip(pointSigmaArcsec, (e, s) => e * e / squares * s * s).Sum();
            return (Math.Sqrt(squares), Math.Sqrt(noise), Math.Sqrt(Math.Max(0.0, squares - noise)));
        }

        /// <summary>A check of four points: the axis closest to all of them, its uncertainty with their misfit in it, and
        /// whether the mount turned cleanly.</summary>
        internal static ((double RaDeg, double DecDeg, double ConeDeg) Axis, double MismatchDeg, FitUncertainty Sigma, double MisfitArcsec, bool NotClean)
                FitCheckOfFour(IReadOnlyList<(PolarAlignSolveOutcome S, DateTimeOffset At)> points, IReadOnlyList<double> toldTurnsDeg, bool north, SiteSettingsDto site) {
            ArgumentNullException.ThrowIfNull(points);
            var (axis, mismatch, off) = FitPointsOrFail(points, toldTurnsDeg, north, site);
            var (misfit, noise, extra) = TurnMisfit(off, points.Select(p => PointSigmaArcsec(p.S)).ToArray());
            var clean = FitUncertaintyFor(points, north, site);
            var sigma = FitUncertaintyFor(points, north, site, extra);
            var effect = Math.Sqrt(Math.Max(0.0, (sigma.TotalSigmaArcmin * sigma.TotalSigmaArcmin) - (clean.TotalSigmaArcmin * clean.TotalSigmaArcmin)));
            var notClean = misfit >= NotCleanMisfitArcsec && misfit >= NotCleanSigmaFactor * noise && effect >= NotCleanEffectArcmin;
            return (axis, mismatch, sigma, misfit, notClean);
        }

        [LoggerMessage(EventId = 4602, Level = LogLevel.Information, Message = "§45 polar-align: the check takes {Points} points: {Why}")]
        private partial void LogCheckPoints(int points, string why);

        [LoggerMessage(EventId = 4603, Level = LogLevel.Information, Message = "§45 polar-align: the check's four points miss one circle by {MisfitArcsec:F1}″ (turned cleanly: {Clean})")]
        private partial void LogTurnMisfit(double misfitArcsec, bool clean);
    }
}
