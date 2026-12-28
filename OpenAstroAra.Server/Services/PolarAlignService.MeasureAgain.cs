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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// Measure again: the user's tap, while the run adjusts, that starts the align measurement over in the same run, for a
    /// live readout that something besides the knobs has spoiled (PolarAlignService.Shift.cs). Nothing moves before the tap.
    /// Then the mount is stopped and confirmed, as at Done, and brought back to where the run began: Home on a run that goes
    /// Home, and otherwise the measurement's own two turns, turned back. From there it measures as a start does, the same way
    /// round, so the check after Done and where the tube ends up are what they always are. The turns are planned afresh
    /// before the tap is accepted, with the limits of a start; when they do not fit, the tap is refused and the run goes on
    /// adjusting, with Done as before.
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>What a run turns by: the start's settings as the profile had them (<paramref name="Asked"/>), as the plan
        /// left them (<paramref name="Turning"/>: its spread and way), the plan's note, the site, and how many align
        /// measurements the run has begun.</summary>
        private sealed record RunPlan(PolarAlignSettingsDto Asked, PolarAlignSettingsDto Turning, string? Note, SiteSettingsDto Site, int Aligns);

        /// <summary>The room a plan from here keeps at both ends of its turn (degrees), as its first point is still to come: the
        /// two timed turns back may end that far off where the run began, and the run must not find its turn unsafe there after
        /// it was accepted.</summary>
        internal const double ReturnRoomDeg = 1.0;

        /// <inheritdoc />
        public async Task<OperationAcceptedDto> MeasureAgainAsync(string? idempotencyKey, CancellationToken ct) {
            const string Operation = "polar-align.remeasure";
            RunEnd end;
            RunPlan plan;
            lock (_gate) {
                if (MeasuringAgainLocked()) {
                    return Accepted(Operation, idempotencyKey); // a repeated tap
                }
                (end, plan) = AdjustingRunLocked();
            }
            var next = await PlanMeasureAgainAsync(plan, ct).ConfigureAwait(false);
            lock (_gate) {
                if (ReferenceEquals(_liveRun?.End, end) && MeasuringAgainLocked()) {
                    return Accepted(Operation, idempotencyKey); // the run took another tap meanwhile
                }
                if (!ReferenceEquals(AdjustingRunLocked().End, end)) {
                    throw new InvalidOperationException(NotAdjustingMessage);
                }
                end.RequestMeasureAgain(next);
            }
            return Accepted(Operation, idempotencyKey);
        }

        // Caller holds _gate. A run on its first measurement has not adjusted yet: a tap there is refused, not a repeated one.
        private bool MeasuringAgainLocked() =>
            _active && _stage == PolarAlignStages.Align && _state is "seeding" or "homing" && _liveRun?.End.Plan is { Aligns: > 1 };

        /// <summary>The run task, once its adjust loop ended: takes the tap and leaves the adjust phase in one step, so a second
        /// tap finds the run measuring and asks for nothing more. The plan of the measurement the user asked for; null when it
        /// was Done.</summary>
        private async Task<RunPlan?> BeginMeasureAgainAsync(RunPlan plan, RunEnd end, int gen) {
            var state = HomeFlow(plan.Turning) ? "homing" : "seeding";
            RunPlan? next;
            lock (_gate) {
                next = end.TakeMeasureAgain();
                if (next is not null && _generation == gen) {
                    BeginMeasurementLocked(PolarAlignStages.Align, state);
                    end.Plan = next; // with the state, so a second tap finds the run measuring again
                }
            }
            if (next is null) {
                return null;
            }
            LogMeasureAgain(next.Aligns, next.Turning.TurnSpreadDeg, next.Note);
            LogStage(PolarAlignStages.Align, state);
            await PublishStageAsync(gen).ConfigureAwait(false);
            return next;
        }

        private const string NotAdjustingMessage = "polar alignment is not in the adjust phase";

        // Caller holds _gate. The run that adjusts now and has not been told Done; none is a refusal.
        private (RunEnd End, RunPlan Plan) AdjustingRunLocked() =>
            _active && _state is "adjusting" or "paused" && _liveRun?.End is { Plan: { } plan, Done.IsCompleted: false } end
                ? (end, plan)
                : throw new InvalidOperationException(NotAdjustingMessage);

        /// <summary>The next measurement's turns, checked against every limit of a start before anything moves: from here, from
        /// where the run began (the mount stands still in the sky's place of the last point, so that is the run's two turns
        /// back); from Home on a mount that finds Home, as they were; on one that cannot, cut for the tracking of one more
        /// measurement.</summary>
        /// <exception cref="RefusalException">From here, no turn is safe any more (<c>polar-align-not-safe-here</c>).</exception>
        private async Task<RunPlan> PlanMeasureAgainAsync(RunPlan plan, CancellationToken ct) {
            var aligns = plan.Aligns + 1;
            if (IsFromHere(plan.Turning)) {
                var (from, refusal, risks, _) = await PlanFromWhereItBeganAsync(plan.Asked, plan.Site, ct).ConfigureAwait(false);
                return from is null
                    ? throw new RefusalException(RefusalCatalog.PolarAlignNotSafeHere, refusal!,
                        new Dictionary<string, object?> { ["risks"] = RisksParameter(risks) })
                    : plan with {
                        Turning = plan.Turning with { TurnSpreadDeg = from.SpreadDeg, EastDirection = from.East },
                        Note = from.Note, Aligns = aligns,
                    };
            }
            if (HomeFlow(plan.Turning)) {
                return plan with { Aligns = aligns };
            }
            var (spreadDeg, note) = SafeTurnSpread(plan.Asked, measurementsFromOneStart: aligns + 1);
            return plan with { Turning = plan.Turning with { TurnSpreadDeg = spreadDeg }, Note = note, Aligns = aligns };
        }

        /// <summary>The next measurement's plan from here: from where the run began, two turns back from where the mount points now.</summary>
        private Task<(FromHerePlan? Plan, string? Refusal, FromHereRisk Risks, Pointing? From)> PlanFromWhereItBeganAsync(
                PolarAlignSettingsDto settings, SiteSettingsDto site, CancellationToken ct, int? liveFor = null) =>
            // A positive turn is east and lowers the hour angle: turning it back raises it, by what the photos show it was. One
            // measurement more than a start's two, for the turn back itself. A mount that works its pier side out from the hour
            // angle says the other one after a turn past the meridian.
            PlanFromHereNowCoreAsync(settings, site, measurements: 3, ct, Volatile.Read(ref _turnedDeg) / 15.0, ReturnRoomDeg,
                _sweepFrom is [.., var began] ? began.Side : null, liveFor);

        /// <summary>The run after the tap, once the mount is stopped and confirmed: back to where the run began, by Find Home or
        /// by the last measurement's own two turns the other way (<see cref="TurnBackAsync"/>), from a photo of its own: the
        /// bolts may have been turned since the adjust loop's last one. The next measurement's first photo judges the second
        /// turn.</summary>
        private async Task ReturnToRunStartAsync(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, string workDir, SiteSettingsDto site, PolarAlignSettingsDto settings,
                Func<Task> renewLeaseIfDue, RunEnd end, int gen, CancellationToken ct) {
            RebaselineAbortWatch(gen); // the stop may have sent AbortSlew
            if (mainCamera is null) {
                await WaitForAbandonedCaptureAsync(guiderClient, ct).ConfigureAwait(false); // the adjust loop's last photo
            }
            if (HomeFlow(settings)) {
                await GoHomeAsync(renewLeaseIfDue, end, gen, ct).ConfigureAwait(false);
                return;
            }
            await renewLeaseIfDue().ConfigureAwait(false);
            // The tap was judged by what the driver said then, which on a mount that had just connected can be an old position.
            if (IsFromHere(settings) && await PlanFromWhereItBeganAsync(settings, site, ct, liveFor: gen).ConfigureAwait(false) is { Plan: null, Refusal: var why }) {
                throw new RoutineFailedException(NotSafeHere, why!);
            }
            await EnsureTrackingOnAsync(gen, ct).ConfigureAwait(false);
            var capture = CaptureWith(guiderClient, mainCamera, workDir, blindFailover: true, gen);
            var hint = IsFromHere(settings) ? await HintHereAsync(site, ct).ConfigureAwait(false) : PoleHint(site.LatitudeDeg > 0);
            // "seed-a": the app shows the point it goes back to, and reads it from this name.
            var from = await SolveSeedFrameAsync(capture, "seed-a-from", hint, settings with { FramesPerPoint = 1 }, gen, ct).ConfigureAwait(false);
            _turnToJudge = await TurnBackAsync(capture, "seed-a", from,
                -SignedTurnDeg(settings, site), settings, site, needsBoth: true, gen, ct).ConfigureAwait(false);
        }

        /// <summary>The next measurement's plan, on the run and on the status.</summary>
        private void NoteRunPlan(int gen, RunEnd end, RunPlan plan) {
            lock (_gate) {
                if (_generation == gen) {
                    end.Plan = plan;
                    NoteTurnSpreadLocked(plan.Turning.TurnSpreadDeg, plan.Note);
                }
            }
        }

        [LoggerMessage(EventId = 4601, Level = LogLevel.Information, Message = "§45 polar-align: measure again (align measurement {Aligns} of the run) — the mount is stopped, goes back to where the run began and turns {SpreadDeg:F0}° in all; {Note}")]
        private partial void LogMeasureAgain(int aligns, double spreadDeg, string? note);
    }
}
