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
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The repeat test ("Measure precision"): the verify measurement made <see cref="PolarAlignPrecisionDto.Count"/> times
    /// with nothing adjusted between them, so the spread of its results is the measurement's real precision, shown beside the
    /// 1σ each measurement states. On the rig (2026-12-16) the adjust readout ended at 0.31′ ± 0.79′ and verify said
    /// 1.81′ ± 0.82′: only repeating the measurement tells whether such a gap is the knobs or the noise. Each measurement
    /// starts from Home on a mount that finds Home (Home before each, and at the end); on one that cannot, each turns back the
    /// way the last one came, and the run ends where it started. The test is stored (<c>polar_alignments</c>, outcome
    /// <c>precision</c>) so a later session can compare.
    /// </summary>
    public sealed partial class PolarAlignService {

        internal const int MinPrecisionCount = 2;
        internal const int MaxPrecisionCount = 5;
        internal const int DefaultPrecisionCount = 3;

        /// <summary>The <c>polar_alignments</c> outcome of a finished repeat test.</summary>
        internal const string PrecisionOutcome = "precision";

        /// <summary>A repeat test in a run: how many measurements, those made, the stored test before it, its end.</summary>
        private sealed class PrecisionRun(int count, PolarAlignPrecisionSummaryDto? previous) {
            public int Count { get; } = count;
            public List<PolarAlignCheckResultDto> Results { get; } = new();
            public PolarAlignPrecisionSummaryDto? Previous { get; } = previous;
            public DateTimeOffset? FinishedUtc { get; set; }
        }

        // The repeat test of the current run; null for an align run. Guarded by _gate.
        private PrecisionRun? _precision;
        // The newest stored repeat test, read once from the log (or set when one finishes). Guarded by _gate.
        private PolarAlignPrecisionSummaryDto? _lastPrecision;
        private int _lastPrecisionLoad;

        /// <summary>Begin a repeat test from Home: the same start checks and refusals as <see cref="StartAsync"/>.</summary>
        public Task<OperationAcceptedDto> StartPrecisionAsync(int? count, string? idempotencyKey, CancellationToken ct) =>
            StartPrecisionFromAsync(count, mode: null, idempotencyKey, ct);

        /// <summary>The repeat test from where <paramref name="mode"/> says (null = the profile's last choice): from here
        /// every measurement turns from where the mount points, and none goes Home.</summary>
        public Task<OperationAcceptedDto> StartPrecisionFromAsync(int? count, string? mode, string? idempotencyKey, CancellationToken ct) {
            var k = count ?? DefaultPrecisionCount;
            if (k is < MinPrecisionCount or > MaxPrecisionCount) {
                throw new ArgumentOutOfRangeException(nameof(count), k,
                    string.Create(CultureInfo.InvariantCulture, $"count must be {MinPrecisionCount}–{MaxPrecisionCount}"));
            }
            ThrowIfUnknownMode(mode);
            return StartRunAsync(k, mode, idempotencyKey, ct);
        }

        /// <summary>The repeat test's result from its measurements: the means, the spread (sample standard deviation per
        /// axis, and their length) once two are in, and the rms of the stated total 1σ. Values at 0.01′.</summary>
        internal static PolarAlignPrecisionDto PrecisionFrom(int count, IReadOnlyList<PolarAlignCheckResultDto> results,
                DateTimeOffset? finishedUtc, PolarAlignPrecisionSummaryDto? previous) {
            ArgumentNullException.ThrowIfNull(results);
            var measurements = results.Select(r => new PolarAlignPrecisionMeasurementDto(
                r.AltitudeErrorArcmin, r.AzimuthErrorArcmin, r.TotalErrorArcmin, r.TotalSigmaArcmin)).ToList();
            double? meanAlt = null, meanAz = null, meanTotal = null, sdAlt = null, sdAz = null, sdTotal = null, stated = null;
            var n = results.Count;
            if (n > 0) {
                var mAlt = results.Average(r => r.AltitudeErrorArcmin);
                var mAz = results.Average(r => r.AzimuthErrorArcmin);
                meanAlt = R(mAlt);
                meanAz = R(mAz);
                meanTotal = R(Math.Sqrt((mAlt * mAlt) + (mAz * mAz)));
                if (n >= 2) {
                    var a = Math.Sqrt(results.Sum(r => Sq(r.AltitudeErrorArcmin - mAlt)) / (n - 1));
                    var z = Math.Sqrt(results.Sum(r => Sq(r.AzimuthErrorArcmin - mAz)) / (n - 1));
                    sdAlt = R(a);
                    sdAz = R(z);
                    sdTotal = R(Math.Sqrt((a * a) + (z * z)));
                }
                var sigmas = results.Where(r => r.TotalSigmaArcmin is double).Select(r => r.TotalSigmaArcmin!.Value).ToList();
                if (sigmas.Count > 0) {
                    stated = R(Math.Sqrt(sigmas.Average(s => s * s)));
                }
            }
            return new PolarAlignPrecisionDto(count, n, measurements, meanAlt, meanAz, meanTotal, sdAlt, sdAz, sdTotal, stated,
                finishedUtc, previous, CameraMoves: results.Any(r => r.CameraMoves));
            static double R(double v) => Math.Round(v, 2);
            static double Sq(double v) => v * v;
        }

        /// <summary>Caller holds <c>_gate</c>. The current run's repeat test as the status shows it; null for an align run.</summary>
        private PolarAlignPrecisionDto? PrecisionDtoLocked() =>
            _precision is { } p ? PrecisionFrom(p.Count, p.Results, p.FinishedUtc, p.Previous) : null;

        /// <summary>The measurements of a repeat test, from Home. Returns the test's result; each measurement's verdict is on
        /// the status as it comes (<c>check_result</c>).</summary>
        private async Task<PolarAlignPrecisionDto> RunPrecisionStagesAsync(
                IGuideCaptureLink guiderClient, IPolarAlignMainCameraSolver? mainCamera, string workDir, SiteSettingsDto site,
                PolarAlignSettingsDto settings, Func<Task> renewLeaseIfDue, RunEnd end, int gen, CancellationToken ct) {
            // From here a run never goes Home: it turns back the way it came, as on a mount that cannot find Home.
            var findsHome = HomeFlow(settings);
            int count;
            lock (_gate) {
                count = _precision?.Count ?? DefaultPrecisionCount;
            }
            var turn = SignedTurnDeg(settings, site);
            var way = 1.0;
            for (var k = 1; k <= count; k++) {
                if (k > 1) {
                    await BeginMeasurementAsync(gen, PolarAlignStages.Verify, findsHome ? "homing" : "checking").ConfigureAwait(false);
                    if (findsHome) {
                        await GoHomeAsync(renewLeaseIfDue, end, gen, ct).ConfigureAwait(false);
                        await SetChainStateAsync(gen, "checking").ConfigureAwait(false);
                    }
                }
                await renewLeaseIfDue().ConfigureAwait(false);
                LogPrecisionMeasurement(k, count);
                var verdict = await RunVerifyStageAsync(guiderClient, mainCamera, workDir, site, settings, way * turn,
                    adjustReadout: null, gen, ct, firstOfRun: k == 1).ConfigureAwait(false);
                lock (_gate) {
                    if (_generation == gen) {
                        _precision?.Results.Add(verdict);
                    }
                }
                await PublishStageAsync(gen).ConfigureAwait(false);
                if (!findsHome) {
                    way = -way; // the next measurement turns back the way this one came
                }
            }
            if (findsHome) {
                await SetChainStateAsync(gen, "homing").ConfigureAwait(false);
                await GoHomeAsync(renewLeaseIfDue, end, gen, ct).ConfigureAwait(false);
            } else if (way < 0 && _lastCheckPoint is { } from) {
                // An odd count left the mount one measurement's spread away from where the run started: turn it back.
                await TurnBackAsync(CaptureWith(guiderClient, mainCamera, workDir, blindFailover: true, gen), "check-1", from, -turn,
                    settings, site, needsBoth: false, gen, ct).ConfigureAwait(false);
            }
            PolarAlignPrecisionDto result;
            lock (_gate) {
                if (_precision is { } p) {
                    p.FinishedUtc = DateTimeOffset.UtcNow;
                }
                result = PrecisionDtoLocked() ?? PrecisionFrom(count, [], DateTimeOffset.UtcNow, null);
            }
            LogPrecisionResult(result.Done, result.MeanTotalArcmin ?? double.NaN, result.SpreadTotalArcmin ?? double.NaN,
                result.StatedSigmaArcmin ?? double.NaN, result.SpreadAltitudeArcmin ?? double.NaN, result.SpreadAzimuthArcmin ?? double.NaN);
            return result;
        }

        /// <summary>The repeat test's end: state <c>checked</c>, the event with its result, the stored row (outcome
        /// <c>precision</c>) and the lease released. The caller has brought the mount Home and confirmed it stopped.</summary>
        private async Task FinishPrecisionAsync(int gen, PolarAlignPrecisionDto result) {
            PolarAlignCheckResultDto? last;
            DateTimeOffset startedAt;
            lock (_gate) {
                if (_generation != gen) {
                    return;
                }
                _state = "checked";
                _active = false;
                last = _checkResult;
                startedAt = _startedAt;
                if (result.MeanTotalArcmin is double mean && result.FinishedUtc is DateTimeOffset finished) {
                    _lastResult = new PolarAlignLastResultDto(mean, finished, result.CameraMoves);
                    _lastPrecision = new PolarAlignPrecisionSummaryDto(finished, result.Done, mean, result.SpreadTotalArcmin, result.StatedSigmaArcmin);
                }
            }
            var payload = last is null ? new JsonObject() : CheckResultJson(last);
            payload["precision"] = PrecisionJson(result);
            await PublishAsync(WsEventCatalog.PolarAlignChecked, payload).ConfigureAwait(false);
            if (result.MeanTotalArcmin is double total) {
                await WriteSessionRowBestEffortAsync(new PolarAlignmentRecord(
                    StartedAt: startedAt,
                    EndedAt: result.FinishedUtc ?? DateTimeOffset.UtcNow,
                    FinalErrorArcmin: total,
                    FinalAltErrorArcmin: result.MeanAltitudeArcmin,
                    FinalAzErrorArcmin: result.MeanAzimuthArcmin,
                    Iterations: result.Done,
                    Outcome: PrecisionOutcome,
                    FinalSigmaArcmin: result.StatedSigmaArcmin,
                    PrecisionCount: result.Done,
                    PrecisionSpreadArcmin: result.SpreadTotalArcmin), CancellationToken.None).ConfigureAwait(false);
            }
            await ReleaseLeaseBestEffortAsync().ConfigureAwait(false);
        }

        /// <summary>A repeat test as the events carry it: the status's <c>precision</c> keys.</summary>
        private static JsonNode? PrecisionJson(PolarAlignPrecisionDto result) =>
            JsonSerializer.SerializeToNode(result, AraJsonSerializerContext.Default.PolarAlignPrecisionDto);

        /// <summary>The newest stored repeat test, for a new test's comparison: the one in memory, else the log's.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A best-effort read for a before/after comparison: a log fault only leaves it out.")]
        private async Task<PolarAlignPrecisionSummaryDto?> ReadLastPrecisionAsync(CancellationToken ct) {
            lock (_gate) {
                if (_lastPrecision is { } known) {
                    return known;
                }
            }
            if (_log is null) {
                return null;
            }
            try {
                var row = await _log.GetLatestPrecisionAsync(ct).ConfigureAwait(false);
                return row is { FinalErrorArcmin: double mean }
                    ? new PolarAlignPrecisionSummaryDto(row.EndedAt, row.PrecisionCount ?? row.Iterations, mean, row.PrecisionSpreadArcmin, row.FinalSigmaArcmin)
                    : null;
            } catch (Exception ex) when (ex is not OperationCanceledException) {
                LogPrecisionLoadFailed(ex);
                return null;
            }
        }

        /// <summary>The newest stored repeat test, read from the log once per daemon run (in the background: a status read
        /// never waits on the database).</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A best-effort read for a before/after comparison: a log fault only leaves it out.")]
        private void LoadLastPrecisionOnce() {
            if (_log is null || Interlocked.Exchange(ref _lastPrecisionLoad, 1) != 0) {
                return;
            }
            _ = Task.Run(async () => {
                try {
                    var row = await _log.GetLatestPrecisionAsync(CancellationToken.None).ConfigureAwait(false);
                    if (row is { FinalErrorArcmin: double mean }) {
                        lock (_gate) {
                            _lastPrecision ??= new PolarAlignPrecisionSummaryDto(row.EndedAt, row.PrecisionCount ?? row.Iterations, mean,
                                row.PrecisionSpreadArcmin, row.FinalSigmaArcmin);
                        }
                    }
                } catch (Exception ex) {
                    LogPrecisionLoadFailed(ex);
                }
            });
        }

        [LoggerMessage(EventId = 4581, Level = LogLevel.Information, Message = "§45 polar-align repeat test: measurement {K} of {Count}")]
        private partial void LogPrecisionMeasurement(int k, int count);

        [LoggerMessage(EventId = 4582, Level = LogLevel.Information, Message = "§45 polar-align repeat test of {Done}: mean {MeanArcmin:F2}′, spread {SpreadArcmin:F2}′ (1σ, alt {AltArcmin:F2}′ az {AzArcmin:F2}′) against a stated ± {StatedArcmin:F2}′")]
        private partial void LogPrecisionResult(int done, double meanArcmin, double spreadArcmin, double statedArcmin, double altArcmin, double azArcmin);

        [LoggerMessage(EventId = 4583, Level = LogLevel.Warning, Message = "§45 polar-align: the stored repeat test could not be read")]
        private partial void LogPrecisionLoadFailed(Exception exception);
    }
}
