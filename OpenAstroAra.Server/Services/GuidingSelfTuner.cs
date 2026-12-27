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
using Microsoft.Extensions.Logging.Abstractions;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>The three guiding settings the self-tuning may move.</summary>
public sealed record GuidingTuningValues(double RaAggressiveness, double DecAggressiveness, int ExposureMs);

/// <summary>One change Ara made to guiding tonight, for the night's record.</summary>
/// <param name="Setting">"ra_aggressiveness", "dec_aggressiveness" or "exposure".</param>
/// <param name="From">The value before (aggressiveness as a fraction 0..1, exposure in ms).</param>
/// <param name="Reason">"under_correcting" or "over_correcting".</param>
/// <param name="Outcome">"trial" while the next frames are judged, then "kept" or "reverted".</param>
/// <param name="Result">How the frames after compared: "stars_rounder", "guiding_better", "no_worse" or "worse"; null in trial.</param>
public sealed record GuidingTuningChange(
    DateTimeOffset AtUtc,
    string Setting,
    double From,
    double To,
    string Reason,
    string Outcome,
    string? Result);

/// <summary>What the self-tuning needs from the rig. The guider service is the real one; tests hand in a fake.</summary>
public interface IGuidingTuningRig {
    /// <summary>The profile's "Ara tunes guiding" switch (on unless turned off).</summary>
    bool Enabled { get; }
    /// <summary>The settings guiding runs with now, or null when they are unknown (no guider).</summary>
    GuidingTuningValues? Current();
    /// <summary>The guide exposures guide darks exist for (ms).</summary>
    (int MinMs, int MaxMs) ExposureRange();
    /// <summary>Null when a change may be made now; else why not. Never during calibration, the Guiding Assistant,
    /// settling, a meridian flip or an exposure.</summary>
    string? WhyNotNow();
    /// <summary>Sends the settings to the guider (no mount motion). False when it refused.</summary>
    Task<bool> ApplyAsync(GuidingTuningValues values, CancellationToken ct);
}

/// <summary>
/// "Ara tunes guiding": between frames, at the dither point and never during an exposure, nudge one guiding setting
/// when the guided error shows under- or over-correction (<see cref="GuidingCorrectionRule"/>), at most one change
/// every <see cref="FramesPerChange"/> light frames. The next frames judge it against the frames before: guiding
/// RMS or star stretch more than 10 % worse puts the old value back. Aggressiveness moves ±0.1 within 0.3–1.0; at its
/// bound the guide exposure moves one step (0.5 / 1 / 2 / 4 s) inside the guide darks' range. Every change is logged
/// and listed in the night's record (<see cref="Changes"/>).
/// </summary>
public sealed partial class GuidingSelfTuner : IFrameGuidingObserver {

    public const int FramesPerChange = 5;

    /// <summary>The frames after a change are worse when their median is this much above the frames before.</summary>
    public const double WorseRatio = 1.1;

    private static readonly TimeSpan NightLength = TimeSpan.FromHours(16);
    private const int MaxSteps = 600;

    private sealed class FrameFacts {
        public required Guid Id;
        public double? Rms;
        public double? Eccentricity;
    }

    private sealed class Trial {
        public required int ChangeIndex;
        public required GuidingTuningValues Before;
        public required List<FrameFacts> FramesBefore;
    }

    private readonly IGuidingTuningRig _rig;
    private readonly Func<DateTimeOffset> _clock;
    private readonly ILogger _logger;
    private readonly object _gate = new();
    private readonly List<double> _raErr = [], _decErr = [], _raPulse = [], _decPulse = [];
    private readonly List<FrameFacts> _frames = [];
    private readonly List<GuidingTuningChange> _changes = [];
    private int _framesSinceChange;
    private Trial? _trial;
    private GuidingTuningValues? _live;

    public GuidingSelfTuner(IGuidingTuningRig rig, Func<DateTimeOffset>? clock = null, ILogger? logger = null) {
        _rig = rig ?? throw new ArgumentNullException(nameof(rig));
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
        _logger = logger ?? NullLogger.Instance;
    }

    /// <summary>Tonight's changes, oldest first.</summary>
    public IReadOnlyList<GuidingTuningChange> Changes() {
        lock (_gate) {
            var since = _clock() - NightLength;
            return _changes.Where(c => c.AtUtc >= since).ToList();
        }
    }

    /// <summary>One settled guide step (not settling, not the assistant): errors in pixels, pulses in ms.</summary>
    public void OnGuideStep(double raPx, double decPx, double raPulseMs, double decPulseMs) {
        if (!double.IsFinite(raPx) || !double.IsFinite(decPx)) {
            return;
        }
        lock (_gate) {
            _raErr.Add(raPx);
            _decErr.Add(decPx);
            _raPulse.Add(double.IsFinite(raPulseMs) ? raPulseMs : 0);
            _decPulse.Add(double.IsFinite(decPulseMs) ? decPulseMs : 0);
            if (_raErr.Count > MaxSteps) {
                foreach (var l in new[] { _raErr, _decErr, _raPulse, _decPulse }) {
                    l.RemoveAt(0);
                }
            }
        }
    }

    public void FrameGuided(Guid frameId, DateTimeOffset capturedUtc, GuidingFrameStats? guiding) {
        lock (_gate) {
            _frames.Add(new FrameFacts { Id = frameId, Rms = guiding?.TotalRmsArcsec });
            if (_frames.Count > 4 * FramesPerChange) {
                _frames.RemoveAt(0);
            }
            _framesSinceChange++;
        }
    }

    public void FrameShape(Guid frameId, double hfr, double eccentricity) {
        lock (_gate) {
            var f = _frames.FirstOrDefault(x => x.Id == frameId);
            if (f is not null && double.IsFinite(eccentricity)) {
                f.Eccentricity = eccentricity;
            }
        }
    }

    /// <summary>The only place the self-tuning changes anything: called at the dither point, between frames.</summary>
    public async Task AtDitherPointAsync(CancellationToken ct) {
        if (!_rig.Enabled) {
            return;
        }
        if (_rig.WhyNotNow() is { } why) {
            LogNotNow(why);
            return;
        }
        GuidingTuningValues? apply = null;
        Action<bool>? commit = null;
        lock (_gate) {
            if (_framesSinceChange < FramesPerChange) {
                return;
            }
            if (_trial is { } trial) {
                (apply, commit) = JudgeTrialLocked(trial);
            } else {
                (apply, commit) = ProposeLocked();
            }
        }
        if (apply is null || commit is null) {
            return;
        }
        var ok = await _rig.ApplyAsync(apply, ct).ConfigureAwait(false);
        lock (_gate) {
            commit(ok);
        }
    }

    private (GuidingTuningValues?, Action<bool>?) JudgeTrialLocked(Trial trial) {
        var after = _frames.TakeLast(_framesSinceChange).ToList();
        var rmsBefore = Median(trial.FramesBefore.Select(f => f.Rms));
        var rmsAfter = Median(after.Select(f => f.Rms));
        var eccBefore = Median(trial.FramesBefore.Select(f => f.Eccentricity));
        var eccAfter = Median(after.Select(f => f.Eccentricity));
        var worse = (rmsBefore is double rb && rmsAfter is double ra && ra > rb * WorseRatio)
            || (eccBefore is double eb && eccAfter is double ea && ea > eb * WorseRatio);
        var change = _changes[trial.ChangeIndex];
        if (!worse) {
            var result = eccBefore is double e0 && eccAfter is double e1 && e1 < e0 ? "stars_rounder"
                : rmsBefore is double r0 && rmsAfter is double r1 && r1 < r0 ? "guiding_better"
                : "no_worse";
            _changes[trial.ChangeIndex] = change with { Outcome = "kept", Result = result };
            LogKept(change.Setting, change.To, result);
            _trial = null;
            ResetWindowLocked(keepFrames: true);
            return (null, null);
        }
        return (trial.Before, ok => {
            if (ok) {
                _live = trial.Before;
                _changes[trial.ChangeIndex] = change with { Outcome = "reverted", Result = "worse" };
                LogReverted(change.Setting, change.From);
                _trial = null;
                ResetWindowLocked(keepFrames: false);
            }
        });
    }

    private (GuidingTuningValues?, Action<bool>?) ProposeLocked() {
        var current = _live ?? _rig.Current();
        if (current is null) {
            return (null, null);
        }
        var ra = GuidingCorrectionRule.Judge(_raErr, _raPulse);
        var dec = GuidingCorrectionRule.Judge(_decErr, _decPulse);
        // One change at a time: the axis whose error says it most clearly.
        static double Strength(GuidingAxisJudgement j) => j.Correction == GuidingCorrection.Keep ? 0 : Math.Abs(j.Lag1);
        var (axis, judgement) = Strength(ra) >= Strength(dec) ? ("ra", ra) : ("dec", dec);
        if (judgement.Correction == GuidingCorrection.Keep) {
            return (null, null);
        }
        var aggr = axis == "ra" ? current.RaAggressiveness : current.DecAggressiveness;
        var nextAggr = GuidingCorrectionRule.NextAggressiveness(aggr, judgement.Correction);
        GuidingTuningValues next;
        string setting;
        double from, to;
        if (Math.Abs(nextAggr - aggr) > 1e-9) {
            next = axis == "ra" ? current with { RaAggressiveness = nextAggr } : current with { DecAggressiveness = nextAggr };
            (setting, from, to) = ($"{axis}_aggressiveness", aggr, nextAggr);
        } else {
            var (min, max) = _rig.ExposureRange();
            if (current.ExposureMs <= 0
                || GuidingCorrectionRule.NextExposureMs(current.ExposureMs, judgement.Correction, min, max) is not int exp) {
                return (null, null);
            }
            next = current with { ExposureMs = exp };
            (setting, from, to) = ("exposure", current.ExposureMs, exp);
        }
        var reason = judgement.Correction == GuidingCorrection.Raise ? "under_correcting" : "over_correcting";
        var before = _frames.TakeLast(FramesPerChange).ToList();
        return (next, ok => {
            if (!ok) {
                return;
            }
            _live = next;
            _changes.Add(new GuidingTuningChange(_clock(), setting, from, to, reason, "trial", null));
            _trial = new Trial { ChangeIndex = _changes.Count - 1, Before = current, FramesBefore = before };
            LogChanged(setting, from, to, reason, judgement.Lag1);
            ResetWindowLocked(keepFrames: true);
        });
    }

    private void ResetWindowLocked(bool keepFrames) {
        _framesSinceChange = 0;
        _raErr.Clear();
        _decErr.Clear();
        _raPulse.Clear();
        _decPulse.Clear();
        if (!keepFrames) {
            _frames.Clear();
        }
    }

    private static double? Median(IEnumerable<double?> values) {
        var list = values.Where(v => v is double d && double.IsFinite(d)).Select(v => v!.Value).ToList();
        return list.Count == 0 ? null : NightOutlier.Median(list);
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Ara tunes guiding: {Setting} {From} -> {To} ({Reason}, lag-1 {Lag1:0.00})")]
    private partial void LogChanged(string setting, double from, double to, string reason, double lag1);

    [LoggerMessage(Level = LogLevel.Information, Message = "Ara tunes guiding: kept {Setting} at {Value} ({Result})")]
    private partial void LogKept(string setting, double value, string result);

    [LoggerMessage(Level = LogLevel.Information, Message = "Ara tunes guiding: frames got worse, {Setting} back to {Value}")]
    private partial void LogReverted(string setting, double value);

    [LoggerMessage(Level = LogLevel.Debug, Message = "Ara tunes guiding: no change now ({Why})")]
    private partial void LogNotNow(string why);
}
