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
using OpenAstroAra.Core.Interfaces;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1311 — the polar alignment residual from guiding. In each guided run's first minutes of clean
/// guiding, the stretches without a Dec pulse are fitted for Dec drift (<see cref="PaResidualEstimator"/>; the sampling rules are
/// <see cref="PaResidualTracker"/>'s), published as <c>guider.pa_residual</c>, kept on
/// <c>GET /equipment/guider</c> for a reconnecting client and logged with the imaging session.
/// </summary>
public sealed partial class GuiderService {

    /// <summary>Where a finished measurement is logged; null in benches.</summary>
    public IPaResidualLog? PaResidualLog { get; set; }

    /// <summary>The Polar Align log, for the comparison figure; null in benches.</summary>
    public IPolarAlignmentLog? PolarAlignmentLog { get; set; }

    /// <summary>The imaging session running now (one only), stamped on the logged row.</summary>
    public Func<Guid?>? ActiveRunSession { get; set; }

    /// <summary>The mount's Dec (°) and hour angle (h, −12…12) now, or null when unknown.</summary>
    public Func<(double DecDeg, double HourAngleHours)?>? MountPointing { get; set; }

    /// <summary>Whether the mount is tracking now, or null when unknown (no mount connected).</summary>
    public Func<bool?>? MountTracking { get; set; }

    // Test knobs: the frame time the fit uses (the guide step's receipt time by default) and the
    // wall clock stamped on the result.
    internal Func<IGuideStep, double> PaResidualStepTime { get; set; } = step => step.Time;
    internal Func<DateTimeOffset> PaResidualClock { get; set; } = () => DateTimeOffset.UtcNow;

    // A Polar Align result older than this is not tonight's alignment.
    private static readonly TimeSpan AlignComparisonWindow = TimeSpan.FromHours(12);

    private const double AlignDisagreementMarginArcmin = 2.0;

    /// <summary>#1731 / #2072 — the guiding figure (a lower bound, with its 1σ) sits above the Polar Align result by more
    /// than their combined uncertainty: twice √(σ_guiding² + σ_align²) when the alignment carries its own 1σ
    /// (<see cref="PolarAlignmentRecord.FinalSigmaArcmin"/>). An older row without one keeps the old rule, which stood a
    /// fixed <see cref="AlignDisagreementMarginArcmin"/> in for the alignment's error.</summary>
    internal static bool AboveAlign(double paErrorMinArcmin, double uncertaintyArcmin, PolarAlignmentRecord align) {
        ArgumentNullException.ThrowIfNull(align);
        var alignError = align.FinalErrorArcmin ?? 0.0;
        return align.FinalSigmaArcmin is double alignSigma
            ? paErrorMinArcmin - alignError > 2 * Math.Sqrt(uncertaintyArcmin * uncertaintyArcmin + alignSigma * alignSigma)
            : paErrorMinArcmin - 2 * uncertaintyArcmin > alignError + AlignDisagreementMarginArcmin;
    }

    /// <summary>#2525 — the Polar Align result is too rough to compare with: its 1σ is above 2′ and above half the result.
    /// Its error bar would cover almost any figure, so "they agree" would mean nothing. Reads the 1σ as it is sent, so the app's own check says the same.</summary>
    internal static bool AlignTooRough(PolarAlignmentRecord align) {
        ArgumentNullException.ThrowIfNull(align);
        return SentAlignSigma(align) > Math.Max(AlignDisagreementMarginArcmin, 0.5 * (align.FinalErrorArcmin ?? 0.0));
    }

    private static double? SentAlignSigma(PolarAlignmentRecord align) =>
        align.FinalSigmaArcmin is double sigma ? Math.Round(sigma, 2) : null;

    /// <summary>#2524 — why a run gives no figure. The Dec pulses are to blame only when they left less than half of the
    /// clean guiding to fit; a run that stopped early with a pulse or two in it was just too short.</summary>
    internal static string NoFigureReason(double pixelScale, bool decPulses, double quietSeconds, double cleanSeconds) =>
        !(pixelScale > 0) ? "no_pixel_scale" : decPulses && quietSeconds < 0.5 * cleanSeconds ? "dec_pulses" : "no_fit";

    private readonly object _paGate = new();
    private PaResidualTracker _paTracker = new();
    private PaResidualDto? _paCurrent;  // what GET shows; null = nothing measured yet
    private PaResidualDto? _paLastDone; // shown again when a later run drops its measurement
    private long _paGeneration;         // bumped per run, so a late async finish can't land on a newer run
    private string? _paUnavailable;     // this run can't be measured (reason), decided at its start

    /// <summary>Swaps the tracker (tests shorten the sample window).</summary>
    internal void UsePaResidualTracker(PaResidualTracker tracker) {
        lock (_paGate) {
            _paTracker = tracker;
        }
    }

    internal PaResidualDto? PaResidualSnapshot() {
        lock (_paGate) {
            return _paCurrent;
        }
    }

    private void FeedPaResidualStep(PHD2Guider guider, IGuideStep step) {
        PaResidualAction action;
        long generation;
        lock (_paGate) {
            action = _paTracker.OnStep(PaResidualStepTime(step), step.DECDistanceRaw, step.DECDuration, step.RADistanceRaw, step.RADuration);
            generation = NewPaRunGenerationLocked(action);
        }
        HandlePaResidualAction(guider, action, generation);
    }

    private void FeedPaResidualMarker(PHD2Guider guider, string? kind, string? settleError = null) {
        PaResidualAction action;
        long generation;
        bool failed = false;
        lock (_paGate) {
            action = _paTracker.OnMarker(kind);
            generation = NewPaRunGenerationLocked(action);
            // A settle that failed (PHD2 sends an error: timeout, lost star) means guiding was not holding.
            // "Stopped capturing" is our own stop; GuidingStopped ends the run (as PHD2Guider's start retry does).
            failed = kind == "settle_done" && settleError is not null && settleError != "Stopped capturing" && _paTracker.Fail();
        }
        HandlePaResidualAction(guider, action, generation);
        if (failed) {
            MarkPaRunUnavailable(generation, "settle_failed");
        }
    }

    // A new run's generation is taken under the same lock as the tracker's Begin cleared the
    // estimator, so a finish still awaiting the previous run's rate can never fit the new, empty one.
    private long NewPaRunGenerationLocked(PaResidualAction action) =>
        action == PaResidualAction.Started ? ++_paGeneration : _paGeneration;

    // The guider went away: a measurement in flight is dropped (the last result stays shown).
    private void ResetPaResidual() {
        PaResidualAction action;
        lock (_paGate) {
            action = _paTracker.Reset();
            _paGeneration++;
        }
        if (action == PaResidualAction.Cancelled) {
            ShowLastPaResidual();
        }
    }

    private void HandlePaResidualAction(PHD2Guider guider, PaResidualAction action, long generation) {
        switch (action) {
            case PaResidualAction.Started:
                BeginPaResidual(guider, generation);
                break;
            case PaResidualAction.Progress:
                PublishPaProgress();
                break;
            case PaResidualAction.Runaway:
                MarkPaRunUnavailable(generation, "guiding_not_holding");
                break;
            case PaResidualAction.Complete:
                _ = FinishPaResidualAsync(guider);
                break;
            case PaResidualAction.Cancelled:
                // A run already shown as unavailable keeps saying why, however long it lasted.
                if (!PaRunUnavailable()) {
                    ShowLastPaResidual();
                }
                break;
        }
    }

    private bool PaRunUnavailable() {
        lock (_paGate) {
            return _paUnavailable is not null;
        }
    }

    private void BeginPaResidual(PHD2Guider guider, long generation) {
        // Lock-position shift (comet tracking) drifts the star in Dec on purpose: not a PA signal.
        // A mount known not to be tracking carries the star away in RA and Dec: not a PA signal either.
        var unavailable = guider.ShiftEnabled ? "lock_shift" : MountTracking?.Invoke() == false ? "mount_not_tracking" : null;
        PaResidualDto current;
        lock (_paGate) {
            if (generation != _paGeneration) {
                return; // superseded (a disconnect) before it began
            }
            _paUnavailable = unavailable;
            current = new PaResidualDto(
                Id: Guid.NewGuid(),
                Status: unavailable is null ? "measuring" : "unavailable",
                StartedUtc: PaResidualClock(),
                CompletedUtc: null,
                SampleSeconds: 0,
                TargetSeconds: _paTracker.TargetSeconds,
                Frames: 0,
                Reason: unavailable);
            _paCurrent = current;
        }
        PublishPaResidual(current);
        if (unavailable is null) {
            _ = PrepareRunAsync(guider, generation);
        }
    }

    // Once per run, fire-and-forget (it runs on the listener thread only up to its first await, the RPC's connect): an
    // adaptive-optics unit makes the run unmeasurable. Its Dec corrections are AO steps, which hold the star still without a pulse.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget off the guider's listener thread: a fault is logged and the run is measured.")]
    private async Task PrepareRunAsync(PHD2Guider guider, long generation) {
        try {
            if (await guider.HasConnectedAoAsync().ConfigureAwait(false) == true) {
                MarkPaRunUnavailable(generation, "ao");
            }
        } catch (Exception ex) {
            LogPaResidualFailed(ex);
        }
    }

    private void MarkPaRunUnavailable(long generation, string reason) {
        PaResidualDto? current;
        lock (_paGate) {
            // The first reason is the most specific one: keep it.
            if (generation != _paGeneration || _paCurrent is null || _paUnavailable is not null) {
                return;
            }
            _paUnavailable = reason;
            current = _paCurrent = _paCurrent with { Status = "unavailable", Reason = reason };
        }
        PublishPaResidual(current);
    }

    private void PublishPaProgress() {
        PaResidualDto? current;
        lock (_paGate) {
            if (_paCurrent is not { Status: "measuring" } measuring) {
                return;
            }
            current = _paCurrent = measuring with {
                SampleSeconds = Math.Round(_paTracker.Estimator.SampleSeconds, 1),
                Frames = _paTracker.Estimator.Frames,
            };
        }
        PublishPaResidual(current);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Fire-and-forget off the guider's listener thread: a log/publish fault must never reach the socket reader.")]
    private async Task FinishPaResidualAsync(PHD2Guider guider) {
        try {
            long generation;
            string? unavailable;
            lock (_paGate) {
                generation = _paGeneration;
                unavailable = _paUnavailable;
            }
            if (unavailable is not null) {
                return; // already shown as unavailable when the run started
            }
            var pixelScale = guider.PixelScale;

            PaResidualFit? fit = null;
            PaResidualDto started;
            double cleanSeconds, quietSeconds;
            bool decPulses;
            lock (_paGate) {
                if (generation != _paGeneration || _paCurrent is null) {
                    return; // a newer run (or a disconnect) superseded this one
                }
                started = _paCurrent;
                var estimator = _paTracker.Estimator;
                (cleanSeconds, quietSeconds, decPulses) = (estimator.SampleSeconds, estimator.QuietSeconds, estimator.HasDecPulses);
                fit = estimator.Fit(pixelScale);
            }

            var now = PaResidualClock();
            PaResidualDto result;
            if (fit is not PaResidualFit f) {
                var reason = NoFigureReason(pixelScale, decPulses, quietSeconds, cleanSeconds);
                result = started with { Status = "unavailable", CompletedUtc = now, Reason = reason };
                LogPaResidualNoFigure(reason, quietSeconds, cleanSeconds);
            } else {
                var pointing = MountPointing?.Invoke();
                var align = PolarAlignmentLog is null
                    ? null
                    : await PolarAlignmentLog.GetLatestMeasuredAsync(now - AlignComparisonWindow, CancellationToken.None).ConfigureAwait(false);
                // #1731 / #2072: the lower bound cannot exceed the total error Polar Align measured; past their combined
                // uncertainty the two disagree. The mount shifted since the alignment, the guide scope bends, or the alignment
                // itself was wrong. Nothing here tells them apart. A rough Align result gives no verdict (#2525).
                bool? aboveAlign = align is null || AlignTooRough(align) ? null : AboveAlign(f.PaErrorMinArcmin, f.UncertaintyArcmin, align);
                result = started with {
                    Status = "done",
                    CompletedUtc = now,
                    SampleSeconds = Math.Round(f.QuietSeconds, 1),
                    Frames = f.Frames,
                    DriftArcsecPerMin = f.DriftArcsecPerMin,
                    PaErrorMinArcmin = f.PaErrorMinArcmin,
                    UncertaintyArcmin = f.UncertaintyArcmin,
                    Reliable = f.UncertaintyArcmin <= Math.Max(1.0, 0.5 * f.PaErrorMinArcmin) && aboveAlign != true,
                    AboveAlign = aboveAlign,
                    HourAngleHours = pointing?.HourAngleHours,
                    DecDeg = pointing?.DecDeg,
                    AlignErrorArcmin = align?.FinalErrorArcmin,
                    AlignSigmaArcmin = align is null ? null : SentAlignSigma(align),
                    AlignEndedUtc = align?.EndedAt,
                    SessionId = ActiveRunSession?.Invoke(),
                };
                LogPaResidualMeasured(f.PaErrorMinArcmin, f.UncertaintyArcmin, f.DriftArcsecPerMin, f.QuietSeconds, cleanSeconds, f.Frames,
                    pointing?.HourAngleHours, pointing?.DecDeg, align?.FinalErrorArcmin, align?.FinalSigmaArcmin, aboveAlign);
            }

            lock (_paGate) {
                if (generation != _paGeneration) {
                    return;
                }
                _paCurrent = result;
                if (result.Status == "done") {
                    _paLastDone = result;
                }
            }
            PublishPaResidual(result);
            if (result.Status == "done" && PaResidualLog is not null) {
                await PaResidualLog.InsertAsync(result, CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogPaResidualFailed(ex);
        }
    }

    // A dropped measurement shows the previous result again, or nothing.
    private void ShowLastPaResidual() {
        PaResidualDto? last;
        lock (_paGate) {
            last = _paCurrent = _paLastDone;
        }
        if (last is null) {
            _ = PublishPaResidualAsync(new JsonObject { ["status"] = "idle" }.ToJsonString());
        } else {
            PublishPaResidual(last);
        }
    }

    private void PublishPaResidual(PaResidualDto dto) =>
        _ = PublishPaResidualAsync(JsonSerializer.Serialize(dto, AraJsonSerializerContext.Default.PaResidualDto));

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort: a broadcaster fault must never reach the guider's socket listener. Log-and-recover boundary.")]
    private async Task PublishPaResidualAsync(string json) {
        if (_ws is null) {
            return;
        }
        try {
            using var doc = JsonDocument.Parse(json);
            await _ws.PublishAsync(WsEventCatalog.GuiderPaResidual, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogPaResidualFailed(ex);
        }
    }

    // #2072: what the figure came from and where the mount pointed, so one that disagrees with Polar Align can be audited.
    [LoggerMessage(Level = LogLevel.Information,
        Message = "PA residual from guiding: ≥ {ErrorArcmin:F2}′ ± {UncertaintyArcmin:F2}′ (Dec drift {DriftArcsecPerMin:F3}″/min over {QuietSeconds:F0} s without a Dec pulse " +
            "in {CleanSeconds:F0} s of guiding, {Frames} frames; HA {HourAngleHours:F2} h, Dec {DecDeg:F2}°; " +
            "Polar Align {AlignArcmin:F2}′ ± {AlignSigmaArcmin:F2}′, above it {AboveAlign})")]
    private partial void LogPaResidualMeasured(double errorArcmin, double uncertaintyArcmin, double driftArcsecPerMin, double quietSeconds,
        double cleanSeconds, int frames, double? hourAngleHours, double? decDeg, double? alignArcmin, double? alignSigmaArcmin, bool? aboveAlign);

    [LoggerMessage(Level = LogLevel.Information,
        Message = "PA residual from guiding: no figure ({Reason}): {QuietSeconds:F0} s without a Dec pulse in {CleanSeconds:F0} s of guiding")]
    private partial void LogPaResidualNoFigure(string reason, double quietSeconds, double cleanSeconds);

    [LoggerMessage(Level = LogLevel.Warning, Message = "PA residual measurement failed")]
    private partial void LogPaResidualFailed(Exception ex);
}
