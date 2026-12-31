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
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The two measurements of a polar-align run (<see cref="PolarAlignStages"/>). Both start from the mount's Home
    /// position (tube at the pole, counterweights down) and make NINA's Three Point Polar Alignment: three points with two
    /// timed RA-motor turns of half of <c>polar_align.turn_spread_deg</c> between them (<see cref="TurnRaAsync"/>, the spread cut
    /// by <see cref="SafeTurnSpread"/>), each point the average of <c>polar_align.frames_per_point</c> good solves (<see cref="SolveSeedFrameAsync"/>), and the axis fitted
    /// as the circle through the three solved pointings (<see cref="FitThreePointOrFail"/>). The turns go the profile's
    /// <c>polar_align.east_direction</c>; no measurement slews the mount or moves its Dec axis.
    /// <b>Align</b>: the measurement, then the live loop that reads the user's knob moves until Done or Stop.
    /// <b>Verify</b>: the measurement again once Done sent the mount Home, with a verdict beside the adjust loop's last
    /// readout; nothing is adjusted. Both measure with the profile's <c>polar_align.camera</c>: the guide camera, which
    /// solves a frame a second, or the main camera.
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The fit is refused when a solved turn is smaller than this many times the turn the motor was told: the
        /// mount barely turned (a slipping clutch, a stalled motor).</summary>
        internal const double MinSolvedTurnRatio = 0.3;

        /// <summary>The fit is refused when a solved turn is larger than this many times the turn the motor was told, and
        /// <see cref="PolarAlignTurnJudge.MinOverrunDeg"/> over it at least (<see cref="PolarAlignTurnJudge.MostTurnDeg"/>). A
        /// timed turn overruns when its stop command stalls on a slow link (4 s at 2°/s adds 8° to a 10° turn), and three
        /// distinct points still fit the axis: only a turn far outside what a late stop explains is refused.</summary>
        internal const double MaxSolvedTurnRatio = 3.0;

        /// <summary>The fit is refused when two of the three solved points are closer than this on the sky: the frames
        /// show the same field.</summary>
        internal const double MinPointSeparationArcsec = 20.0;

        /// <summary>Where the first frame of a measurement is looked for: the celestial pole of the site's hemisphere,
        /// which the tube points at in the Home position. Each later frame is looked for at the solve before it.</summary>
        private static (double RaDeg, double DecDeg) PoleHint(bool north) => (0.0, north ? 90.0 : -90.0);

        /// <summary>The signed size of each of a measurement's two RA turns, half of the run's spread
        /// (<c>polar_align.turn_spread_deg</c> as <see cref="SafeTurnSpread"/> left it): the way the profile's
        /// <c>polar_align.east_direction</c> says (east by default in the north, west in the south).</summary>
        private static double SignedTurnDeg(PolarAlignSettingsDto settings, SiteSettingsDto site) =>
            PolarAlignEastDirection.Sign(settings.EastDirection, site.LatitudeDeg) * settings.TurnSpreadDeg / 2.0;

        /// <summary>The camera a measurement shoots: the main camera (<paramref name="mainCamera"/>, when the profile's
        /// <c>polar_align.camera</c> is <c>main</c>) or the guide camera through the guider.</summary>
        /// <param name="blindFailover">A main-camera frame may fall back to the blind solver: a measurement's points
        /// (the mount can be degrees off the pole), never the live loop's frames, which take one fast look and shoot again. A live frame that does not solve posts no
        /// message, on either camera: a turning knob blurs it, and the loop counts and shows it.</param>
        private LiveCapture CaptureWith(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, string workDir, bool blindFailover, int gen) =>
            mainCamera is not null
                ? (frameId, hint, s, timing, token) => CaptureMainCameraAsync(mainCamera, frameId, hint, s, blindFailover, gen, timing, token)
                : (frameId, hint, s, timing, token) => CaptureAndSolveAsync(guiderClient, workDir, frameId, hint, s, live: !blindFailover, gen, timing, token);

        /// <summary>One main-camera frame: the camera's snapshot, solved with the main optics. A busy
        /// camera or an unsolved frame is one failed iteration (the loop's pause/retry path); unset
        /// optics fail the routine with the solver's own message.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A camera or solver fault on one frame is one failed solve, not a routine abort (§45.11); configuration exceptions are excluded and fail the routine.")]
        private async Task<PolarAlignSolveOutcome> CaptureMainCameraAsync(
                IPolarAlignMainCameraSolver mainCamera, string frameId, (double RaDeg, double DecDeg)? hint,
                PolarAlignSettingsDto settings, bool blindFailover, int gen, FrameTiming timing, CancellationToken ct) {
            var exposure = settings.CoarseExposureSeconds; // always > 0: PolarAlignSettingsClamp on every read
            timing.ExposureSeconds = exposure;
            var start = Stopwatch.GetTimestamp();
            await PublishFrameStartedAsync(gen, frameId, exposure).ConfigureAwait(false);
            var asked = DateTimeOffset.UtcNow;
            try {
                var s = await mainCamera.CaptureAndSolveAsync(exposure, hint, blindFailover, ct).ConfigureAwait(false);
                // The camera's own start time when it has one: its settings go out first, up to seconds on a slow link.
                timing.MidExposure = (s.ExposureStart ?? asked) + TimeSpan.FromSeconds(exposure / 2.0);
                // A result, solved or not, means the frame reached the solver: whatever failed before was
                // the capture layer's and is over — an unsolved pole field is a sky/focus answer, like the
                // guider path's. (A stale "camera busy" here would relabel it capture_rejected.)
                lock (_gate) {
                    if (_generation == gen) {
                        _framesCaptured++;
                        _lastFrameId = frameId;
                        _lastCaptureFault = null;
                    }
                }
                return s;
            } catch (OperationCanceledException) {
                throw;
            } catch (OpenAstroAra.PlateSolving.PlateSolverConfigurationException) {
                throw; // user-fixable setup problem — fail the routine with the solver's message
            } catch (Exception ex) {
                // Busy, disconnected, a store or driver fault, a timeout: all the capture layer's, so an
                // exhausted seed quotes the message (capture_rejected) instead of blaming focus and sky.
                RecordCaptureFault(gen, frameId, ex.Message);
                return new PolarAlignSolveOutcome(false, 0, 0);
            } finally {
                // One figure: the main-camera path does not split capture from solve.
                timing.Capture = Stopwatch.GetElapsedTime(start);
            }
        }

        // ── align ────────────────────────────────────────────────────────────────────────────

        /// <summary>The align measurement and its live adjust loop. Returns when Done (<see cref="RunEnd.Done"/>) or Measure
        /// again (<see cref="RunEnd.MeasureAgain"/>) ends the loop: the frame in flight is abandoned and the run goes on
        /// (PolarAlignService.Chain.cs, PolarAlignService.MeasureAgain.cs).
        /// A Stop cancels <paramref name="ct"/>, as everywhere.</summary>
        /// <param name="mainCamera">The main camera when the profile's <c>polar_align.camera</c> is <c>main</c>; null = the
        /// guide camera.</param>
        private async Task RunAlignStageAsync(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, SiteSettingsDto site,
                PolarAlignSettingsDto settings, string workDir, Func<Task> renewLeaseIfDue, RunEnd end, int gen, CancellationToken ct) {
            var north = site.LatitudeDeg > 0;
            await BeginMeasurementAsync(gen, PolarAlignStages.Align, "seeding").ConfigureAwait(false);
            await ReadGuideFrameAsync(guiderClient, mainCamera, settings, ct).ConfigureAwait(false);
            await EnsureTrackingOnAsync(gen, ct).ConfigureAwait(false);

            // The seed: three points with two RA turns of half the spread between them (60° in all by default; NINA's 20°).
            // The axis is the circle through the three solved pointings; the turns the motor was told only cross-check it.
            var turn = SignedTurnDeg(settings, site);
            var capture = CaptureWith(guiderClient, mainCamera, workDir, blindFailover: true, gen);
            // From here the first point is also the check of the mount's position, before any turn.
            var (a, aTime) = IsFromHere(settings)
                ? await SolveFirstPointFromHereAsync(capture, "seed-a", settings, site, gen, ct).ConfigureAwait(false)
                : await SolveSeedFrameAsync(capture, "seed-a", PoleHint(north), settings, gen, ct).ConfigureAwait(false);
            LogSeedSolve("seed-a", a.RaDegJnow, a.DecDegJnow);
            JudgeTurnBackOrFail((a, aTime), settings, site, gen);
            var turnToB = NextTurnOrFail(settings, site, turn, endDeg: 2.0 * turn, turnsLeft: 2);
            var toB = await TurnFromAsync(capture, "seed-a", (a, aTime), turnToB, settings, site, gen, ct).ConfigureAwait(false);
            var began = Stopwatch.GetTimestamp();
            var (b, bTime) = await SolveSeedFrameAsync(capture, "seed-b", (a.RaDegJnow, a.DecDegJnow), settings, gen, ct).ConfigureAwait(false);
            var pointSeconds = Stopwatch.GetElapsedTime(began).TotalSeconds;
            LogSeedSolve("seed-b", b.RaDegJnow, b.DecDegJnow);
            JudgeTurnOrFail(toB, (b, bTime), settings, site);
            var turnToC = NextTurnOrFail(settings, site, turn, endDeg: 2.0 * turn, turnsLeft: 1);
            var toC = await TurnFromAsync(capture, "seed-b", (b, bTime), turnToC, settings, site, gen, ct).ConfigureAwait(false);
            began = Stopwatch.GetTimestamp();
            var (c, cTime) = await SolveSeedFrameAsync(capture, "seed-c", (b.RaDegJnow, b.DecDegJnow), settings, gen, ct).ConfigureAwait(false);
            // What a fourth point of the check would take, and how far apart its points would be.
            end.PointSeconds = Math.Max(pointSeconds, Stopwatch.GetElapsedTime(began).TotalSeconds);
            end.PointsApartArcsec = Math.Min(ApartArcsec(a, b), ApartArcsec(b, c));
            LogSeedSolve("seed-c", c.RaDegJnow, c.DecDegJnow);
            JudgeTurnOrFail(toC, (c, cTime), settings, site);

            var (axis, mismatch) = FitThreePointOrFail((a, aTime), (b, bTime), (c, cTime), turnToB, turnToC, north, site);
            var sigma = FitUncertaintyFor((a, aTime), (b, bTime), (c, cTime), north, site);
            // The loop runs on its own token, which the tap cancels: the run's token stays for what follows.
            using var adjusting = CancellationTokenSource.CreateLinkedTokenSource(ct);
            var loop = AdjustFromSeedAsync(axis, sigma, mismatch, [(a, aTime), (b, bTime), (c, cTime)],
                CaptureWith(guiderClient, mainCamera, workDir, blindFailover: false, gen), renewLeaseIfDue, site, gen, adjusting.Token);
            if (await Task.WhenAny(loop, end.Done, end.MeasureAgain).ConfigureAwait(false) != loop) {
                await adjusting.CancelAsync().ConfigureAwait(false);
            }
            try {
                await loop.ConfigureAwait(false);
            } catch (OperationCanceledException) when ((end.Done.IsCompleted || end.MeasureAgain.IsCompleted) && !ct.IsCancellationRequested) {
                // The tap ended the loop where it was.
            }
        }

        /// <summary>§45.4 — for a guide-camera measurement, ask the guider for the guide camera's frame size once per run
        /// (the binning comes from it). A guider without the RPC, or a refused call, is not a failure: auto binning falls
        /// back to 1×1, the right answer for every guide camera anyway.</summary>
        private async Task ReadGuideFrameAsync(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, PolarAlignSettingsDto settings, CancellationToken ct) {
            if (mainCamera is not null) {
                return;
            }
            _runFrameSize = await ReadGuideFrameSizeAsync(guiderClient, ct).ConfigureAwait(false);
            var chosenBinning = PolarAlignBinning.Resolve(settings.Binning, _runFrameSize);
            var binningSource = settings.Binning == PolarAlignBinning.Auto ? "auto" : "profile";
            LogBinningChosen(chosenBinning, binningSource, _runFrameSize?.Width ?? 0, _runFrameSize?.Height ?? 0);
        }

        /// <summary>The seed's axis error, then the live adjust loop until <paramref name="ct"/> is cancelled (Done, or a
        /// Stop). <paramref name="points"/> are the seed's three solves, the last one where the camera stands now;
        /// <paramref name="sigma"/> is the fit's uncertainty, the live readout's; <paramref name="mismatchDeg"/> (how far the solved turns were from the told ones) is logged.</summary>
        private async Task AdjustFromSeedAsync(
                (double RaDeg, double DecDeg, double ConeDeg) axis, FitUncertainty sigma, double mismatchDeg, IReadOnlyList<(PolarAlignSolveOutcome S, DateTimeOffset At)> points,
                LiveCapture liveCapture, Func<Task> renewLeaseIfDue, SiteSettingsDto site, int gen, CancellationToken ct) {
            var (c, cTime) = points[^1];
            var (seedAltErr, seedAzErr) = PolarAlignGeometry.AxisError(
                axis.RaDeg, axis.DecDeg, site.LatitudeDeg, site.LongitudeDeg, cTime);
            LogSeedFit(axis.RaDeg, axis.DecDeg, axis.ConeDeg, mismatchDeg, seedAltErr, sigma.AltSigmaArcmin, seedAzErr, sigma.AzSigmaArcmin, sigma.TotalSigmaArcmin, sigma.Solves, sigma.Floor);
            (seedAltErr, seedAzErr, sigma, _) = CheckedByPhotoTurns(gen, points, seedAltErr, seedAzErr, sigma, site);
            SetFitSigma(gen, sigma);

            // ── live adjust: tracking OFF makes the camera direction stationary in alt/az, so
            // every subsequent solve's alt/az delta from the seed pointing is purely the user's
            // knob adjustment (§45.8) — and the loop needs no further turns. Confirmed off, and checked every frame.
            // The mount followed the sky from the seed's last frame until then: the pointing the live frames are compared
            // with is where it stopped, not where it stood at cTime.
            var stoppedAt = await TurnTrackingOffForLiveLoopAsync(gen, ct).ConfigureAwait(false);
            var seedPointing = PolarAlignGeometry.PointingAltAz(
                c.RaDegJnow, c.DecDegJnow, site.LatitudeDeg, site.LongitudeDeg, stoppedAt);
            NoteReadoutReference(gen, seedPointing, PolarAlignGeometry.AxisAltAz(seedAltErr, seedAzErr, site.LatitudeDeg).AzDeg);
            var shift = WatchForShift(c, stoppedAt, seedAltErr, seedAzErr, site);
            ResetLiveSmoothing(gen);
            SetErrors(gen, seedAltErr, seedAzErr, "adjusting", frameId: null); // keeps the seed-c attempt's id
            await PublishProgressAsync(gen, 0, seedAltErr, seedAzErr, solved: true).ConfigureAwait(false);
            ResetAlignerBaseline();
            await SolveLoopAsync(
                liveCapture,
                toError: (s, at) => LiveReadout(seedAltErr, seedAzErr, seedPointing, s.RaDegJnow, s.DecDegJnow, at, site),
                shifted: (frameId, s, at, readout) => ReadoutShifted(gen, shift, seedAltErr, seedAzErr, frameId, s, at, readout, site),
                initialHint: (c.RaDegJnow, c.DecDegJnow), renewLeaseIfDue, gen, ct).ConfigureAwait(false);
        }

        /// <summary>
        /// §45.8 reverse-projection, one live frame: with tracking stopped the camera is fixed to the mount, so where it
        /// points now against the seed gives the two knob turns (<see cref="PolarAlignGeometry.KnobTurns"/>: exact for
        /// turns of up to a degree on each knob with the camera up to 75° high, a start from here included, unless it is nearly
        /// square to the mount axis's azimuth; higher up a big turn can be read as another one). The turned axis is then
        /// compared with the pole as the measurement does it (<see cref="PolarAlignGeometry.AxisErrorAt"/>).
        /// </summary>
        internal static (double AltErrArcmin, double AzErrArcmin) LiveReadout(double seedAltErr, double seedAzErr,
                (double AltDeg, double AzDeg) seedPointing, double raDegJnow, double decDegJnow, DateTimeOffset at, SiteSettingsDto site) {
            ArgumentNullException.ThrowIfNull(site);
            var axis = PolarAlignGeometry.AxisAltAz(seedAltErr, seedAzErr, site.LatitudeDeg);
            var p = PolarAlignGeometry.PointingAltAz(raDegJnow, decDegJnow, site.LatitudeDeg, site.LongitudeDeg, at);
            // Both pointings where the tube really points (refraction raises each solve), the fit's own frame.
            var (altTurnDeg, azTurnDeg) = PolarAlignGeometry.KnobTurns(axis.AltDeg, axis.AzDeg,
                (PolarAlignGeometry.ApparentAltitudeDeg(seedPointing.AltDeg), seedPointing.AzDeg),
                (PolarAlignGeometry.ApparentAltitudeDeg(p.AltDeg), p.AzDeg));
            return PolarAlignGeometry.AxisErrorAt(axis.AltDeg + altTurnDeg, axis.AzDeg + azTurnDeg, site.LatitudeDeg);
        }

        // ── verify ───────────────────────────────────────────────────────────────────────────

        /// <summary>The verify measurement: the axis afresh, from four points or three, with a verdict beside the adjust loop's
        /// last readout (<paramref name="adjustReadout"/>).</summary>
        /// <param name="mainCamera">The main camera when the profile's <c>polar_align.camera</c> is <c>main</c>; null = the
        /// guide camera.</param>
        /// <param name="turnDeg">Each of its two RA turns, signed: the align measurement's own from Home, or the opposite
        /// way on a mount that cannot find Home, which brings the tube back to where the run started.</param>
        /// <param name="firstOfRun">The run's first measurement (a repeat test's first): from here its first point checks the
        /// mount's position before any turn.</param>
        /// <param name="points">3, or 4 over the same two turns, made in three (PolarAlignService.FourthPoint.cs); 4 falls back
        /// to 3 when the first point is slow (<see cref="CheckPointsAfterTheFirst"/>).</param>
        /// <returns>The verdict, also on the status from here on (<see cref="NoteVerdict"/>).</returns>
        private async Task<PolarAlignCheckResultDto> RunVerifyStageAsync(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, string workDir, SiteSettingsDto site,
                PolarAlignSettingsDto settings, double turnDeg, (double AltArcmin, double AzArcmin)? adjustReadout, int gen, CancellationToken ct,
                bool firstOfRun = false, int points = 3) {
            var north = site.LatitudeDeg > 0;
            await EnsureTrackingOnAsync(gen, ct).ConfigureAwait(false);

            var capture = CaptureWith(guiderClient, mainCamera, workDir, blindFailover: true, gen);
            // From here the first frame is looked for where the mount points (the pole is far away); the run's first one
            // also checks the mount's position before any turn.
            var began = Stopwatch.GetTimestamp();
            var (s1, t1) = !IsFromHere(settings)
                ? await SolveSeedFrameAsync(capture, "check-1", PoleHint(north), settings, gen, ct).ConfigureAwait(false)
                : firstOfRun
                    ? await SolveFirstPointFromHereAsync(capture, "check-1", settings, site, gen, ct).ConfigureAwait(false)
                    : await SolveSeedFrameAsync(capture, "check-1", await HintHereAsync(site, ct).ConfigureAwait(false), settings, gen, ct).ConfigureAwait(false);
            LogSeedSolve("check-1", s1.RaDegJnow, s1.DecDegJnow);
            points = CheckPointsAfterTheFirst(gen, points, Stopwatch.GetElapsedTime(began).TotalSeconds);
            await NoteCheckSolveAsync(gen, 1).ConfigureAwait(false);

            var solved = new List<(PolarAlignSolveOutcome S, DateTimeOffset At)> { (s1, t1) };
            // From here the way back goes from where the way out really ended to where it began. A motor that turns less than
            // it is told ends short of that, as it did on the way out.
            var plannedDeg = 2.0 * SignedTurnDeg(settings, site);
            var endDeg = turnDeg * plannedDeg > 0.0 ? plannedDeg : 0.0;
            var planned = (IsFromHere(settings) ? endDeg - _turnedDeg : 2.0 * turnDeg) / (points - 1);
            var told = new List<double>();
            while (solved.Count < points) {
                var before = solved[^1].S;
                if (NextTurn(settings, site, planned, endDeg, points - solved.Count, out var risk, points) is not double step) {
                    if (solved.Count < 3) {
                        throw NoTurnLeft(settings, risk);
                    }
                    points = 3; // no room for the fourth point: the three measure
                    NoteCheckPoints(gen, points);
                    break;
                }
                told.Add(step);
                var turned = await TurnFromAsync(capture, "check-" + solved.Count.ToString(CultureInfo.InvariantCulture), solved[^1], step,
                    settings, site, gen, ct).ConfigureAwait(false);
                var frameId = "check-" + (solved.Count + 1).ToString(CultureInfo.InvariantCulture);
                var point = await SolveSeedFrameAsync(capture, frameId, (before.RaDegJnow, before.DecDegJnow), settings, gen, ct).ConfigureAwait(false);
                LogSeedSolve(frameId, point.Point.RaDegJnow, point.Point.DecDegJnow);
                JudgeTurnOrFail(turned, point, settings, site);
                solved.Add(point);
                await NoteCheckSolveAsync(gen, solved.Count).ConfigureAwait(false);
            }

            _lastCheckPoint = solved[^1];

            PolarAlignCheckResultDto verdict;
            if (points == 3) {
                var (axis, mismatch) = FitThreePointOrFail(solved[0], solved[1], solved[2], told[0], told[1], north, site);
                verdict = CheckResultFor(gen, solved, axis, FitUncertaintyFor(solved, north, site), mismatch, site, adjustReadout);
            } else {
                var fit = FitCheckOfFour(solved, told, north, site);
                LogTurnMisfit(fit.MisfitArcsec, !fit.NotClean);
                verdict = CheckResultFor(gen, solved, fit.Axis, fit.Sigma, fit.MismatchDeg, site, adjustReadout, FitUncertaintyFor(solved, north, site)) with {
                    MisfitArcsec = Math.Round(fit.MisfitArcsec, 1), TurnNotClean = fit.NotClean,
                };
            }
            NoteVerdict(gen, verdict);
            return verdict;
        }

        /// <summary>The verify measurement's verdict from its <paramref name="points"/> and the axis fitted to them, beside the
        /// adjust loop's last readout. A camera that moved gets the number of its photos' own turn and no rating
        /// (PolarAlignService.CameraBends.cs).</summary>
        private PolarAlignCheckResultDto CheckResultFor(
                int gen, IReadOnlyList<(PolarAlignSolveOutcome S, DateTimeOffset At)> points,
                (double RaDeg, double DecDeg, double ConeDeg) axis, FitUncertainty sigma, double mismatch, SiteSettingsDto site,
                (double AltArcmin, double AzArcmin)? adjustReadout, FitUncertainty? solvesOnly = null) {
            // The last point's mean time: the fit and the axis error are referred to it.
            var at = points[^1].At;
            var (altErr, azErr) = PolarAlignGeometry.AxisError(axis.RaDeg, axis.DecDeg, site.LatitudeDeg, site.LongitudeDeg, at);
            (altErr, azErr, sigma, var cameraMoves) = CheckedByPhotoTurns(gen, points, altErr, azErr, sigma, site, solvesOnly);
            // Rounded first: the verdict and the total the client colours by must sit in the same band
            // (1.004′ is "excellent" at 1.00′, not "very_good" beside a 1.0′ readout).
            var total = Math.Round(Math.Sqrt(altErr * altErr + azErr * azErr), 2);
            // Compared with the adjust readout, both components, so a readout of the same size on the other side of
            // the pole still shows as a disagreement.
            double? fine = null;
            double? fineDelta = null;
            if (adjustReadout is var (fAlt, fAz)) {
                fine = Math.Sqrt(fAlt * fAlt + fAz * fAz);
                // The distance between the two measured axes, not the difference of their sizes: a
                // readout the same size on the other side of the pole is a 2′ disagreement, not 0.
                fineDelta = Math.Sqrt((altErr - fAlt) * (altErr - fAlt) + (azErr - fAz) * (azErr - fAz));
            }
            bool noisy;
            lock (_gate) {
                noisy = _measurementNoisy;
            }
            var result = new PolarAlignCheckResultDto(
                AltitudeErrorArcmin: Math.Round(altErr, 2),
                AzimuthErrorArcmin: Math.Round(azErr, 2),
                TotalErrorArcmin: total,
                ConeHalfAngleDeg: Math.Round(axis.ConeDeg, 3),
                TurnMismatchDeg: Math.Round(mismatch, 3),
                FineErrorArcmin: fine is double f ? Math.Round(f, 2) : null,
                FineDeltaArcmin: fineDelta is double g ? Math.Round(g, 2) : null,
                // #2072 — rated on the error plus twice its 1σ (Joey, 2026-11-21): 0.2′ ± 1.3′ is not "excellent".
                Verdict: cameraMoves ? NotRated : VerdictFor(RatedErrorArcmin(total, sigma.TotalSigmaArcmin)),
                MeasuredAt: at,
                Noisy: noisy,
                AltitudeSigmaArcmin: Math.Round(sigma.AltSigmaArcmin, 2),
                AzimuthSigmaArcmin: Math.Round(sigma.AzSigmaArcmin, 2),
                TotalSigmaArcmin: Math.Round(sigma.TotalSigmaArcmin, 2),
                CameraMoves: cameraMoves);
            LogCheckResult(axis.RaDeg, axis.DecDeg, altErr, azErr, total, sigma.TotalSigmaArcmin, axis.ConeDeg, mismatch, fine, sigma.Solves, sigma.Floor);
            return result;
        }

        /// <summary>The verdict is known: it is on the status at once, with its errors and their σ, while the run still
        /// brings the mount Home.</summary>
        private void NoteVerdict(int gen, PolarAlignCheckResultDto result) {
            lock (_gate) {
                if (_generation != gen) {
                    return;
                }
                _checkResult = result;
                _altErrorArcmin = result.AltitudeErrorArcmin;
                _azErrorArcmin = result.AzimuthErrorArcmin;
                _fitSigma = CheckSigma(result); // the verdict's own σ, on the status and the session row
            }
        }

        /// <summary>Sidereal rate, degrees of RA per second of time.</summary>
        internal const double SiderealDegPerSecond = 360.98564736629 / 86400.0;

        /// <summary>The mount's axis from the three solved points of a measurement, taken at different times. Each
        /// solve is moved to the last one's time by the Earth's turn since it was taken: the RA axis is fixed to
        /// the ground, so the three pointings lie on one circle about it in the ground frame (NINA's TPPA works in
        /// alt/az for the same reason). The solves are the truth about what the mount did; the turns the motor was told
        /// only cross-check them. The fit is refused (<c>axis_fit_failed</c>) when two of the three points are closer than
        /// <see cref="MinPointSeparationArcsec"/> on the sky (the frames show the same field), or when a solved turn is
        /// under <see cref="MinSolvedTurnRatio"/> times the told one or over <see cref="PolarAlignTurnJudge.MostTurnDeg"/>.</summary>
        /// <param name="toldTurn1Deg">The turn the RA motor was told between the first two points (degrees). Only its
        /// size is compared: which way a positive motor rate turns is the driver's own convention, and from Home either
        /// way is safe, so a mount that turns the other way still fits.</param>
        /// <param name="toldTurn2Deg">The same between the last two points.</param>
        /// <param name="refractAt">The site: the fit is made in the directions the tube really pointed
        /// (<see cref="PolarAlignGeometry.FitAxisThreePointRefracted"/>), refraction counted once, and the axis is the
        /// mechanical one <see cref="PolarAlignGeometry.AxisError"/> compares with the true pole. Every run passes it, from
        /// Home and from here. Null: the solves as they are, a sky without air (the fit's own geometry tests).</param>
        /// <returns>The axis, and the larger of the two differences between a solved turn and its told one.</returns>
        internal static ((double RaDeg, double DecDeg, double ConeDeg) Axis, double MismatchDeg) FitThreePointOrFail(
                (PolarAlignSolveOutcome S, DateTimeOffset At) p1, (PolarAlignSolveOutcome S, DateTimeOffset At) p2,
                (PolarAlignSolveOutcome S, DateTimeOffset At) p3, double toldTurn1Deg, double toldTurn2Deg, bool north,
                SiteSettingsDto? refractAt = null) {
            var (axis, mismatch, _) = FitPointsOrFail([p1, p2, p3], [toldTurn1Deg, toldTurn2Deg], north, refractAt);
            return (axis, mismatch);
        }

        // As solved, not moved in time: tracking holds a field that the mount did not turn away from.
        private static double ApartArcsec(PolarAlignSolveOutcome a, PolarAlignSolveOutcome b) =>
            PolarAlignGeometry.SeparationDeg(a.RaDegJnow, a.DecDegJnow, b.RaDegJnow, b.DecDegJnow) * 3600.0;

        /// <summary><see cref="FitThreePointOrFail"/> for three points or more, with the same refusals:
        /// <paramref name="toldTurnsDeg"/> are the turns between them, and <c>OffCircleArcsec</c> is each point's distance from
        /// the fitted circle (zeros for three points, which always lie on one).</summary>
        internal static ((double RaDeg, double DecDeg, double ConeDeg) Axis, double MismatchDeg, double[] OffCircleArcsec) FitPointsOrFail(
                IReadOnlyList<(PolarAlignSolveOutcome S, DateTimeOffset At)> points, IReadOnlyList<double> toldTurnsDeg, bool north,
                SiteSettingsDto? refractAt = null) {
            ArgumentNullException.ThrowIfNull(points);
            ArgumentNullException.ThrowIfNull(toldTurnsDeg);
            var closest = double.PositiveInfinity;
            for (var i = 0; i < points.Count; i++) {
                for (var j = i + 1; j < points.Count; j++) {
                    closest = Math.Min(closest, ApartArcsec(points[i].S, points[j].S));
                }
            }
            if (!(closest >= MinPointSeparationArcsec)) {
                throw new RoutineFailedException("axis_fit_failed", string.Create(CultureInfo.InvariantCulture,
                    $"the {(points.Count == 3 ? "three" : "four")} frames show the same field (two of them are {closest:F0}″ apart): the mount did not turn, or the camera looks straight down the RA axis — check the mount turns in RA (clutch tight, nothing blocking it), then start again"));
            }
            var last = points[^1].At;
            // The pointings the turns are checked on, in the same frame as the axis they are checked about.
            var at = points.Select(p => (RaDeg: p.S.RaDegJnow + (last - p.At).TotalSeconds * SiderealDegPerSecond, DecDeg: p.S.DecDegJnow)).ToArray();
            (double RaDeg, double DecDeg, double ConeDeg) axis;
            double[] offCircle;
            try {
                if (refractAt is not null) {
                    (axis, at, offCircle) = PolarAlignGeometry.FitAxisRefracted(at, north, refractAt.LatitudeDeg, refractAt.LongitudeDeg, last);
                } else {
                    (axis, offCircle) = PolarAlignGeometry.FitAxis(at, north);
                }
            } catch (ArgumentOutOfRangeException ex) {
                throw new RoutineFailedException("axis_fit_failed", ex.Message);
            }
            // The turn the solves show the motor made between two points: the turn about the fitted axis in the ground
            // frame (RA rising, whichever end of the axis the hemisphere names), plus the Earth's turn that tracking
            // followed meanwhile.
            var raSense = north ? 1.0 : -1.0;
            double MotorTurnDeg(double groundTurnDeg, DateTimeOffset from, DateTimeOffset to) =>
                (raSense * groundTurnDeg) + ((to - from).TotalSeconds * SiderealDegPerSecond);
            var solved = toldTurnsDeg.Select((_, i) => MotorTurnDeg(PolarAlignGeometry.TurnAboutAxisDeg(
                axis.RaDeg, axis.DecDeg, at[i].RaDeg, at[i].DecDeg, at[i + 1].RaDeg, at[i + 1].DecDeg), points[i].At, points[i + 1].At)).ToArray();
            static bool AsTold(double solvedDeg, double toldDeg) =>
                Math.Abs(solvedDeg) >= MinSolvedTurnRatio * Math.Abs(toldDeg) && Math.Abs(solvedDeg) <= PolarAlignTurnJudge.MostTurnDeg(Math.Abs(toldDeg));
            var mismatch = solved.Zip(toldTurnsDeg, (s, told) => Math.Abs(Math.Abs(s) - Math.Abs(told))).Max();
            if (!solved.Zip(toldTurnsDeg, AsTold).All(ok => ok)) {
                static string Turns(IEnumerable<double> turns) =>
                    string.Join(" and ", turns.Select(t => string.Create(CultureInfo.InvariantCulture, $"{Math.Abs(t):F1}°")));
                throw new RoutineFailedException("axis_fit_failed", string.Create(CultureInfo.InvariantCulture,
                    $"the mount did not turn as told: the frames show turns of {Turns(solved)} where the motor was told {Turns(toldTurnsDeg)} (a slipping clutch, a stalled motor, a stop that landed far too late) — check the mount and start again"));
            }
            return (axis, mismatch, offCircle);
        }

        /// <summary>The run's end: state <c>checked</c>, its event, the §45.13 row (outcome <c>checked</c>) and the lease
        /// released. The verdict is on the status already (<see cref="NoteVerdict"/>); the caller has brought the mount
        /// Home and confirmed it stopped.</summary>
        private async Task FinishCheckedAsync(int gen, PolarAlignCheckResultDto result) {
            lock (_gate) {
                if (_generation != gen) {
                    return;
                }
                _state = "checked";
                _active = false;
                RecordLastResultLocked();
            }
            await PublishAsync(WsEventCatalog.PolarAlignChecked, CheckResultJson(result)).ConfigureAwait(false);
            await WriteSessionRowBestEffortAsync("checked", CancellationToken.None).ConfigureAwait(false);
            await ReleaseLeaseBestEffortAsync().ConfigureAwait(false);
        }

        /// <summary>A verdict as the <c>polar_align.checked</c> event carries it, and each <c>polar_align.stage</c> event
        /// once it is known (<c>check_result</c>): the status's <c>check_result</c> keys.</summary>
        private static JsonObject CheckResultJson(PolarAlignCheckResultDto result) => new() {
            ["altitude_error_arcmin"] = result.AltitudeErrorArcmin,
            ["azimuth_error_arcmin"] = result.AzimuthErrorArcmin,
            ["total_error_arcmin"] = result.TotalErrorArcmin,
            ["cone_half_angle_deg"] = result.ConeHalfAngleDeg,
            ["turn_mismatch_deg"] = result.TurnMismatchDeg,
            ["fine_error_arcmin"] = result.FineErrorArcmin,
            ["fine_delta_arcmin"] = result.FineDeltaArcmin,
            ["verdict"] = result.Verdict,
            ["noisy"] = result.Noisy,
            ["altitude_sigma_arcmin"] = result.AltitudeSigmaArcmin,
            ["azimuth_sigma_arcmin"] = result.AzimuthSigmaArcmin,
            ["total_sigma_arcmin"] = result.TotalSigmaArcmin,
            ["misfit_arcsec"] = result.MisfitArcsec,
            ["turn_not_clean"] = result.TurnNotClean,
            ["camera_moves"] = result.CameraMoves,
            ["measured_at"] = result.MeasuredAt.ToString("O", CultureInfo.InvariantCulture),
        };

        /// <summary>The verdict bands the client's rating uses (polar_error_rating.dart), applied to the error plus twice
        /// its 1σ (<see cref="RatedErrorArcmin"/>, #2072).</summary>
        internal static string VerdictFor(double totalArcmin) =>
            totalArcmin <= 1.0 ? "excellent"
            : totalArcmin <= 3.0 ? "very_good"
            : totalArcmin <= 10.0 ? "good"
            : totalArcmin <= 30.0 ? "rough"
            : "far_off";

        private Task NoteCheckSolveAsync(int gen, int done) {
            lock (_gate) {
                if (_generation != gen) {
                    return Task.CompletedTask;
                }
                _checkSolvesDone = done;
            }
            return PublishStageAsync(gen);
        }

        /// <summary>A measurement's deliberate switch-on before its turns — the last run's exit or the live loop left
        /// tracking off on purpose (NINA turns tracking on before its measurement too). Distinct from the turn's "tracking
        /// dropped" (<see cref="KeepTrackingOnForTurnAsync"/>), which is a mid-run fault.</summary>
        private async Task EnsureTrackingOnAsync(int gen, CancellationToken ct) {
            if (await IsTrackingAsync(ct).ConfigureAwait(false)) {
                return;
            }
            await TurnTrackingOnOrFailAsync(gen, ct).ConfigureAwait(false);
            LogTrackingEnabled();
        }

        // ── state + events ───────────────────────────────────────────────────────────────────

        /// <summary>A measurement starts afresh (<see cref="BeginMeasurementLocked"/>), announced by its
        /// <c>polar_align.stage</c> event.</summary>
        private Task BeginMeasurementAsync(int gen, string stage, string state) {
            lock (_gate) {
                if (_generation != gen) {
                    return Task.CompletedTask;
                }
                BeginMeasurementLocked(stage, state);
            }
            LogStage(stage, state);
            return PublishStageAsync(gen);
        }

        /// <summary>Caller holds <c>_gate</c>. The run's next measurement, in <paramref name="state"/>: no earlier readout
        /// stands for it on the status, in a session row written by a Stop before its first solve, or in the client's
        /// fold.</summary>
        private void BeginMeasurementLocked(string stage, string state) {
            _stage = stage;
            _state = state;
            _checkSolvesDone = 0;
            _altErrorArcmin = null;
            _azErrorArcmin = null;
            _lastFrame = null;
            _measurementNoisy = false;
            _measurementCameraMoves = false;
            _cameraBusyWaited = TimeSpan.Zero;
            _mountShifted = false;
            _readoutCaution = null;
            ClearLiveNoiseLocked();
        }

        /// <summary>The next state of the chain after Done (<c>homing</c>, <c>checking</c>), announced by its
        /// <c>polar_align.stage</c> event; the stage's readings stay.</summary>
        private Task SetChainStateAsync(int gen, string state) {
            string? stage;
            lock (_gate) {
                if (_generation != gen) {
                    return Task.CompletedTask;
                }
                _state = state;
                stage = _stage;
            }
            LogStage(stage, state);
            return PublishStageAsync(gen);
        }

        /// <summary><c>polar_align.stage</c>: the run's stage and state, the verify measurement's solve count, and its
        /// verdict (<c>check_result</c>) once it is known.</summary>
        private Task PublishStageAsync(int gen) {
            JsonObject payload;
            lock (_gate) {
                if (_generation != gen) {
                    return Task.CompletedTask;
                }
                payload = new JsonObject {
                    ["stage"] = _stage,
                    ["state"] = _state,
                    ["check_solves_done"] = _checkSolvesDone,
                    ["check_solves_total"] = _checkSolvesTotal,
                    ["waiting_for_mount"] = _waitingForMount,
                };
                if (_checkResult is { } verdict) {
                    payload["check_result"] = CheckResultJson(verdict);
                }
                payload["turn_spread_deg"] = _turnSpreadDeg;
                payload["turn_spread_note"] = _turnSpreadNote;
                if (PrecisionDtoLocked() is { } precision) {
                    payload["precision"] = PrecisionJson(precision);
                }
            }
            return PublishAsync(WsEventCatalog.PolarAlignStage, payload);
        }

        [LoggerMessage(EventId = 4534, Level = LogLevel.Information, Message = "§45 polar-align stage {Stage} ({State})")]
        private partial void LogStage(string? stage, string state);

        [LoggerMessage(EventId = 4539, Level = LogLevel.Information, Message = "§45 polar-align verify measurement: axis RA {AxisRaDeg:F4}° Dec {AxisDecDeg:F4}°; error alt {AltArcmin:F2}′ az {AzArcmin:F2}′ total {TotalArcmin:F2}′ ± {TotalSigmaArcmin:F2}′ (1σ); cone {ConeDeg:F2}°; turn mismatch {MismatchDeg:F3}°; the adjust readout was {FineArcmin}′; solves {Solves}; σ floor {Floor}")]
        private partial void LogCheckResult(double axisRaDeg, double axisDecDeg, double altArcmin, double azArcmin, double totalArcmin, double totalSigmaArcmin, double coneDeg, double mismatchDeg, double? fineArcmin, string solves, string floor);
    }
}
