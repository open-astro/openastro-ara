#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;
using PierSide = OpenAstroAra.Core.Enums.PierSide;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// A start from here (<see cref="PolarAlignStartModes.Here"/>): NINA's three-point method from wherever the user pointed
    /// the mount at clear sky, for a site with no view of the pole. The same timed RA-motor turns as from Home (no GoTo, no
    /// Dec move), but nothing makes them safe by itself, so the whole planned turn is checked before anything moves: the
    /// horizon (with <see cref="FromHereHorizonMarginDeg"/> to spare), the clearance limit, and the counterweight never above
    /// level. A run from here never goes Home: every measurement of the run turns from one start and the tracking of all of
    /// them counts.
    /// <para><b>Counterweight angle.</b> θ (signed, 0 = counterweight down, ±90 = level) is 15 × (HA + 6 h) on the west
    /// side of the pier (ASCOM <c>pierWest</c>, looking east) and 15 × (HA − 6 h) on the east side, wrapped to (−180°, 180°];
    /// |θ| over 90° is above level. Within one side θ follows the hour angle: a turn east (a positive motor rate, ASCOM's)
    /// lowers the hour angle and θ, a turn west and tracking raise them. Over a run θ stays within
    /// [min(θ0, θ0 + s·S), max(θ0, θ0 + s·S) + T], S the spread, s the turn's sign on θ and T the run's tracking; the
    /// horizon and the clearance limit are checked over the hour angles that span sweeps, at the mount's fixed Dec. A
    /// German mount whose pier side is unknown is taken on the side the hour angle gives (as
    /// <see cref="CounterweightGuard"/> does); a fork or alt-az mount has no counterweight rule.</para>
    /// <para>The profile's way (or the hemisphere's) is used when it is safe at the full spread; else the other way; else
    /// the widest safe spread of the two, never under <see cref="PolarAlignSettingsClamp.MinTurnSpreadDeg"/>, with a note
    /// that says so. When even that is not safe the start is refused, with the reason and where to point instead.</para>
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>How far above the horizon (the custom one, or the flat floor) a turn from here keeps the scope.</summary>
        internal const double FromHereHorizonMarginDeg = 5.0;

        /// <summary>The hour-angle step the horizon and clearance checks sample the planned sweep at (degrees).</summary>
        private const double FromHereSampleStepDeg = 0.5;

        /// <summary>The plan of a start from here: the way the turns go (<paramref name="East"/>: a positive motor rate), the
        /// spread, and the note when the spread was cut or the way changed.</summary>
        internal sealed record FromHerePlan(bool East, double SpreadDeg, string? Note);

        /// <summary>What a planned turn from here would break; none when it is safe.</summary>
        [Flags]
        internal enum FromHereRisk {
            None = 0,
            Horizon = 1,
            Counterweight = 2,
            Clearance = 4,
            CounterweightUpNow = 8,
        }

        /// <summary>
        /// The plan of a start from here, or the plain refusal sentence. Pure: the caller reads the mount and the profile.
        /// </summary>
        /// <param name="haHours">The hour angle the mount points at now.</param>
        /// <param name="decDeg">The Dec it points at (folded to ±90°).</param>
        /// <param name="side">The mount's reported pier side.</param>
        /// <param name="mode">The mount's ASCOM type (null = unknown: a German mount, fail-safe).</param>
        /// <param name="horizonAtAzDeg">The horizon's altitude at an azimuth (degrees).</param>
        /// <param name="clearanceLimitDeg">The clearance limit when it is on.</param>
        /// <param name="measurements">How many measurements the run makes from this one start (align + verify = 2; a
        /// repeat test its count).</param>
        /// <param name="roomDeg">How far off (<paramref name="haHours"/>, <paramref name="decDeg"/>) in hour angle, either way,
        /// the run may begin and its turn still be safe; 0 when the mount stands there already.</param>
        internal static (FromHerePlan? Plan, string? Refusal, FromHereRisk Risks) PlanFromHere(
                double haHours, double decDeg, PierSide side, AlignmentMode? mode, SiteSettingsDto site,
                Func<double, double> horizonAtAzDeg, double? clearanceLimitDeg, PolarAlignSettingsDto settings, int measurements,
                double roomDeg = 0.0) {
            ArgumentNullException.ThrowIfNull(site);
            ArgumentNullException.ThrowIfNull(horizonAtAzDeg);
            ArgumentNullException.ThrowIfNull(settings);
            settings = PolarAlignSettingsClamp.Apply(settings);
            var requested = settings.TurnSpreadDeg;
            var preferEast = PolarAlignEastDirection.Sign(settings.EastDirection, site.LatitudeDeg) > 0;
            var hasCounterweight = CounterweightGuard.HasCounterweight(mode);
            var theta0 = CounterweightThetaDeg(haHours, side);
            if (hasCounterweight && Math.Abs(theta0) > CounterweightLevelDeg + 1e-9) {
                return (null, RefusalSentence(FromHereRisk.CounterweightUpNow), FromHereRisk.CounterweightUpNow);
            }
            var spreads = new List<double> { requested };
            for (var s = Math.Floor(requested); s >= PolarAlignSettingsClamp.MinTurnSpreadDeg; s -= 1.0) {
                if (s < requested) {
                    spreads.Add(s);
                }
            }
            double SecondsOf(double spreadDeg) => Math.Max(1, measurements) * MeasurementSecondsEstimate(settings, spreadDeg);
            (double Spread, FromHereRisk AtRequested)? Widest(bool east) {
                var atRequested = FromHereRisk.None;
                for (var i = 0; i < spreads.Count; i++) {
                    var risk = TurnRisk(haHours, decDeg, theta0, hasCounterweight, east, spreads[i], site, horizonAtAzDeg,
                        clearanceLimitDeg, SecondsOf(spreads[i]), roomDeg);
                    if (i == 0) {
                        atRequested = risk;
                    }
                    if (risk == FromHereRisk.None) {
                        return (spreads[i], atRequested);
                    }
                }
                return null;
            }
            var preferred = Widest(preferEast);
            var other = Widest(!preferEast);
            // The profile's (or the hemisphere's) way at the full spread, else the other way at it, else the wider of the two.
            var candidates = new List<(bool East, (double Spread, FromHereRisk AtRequested) Widest)>();
            if (preferred is { } p) {
                candidates.Add((preferEast, p));
            }
            if (other is { } o) {
                candidates.Add((!preferEast, o));
            }
            if (candidates.Count == 0) {
                var narrowest = SecondsOf(PolarAlignSettingsClamp.MinTurnSpreadDeg);
                var risks = TurnRisk(haHours, decDeg, theta0, hasCounterweight, preferEast, PolarAlignSettingsClamp.MinTurnSpreadDeg,
                    site, horizonAtAzDeg, clearanceLimitDeg, narrowest, roomDeg)
                    | TurnRisk(haHours, decDeg, theta0, hasCounterweight, !preferEast, PolarAlignSettingsClamp.MinTurnSpreadDeg,
                    site, horizonAtAzDeg, clearanceLimitDeg, narrowest, roomDeg);
                return (null, RefusalSentence(risks), risks);
            }
            foreach (var c in candidates) {
                if (c.Widest.AtRequested == FromHereRisk.None) {
                    return (new FromHerePlan(c.East, requested, null), null, FromHereRisk.None);
                }
            }
            var chosen = candidates[0];
            foreach (var c in candidates) {
                if (c.Widest.Spread > chosen.Widest.Spread) {
                    chosen = c;
                }
            }
            return (new FromHerePlan(chosen.East, chosen.Widest.Spread, string.Create(CultureInfo.InvariantCulture,
                $"From here Ara turns {chosen.Widest.Spread:0}° in all, not the {requested:0}° set: a wider turn {RiskPhrase(chosen.Widest.AtRequested)}.")), null,
                FromHereRisk.None);
        }

        /// <summary>θ, the signed counterweight angle (degrees, (−180, 180], 0 = down, ±90 = level) at hour angle
        /// <paramref name="haHours"/> on <paramref name="side"/>; an unknown side is the one the hour angle gives (the west
        /// side for a pointing east of the meridian, the east side for one west of it).</summary>
        internal static double CounterweightThetaDeg(double haHours, PierSide side) {
            var ha = WrapHours(haHours);
            if (side is not (PierSide.pierEast or PierSide.pierWest)) {
                side = ha < 0 ? PierSide.pierWest : PierSide.pierEast;
            }
            var theta = side == PierSide.pierWest ? 15.0 * (ha + 6.0) : 15.0 * (ha - 6.0);
            return Wrap180Deg(theta);
        }

        /// <summary>What a run of <paramref name="spreadDeg"/> from here, turning east (<paramref name="east"/>) or west, would
        /// break over its whole sweep, the tracking of its <paramref name="seconds"/> included and <paramref name="roomDeg"/> at
        /// both ends.</summary>
        private static FromHereRisk TurnRisk(double haHours, double decDeg, double theta0, bool hasCounterweight, bool east,
                double spreadDeg, SiteSettingsDto site, Func<double, double> horizonAtAzDeg, double? clearanceLimitDeg, double seconds,
                double roomDeg = 0.0) {
            var tracking = Math.Max(MinTrackingAllowanceDeg, seconds * SiderealDegPerSecond);
            // A turn east lowers the hour angle; a turn west and tracking raise it. Degrees of hour angle from the start.
            var turn = east ? -spreadDeg : spreadDeg;
            var lo = Math.Min(0.0, turn) - roomDeg;
            var hi = Math.Max(0.0, turn) + tracking + roomDeg;
            var risk = FromHereRisk.None;
            if (hasCounterweight && (theta0 + lo < -CounterweightLevelDeg || theta0 + hi > CounterweightLevelDeg)) {
                risk |= FromHereRisk.Counterweight;
            }
            var steps = (int)Math.Ceiling((hi - lo) / FromHereSampleStepDeg);
            var ha0Deg = WrapHours(haHours) * 15.0;
            for (var i = 0; i <= steps; i++) {
                var haDeg = ha0Deg + lo + ((hi - lo) * i / Math.Max(1, steps));
                var wrapped = ((haDeg % 360.0) + 360.0) % 360.0;
                var alt = SiteAstrometry.AltitudeFromHourAngleDeg(decDeg, site.LatitudeDeg, wrapped);
                var az = SiteAstrometry.AzimuthFromHourAngleDeg(decDeg, site.LatitudeDeg, wrapped);
                if (alt < horizonAtAzDeg(az) + FromHereHorizonMarginDeg) {
                    risk |= FromHereRisk.Horizon;
                }
                if (clearanceLimitDeg is double limit && ClearanceGuard.Reached(alt, limit)) {
                    risk |= FromHereRisk.Clearance;
                }
            }
            return risk;
        }

        /// <summary>The refusal of a start from here, in plain words: why, then where to point instead.</summary>
        internal static string RefusalSentence(FromHereRisk risks) {
            if (risks.HasFlag(FromHereRisk.CounterweightUpNow)) {
                return "Polar Align cannot start from here: the counterweight is above level where the mount points now. "
                    + "Point the scope on the other side of the meridian, with the counterweight down, then start again.";
            }
            var where = risks.HasFlag(FromHereRisk.Clearance) && !risks.HasFlag(FromHereRisk.Horizon)
                ? "Point lower in the sky, nearer the meridian, then start again."
                : "Point higher in the east or nearer the meridian, then start again.";
            return $"Polar Align cannot turn the mount safely from here: even its narrowest turn {RiskPhrase(risks)}. {where}";
        }

        /// <summary>The refusal's <c>risks</c> parameter, for the app to word it: <c>counterweight_up_now</c>, or the
        /// comma-separated <c>horizon</c>, <c>counterweight</c>, <c>clearance</c> a turn would break; <c>unread</c> when the
        /// mount did not say where it points.</summary>
        internal static string RisksParameter(FromHereRisk risks) {
            if (risks.HasFlag(FromHereRisk.CounterweightUpNow)) {
                return "counterweight_up_now";
            }
            var parts = new List<string>();
            if (risks.HasFlag(FromHereRisk.Horizon)) {
                parts.Add("horizon");
            }
            if (risks.HasFlag(FromHereRisk.Counterweight)) {
                parts.Add("counterweight");
            }
            if (risks.HasFlag(FromHereRisk.Clearance)) {
                parts.Add("clearance");
            }
            return parts.Count == 0 ? "unread" : string.Join(',', parts);
        }

        /// <summary>What a turn would do, for the note and the refusal ("would take the scope under the horizon and …").</summary>
        private static string RiskPhrase(FromHereRisk risks) {
            var parts = new List<string>();
            if (risks.HasFlag(FromHereRisk.Horizon)) {
                parts.Add("take the scope under your horizon");
            }
            if (risks.HasFlag(FromHereRisk.Counterweight)) {
                parts.Add("lift the counterweight above level");
            }
            if (risks.HasFlag(FromHereRisk.Clearance)) {
                parts.Add("take the scope past the clearance limit");
            }
            return parts.Count == 0 ? "is not safe from here" : "would " + string.Join(" and ", parts);
        }

        /// <summary>The <c>polar_align.error</c> reason when the first solve of a run from here does not agree with where
        /// the mount says it points, or could not check it: nothing turned.</summary>
        internal const string PoseMismatch = "pose_mismatch";

        /// <summary>The <c>polar_align.error</c> reason when the planned turn of a run from here is no longer safe at its
        /// first turn (the mount was moved since Start): nothing turned.</summary>
        internal const string NotSafeHere = "not_safe_here";

        /// <summary>Whether this run started from here (the run's settings carry the start's mode).</summary>
        private static bool IsFromHere(PolarAlignSettingsDto settings) => settings.StartMode == PolarAlignStartModes.Here;

        /// <summary>Whether the run goes Home between and after its measurements: a mount that finds Home by itself, in a run
        /// from Home. From here, as on a mount that cannot find Home, each measurement turns back the way the last came.</summary>
        private bool HomeFlow(PolarAlignSettingsDto settings) => _mount.GetInfo().CanFindHome && !IsFromHere(settings);

        /// <summary>One reading of <see cref="ReadPointingAsync"/>. <paramref name="OwnHaHours"/>: the hour angle of the mount's
        /// own numbers, for a mount that does not report RA/Dec of date and points within 1° of the pole; null otherwise.</summary>
        private readonly record struct Pointing(double RaDeg, double DecDeg, PierSide Side, double HaHours, double? OwnHaHours);

        /// <summary>Where the mount says it points now: RA (degrees, of date) and Dec folded to ±90°, its pier side, and its
        /// hour angle by its own sidereal time (else the site's). A fresh read; the cached state when that fails; null when
        /// neither says, or the read failed and <paramref name="fromDriver"/> asks for nothing older. A Stop ends the read, also one
        /// that the driver never answers.</summary>
        private async Task<Pointing?> ReadPointingAsync(SiteSettingsDto site, CancellationToken ct, bool fromDriver = false) {
            var info = _mount.GetInfo();
            var reading = await _motionControl.ReadNowAsync(ct).WaitAsync(ct).ConfigureAwait(false);
            if (reading is not null && PoseSolveCheckService.FoldPose(reading.RaHours, reading.DecDegrees) is { } folded) {
                return PointingAt(new Coordinates(folded.RaHours, folded.DecDeg, reading.Frame, Coordinates.RAType.Hours),
                    reading.SideOfPier, reading.ReadAtUtc, info, site);
            }
            return fromDriver ? null : StatusPointing(info, site);
        }

        /// <summary>Where the mount pointed in <paramref name="info"/>; null when it does not say.</summary>
        private static Pointing? StatusPointing(TelescopeInfo info, SiteSettingsDto site) =>
            info is { Connected: true, Coordinates: { } at } ? PointingAt(at, info.SideOfPier, DateTimeOffset.UtcNow, info, site) : null;

        private static Pointing PointingAt(Coordinates said, PierSide side, DateTimeOffset at, TelescopeInfo info, SiteSettingsDto site) {
            var jnow = said.Epoch == Epoch.JNOW ? said : said.Transform(Epoch.JNOW);
            var (raHours, decDeg) = (jnow.RA, jnow.Dec);
            double? ownRaHours = said.Epoch != Epoch.JNOW && Math.Abs(decDeg) > 89.0 ? said.RA : null;
            var lstHours = double.IsFinite(info.SiderealTime) && info.SiderealTime is > 0 and < 24
                ? info.SiderealTime
                : SiteAstrometry.LocalSiderealTimeDeg(at, site.LongitudeDeg) / 15.0;
            return new Pointing(raHours * 15.0, decDeg, side, WrapHours(lstHours - raHours), ownRaHours is { } own ? WrapHours(lstHours - own) : null);
        }

        /// <summary>The plan of a start from here from where the mount points now, or the refusal sentence.
        /// <paramref name="laterHours"/>: from that much hour angle on instead (where a measurement turned back begins), with
        /// <paramref name="roomDeg"/> to spare for where the way back ends. <paramref name="side"/>: the pier side there, null
        /// for the one the mount says now. <paramref name="liveFor"/>: the run (its generation) that turns the mount next, which
        /// goes by <see cref="ReadLivePointingAsync"/>; null for a request, which only refuses early.</summary>
        private async Task<(FromHerePlan? Plan, string? Refusal, FromHereRisk Risks, Pointing? From)> PlanFromHereNowCoreAsync(
                PolarAlignSettingsDto settings, SiteSettingsDto site, int measurements, CancellationToken ct, double laterHours = 0.0, double roomDeg = 0.0,
                PierSide? side = null, int? liveFor = null) {
            if (await (liveFor is int gen ? ReadLivePointingAsync(site, gen, ct) : ReadPointingAsync(site, ct)).ConfigureAwait(false) is not { } here) {
                return (null, "Polar Align cannot start from here: the mount did not say where it points. Check the mount's connection, then start again.",
                    FromHereRisk.None, null);
            }
            var haHours = WrapHours(here.HaHours + laterHours);
            var plan = PlanFromHere(haHours, here.DecDeg, side ?? here.Side, _motionControl.MountAlignmentMode, site,
                az => HorizonGuard.HorizonLimitDeg(_profileStore, site, az),
                ClearanceGuard.LimitDeg(_profileStore.GetSafetyPolicies()), settings, measurements, roomDeg);
            LogFromHerePlan(haHours, here.DecDeg, here.Side, plan.Plan?.East, plan.Plan?.SpreadDeg, plan.Refusal ?? plan.Plan?.Note);
            return (plan.Plan, plan.Refusal, plan.Risks, here);
        }

        /// <summary>A start from here: the plan, or the <c>polar-align-not-safe-here</c> refusal with its reason and where
        /// to point instead. Nothing has moved.</summary>
        private async Task<FromHerePlan> PlanFromHereNowAsync(PolarAlignSettingsDto settings, SiteSettingsDto site, int measurements, CancellationToken ct) {
            var (plan, refusal, risks, _) = await PlanFromHereNowCoreAsync(settings, site, measurements, ct).ConfigureAwait(false);
            return plan ?? throw new RefusalException(RefusalCatalog.PolarAlignNotSafeHere, refusal!,
                new Dictionary<string, object?> { ["risks"] = RisksParameter(risks) });
        }

        /// <summary>A named start mode becomes the profile's last choice (best-effort: a store fault only leaves it out).</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Remembering the choice is a convenience: a profile store fault must never fail a start that was accepted.")]
        private void RememberStartMode(string? mode) {
            if (mode is null) {
                return;
            }
            try {
                var stored = _profileStore.GetPolarAlignSettings();
                if (stored.StartMode != mode) {
                    _profileStore.PutPolarAlignSettings(stored with { StartMode = mode });
                }
            } catch (Exception ex) {
                LogStartModeNotStored(ex);
            }
        }

        /// <summary>The first frame of a later measurement from here (the verify measurement, a repeat's next one) is looked
        /// for where the mount says it points; the pole only when it does not say.</summary>
        private async Task<(double RaDeg, double DecDeg)> HintHereAsync(SiteSettingsDto site, CancellationToken ct) =>
            await ReadPointingAsync(site, ct).ConfigureAwait(false) is { } here
                ? (here.RaDeg, here.DecDeg)
                : PoleHint(site.LatitudeDeg > 0);

        /// <summary>
        /// The first point of a run from here, before any turn. Its solve is the check of the mount's position (L.2): while
        /// the position is unverified the plate-solve position check judges it (<see cref="IPoseSolveCheckService.CheckSolveTakenAsync"/>:
        /// the same tolerance, pier-side checks and trust as the user's check) and trusts the position on a match; a trusted
        /// position is still compared with the solve. A mismatch, or a check that could not decide, ends the run
        /// (<see cref="PoseMismatch"/>) before anything turns. Then the planned turn is checked again from where the mount
        /// points now (<see cref="NotSafeHere"/> when it is no longer safe).
        /// </summary>
        private async Task<(PolarAlignSolveOutcome Point, DateTimeOffset At)> SolveFirstPointFromHereAsync(
                LiveCapture capture, string frameId, PolarAlignSettingsDto settings, SiteSettingsDto site, int gen, CancellationToken ct) {
            while (true) {
                var waits = Volatile.Read(ref _measurementCameraWaits);
                try {
                    return await SolveAndCheckFirstPointFromHereAsync(capture, frameId, settings, site, gen, ct).ConfigureAwait(false);
                } catch (RoutineFailedException ex) when (ex.Reason is PoseMismatch or NotSafeHere && Volatile.Read(ref _measurementCameraWaits) != waits) {
                    // #1871 — the run waited for its guide camera in between: the sky turned past the standing mount, so the
                    // solve does not belong to the reading it was compared with. Nothing has turned: read and check afresh.
                    LogFromHereCheckedAgain(ex.Message);
                }
            }
        }

        private async Task<(PolarAlignSolveOutcome Point, DateTimeOffset At)> SolveAndCheckFirstPointFromHereAsync(
                LiveCapture capture, string frameId, PolarAlignSettingsDto settings, SiteSettingsDto site, int gen, CancellationToken ct) {
            (PolarAlignSolveOutcome Point, DateTimeOffset At)? point = null;
            _sweepFrom = [];
            var reason = await _motionControl.PositionUnverifiedReasonAsync(ct).ConfigureAwait(false);
            if (reason is not null) {
                var check = _poseCheck?.Invoke() ?? throw new RoutineFailedException(PoseMismatch,
                    "The mount's position is unverified and Ara cannot check it here, so it did not turn the mount. Send the mount Home, then start again.");
                PoseSolveCheckResultDto result;
                try {
                    result = await check.CheckSolveTakenAsync(settings.Camera, async (hint, token) => {
                        var jnow = hint.Transform(Epoch.JNOW);
                        var p = await SolveSeedFrameAsync(capture, frameId, (jnow.RADegrees, jnow.Dec), settings, gen, token).ConfigureAwait(false);
                        point = p;
                        return new PoseSolveFrame(true, new Coordinates(p.Point.RaDegJnow / 15.0, p.Point.DecDegJnow, Epoch.JNOW, Coordinates.RAType.Hours),
                            p.Point.PositionAngleDeg, p.Point.PixelScaleArcsec);
                    }, ct).ConfigureAwait(false);
                } catch (RefusalException ex) {
                    throw new RoutineFailedException(PoseMismatch, ex.Message);
                }
                LogFromHerePoseCheck(result.Outcome, result.SeparationDegrees, result.Detail);
                if (result.Outcome != "trusted" || point is null) {
                    throw new RoutineFailedException(PoseMismatch, PoseCheckSentence(result));
                }
                ThrowIfStoppedFromOutside(gen);
            } else {
                var here = await ReadPointingAsync(site, ct).ConfigureAwait(false);
                point = await SolveSeedFrameAsync(capture, frameId, here is { } h ? (h.RaDeg, h.DecDeg) : PoleHint(site.LatitudeDeg > 0),
                    settings, gen, ct).ConfigureAwait(false);
                if (here is { } read) {
                    var apartDeg = PolarAlignGeometry.SeparationDeg(read.RaDeg, read.DecDeg, point.Value.Point.RaDegJnow, point.Value.Point.DecDegJnow);
                    var toleranceDeg = Math.Max(PoseSolveCheckService.MinToleranceDeg, 2.0 * (point.Value.Point.PixelScaleArcsec ?? 0.0)
                        * PoseSolveCheckService.SolveUncertaintyPixels / 3600.0);
                    if (apartDeg > FromHereMaxPointingErrorDeg) {
                        throw new RoutineFailedException(PoseMismatch, string.Create(CultureInfo.InvariantCulture,
                            $"The first plate solve is {apartDeg:0.0}° from where the mount says it points, so Ara did not turn it: its position is wrong. Check the position by plate solve (and Sync), or send the mount Home, then start again."));
                    }
                    if (apartDeg > toleranceDeg) {
                        // A mount off the pole points off by about as much: that is what the run is here to fix, as NINA's
                        // three-point method allows. The turn must then be safe from where the solve says the scope points too.
                        CheckFromHereSafeAtSolve(read, point.Value.Point, apartDeg, settings, site, MeasurementsNow());
                    }
                }
            }
            var measurements = MeasurementsNow();
            var (plan, refusal, _, from) = await PlanFromHereNowCoreAsync(settings, site, measurements, ct, liveFor: gen).ConfigureAwait(false);
            if (plan is null || plan.Note is not null || plan.SpreadDeg != settings.TurnSpreadDeg
                    || plan.East != (PolarAlignEastDirection.Sign(settings.EastDirection, site.LatitudeDeg) > 0)) {
                throw new RoutineFailedException(NotSafeHere, refusal
                    ?? "The mount was moved since Start, and the planned turn is no longer safe from where it points, so Ara did not turn it. Start again.");
            }
            if (from is { } at) {
                _sweepFrom = [.. _sweepFrom, (at.HaHours, at.DecDeg, at.Side)];
            }
            return point!.Value;
        }

        /// <summary>How far the first solve may be from a trusted mount reading on a start from here (degrees). Within it the
        /// mount is off by its own polar error (what the run fixes) and the turn is checked from the solve as well; past it the
        /// mount is lost and nothing turns.</summary>
        internal const double FromHereMaxPointingErrorDeg = 10.0;

        private int MeasurementsNow() {
            lock (_gate) {
                return _precision?.Count ?? 2;
            }
        }

        /// <summary>A first solve <paramref name="apartDeg"/> from a trusted mount reading: the planned turn must be safe from
        /// where the solve says the scope points, at the same spread and way (<see cref="NotSafeHere"/> otherwise).</summary>
        private void CheckFromHereSafeAtSolve(Pointing read,
                PolarAlignSolveOutcome solved, double apartDeg, PolarAlignSettingsDto settings, SiteSettingsDto site, int measurements) {
            var solvedHa = WrapHours(read.HaHours + (read.RaDeg - solved.RaDegJnow) / 15.0);
            var (plan, refusal, _) = PlanFromHere(solvedHa, solved.DecDegJnow, read.Side, _motionControl.MountAlignmentMode, site,
                az => HorizonGuard.HorizonLimitDeg(_profileStore, site, az),
                ClearanceGuard.LimitDeg(_profileStore.GetSafetyPolicies()), settings, measurements);
            LogFromHereSolvePlan(apartDeg, solvedHa, solved.DecDegJnow, plan?.East, plan?.SpreadDeg, refusal ?? plan?.Note);
            if (plan is null || plan.Note is not null || plan.SpreadDeg != PolarAlignSettingsClamp.Apply(settings).TurnSpreadDeg
                    || plan.East != (PolarAlignEastDirection.Sign(settings.EastDirection, site.LatitudeDeg) > 0)) {
                throw new RoutineFailedException(NotSafeHere, string.Create(CultureInfo.InvariantCulture,
                    $"The first plate solve is {apartDeg:0.0}° from where the mount says it points, and from where the scope really points the planned turn is not safe, so Ara did not turn it. Point the scope higher in the sky, or start from Home."));
            }
            _sweepFrom = [(solvedHa, solved.DecDegJnow, read.Side)];
        }

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align from here: the first solve is {ApartDeg:F2}° from the mount's reading; the turn checked from the solve (HA {HaHours:F2} h, Dec {DecDeg:F1}°): east {East}, spread {SpreadDeg}°; {Note}")]
        private partial void LogFromHereSolvePlan(double apartDeg, double haHours, double decDeg, bool? east, double? spreadDeg, string? note);

        /// <summary>The run's sentence for a position check of its first solve that did not trust the position.</summary>
        private static string PoseCheckSentence(PoseSolveCheckResultDto result) => result.Outcome == "mismatch"
            ? string.Create(CultureInfo.InvariantCulture,
                $"The first plate solve is {result.SeparationDegrees ?? 0:0.0}° from where the mount says it points, so Ara did not turn it: its position is wrong. Check the position by plate solve (and Sync), or send the mount Home, then start again.")
            : "Ara could not check the mount's position with the first plate solve, so it did not turn it. " + result.Detail;

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align from here: HA {HaHours:F2} h, Dec {DecDeg:F1}°, pier {Side}; east {East}, spread {SpreadDeg}°; {Note}")]
        private partial void LogFromHerePlan(double haHours, double decDeg, PierSide side, bool? east, double? spreadDeg, string? note);

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align from here: the first solve checked the mount's position: {Outcome} ({SeparationDeg}°): {Detail}")]
        private partial void LogFromHerePoseCheck(string outcome, double? separationDeg, string detail);

        [LoggerMessage(Level = LogLevel.Information, Message = "§45 polar-align from here: the first point is checked again after the wait for the guide camera ({Why})")]
        private partial void LogFromHereCheckedAgain(string why);

        [LoggerMessage(Level = LogLevel.Warning, Message = "§45 polar-align: the start mode could not be stored in the profile")]
        private partial void LogStartModeNotStored(Exception exception);

        /// <summary>An hour angle wrapped to (−12, 12].</summary>
        private static double WrapHours(double hours) {
            var h = ((hours % 24.0) + 24.0) % 24.0;
            return h > 12.0 ? h - 24.0 : h;
        }

        /// <summary>An angle wrapped to (−180, 180].</summary>
        private static double Wrap180Deg(double deg) {
            var d = ((deg % 360.0) + 360.0) % 360.0;
            return d > 180.0 ? d - 360.0 : d;
        }
    }
}
