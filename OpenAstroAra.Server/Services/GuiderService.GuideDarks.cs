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

    internal async Task<int> GuideCameraBinningAsync(CancellationToken ct) =>
        await RequireConnectedGuider().GetCameraBinningAsync(ct).ConfigureAwait(false) ?? 1;

    internal async Task<int> SetGuideCameraBinningAsync(int binning, CancellationToken ct) =>
        await RequireConnectedGuider().SetCameraBinningAsync(binning, ct).ConfigureAwait(false) ?? 1;

    /// <summary>Is the connected guider on this computer (so Ara can keep copies of its dark file)?</summary>
    internal async Task<bool> GuiderIsLocalAsync(CancellationToken ct) {
        var host = ConnectedGuiderOrNull()?.ConnectedHost;
        return host is not null && await IsLocalGuiderHostDecision(host, ct).ConfigureAwait(false);
    }

    /// <summary>Build the guider's dark library over <paramref name="minMs"/>..<paramref name="maxMs"/> and load it,
    /// waiting for it. Holds the calibration-build gate (409 while another build runs) and sends the same WS events
    /// as a §63.6 build, so the build banner shows it.</summary>
    [SuppressMessage("Reliability", "CA2025:Ensure tasks using IDisposable instances complete before the instances are disposed",
        Justification = "The progress poll is cancelled and awaited (StopProgressPollAsync) in the finally before the source is disposed.")]
    internal async Task<string?> BuildGuideDarksAsync(int minMs, int maxMs, int frames, CancellationToken ct) {
        var guider = RequireConnectedGuider();
        ThrowIfOutOfStep("The guide dark build");
        const string op = "guider.guide_darks.build";
        lock (_gate) {
            if (ResolveBuildAdmission(_calibrationBuildInProgress, _calibrationBuildKey, _calibrationBuildOp, null, op) != BuildAdmission.Start) {
                throw new CalibrationBuildInProgressException();
            }
            _calibrationBuildInProgress = true;
            _calibrationBuildKey = null;
            _calibrationBuildOp = op;
        }
        var profileAtStart = _activeProfileIdResolver?.Invoke();
        var pollCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var pollTask = Task.CompletedTask;
        try {
            await EmitCalibrationEventAsync(DarkLibraryStartedEvent, new JsonObject {
                ["frame_count"] = frames,
                ["clear_existing"] = true,
                ["load_after"] = true,
            }).ConfigureAwait(false);
            pollTask = PollBuildProgressAsync(guider, DarkLibraryProgressEvent, pollCts.Token);
            var result = await guider.BuildDarkLibraryAsync(frames, minMs, maxMs, clearExisting: true,
                notes: "Ara guide darks", loadAfter: true, ct).ConfigureAwait(false);
            await StopProgressPollAsync(pollCts, pollTask).ConfigureAwait(false);
            await EmitCalibrationEventAsync(DarkLibraryCompleteEvent, new JsonObject {
                ["profile_id"] = result.ProfileId,
                ["dark_library_path"] = result.DarkLibraryPath,
                ["frame_count"] = result.FrameCount,
                ["exposure_count"] = result.ExposureCount,
            }).ConfigureAwait(false);
            RecordCalibrationBuilt(darkLibrary: true, profileAtStart);
            return result.DarkLibraryPath;
        } catch (Exception ex) when (ex is not OperationCanceledException) {
            await StopProgressPollAsync(pollCts, pollTask).ConfigureAwait(false);
            await EmitCalibrationEventAsync(DarkLibraryFailedEvent, new JsonObject { ["error"] = ex.Message }).ConfigureAwait(false);
            throw;
        } finally {
            await StopProgressPollAsync(pollCts, pollTask).ConfigureAwait(false);
            pollCts.Dispose();
            lock (_gate) {
                ReleaseCalibrationGateLocked();
            }
        }
    }
}
