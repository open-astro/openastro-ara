#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Diagnostics.CodeAnalysis;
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

    internal async Task<int> SetGuideCameraBinningAsync(int binning, CancellationToken ct) =>
        await RequireConnectedGuider().SetCameraBinningAsync(binning, ct).ConfigureAwait(false) ?? 1;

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
    /// A part it does not say is left out.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The darks the guider has are advisory: a guider that does not say it is one Ara knows nothing about.")]
    internal async Task<GuideDarksFacts?> GuideDarksFactsAsync(CancellationToken ct) {
        if (ConnectedGuiderOrNull() is not { } guider) {
            return null;
        }
        var binning = await guider.GetCameraBinningAsync(ct).ConfigureAwait(false) ?? 1;
        var exposures = await guider.GetExposureDurationsAsync(ct).ConfigureAwait(false);
        GuideDarksLibrary? library = null;
        try {
            var s = await guider.GetCalibrationFilesStatusAsync(ct).WaitAsync(DarkFactsTimeout, ct).ConfigureAwait(false);
            library = new GuideDarksLibrary(s.DarkLibraryPath, s.DarkLibraryExists, s.DarkLibraryCompatible, s.DarkLibraryLoaded, s.DefectMapLoaded,
                s.DarkCountLoaded ?? 0, LoadedExposureMs(s.DarkMinExposureSecondsLoaded, s.DarkMaxExposureSecondsLoaded),
                LoadedExposureMs(s.DarkMaxExposureSecondsLoaded, s.DarkMaxExposureSecondsLoaded));
        } catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested) {
            // left out
        }
        return new GuideDarksFacts(binning, exposures, library, KeepsCopies: false);
    }

    /// <summary>A loaded dark's exposure in ms. Guiders up to 2.2.0 put milliseconds in the seconds fields; a longest
    /// dark of 100 or more is such a value.</summary>
    internal static int LoadedExposureMs(double? value, double? longest) =>
        value is not double v ? 0 : (int)Math.Round(longest >= 100 ? v : v * 1000);

    /// <summary>Does the guider know <c>cancel_dark_build</c>? Asked while nothing builds, it answers "none was
    /// running".</summary>
    internal async Task<bool> CanCancelDarkBuildAsync(CancellationToken ct) =>
        await RequireConnectedGuider().CancelDarkBuildAsync(ct).ConfigureAwait(false) is not null;

    private const string DarkBuildOp = "guider.dark_library.build";

    /// <summary>A dark library build has the guide camera (<see cref="GuideDarksService"/>), between its calls too.</summary>
    public bool DarkBuildRunning {
        get {
            lock (_gate) {
                return _calibrationBuildInProgress && _calibrationBuildOp == DarkBuildOp;
            }
        }
    }

    /// <summary>Hold the calibration-build gate for a whole dark build, until the claim is disposed.</summary>
    internal IDisposable ClaimDarkBuild() {
        lock (_gate) {
            if (_calibrationBuildInProgress) {
                throw new CalibrationBuildInProgressException();
            }
            _calibrationBuildInProgress = true;
            _calibrationBuildKey = null;
            _calibrationBuildOp = DarkBuildOp;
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
