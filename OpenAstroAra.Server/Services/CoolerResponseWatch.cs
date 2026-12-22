#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;

namespace OpenAstroAra.Server.Services;

/// <summary>The watch's read on a commanded cooler after one refresh-tick observation.</summary>
public enum CoolerResponseVerdict {
    /// <summary>Not commanded on, responding, or an episode already reported.</summary>
    Idle,

    /// <summary>Commanded on and not responding yet, but not for the full window.</summary>
    Settling,

    /// <summary>A cooler that worked has stopped: the caller switches it on again, then tells
    /// <see cref="CoolerResponseWatch.SwitchedOnAgain"/>.</summary>
    Retry,

    /// <summary>Not responding for the full window. The caller warns exactly once per episode.</summary>
    NotResponding,

    /// <summary>The cooler responds again after a reported episode or a retry.</summary>
    Recovered,
}

/// <summary>Which symptom fired the episode.</summary>
public enum CoolerResponseSymptom {
    /// <summary>No episode.</summary>
    None,

    /// <summary>CoolerOn reads back off while it is commanded on (a camera with no 12 V).</summary>
    ReadsOff,

    /// <summary>CoolerOn reads on, but at 0 % power with the sensor well above its set-point and
    /// not moving.</summary>
    NoPower,
}

/// <summary>
/// #2076 — detects a cooler that Ara switched on but that does not respond: the camera's 12 V is
/// not connected, so the driver accepts CoolerOn = true and keeps reading it back off (Player One),
/// or reads it on at 0 % power with a sensor that never moves. <see cref="CoolingDriftMonitor"/>
/// cannot see this, because it disarms whenever CoolerOn reads off.
///
/// Rule A: commanded on, and CoolerOn reads known-off continuously for <see cref="DefaultWindow"/>.
/// A known-on read restarts the window; an unknown read (the CoolerOn GET threw) neither accuses
/// nor clears. This also catches a cooler that loses power later in the session.
/// Rule B: CoolerOn reads on, power at or below <see cref="IdlePowerPct"/>, the sensor more than
/// <see cref="AboveSetpointC"/> above the set-point, and the sensor has not closed by
/// <see cref="CoolingDriftMonitor.DefaultApproachC"/>, all for <see cref="DefaultWindow"/>.
///
/// A cooler that worked since it was switched on and then stops (2026-12-21: a ToupTek camera drops its
/// TEC to 0 % when an exposure is aborted) is switched on again first: after <see cref="RetryAfter"/>,
/// up to <see cref="MaxRetries"/> times until the set-point is reached again. A retry that falls due in an
/// exposure waits for its end, and that time does not count toward the warning. <see cref="Dropped"/>
/// keeps lights and darks waiting until the cooler runs, and until the sensor is back when it had been cold.
///
/// Only Ara's own cooler commands arm it (<see cref="Command"/>); a cooler that another client or
/// the driver's session restore switched on is not watched. Wall-clock, like the drift monitor.
/// Not internally synchronized: the owning CameraService mutates it only under its gate.
/// </summary>
public sealed class CoolerResponseWatch {

    /// <summary>How long a cooler may not respond before the warning (#2076: one minute).</summary>
    public static readonly TimeSpan DefaultWindow = TimeSpan.FromMinutes(1);

    /// <summary>Cooler power at or below this is an idle TEC (#1210's headroom threshold).</summary>
    public const double IdlePowerPct = 1.0;

    /// <summary>An idle TEC this far above its set-point is not regulating, it is starved.</summary>
    public const double AboveSetpointC = 2.0;

    /// <summary>How long a cooler that worked must be stopped before Ara switches it on again.</summary>
    public static readonly TimeSpan RetryAfter = TimeSpan.FromSeconds(5);

    /// <summary>Between two retries: time for the camera to report the last one.</summary>
    public static readonly TimeSpan RetryInterval = TimeSpan.FromSeconds(10);

    /// <summary>Retries until the set-point is reached again.</summary>
    public const int MaxRetries = 3;

    private readonly TimeSpan _window;
    private bool _commanded;
    private bool _worked; // it showed power, or a cold sensor, since it was switched on
    private bool _cold;   // the sensor has reached the commanded set-point
    private bool _dropped;
    private bool _untilCold; // the drop ends at the set-point, not as soon as the cooler runs
    private bool _reported; // an episode was reported and the sensor has not been cold since
    private bool _retried;
    private bool _tryingAgain; // Resume after a reported episode: still on trial
    private int _retries;
    private DateTimeOffset? _retriedAtUtc;
    private DateTimeOffset? _observedAtUtc;
    private DateTimeOffset? _abortedAtUtc;
    private bool _wasExposing;
    private (double? PowerPct, double? CcdC) _lastRead;
    private DateTimeOffset? _offSinceUtc;
    private DateTimeOffset? _starvedSinceUtc;
    private double _starvedFromC;
    private double? _episodeCcdC;

    public CoolerResponseWatch(TimeSpan? window = null) {
        _window = window ?? DefaultWindow;
    }

    /// <summary>True from the firing observation until the cooler responds, is commanded off, or
    /// the session resets.</summary>
    public bool NotResponding { get; private set; }

    /// <summary>What the clients show: a reported cooler stays reported while Resume tries it again, so the
    /// user can still switch off a cooler that reads off.</summary>
    public bool ShownNotResponding => NotResponding || _tryingAgain;

    /// <summary>The symptom of the current episode; <see cref="CoolerResponseSymptom.None"/> when none.</summary>
    public CoolerResponseSymptom Symptom { get; private set; }

    /// <summary>Ara switched the cooler on and nothing has switched it off since.</summary>
    public bool Commanded => _commanded;

    /// <summary>The set-point last commanded; null when the cooler was switched on without one.</summary>
    public double? TargetC { get; private set; }

    /// <summary>A cooler that worked stopped, and it does not run again yet or (when it had reached its
    /// set-point) the sensor is not back yet. After a reported episode the sensor must be cold in any case.</summary>
    public bool Dropped {
        get => _dropped;
        private set {
            if (value && !_dropped) {
                Drops++;
            }
            _dropped = value;
        }
    }

    /// <summary>Counts the drops, so a wait can tell a new one from the one it knows.</summary>
    public int Drops { get; private set; }

    /// <summary>The cooler must be switched on again as soon as no exposure is running.</summary>
    public bool RetryDue { get; private set; }

    /// <summary>The cooler may not be running: the last status read showed it stopped, or an exposure was aborted so
    /// short a time ago that the status reads cannot show it yet. When false, a frame needs no read of its own.</summary>
    public bool InDoubt(DateTimeOffset nowUtc) => _commanded && (Dropped || RetryDue || ShownNotResponding
        || _offSinceUtc is not null || _starvedSinceUtc is not null || nowUtc - _abortedAtUtc <= RetryAfter);

    /// <summary>An exposure was aborted, which can stop the cooler.</summary>
    public void Aborted(DateTimeOffset nowUtc) => _abortedAtUtc = nowUtc;

    /// <summary>The sensor had reached the set-point and now reads <paramref name="ccdC"/>, well above it.</summary>
    public bool HasWarmed(double? ccdC, double? setpointC) => _commanded && _cold && ccdC - (TargetC ?? setpointC) > AboveSetpointC;

    /// <summary>A commanded cooler change. Off disarms and clears. On arms only when the cooler is
    /// not already commanded on, so a ramp step, a warm-ladder step or a repeated toggle that
    /// re-sends on does not restart the window or clear a reported episode. A new set-point is not
    /// reached yet, so it ends a drop. A reported episode outlasts both: the user who plugs in the
    /// 12 V may toggle the cooler before Resume, and the sensor is still warm.</summary>
    public void Command(bool enabled, double? targetC = null) {
        if (!enabled || !_commanded) {
            var reported = _reported;
            Reset();
            _reported = reported;
        }
        if (!enabled) {
            return;
        }
        if (!_commanded) {
            _commanded = true;
            Dropped = _untilCold = _reported;
        }
        if (targetC is not null && targetC != TargetC) {
            TargetC = targetC;
            _cold = false;
            if (!_reported) {
                EndDrop();
            }
        }
    }

    /// <summary>The sensor is back, or as cold as it gets: lights and darks go on.</summary>
    public void EndDrop() {
        Dropped = false;
        _untilCold = false;
        _reported = false;
        _retries = 0;
    }

    /// <summary>The caller switches the cooler on again now.</summary>
    public void SwitchedOnAgain(DateTimeOffset nowUtc) {
        RetryDue = false;
        _retries++;
        _retried = true;
        _retriedAtUtc = nowUtc;
    }

    /// <summary>A plan's light or dark is about to start, with a fresh read. A reported episode is over: the
    /// user pressed Resume, so Ara tries again from the start. True when the cooler stopped and must be
    /// switched on again now; <see cref="Dropped"/> then says whether the frame has to wait.</summary>
    public bool StoppedBeforeExposure(bool? coolerOn, double? powerPct, double? ccdC, double? setpointC) {
        if (!_commanded) {
            return false;
        }
        var tryAgain = NotResponding;
        if (tryAgain) {
            NotResponding = false;
            Symptom = CoolerResponseSymptom.None;
            _offSinceUtc = null;
            _starvedSinceUtc = null;
            _retries = 0;
        }
        if (Runs(coolerOn, powerPct, ccdC, TargetC ?? setpointC)) {
            _tryingAgain = false;
            return false;
        }
        _tryingAgain |= tryAgain;
        DropLights();
        return tryAgain || _worked;
    }

    /// <summary>Forget everything: a new session, a disconnect or a cooler-off.</summary>
    public void Reset() {
        _commanded = false;
        TargetC = null;
        _worked = false;
        _cold = false;
        _retried = false;
        _tryingAgain = false;
        _retriedAtUtc = null;
        _observedAtUtc = null;
        _abortedAtUtc = null;
        _wasExposing = false;
        RetryDue = false;
        EndDrop();
        _offSinceUtc = null;
        _starvedSinceUtc = null;
        _episodeCcdC = null;
        NotResponding = false;
        Symptom = CoolerResponseSymptom.None;
    }

    /// <summary>One call per refresh tick with the freshly-read cooler state. <paramref name="exposing"/>: the
    /// time a due retry waits for the frame to end does not count. Nor does a repeated read: a
    /// ToupTek driver repeats its last temperature and power until the frame ends.</summary>
    public CoolerResponseVerdict Observe(bool coolerOn, bool coolerStateKnown, double? powerPct,
            double? ccdC, double? setpointC, DateTimeOffset nowUtc, bool exposing = false) {
        if ((exposing || _wasExposing) && _observedAtUtc is DateTimeOffset last) {
            if (RetryDue) {
                _offSinceUtc += nowUtc - last;
            }
            if (RetryDue || _lastRead == (powerPct, ccdC)) {
                _starvedSinceUtc += nowUtc - last;
            }
        }
        _wasExposing = exposing;
        _lastRead = (powerPct, ccdC);
        _observedAtUtc = nowUtc;
        if (!_commanded || !coolerStateKnown) {
            // Unknown: keep both windows as they are; the next known read decides.
            return !_commanded || NotResponding || (_offSinceUtc is null && _starvedSinceUtc is null)
                ? CoolerResponseVerdict.Idle
                : CoolerResponseVerdict.Settling;
        }
        RetryDue = false;
        if (!coolerOn) {
            _starvedSinceUtc = null;
            if (NotResponding) {
                return CoolerResponseVerdict.Idle; // still off, already reported
            }
            _offSinceUtc ??= nowUtc;
            return nowUtc - _offSinceUtc.Value >= _window
                ? Fire(CoolerResponseSymptom.ReadsOff, ccdC)
                : Stopped(_offSinceUtc.Value, nowUtc);
        }
        _offSinceUtc = null;
        var starved = Starved(powerPct, ccdC, setpointC);
        if (!starved) {
            _tryingAgain = false;
            var reached = ccdC is double c && (TargetC ?? setpointC) is double t && c <= t + CameraService.CoolingReachedToleranceC;
            _worked |= reached || powerPct > IdlePowerPct;
            if (reached) {
                _cold = true;
                EndDrop();
            } else if (!_untilCold) {
                Dropped = false; // still on its way to the set-point: nothing to wait for
            }
        }
        if (NotResponding) {
            var progressed = ccdC is double now && _episodeCcdC is double then
                && then - now >= CoolingDriftMonitor.DefaultApproachC;
            if (!starved || progressed) {
                NotResponding = false;
                Symptom = CoolerResponseSymptom.None;
                _starvedSinceUtc = null;
                _episodeCcdC = null;
                _retried = false;
                return CoolerResponseVerdict.Recovered;
            }
            return CoolerResponseVerdict.Idle; // still starved, already reported
        }
        if (!starved) {
            _starvedSinceUtc = null;
            var recovered = _retried;
            _retried = false;
            return recovered ? CoolerResponseVerdict.Recovered : CoolerResponseVerdict.Idle;
        }
        var ccd = ccdC!.Value;
        if (_starvedSinceUtc is null || _starvedFromC - ccd >= CoolingDriftMonitor.DefaultApproachC) {
            // First starved read, or the sensor is still closing on the set-point: the window
            // (re)starts here, as in the drift monitor (#1210).
            _starvedSinceUtc = nowUtc;
            _starvedFromC = ccd;
        }
        return nowUtc - _starvedSinceUtc.Value >= _window
            ? Fire(CoolerResponseSymptom.NoPower, ccdC)
            : Stopped(_starvedSinceUtc.Value, nowUtc);
    }

    /// <summary>Not cooling since <paramref name="sinceUtc"/>. A cooler that never worked (no 12 V) is not
    /// retried: switching it on again cannot help.</summary>
    private CoolerResponseVerdict Stopped(DateTimeOffset sinceUtc, DateTimeOffset nowUtc) {
        if (!_worked || nowUtc - sinceUtc < RetryAfter) {
            return CoolerResponseVerdict.Settling;
        }
        DropLights();
        RetryDue = _retries < MaxRetries && !(nowUtc - _retriedAtUtc < RetryInterval);
        return RetryDue ? CoolerResponseVerdict.Retry : CoolerResponseVerdict.Settling;
    }

    private void DropLights() {
        Dropped |= _worked;
        _untilCold |= _cold;
    }

    /// <summary>A sequencer Cool Camera counted the minute of CoolerOn reading off itself (in its
    /// own poll time) and is about to fail. Opens the episode now when the refresh pass has not yet,
    /// so the warning always comes before the step failure (#2076 user decision: warn, then fail)
    /// and a cooler-off right after the failure (a plan's Warm Camera) cannot swallow it. True when
    /// this call opened the episode, i.e. the caller must publish the warning.</summary>
    public bool ReportReadsOff(double? ccdC) {
        if (!_commanded || NotResponding) {
            return false;
        }
        _offSinceUtc = null;
        _starvedSinceUtc = null;
        Fire(CoolerResponseSymptom.ReadsOff, ccdC);
        return true;
    }

    private CoolerResponseVerdict Fire(CoolerResponseSymptom symptom, double? ccdC) {
        NotResponding = true;
        _tryingAgain = false;
        Symptom = symptom;
        Dropped = _untilCold = _reported = true;
        _episodeCcdC = ccdC is double c && !double.IsNaN(c) ? c : null;
        return CoolerResponseVerdict.NotResponding;
    }

    /// <summary>One read: false when the cooler reads off, or on at no power with the sensor well above the set-point.</summary>
    public static bool Runs(bool? coolerOn, double? powerPct, double? ccdC, double? setpointC) =>
        coolerOn != false && !(coolerOn == true && Starved(powerPct, ccdC, setpointC));

    /// <summary>An idle TEC well above a known set-point. Unknown power, sensor or set-point is
    /// never evidence.</summary>
    private static bool Starved(double? powerPct, double? ccdC, double? setpointC) =>
        powerPct is double power && !double.IsNaN(power) && power <= IdlePowerPct
        && ccdC is double ccd && !double.IsNaN(ccd)
        && setpointC is double setpoint && !double.IsNaN(setpoint)
        && ccd - setpoint > AboveSetpointC;
}
