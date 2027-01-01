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
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>Guide darks (<see cref="GuideDarksService"/>): the guider-side steps, run through the same single
/// calibration-build gate as the §63.6 builds.</summary>
public sealed partial class GuiderService {

    /// <summary>Is the guider connected, and is it guiding (or calibrating, paused, star lost)?</summary>
    internal (bool Connected, bool Busy) GuideDarksGuiderState() {
        var guider = ConnectedGuiderOrNull();
        return (guider is not null, guider is not null && GuideCameraCustody.IsBusy(guider.State));
    }

    internal Task<double?> GuideCameraCoolerSetpointAsync(CancellationToken ct) =>
        ConnectedGuiderOrNull() is { } guider ? guider.GetCoolerSetpointAsync(ct) : Task.FromResult<double?>(null);

    internal async Task<int> SetGuideCameraBinningAsync(int binning, CancellationToken ct, bool quiet = false) =>
        await RequireConnectedGuider().SetCameraBinningAsync(binning, ct, notifyOnError: !quiet).ConfigureAwait(false)
            ?? throw new GuiderRpcException("get_camera_binning", PHD2Guider.NoAnswerCode, "the guider did not say the binning after the change.");

    /// <summary>The pause before the guider is asked again to take its noise reduction back. Settable for tests.</summary>
    internal TimeSpan NoiseReductionRetryDelay { get; set; } = TimeSpan.FromSeconds(1);

    /// <summary>Run <paramref name="capture"/> with the guider's noise reduction off, and put it back after it, however it
    /// ends. The filter spreads each hot pixel into the shape of a star, and the guider does not use it for darks. A guider
    /// that cannot say or change it captures as it is.</summary>
    internal async Task<T> WithoutNoiseReductionAsync<T>(Func<Task<T>> capture, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(capture);
        var guider = RequireConnectedGuider();
        var before = await guider.GetNoiseReductionAsync(ct).ConfigureAwait(false);
        if (before is null or PHD2Guider.NoNoiseReduction) {
            return await capture().ConfigureAwait(false);
        }
        try {
            if (!await guider.SetNoiseReductionAsync(PHD2Guider.NoNoiseReduction).ConfigureAwait(false)) {
                LogNoiseReductionStaysOn(before);
            }
            return await capture().ConfigureAwait(false);
        } finally {
            // The person may have saved another one meanwhile: the profile's choice comes first.
            var saved = ReadQuietly(() => _profileStore?.GetGuiderAdvancedSettings())?.NoiseReduction;
            var wanted = saved is not null && GuiderAdvancedSettingsMapping.NoiseReductionMethods.Contains(saved) ? saved : before;
            var restored = false;
            for (var attempt = 0; attempt < 3 && !restored; attempt++) {
                if (attempt > 0) {
                    await Task.Delay(NoiseReductionRetryDelay, CancellationToken.None).ConfigureAwait(false);
                }
                restored = await guider.SetNoiseReductionAsync(wanted).ConfigureAwait(false);
            }
            if (!restored) {
                LogNoiseReductionNotRestored(wanted);
            }
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: the guider did not turn its noise reduction ({Method}) off for the test frames")]
    private partial void LogNoiseReductionStaysOn(string method);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the guider did not take its noise reduction back. It should be {Method}")]
    private partial void LogNoiseReductionNotRestored(string method);

    /// <summary>Is the connected guider on this computer (so Ara can keep copies of its dark file)?</summary>
    internal async Task<bool> GuiderIsLocalAsync(CancellationToken ct) {
        var host = ConnectedGuiderOrNull()?.ConnectedHost;
        return host is not null && await IsLocalGuiderHostDecision(host, ct).ConfigureAwait(false);
    }

    /// <summary>The active Ara profile (a dark record belongs to the one its build started under).</summary>
    internal Guid? ActiveProfileId => _activeProfileIdResolver?.Invoke();

    internal Task<int?> GuideExposureNowAsync(CancellationToken ct) =>
        ConnectedGuiderOrNull() is { } guider ? guider.GetExposureMsAsync(ct) : Task.FromResult<int?>(null);

    internal Task SetGuideExposureNowAsync(int exposureMs, CancellationToken ct) =>
        RequireConnectedGuider().SetExposureMsAsync(exposureMs, ct);

    /// <summary>How long the guider gets for each answer about its darks: a page waits for them.</summary>
    private static readonly TimeSpan DarkFactsTimeout = TimeSpan.FromSeconds(5);

    /// <summary>What the guider says about its camera's binning, its exposures and its darks; null when none is connected.
    /// A part it does not say is left out, the binning too (its camera is not connected). No answer about the binning throws:
    /// darks of the wrong binning are no darks.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The darks the guider has are advisory: a guider that does not say it is one Ara knows nothing about.")]
    internal async Task<GuideDarksFacts?> GuideDarksFactsAsync(CancellationToken ct) {
        if (ConnectedGuiderOrNull() is not { } guider) {
            return null;
        }
        var binning = await guider.GetCameraBinningAsync(ct, noAnswerThrows: true).ConfigureAwait(false);
        var exposures = await guider.GetExposureDurationsAsync(ct).ConfigureAwait(false);
        GuideDarksLibrary? library = null;
        try {
            var s = await guider.GetCalibrationFilesStatusAsync(ct).WaitAsync(DarkFactsTimeout, ct).ConfigureAwait(false);
            library = new GuideDarksLibrary(s.DarkLibraryPath, s.DarkLibraryExists, s.DarkLibraryCompatible, s.DarkLibraryLoaded, s.DefectMapLoaded,
                s.DarkCountLoaded ?? 0, Ms(LoadedExposureSeconds(s.DarkMinExposureSecondsLoaded, s.DarkMaxExposureSecondsLoaded, guider.GuiderVersion)),
                Ms(LoadedExposureSeconds(s.DarkMaxExposureSecondsLoaded, s.DarkMaxExposureSecondsLoaded, guider.GuiderVersion)));
        } catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested) {
            // left out
        }
        return new GuideDarksFacts(binning, exposures, library, KeepsCopies: false);
    }

    private static int Ms(double? seconds) => (int)Math.Round((seconds ?? 0) * 1000);

    /// <summary>A loaded dark's exposure in seconds. Guiders before 3.0.0, and PHD2, put milliseconds in the seconds fields. The
    /// shortest exposure they offer is 10 ms, so a longest dark below 10 is in seconds: some test builds of 2.2.0 send that. Of a
    /// guider that does not say its version, 100 or more is milliseconds.</summary>
    internal static double? LoadedExposureSeconds(double? value, double? longest, string? guiderVersion) {
        var fewestMs = !int.TryParse(guiderVersion?.Split('.')[0], NumberStyles.None, CultureInfo.InvariantCulture, out var major) ? 100
            : major < 3 ? 10
            : double.PositiveInfinity;
        return longest >= fewestMs ? value / 1000 : value;
    }

    /// <summary>Does the guider know <c>cancel_dark_build</c>? It is asked by sending it, so this may run only while the caller
    /// holds the calibration-build gate (<see cref="ClaimDarkBuild"/>) and has no call to the guider under way: no other dark
    /// build and no defect map can run then, and a guider that knows the command answers "none was running". Without the gate
    /// it would end such a build.</summary>
    internal async Task<bool> CanCancelDarkBuildAsync(CancellationToken ct) =>
        await RequireConnectedGuider().CancelDarkBuildAsync(ct).ConfigureAwait(false) is not null;

    /// <summary>The guider says that it takes darks now, whoever asked for them. False also when it does not say.</summary>
    internal async Task<bool> GuiderTakesDarksAsync(CancellationToken ct) {
        if (ConnectedGuiderOrNull() is not { } guider) {
            return false;
        }
        try {
            return (await guider.GetDarkBuildProgressAsync(ct, (int)DarkFactsTimeout.TotalMilliseconds).ConfigureAwait(false)).Active;
        } catch (Exception ex) when (ex is GuiderRpcException or InvalidOperationException) {
            return false;
        }
    }

    /// <summary>The guider answers and says that it takes no darks, and no setup activity has the guide camera. A build goes
    /// on when the link to it drops.</summary>
    internal async Task<bool> NoDarkBuildOnGuiderAsync(CancellationToken ct) {
        if (ConnectedGuiderOrNull() is not { } guider || Custody.HeldReason(guider.State) is not null) {
            return false;
        }
        try {
            return !(await guider.GetDarkBuildProgressAsync(ct, (int)DarkFactsTimeout.TotalMilliseconds).ConfigureAwait(false)).Active;
        } catch (GuiderRpcException ex) {
            return ex.Code != PHD2Guider.NoAnswerCode; // it answered: a guider that does not say it
        } catch (InvalidOperationException) {
            return false; // the link dropped just now
        }
    }

    private const string DarkBuildOp = "guider.dark_library.build", DarksPutBackOp = "guider.dark_library.put_back",
        DefectMapOp = "guider.defect_map.build";

    /// <summary>A dark library build has the guide camera (<see cref="GuideDarksService"/>), between its calls too, or Ara puts
    /// back what one changed (<see cref="DarksPutBackRunning"/>).</summary>
    public bool DarkBuildRunning {
        get {
            lock (_gate) {
                return _calibrationBuildInProgress && _calibrationBuildOp is DarkBuildOp or DarksPutBackOp;
            }
        }
    }

    public bool DarksPutBackRunning {
        get {
            lock (_gate) {
                return _calibrationBuildInProgress && _calibrationBuildOp == DarksPutBackOp;
            }
        }
    }

    /// <summary>Hold the calibration-build gate for a whole dark build, until the claim is disposed.</summary>
    internal IDisposable ClaimDarkBuild(bool puttingBack = false) {
        lock (_gate) {
            if (_calibrationBuildInProgress) {
                throw new CalibrationBuildInProgressException();
            }
            _calibrationBuildInProgress = true;
            _calibrationBuildKey = null;
            _calibrationBuildOp = puttingBack ? DarksPutBackOp : DarkBuildOp;
            _buildPollWarned = false;
        }
        return new DarkBuildClaim(this);
    }

    private sealed class DarkBuildClaim(GuiderService owner) : IDisposable {
        private int _released;
        public void Dispose() {
            if (Interlocked.Exchange(ref _released, 1) == 0) {
                lock (owner._gate) {
                    owner.ReleaseCalibrationGateLocked();
                }
            }
        }
    }

    internal Task PublishCalibrationEventAsync(WsEvent type, JsonObject payload) => EmitCalibrationEventAsync(type, payload);

    /// <summary>How often a stop is sent again while the guider still builds: one that arrives before the guider has begun
    /// the build finds none.</summary>
    private static readonly TimeSpan CancelRepeat = TimeSpan.FromSeconds(1);

    /// <summary>One dark library call, waited for, its progress told on <paramref name="onFrame"/>. The caller holds the
    /// gate (<see cref="ClaimDarkBuild"/>).</summary>
    [SuppressMessage("Reliability", "CA2025:Ensure tasks using IDisposable instances complete before the instances are disposed",
        Justification = "The progress poll is cancelled and awaited (StopProgressPollAsync) in the finally before the source is disposed.")]
    internal async Task<GuideDarksBuilt> BuildGuideDarksAsync(GuideDarksCall call, Action<GuideDarksFrame> onFrame, CancellationToken ct) {
        var guider = RequireConnectedGuider();
        // Shutdown ends the poll too.
        var pollCts = CancellationTokenSource.CreateLinkedTokenSource(_shutdownCts.Token);
        var pollTask = Task.CompletedTask;
        try {
            LogDarkLibraryBuildStarted(call.Frames, call.Clear);
            pollTask = PollBuildProgressAsync(guider, DarkLibraryProgressEvent, p => {
                onFrame(new GuideDarksFrame(p.ExposureIndex, p.ExposureMs, p.Frame, p.FrameCount));
                return Task.CompletedTask;
            }, pollCts.Token);
            // The call takes no token once it is sent: only cancel_dark_build ends it early.
            var build = guider.BuildDarkLibraryAsync(call.Frames, call.MinMs, call.MaxMs, call.Clear, call.Notes, call.LoadAfter, CancellationToken.None);
            if (call.CanCancel) {
                await CancelWhenAskedAsync(guider, build, ct).ConfigureAwait(false);
            }
            var result = await build.ConfigureAwait(false);
            return new GuideDarksBuilt(result.DarkLibraryPath, result.ProfileId, result.ExposuresMs ?? []);
        } catch (GuiderRpcException ex) when (ct.IsCancellationRequested && ex.Message.Contains(PHD2Guider.DarkBuildCancelledText, StringComparison.Ordinal)) {
            throw new OperationCanceledException(ex.Message, ex, ct);
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            LogDarkLibraryBuildFailed(ex);
            throw;
        } finally {
            // Drained before the caller tells how the build ended, so no late progress can follow that.
            await StopProgressPollAsync(pollCts, pollTask).ConfigureAwait(false);
            pollCts.Dispose();
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A stop that did not get through is sent again; the build's own call reports how it ended.")]
    private static async Task CancelWhenAskedAsync(PHD2Guider guider, Task build, CancellationToken ct) {
        var asked = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var registration = ct.Register(() => asked.TrySetResult());
        await Task.WhenAny(build, asked.Task).ConfigureAwait(false);
        while (!build.IsCompleted) {
            try {
                await guider.CancelDarkBuildAsync(CancellationToken.None).ConfigureAwait(false);
            } catch (Exception) {
                // sent again below
            }
            await Task.WhenAny(build, Task.Delay(CancelRepeat, CancellationToken.None)).ConfigureAwait(false);
        }
    }
}
