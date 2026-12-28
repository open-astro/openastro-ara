#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary>How a start of guiding ended that did not work.</summary>
    public enum GuiderStartFailure {
        None,

        /// <summary>Asking once more may get past it: equipment still connecting, no star found, a settle error.</summary>
        Other,

        /// <summary>The guider calibrated and the calibration failed. The same calibration again gives the same answer.</summary>
        CalibrationFailed,

        /// <summary>The calibration stopped moving on: the star was lost, or the guider went quiet.</summary>
        CalibrationStalled,

        /// <summary>Ara stopped the guider while it was starting.</summary>
        Stopped,
    }

    // How a start of guiding ends when it does not end in guiding. On the rig night of 2026-12-15 a calibration failed after
    // 61 steps and Ara found out 301 s later: the guider says it with a CalibrationFailed event only, goes back to "Selected"
    // and keeps its guide request open, so no SettleDone follows and every new start is refused until a stop_capture.
    public sealed partial class PHD2Guider {

        private const string CalibrationStoppedText = "stopped before calibration finished";
        private const string GuidingWasStopped = "guiding was stopped";
        private const int CalibrationGapFactor = 3;
        private static readonly TimeSpan MaxCalibrationStallLimit = TimeSpan.FromMinutes(5);

        private volatile GuiderStartFailure _lastStartFailure;
        private volatile GuiderStartFailure _runStartFailure;
        // True from the moment a guide message is sent until the guider ends that request with its SettleDone.
        private volatile bool _guideRequestOpen;
        // A stop from this daemon ended, or is about to end, the open request. Cleared when a new request is sent.
        private volatile bool _stoppedByAra;

        /// <summary>The last stop of guiding was one that this daemon asked for.</summary>
        public bool StoppedByAra => _stoppedByAra;

        private volatile bool _starLostSinceCalibrationStep;
        private long _calibrationProgressAt = Environment.TickCount64;
        private long _longestCalibrationGapMs;
        private long _startAliveAt = Environment.TickCount64;

        /// <summary>How the last start failed; <see cref="GuiderStartFailure.None"/> after one that worked.</summary>
        public GuiderStartFailure LastStartFailure => _lastStartFailure;

        /// <summary>How long a calibration may go without a step before the start gives up. A step takes one pulse and one
        /// exposure (2.9 s on the rig night); a guider whose steps take longer gets three times its longest one, up to
        /// 5 minutes. There is no limit on the whole calibration: a good one took 332 s.</summary>
        public TimeSpan CalibrationStallLimit { get; set; } = TimeSpan.FromSeconds(90);

        /// <summary>How long a start waits for an earlier one that shows no sign of life.</summary>
        public TimeSpan StuckStartLimit { get; set; } = TimeSpan.FromMinutes(2);

        /// <summary>How long the end of a failed start waits for the guider's SettleDone after its stop.</summary>
        public TimeSpan RequestEndWait { get; set; } = TimeSpan.FromSeconds(2);

        /// <summary>The guider's "Calibration manually stopped": someone stopped the guider while it calibrated.</summary>
        private static bool IsCalibrationStoppedOnPurpose(string? reason) =>
            reason?.Contains("manually stopped", StringComparison.OrdinalIgnoreCase) == true;

        /// <summary>The calibration itself did not work ("RA Calibration Failed: …", "Backlash Clearing Failed: …"), so the same
        /// one gives the same answer. Guider 3.0.0 also sends the event for a camera that failed ("camera error: …"); 2.2.0
        /// says that one as a settle error. Asking once more may get past it.</summary>
        private static bool IsCalibrationsOwnFailure(string? reason) =>
            reason is not null && (reason.Contains("Calibration Failed", StringComparison.OrdinalIgnoreCase)
                || reason.StartsWith("Backlash Clearing Failed", StringComparison.OrdinalIgnoreCase));

        /// <summary>The guider refuses a guide or a dither while an earlier guide or dither request is open.</summary>
        private static bool IsRefusedByOpenRequest(string? error) =>
            error is not null && (error.StartsWith("Cannot initiate guide while", StringComparison.OrdinalIgnoreCase)
                || error.StartsWith("Cannot initiate dither while", StringComparison.OrdinalIgnoreCase));

        // The same words also mean a camera that failed (#1664), so they count as ours only after our own stop.
        private bool IsAnswerToOwnStop(string error) =>
            _stoppedByAra && error is "Image capture stopped" or "Stopped capturing" or "Guiding stopped";

        private void GiveUpStart(string reason, GuiderStartFailure failure) {
            try {
                _startGivenUp?.Invoke(reason, failure);
            } catch (AggregateException ex) { // from whatever waits on the start's token
                Logger.Error(ex);
            }
        }

        /// <summary>A start of guiding runs, or the guider calibrates (a calibration found running after a reconnect).</summary>
        public bool IsStartingGuiding => _startGate.CurrentCount == 0 || State == PhdAppState.CALIBRATING;

        private int _calibrationsCompleted;

        /// <summary>The last start did nothing: the guider guided already.</summary>
        public bool LastStartFoundItGuiding { get; private set; }

        private int _startsEnded;

        /// <summary>How often <see cref="EndStartAsync"/> ended the starts asked for until then.</summary>
        public int StartsEnded => Volatile.Read(ref _startsEnded);

        /// <summary>#2067 — a person stopped the mount, and a calibration moves it with its pulses: every start of guiding asked
        /// for until now ends, and so does what a cancelled one left running in the guider. Guiding that runs goes on.</summary>
        public async Task EndStartAsync() {
            if (State == PhdAppState.GUIDING) {
                return;
            }
            Interlocked.Increment(ref _startsEnded);
            if (!IsStartingGuiding && !_guideRequestOpen) {
                return;
            }
            GiveUpStart(GuidingWasStopped, GuiderStartFailure.Stopped);
            // In line behind those starts and ahead of the next one, which must not be stopped with them.
            if (!await _startGate.WaitAsync(StuckStartLimit)) {
                return;
            }
            try {
                if (State == PhdAppState.GUIDING) {
                    return; // its calibration was over before the start was
                }
                await EndOpenGuideRequestAsync();
                if (State == PhdAppState.CALIBRATING) {
                    await StopGuiding(CancellationToken.None);
                }
            } finally {
                _startGate.Release();
            }
        }

        private void NoteStartAlive() => Interlocked.Exchange(ref _startAliveAt, Environment.TickCount64);

        /// <summary>The calibration moved on. <paramref name="step"/>: a finished step, whose length the stall limit follows.</summary>
        private void NoteCalibrationProgress(bool step = false) {
            var now = Environment.TickCount64;
            var before = Interlocked.Exchange(ref _calibrationProgressAt, now);
            Interlocked.Exchange(ref _longestCalibrationGapMs, step ? Math.Max(Interlocked.Read(ref _longestCalibrationGapMs), now - before) : 0);
            _starLostSinceCalibrationStep = false;
            NoteStartAlive();
        }

        private bool GiveUpStalledCalibration() {
            var quiet = TimeSpan.FromMilliseconds(Environment.TickCount64 - Interlocked.Read(ref _calibrationProgressAt));
            var slow = TimeSpan.FromMilliseconds(CalibrationGapFactor * Interlocked.Read(ref _longestCalibrationGapMs));
            var limit = slow > MaxCalibrationStallLimit ? MaxCalibrationStallLimit : slow;
            if (quiet <= (limit > CalibrationStallLimit ? limit : CalibrationStallLimit)) {
                NoteStartAlive(); // the waiting start is fine: this limit is the one that ends it
                return false;
            }
            if (_runStartError is null) {
                _runStartFailure = GuiderStartFailure.CalibrationStalled;
                _runStartError = _starLostSinceCalibrationStep
                    ? "the guide star was lost during the calibration"
                    : string.Create(CultureInfo.InvariantCulture, $"the calibration made no progress for {quiet.TotalSeconds:0} s");
            }
            return true;
        }

        /// <summary>One start at a time. False when the running start shows no sign of life for
        /// <see cref="StuckStartLimit"/>: the caller gets a reason instead of a wait without end.</summary>
        private async Task<bool> EnterStartGateAsync(CancellationToken ct) {
            var since = Environment.TickCount64;
            var look = TimeSpan.FromMilliseconds(Math.Clamp(StuckStartLimit.TotalMilliseconds / 4, 10, 1000));
            while (!await _startGate.WaitAsync(look, ct)) {
                if (Environment.TickCount64 - Math.Max(since, Interlocked.Read(ref _startAliveAt)) > StuckStartLimit.TotalMilliseconds) {
                    return false;
                }
            }
            NoteStartAlive();
            return true;
        }

        /// <summary>End the guide request a failed start left open in the guider, or it refuses the next one. StopGuiding
        /// would not: it skips a guider that says "Selected". Also waits for the request's SettleDone, so it cannot be
        /// taken for the next request's.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort cleanup after a start that already failed: its reason must reach the caller, not this stop's fault. Log-and-recover.")]
        private async Task EndOpenGuideRequestAsync() {
            if (!_guideRequestOpen || !Connected) {
                return;
            }
            _startArmed = false;
            try {
                if (!await StopCapture(CancellationToken.None)) {
                    Logger.Warning("Phd2 - the guider did not confirm the stop that ends its failed guide request");
                }
            } catch (Exception ex) {
                Logger.Warning($"Phd2 - stopping the failed guide request: {ex.Message}");
            }
            var until = Environment.TickCount64 + (long)RequestEndWait.TotalMilliseconds;
            while (_guideRequestOpen && Environment.TickCount64 < until) {
                await Task.Delay(50);
            }
            _guideRequestOpen = false;
        }

        /// <summary>Wait while the guider calibrates; returns the state it went to, or "Calibrating" when the calibration
        /// makes no progress any more.</summary>
        private async Task<string> WaitForCalibrationFinished(IProgress<ApplicationStatus> progress, CancellationToken ct) {
            while (true) {
                var state = await GetAppState();
                if (state != PhdAppState.CALIBRATING || GiveUpStalledCalibration()) {
                    return state;
                }
                ReportCalibrating(progress);
                await Task.Delay(1000, ct);
            }
        }

        /// <summary>Wait for guiding to begin after a guide request. <paramref name="timeout"/> counts only while the guider
        /// does not calibrate: a calibration ends by its own result, or when it makes no progress. False on either.</summary>
        private async Task<bool> WaitForGuidingStarted(IProgress<ApplicationStatus> progress, TimeSpan timeout, CancellationToken ct) {
            var waitingSince = Environment.TickCount64;
            while (true) {
                var state = await GetAppState();
                if (state == PhdAppState.GUIDING) {
                    progress?.Report(new ApplicationStatus { Status = Loc.Instance["LblStartGuiding"], Status2 = Loc.Instance["LblPHD2StartGuiding"] });
                    Settling = true;
                    return true;
                }
                if (state == PhdAppState.CALIBRATING) {
                    if (GiveUpStalledCalibration()) {
                        return false;
                    }
                    ReportCalibrating(progress);
                    waitingSince = Environment.TickCount64;
                } else if (Environment.TickCount64 - waitingSince >= timeout.TotalMilliseconds) {
                    return false;
                } else {
                    NoteStartAlive();
                }
                await Task.Delay(1000, ct);
            }
        }

        private static void ReportCalibrating(IProgress<ApplicationStatus> progress) =>
            progress?.Report(new ApplicationStatus { Status = Loc.Instance["LblStartGuiding"], Status2 = Loc.Instance["LblPHD2Calibrating"] });
    }
}
