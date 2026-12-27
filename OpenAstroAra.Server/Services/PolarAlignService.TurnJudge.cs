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
using System.Collections.Concurrent;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The photo after a turn judges the turn before the motor starts again (<see cref="PolarAlignTurnJudge"/>): a mount that
    /// did not turn as told, or moved its Dec axis, ends the run there. A turn the other way ends a run from here, whose
    /// plan checked one side only; from Home either way is safe and the fit takes both, because ASCOM leaves the direction of
    /// a positive rate to the driver. Which way this mount turns is remembered until the daemon ends, so the next start from
    /// here turns it the way its plan says. While it is not known and a full first step the wrong way would not be safe, a
    /// start from here turns <see cref="FirstLookDeg"/> first and looks.
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The <c>polar_align.error</c> reason when a turn from here went the other way than told.</summary>
        internal const string TurnWrongWay = "turn_wrong_way";

        /// <summary>The <c>polar_align.error</c> reason when the mount hardly turned, or turned much too far.</summary>
        internal const string TurnNotAsTold = "turn_not_as_told";

        /// <summary>The <c>polar_align.error</c> reason when something else than the RA axis turned.</summary>
        internal const string TurnOffAxis = "turn_off_axis";

        /// <summary>The first look's turn (degrees): plain to see in a photo, and the wrong way no farther than the room the
        /// plan keeps over the horizon (<see cref="FromHereHorizonMarginDeg"/>).</summary>
        internal const double FirstLookDeg = 5.0;

        // The motor direction the photos showed, by mount: 1 = a positive rate turns east, -1 = west. Not kept on disk: a
        // driver or its settings may change between two nights, and a restart costs one first look.
        private readonly ConcurrentDictionary<string, int> _motorSense = new(StringComparer.Ordinal);

        // The same for the run's mount, read once at the run's start: a run never changes its mind on the way.
        private int? _runMotorSense;

        // The last photo of the standing mount, for a turn that no photo of its own comes before. The run task's own.
        private StandingPhoto? _standing;

        // The turn whose photo is the first of the next measurement. The run task's own.
        private TurnMade? _turnToJudge;

        /// <summary>A photo of the mount standing still. <paramref name="Followed"/>: the mount followed the sky from then on.</summary>
        private sealed record StandingPhoto(int Gen, PolarAlignSolveOutcome Photo, DateTimeOffset At, bool Followed);

        /// <summary>A turn made: the photo before it, what the motor was told (east positive, whatever the driver's own
        /// sign), and since when the mount has followed the sky.</summary>
        private sealed record TurnMade(int Gen, PolarAlignSolveOutcome Before, DateTimeOffset BeforeAt, double ToldDeg, DateTimeOffset FollowedSince);

        /// <summary>The mount the daemon talks to: its driver's name and the device's own id.</summary>
        private string MountKey() {
            var info = _mount.GetInfo();
            return info.Name + "\n" + info.DeviceId;
        }

        /// <summary>The start of a run, before anything turns.</summary>
        private void BeginTurnJudging() {
            _standing = null;
            _turnToJudge = null;
            _runMotorSense = _motorSense.TryGetValue(MountKey(), out var sense) ? sense : null;
        }

        /// <summary>Turns the mount from where <paramref name="from"/> was taken. The caller judges it with the next photo
        /// (<see cref="JudgeTurnOrFail"/>), before anything else turns.</summary>
        /// <param name="turnDeg">East positive.</param>
        /// <param name="pointId">The point the turn starts from; a first look's frames are named after it.</param>
        private async Task<TurnMade> TurnFromAsync(LiveCapture capture, string pointId, (PolarAlignSolveOutcome S, DateTimeOffset At) from,
                double turnDeg, PolarAlignSettingsDto settings, SiteSettingsDto site, int gen, CancellationToken ct) {
            if (IsFromHere(settings) && _runMotorSense is null && Math.Abs(turnDeg) > FirstLookDeg
                    && !await SafeTheOtherWayAsync(turnDeg, site, ct).ConfigureAwait(false)) {
                var lookDeg = Math.CopySign(FirstLookDeg, turnDeg);
                LogFirstLook(lookDeg);
                await TurnRaAsync(lookDeg, gen, ct).ConfigureAwait(false);
                var look = await SolveSeedFrameAsync(capture, pointId + "-look", (from.S.RaDegJnow, from.S.DecDegJnow),
                    settings with { FramesPerPoint = 1 }, gen, ct).ConfigureAwait(false);
                JudgeTurnOrFail(new TurnMade(gen, from.S, from.At, lookDeg, from.At), look, settings, site);
                (from, turnDeg) = (look, turnDeg - lookDeg);
            }
            await TurnMotorAsync(turnDeg, settings, gen, ct).ConfigureAwait(false);
            return new TurnMade(gen, from.S, from.At, turnDeg, from.At);
        }

        /// <summary>The turn, the way this mount's motor makes it. From Home the motor is told as the profile says: either way
        /// is safe there, and the user chose it by what the mount did.</summary>
        private Task TurnMotorAsync(double turnDeg, PolarAlignSettingsDto settings, int gen, CancellationToken ct) =>
            TurnRaAsync(IsFromHere(settings) ? turnDeg * (_runMotorSense ?? 1) : turnDeg, gen, ct);

        /// <summary>Whether a turn of the same size the other way would be safe from where the mount points.</summary>
        private async Task<bool> SafeTheOtherWayAsync(double turnDeg, SiteSettingsDto site, CancellationToken ct) =>
            await ReadPointingAsync(site, ct).ConfigureAwait(false) is { } here
                && TurnRisk(here.HaHours, here.DecDeg, CounterweightThetaDeg(here.HaHours, here.Side),
                    CounterweightGuard.HasCounterweight(_motionControl.MountAlignmentMode), east: turnDeg < 0, Math.Abs(turnDeg), site,
                    az => HorizonGuard.HorizonLimitDeg(_profileStore, site, az),
                    ClearanceGuard.LimitDeg(_profileStore.GetSafetyPolicies()), seconds: 0.0) == FromHereRisk.None;

        /// <summary>The photo after <paramref name="turn"/> is in: the run ends here unless the mount did what it was told.</summary>
        private void JudgeTurnOrFail(TurnMade turn, (PolarAlignSolveOutcome S, DateTimeOffset At) after, PolarAlignSettingsDto settings, SiteSettingsDto site) {
            var judged = PolarAlignTurnJudge.Judge(turn.Before, turn.BeforeAt, after.S, after.At, turn.ToldDeg,
                (after.At - turn.FollowedSince).TotalSeconds, site);
            LogTurnJudged(turn.ToldDeg, judged.MotorDeg, judged.AxisOffPoleDeg, judged.Verdict);
            var fromHere = IsFromHere(settings);
            switch (judged.Verdict) {
                case PolarAlignTurnVerdict.AsTold:
                case PolarAlignTurnVerdict.WrongWay:
                    var told = fromHere ? _runMotorSense ?? 1 : 1;
                    _motorSense[MountKey()] = judged.Verdict == PolarAlignTurnVerdict.AsTold ? told : -told;
                    if (judged.Verdict == PolarAlignTurnVerdict.WrongWay && fromHere) {
                        throw new RoutineFailedException(TurnWrongWay, string.Create(CultureInfo.InvariantCulture,
                            $"The mount turned {Math.Abs(judged.MotorDeg ?? 0.0):F0}° the other way than Ara told it, so Ara stopped: that side was not checked. Look where the scope points now and point it back at open sky, then start again. Ara now knows which way this mount turns."));
                    }
                    if (fromHere) {
                        _runMotorSense ??= told;
                    }
                    break;
                case PolarAlignTurnVerdict.TooLittle:
                    throw new RoutineFailedException(TurnNotAsTold, string.Create(CultureInfo.InvariantCulture,
                        $"The mount hardly turned: the photos show {Math.Abs(judged.MotorDeg ?? 0.0):F1}° where Ara told it {Math.Abs(turn.ToldDeg):F1}°, so Ara stopped. Check that the clutches are tight and nothing blocks the mount, then start again."));
                case PolarAlignTurnVerdict.TooFar:
                    throw new RoutineFailedException(TurnNotAsTold, string.Create(CultureInfo.InvariantCulture,
                        $"The mount turned too far: the photos show {Math.Abs(judged.MotorDeg ?? 0.0):F1}° where Ara told it {Math.Abs(turn.ToldDeg):F1}°, so Ara stopped. Look where the scope points, check the mount and its connection, then start again."));
                case PolarAlignTurnVerdict.OffAxis:
                    throw new RoutineFailedException(TurnOffAxis,
                        "The scope did not turn on the mount's RA axis alone, so Ara stopped: its Dec axis moved too, or the camera did. Check the Dec clutch and that the camera sits tight, then start again.");
            }
        }

        // ── the way back ─────────────────────────────────────────────────────────────────────

        /// <summary>A photo of the mount standing still, the last there is before a turn back.</summary>
        private void NoteStanding(int gen, PolarAlignSolveOutcome photo, DateTimeOffset at, bool followed) =>
            _standing = new StandingPhoto(gen, photo, at, followed);

        private StandingPhoto? StandingOf(int gen) => _standing?.Gen == gen ? _standing : null;

        /// <summary>
        /// A measurement's two turns, turned back: with a photo between them, judged like any other, so the mount never turns
        /// on after a turn nobody has seen. One turn of double length would save that photo (one frame, a few seconds), and
        /// let a mount that runs off go up to 90° before the next look, twice the longest turn of a measurement.
        /// </summary>
        /// <param name="needsBoth">False when nothing is measured afterwards: a middle photo that does not solve then leaves
        /// the mount standing there, and the run ends as it would have.</param>
        /// <returns>The second turn, for the next photo to judge; null when it was left out.</returns>
        private async Task<TurnMade?> TurnBackAsync(LiveCapture capture, string pointId, double turnDeg, PolarAlignSettingsDto settings,
                SiteSettingsDto site, bool needsBoth, int gen, CancellationToken ct) {
            var before = StandingOf(gen);
            // Followed the sky since its photo, or stood still on the ground until just now.
            var followedSince = before is { Followed: true } ? before.At : DateTimeOffset.UtcNow;
            await TurnMotorAsync(turnDeg, settings, gen, ct).ConfigureAwait(false);
            (PolarAlignSolveOutcome S, DateTimeOffset At) middle;
            try {
                middle = await SolveSeedFrameAsync(capture, pointId + "-back", before is null ? null : (before.Photo.RaDegJnow, before.Photo.DecDegJnow),
                    settings with { FramesPerPoint = 1 }, gen, ct).ConfigureAwait(false);
            } catch (RoutineFailedException ex) when (!needsBoth && ex.Reason is "seed_solve_failed" or "capture_rejected") {
                LogTurnBackLeftOut(ex.Message);
                return null;
            }
            if (before is not null) {
                JudgeTurnOrFail(new TurnMade(gen, before.Photo, before.At, turnDeg, followedSince), middle, settings, site);
            }
            await TurnMotorAsync(turnDeg, settings, gen, ct).ConfigureAwait(false);
            return new TurnMade(gen, middle.S, middle.At, turnDeg, middle.At);
        }

        /// <summary>The first photo of a measurement judges the turn that brought the mount to it, if one did.</summary>
        private void JudgeTurnBackOrFail((PolarAlignSolveOutcome S, DateTimeOffset At) first, PolarAlignSettingsDto settings, SiteSettingsDto site, int gen) {
            var turn = _turnToJudge;
            _turnToJudge = null;
            if (turn is not null && turn.Gen == gen) {
                JudgeTurnOrFail(turn, first, settings, site);
            }
        }

        [LoggerMessage(EventId = 4604, Level = LogLevel.Information, Message = "§45 polar-align: the turn judged by its photos: told {ToldDeg:F1}°, solved {SolvedDeg}°, its axis {AxisOffPoleDeg}° from the pole: {Verdict}")]
        private partial void LogTurnJudged(double toldDeg, double? solvedDeg, double? axisOffPoleDeg, PolarAlignTurnVerdict verdict);

        [LoggerMessage(EventId = 4605, Level = LogLevel.Information, Message = "§45 polar-align from here: which way this mount turns is not known, and a full step the wrong way would not be safe: {LookDeg:F0}° first, then a look")]
        private partial void LogFirstLook(double lookDeg);

        [LoggerMessage(EventId = 4607, Level = LogLevel.Warning, Message = "§45 polar-align: the photo between the two turns back did not solve; the mount stays where it is: {Why}")]
        private partial void LogTurnBackLeftOut(string why);
    }
}
