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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// A cooler that stops by itself is switched on again (2026-12-21: aborting an exposure takes a
/// ToupTek camera's TEC to 0 % while its cooler still reads on, and a 300 s light was taken with the
/// sensor warming). <see cref="CoolerResponseWatch"/> decides when; this sends the write and holds a
/// plan's lights and darks until the sensor is cold again.
/// </summary>
public sealed partial class CameraService {

    // Completes when a cooler retry in progress is done. No cooler write may land in an exposure (it can
    // cost the frame): the retry sets this and then checks for a capture; a capture claims
    // the camera, waits for this and then makes a retry that fell due in the exposure before it.
    private Task _coolerRetry = Task.CompletedTask;
    private int _coolerRetrying;

    /// <summary>The catalog tag of a light or dark whose sensor had warmed up from its set-point.</summary>
    internal const string WarmSensorTag = "warm sensor";

    public bool CoolerCommandedOn {
        get { lock (_gate) { return _coolerResponse.Commanded; } }
    }

    // Caller holds the gate: a sequencer Warm Camera is running.
    private bool SequencerWarmingLocked => _sequencerCoolingActive && _coolingTargetC == WarmCameraTargetC;

    /// <summary>The caller owns the camera and is about to expose: finish a cooler retry in progress and make
    /// one that is due (frames can follow each other with no status read between them).</summary>
    private async Task FinishCoolerRetryAsync(CancellationToken ct) {
        await Volatile.Read(ref _coolerRetry).WaitAsync(ct).ConfigureAwait(false);
        bool due;
        lock (_gate) {
            due = _coolerResponse.RetryDue;
        }
        if (due) {
            await SwitchCoolerOnAgainAsync(retry: true).ConfigureAwait(false);
        }
    }

    /// <summary>Abort the exposure in hand, then give the camera its cooler setting again: the abort may
    /// have stopped the cooler. The caller still owns the capture, so no new exposure is running.</summary>
    private async Task AbortKeepingCoolerAsync(ICameraDevice client) {
        if (TryAbortQuietly(client)) {
            await SwitchCoolerOnAgainAsync().ConfigureAwait(false);
        }
    }

    /// <summary>The cooler stopped by itself: switch it on again, unless a capture is running.</summary>
    private async Task RetryCoolerAsync() {
        if (Interlocked.CompareExchange(ref _coolerRetrying, 1, 0) != 0) {
            return;
        }
        var done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _ = Interlocked.Exchange(ref _coolerRetry, done.Task);
        try {
            if (Volatile.Read(ref _captureInFlight) == 0) {
                await SwitchCoolerOnAgainAsync(retry: true).ConfigureAwait(false);
            }
        } finally {
            done.SetResult();
            Interlocked.Exchange(ref _coolerRetrying, 0);
        }
    }

    /// <summary>Fan, set-point and cooler-on again, as last commanded. Nothing is sent when the cooler was
    /// switched off meanwhile, or when its fan cannot be started (#1076).</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort cooler write on a capture's abort path or a background task: a driver or HTTP failure is logged, and the watch tries again or warns. CA1031's log-and-recover boundary applies.")]
    private async Task SwitchCoolerOnAgainAsync(bool retry = false) {
        ICameraDevice? client;
        CameraStateDto runtime;
        lock (_gate) {
            client = _lifecycle.Live;
            runtime = _runtime;
            if (client is null || !_coolerResponse.Commanded) {
                return;
            }
            if (retry) {
                _coolerResponse.SwitchedOnAgain(_clock()); // counts whether or not it works
            } else {
                _coolerResponse.Aborted(_clock());
            }
        }
        try {
            if (await SyncCoolingFanAsync(cooling: true).ConfigureAwait(false) is not null) {
                return;
            }
            var (sent, target) = await Task.Run(() => WriteCoolerAgain(client), CancellationToken.None).ConfigureAwait(false);
            if (sent && retry) {
                LogCoolerSwitchedOnAgain(runtime.CoolerOn ? "at no power" : "off", runtime.CcdTemperature, target);
            }
        } catch (Exception ex) {
            LogCoolerSwitchOnAgainFailed(ex);
        }
        RefreshCacheOnce();
    }

    private (bool Sent, double? TargetC) WriteCoolerAgain(ICameraDevice client) {
        // The write gate orders this against every other cooler write: an off (the user, Warm Camera, End
        // Night, Emergency Stop) or a new set-point that came first is what counts.
        lock (_coolerWriteGate) {
            double? target;
            lock (_gate) {
                if (!_coolerResponse.Commanded || !_lifecycle.IsLive(client)) {
                    return (false, null);
                }
                target = _coolerResponse.TargetC;
            }
            if (target is double t) {
                client.SetCCDTemperature = t;
            }
            client.CoolerOn = true;
            return (true, target);
        }
    }

    // How long a plan's light waits before the plan's triggers and conditions are asked again.
    internal static readonly TimeSpan ColdSensorSlice = TimeSpan.FromSeconds(30);

    /// <summary>The <see cref="ApplicationStatus.Source"/> of the wait's reports. An empty one says that it is over.</summary>
    internal const string ColdSensorWaitSource = "ColdSensorWait";

    // One wait for a cold sensor, kept between the slices of a plan's light. Guarded by _gate.
    private sealed class ColdSensorWait(int drop, double targetC, double distance, DateTimeOffset nowUtc) {
        public int Drop { get; } = drop;
        public double TargetC { get; } = targetC;
        public CoolingStall Stall { get; } = new(distance);
        public DateTimeOffset PolledUtc { get; set; } = nowUtc;
    }

    private ColdSensorWait? _coldWait;

    // Caller holds the gate. A new drop, a cooler reported dead (the user pressed Resume since) and a wait that was left
    // for a minute (a pause, a flip) start again: the readings of the old wait say nothing about the sensor now.
    private bool ColdWaitGoesOnLocked() =>
        _coldWait is { } wait && _coolerResponse.Dropped && wait.Drop == _coolerResponse.Drops
        && !_coolerResponse.NotResponding && _clock() - wait.PolledUtc <= TimeSpan.FromMinutes(1);

    public Task<bool> WaitForColdSensor(string imageType, CancellationToken token, IProgress<ApplicationStatus>? progress) =>
        HoldForColdSensorAsync(imageType, ColdSensorSlice, progress, token);

    /// <summary>
    /// Holds a plan's light or dark (anything filed as one) after a cooler that worked has stopped
    /// (<see cref="CoolerResponseWatch.Dropped"/>). Reached, progress and giving up are judged as in
    /// <see cref="CoolCamera"/>. A cooler that does not come back, or a sensor that stays warm with power to
    /// spare, pauses the run (<see cref="CoolerStoppedException"/>), and Resume waits again. A cooler that runs
    /// at full power and gets no colder is a warm night: the plan goes on. A cooler that is switched off or
    /// given a new set-point meanwhile holds nothing up.
    /// <para>It returns after <paramref name="slice"/> at the latest, and the next call goes on with what this one
    /// learned. False when the frame can start and no time was spent here. While the status reads show a
    /// cooler that works, the camera is not asked again for each frame.</para>
    /// </summary>
    private async Task<bool> HoldForColdSensorAsync(string imageType, TimeSpan slice, IProgress<ApplicationStatus>? progress, CancellationToken ct) {
        if (MapFrameType(imageType) is not (FrameType.Light or FrameType.Dark)) {
            return false;
        }
        var waited = TimeSpan.Zero;
        bool shown, inDoubt;
        lock (_gate) {
            shown = _coldWait is not null;
            inDoubt = _coolerResponse.InDoubt(_clock());
        }
        bool Over() {
            if (shown) {
                progress?.Report(new ApplicationStatus { Source = ColdSensorWaitSource });
            }
            return waited > TimeSpan.Zero;
        }
        if (!inDoubt) {
            lock (_gate) {
                _coldWait = null;
            }
            return Over();
        }
        if (await ReadCoolingTelemetryAsync().ConfigureAwait(false) is not { } now) {
            return false; // the capture itself reports a missing camera
        }
        var stopped = false;
        lock (_gate) {
            if (!ColdWaitGoesOnLocked()) {
                _coldWait = null;
                stopped = !_sequencerCoolingActive
                    && _coolerResponse.StoppedBeforeExposure(now.CoolerOn, now.CoolerPowerPct, now.Temperature, _runtime.CoolerSetpointC);
            }
        }
        if (stopped) {
            await RetryCoolerAsync().ConfigureAwait(false);
        }
        while (true) {
            double target;
            var started = false;
            bool warmNight, givesUp;
            lock (_gate) {
                if (!_coolerResponse.Dropped || _sequencerCoolingActive || (_coolerResponse.TargetC ?? _runtime.CoolerSetpointC) is not double t) {
                    _coldWait = null;
                    return Over();
                }
                target = t;
                if (now.CoolerOn != false && Reached(now.Temperature, target, cooling: true)) {
                    _coolerResponse.EndDrop();
                    _coldWait = null;
                    return Over();
                }
                if (_coolerResponse.NotResponding) {
                    _coldWait = null;
                    throw new CoolerStoppedException(CoolerStoppedText);
                }
                var distance = Distance(now.Temperature, target);
                if (_coldWait is not { } wait || wait.Drop != _coolerResponse.Drops || wait.TargetC != target) {
                    _coldWait = wait = new ColdSensorWait(_coolerResponse.Drops, target, distance, _clock());
                    started = true;
                } else if (waited > TimeSpan.Zero) {
                    wait.Stall.Poll(distance, Saturated(now.CoolerPowerPct, cooling: true),
                        CoolerResponseWatch.Runs(now.CoolerOn, now.CoolerPowerPct, now.Temperature, target));
                    wait.PolledUtc = _clock();
                }
                warmNight = wait.Stall.AtFullPower || (wait.Stall.WithHeadroom && distance <= AtTargetToleranceC);
                givesUp = !warmNight && wait.Stall.WithHeadroom;
                if (warmNight) {
                    _coolerResponse.EndDrop();
                }
                if (warmNight || givesUp) {
                    _coldWait = null;
                }
            }
            if (started) {
                LogWaitingForColdSensor(now.Temperature, target);
            }
            if (warmNight) {
                LogColdSensorGoesOn(now.Temperature, target);
                return Over();
            }
            if (givesUp) {
                throw new CoolerStoppedException(string.Create(CultureInfo.InvariantCulture,
                    $"The camera's cooler stopped, and the sensor is still at {now.Temperature:0.#} °C (set-point {target:0.#} °C) after Ara switched it on again. Check the camera's 12 V cable, then press Resume and Ara waits for it again. {GoOnWithoutCooling}"));
            }
            shown = true;
            progress?.Report(new ApplicationStatus {
                Source = ColdSensorWaitSource,
                Status = string.Create(CultureInfo.InvariantCulture, $"Waiting for the camera to cool to {target:0.#} °C again"),
            });
            if (waited >= slice) {
                return true;
            }
            await CoolingDelay(CoolingPollInterval, ct).ConfigureAwait(false);
            waited += CoolingPollInterval;
            if (await ReadCoolingTelemetryAsync().ConfigureAwait(false) is not { } next) {
                return true; // the capture itself reports a missing camera
            }
            now = next;
        }
    }

    // The frame is kept, but says so: a cooler that stops in an exposure is only switched on again after it.
    private string[] WarmSensorTags(Guid frameId, FrameType frameType, double? sensorC, double? setpointC) {
        lock (_gate) {
            if (frameType is not (FrameType.Light or FrameType.Dark) || !_coolerResponse.HasWarmed(sensorC, setpointC)) {
                return [];
            }
        }
        LogFrameWarmSensor(frameId, sensorC, setpointC);
        return [WarmSensorTag];
    }

    /// <summary>What a run paused for a dead cooler tells the user.</summary>
    internal const string CoolerStoppedText =
        "The camera's cooler is not cooling. Check the camera's 12 V cable, then press Resume and Ara switches the cooler on again. "
        + GoOnWithoutCooling;

    private const string GoOnWithoutCooling = "To go on without cooling, switch the cooler off first.";

    [LoggerMessage(Level = LogLevel.Information, Message = "Camera cooler switched {State}, set-point {TargetC} °C")]
    private partial void LogCoolerSet(string state, double? targetC);

    [LoggerMessage(Level = LogLevel.Information, Message = "Camera exposure abort sent")]
    private partial void LogExposureAbortSent();

    [LoggerMessage(Level = LogLevel.Warning, Message = "The camera's cooler stopped by itself (it reads {Reading}, sensor at {ActualC} °C): switched on again at {TargetC} °C")]
    private partial void LogCoolerSwitchedOnAgain(string reading, double? actualC, double? targetC);

    [LoggerMessage(Level = LogLevel.Warning, Message = "The camera's cooler could not be switched on again")]
    private partial void LogCoolerSwitchOnAgainFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Frame {FrameId} ended with a warm sensor ({ActualC} °C, set-point {TargetC} °C): tagged '" + WarmSensorTag + "'")]
    private partial void LogFrameWarmSensor(Guid frameId, double? actualC, double? targetC);

    [LoggerMessage(Level = LogLevel.Information, Message = "The next frame waits for the sensor: {ActualC} °C after the cooler stopped, set-point {TargetC} °C")]
    private partial void LogWaitingForColdSensor(double actualC, double targetC);

    [LoggerMessage(Level = LogLevel.Warning, Message = "The sensor gets no colder than {ActualC} °C (set-point {TargetC} °C) with the cooler running; the plan goes on")]
    private partial void LogColdSensorGoesOn(double actualC, double targetC);
}
