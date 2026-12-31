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
using OpenAstroAra.Profile;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>The daemon's guide-darks rig: the guider (binning, build, test frames through the custody module), the
/// flat device's cover when it sits in front of the guide camera (an off-axis guider shares the main optics), and
/// copies of the guider's dark file per binning when the guider runs on this computer.</summary>
public sealed class GuideDarksRig : IGuideDarksRig {

    /// <summary>How long a cover may take to close or open.</summary>
    internal static readonly TimeSpan CoverTimeout = TimeSpan.FromSeconds(90);

    private readonly GuiderService _guider;
    private readonly IPolarAlignFrameFetcher _fetcher;
    private readonly IGuideFrameDecoder _decoder;
    private readonly IFlatDeviceService _flat;
    private readonly IProfileStore _store;

    /// <summary>Where the last try said that Ara can keep copies (<see cref="CanKeepCopiesAsync"/>).</summary>
    private volatile string? _keepsCopiesAt;

    public GuideDarksRig(GuiderService guider, IPolarAlignFrameFetcher fetcher, IGuideFrameDecoder decoder,
            IFlatDeviceService flat, IProfileStore store) {
        _guider = guider ?? throw new ArgumentNullException(nameof(guider));
        _fetcher = fetcher ?? throw new ArgumentNullException(nameof(fetcher));
        _decoder = decoder ?? throw new ArgumentNullException(nameof(decoder));
        _flat = flat ?? throw new ArgumentNullException(nameof(flat));
        _store = store ?? throw new ArgumentNullException(nameof(store));
    }

    public Phd2SettingsDto? Settings() => _store.GetPhd2Settings();

    public bool GuiderConnected() => _guider.GuideDarksGuiderState().Connected;

    public bool GuiderBusy() => _guider.GuideDarksGuiderState().Busy;

    public Guid? ProfileId() => _guider.ActiveProfileId;

    public void ThrowIfOutOfStep() => _guider.ThrowIfOutOfStep("The guide dark build");

    public bool SharesMainOptics() => GuiderSettings.UsesGuideCameraRotator(_store.GetPhd2Settings()?.GuiderSetupType);

    public Task<double?> CoolerSetpointAsync(CancellationToken ct) => _guider.GuideCameraCoolerSetpointAsync(ct);

    public async Task<GuideDarksFacts?> FactsAsync(CancellationToken ct) {
        if (await _guider.GuideDarksFactsAsync(ct).ConfigureAwait(false) is not { } facts) {
            return null;
        }
        return facts with { KeepsCopies = facts.Library?.Path is { } path && await CanKeepCopiesAsync(path, ct).ConfigureAwait(false) };
    }

    public Task<int> SetBinningAsync(int binning, CancellationToken ct, bool quiet = false) => _guider.SetGuideCameraBinningAsync(binning, ct, quiet);

    public Task<int?> ExposureAsync(CancellationToken ct) => _guider.GuideExposureNowAsync(ct);

    public Task SetExposureAsync(int exposureMs, CancellationToken ct) => _guider.SetGuideExposureNowAsync(exposureMs, ct);

    public string CoverKind() {
        // Only the main optics' cover is known to Ara: it covers the guide camera only through an off-axis guider.
        if (!SharesMainOptics()) {
            return "ask";
        }
        var flat = _flat.GetAsync(CancellationToken.None).GetAwaiter().GetResult();
        return flat is { State: EquipmentConnectionState.Connected, Runtime.HasCover: true } ? "device" : "ask";
    }

    public async Task<bool> CoverOpenAsync(CancellationToken ct) {
        var until = DateTimeOffset.UtcNow + CoverTimeout;
        while (true) {
            var state = (await _flat.GetAsync(ct).ConfigureAwait(false))?.Runtime;
            if (state?.State != "cover_moving" || DateTimeOffset.UtcNow >= until) {
                return state is { CoverOpen: true } or { CoverStopped: true }; // one that a stop left part way covers nothing
            }
            await Task.Delay(TimeSpan.FromSeconds(1), ct).ConfigureAwait(false);
        }
    }

    public async Task<bool> SetCoverAsync(bool open, CancellationToken ct) {
        // #2500: a cover that was stopped while the darks were built stays where it is; the person is told that it is not open.
        if (open && (await _flat.GetAsync(ct).ConfigureAwait(false))?.Runtime.CoverStopped == true) {
            return false;
        }
        await _flat.ApplyFlatPanelAsync(new FlatPanelRequestDto(OpenCover: open, LightOn: open ? null : false), idempotencyKey: null, ct)
            .ConfigureAwait(false);
        var until = DateTimeOffset.UtcNow + CoverTimeout;
        var moved = false;
        while (DateTimeOffset.UtcNow < until) {
            await Task.Delay(TimeSpan.FromSeconds(1), ct).ConfigureAwait(false);
            var state = (await _flat.GetAsync(ct).ConfigureAwait(false))?.Runtime;
            if (state?.CoverStopped == true && moved) {
                return false;
            }
            moved |= state?.CoverStopped == false; // until the command shows, an earlier stop still does
            if (state is { CoverStopped: false } && state.State != "cover_moving" && state.CoverOpen == open && !(open is false && state.LightOn)) {
                return true;
            }
        }
        return false;
    }

    public async Task<GuideDarksTestFrames> LightSampleAsync(int shortMs, int longMs, CancellationToken ct) {
        IGuideCapture capture = _guider;
        using var stopped = CancellationTokenSource.CreateLinkedTokenSource(ct);
        // ADR 0016: the test frames ask the custody module, and never take the camera from a running activity.
        var claim = await capture.TakeCameraIfFreeAsync(CameraUse.GuideDarks, _ => stopped.CancelAsync(), ct).ConfigureAwait(false);
        var workDir = Path.Combine(Path.GetTempPath(), "ara-guide-darks-" + Guid.NewGuid().ToString("N"));
        try {
            Directory.CreateDirectory(workDir);
            var link = capture.ConnectedLink();
            // The guider takes no single frame while it loops, as it may after a start of guiding that failed (#2438).
            await link.StopLoopForCaptureAsync(TimeSpan.FromSeconds(10), stopped.Token).ConfigureAwait(false);
            return await _guider.WithoutNoiseReductionAsync(async () => {
                var (shortPixels, _, _, _) = await FrameAsync(link, shortMs, workDir, stopped.Token).ConfigureAwait(false);
                var (longPixels, width, height, eightBit) = await FrameAsync(link, longMs, workDir, stopped.Token).ConfigureAwait(false);
                return new GuideDarksTestFrames(shortPixels, longPixels, width, height, eightBit);
            }, stopped.Token).ConfigureAwait(false);
        } finally {
            await claim.ReleaseAsync().ConfigureAwait(false);
            try { Directory.Delete(workDir, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }

    private async Task<(ushort[] Pixels, int Width, int Height, bool EightBit)> FrameAsync(IGuideCaptureLink link, int exposureMs, string workDir, CancellationToken ct) {
        await link.WaitForCaptureIdleAsync(ct).ConfigureAwait(false);
        var done = new TaskCompletionSource<SingleFrameCompleteEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
        var asked = 0;
        using var subscription = link.OnFrameComplete(e => {
            if (Volatile.Read(ref asked) == 1) {
                done.TrySetResult(e);
            }
        });
        Volatile.Write(ref asked, 1);
        await link.CaptureFrameAsync(exposureMs, binning: null, ct).ConfigureAwait(false);
        var completed = await done.Task.WaitAsync(TimeSpan.FromMilliseconds(exposureMs) + TimeSpan.FromSeconds(30), ct).ConfigureAwait(false);
        var filename = Path.GetFileName(completed.Filename ?? completed.Path ?? "");
        if (!completed.Success || string.IsNullOrEmpty(filename) || string.IsNullOrEmpty(link.Host)) {
            throw new InvalidOperationException(completed.Error ?? "the guider saved no test frame");
        }
        var localPath = Path.Combine(workDir, filename);
        await _fetcher.FetchAsync(link.Host, link.RpcPort, filename, localPath, ct).ConfigureAwait(false);
        var (pixels, width, height) = _decoder.Decode(localPath);
        return (pixels, width, height, _decoder.IsEightBit(localPath));
    }

    public IDisposable ClaimBuild(bool puttingBack = false) => _guider.ClaimDarkBuild(puttingBack);

    public Task<bool> CanCancelBuildAsync(CancellationToken ct) => _guider.CanCancelDarkBuildAsync(ct);

    public Task<bool> GuiderTakesDarksAsync(CancellationToken ct) => _guider.GuiderTakesDarksAsync(ct);

    public Task<bool> GuiderFreeAsync(CancellationToken ct) => _guider.NoDarkBuildOnGuiderAsync(ct);

    public Task<GuideDarksBuilt> BuildAsync(GuideDarksCall part, Action<GuideDarksFrame> onFrame, CancellationToken ct) =>
        _guider.BuildGuideDarksAsync(part, onFrame, ct);

    public async Task SetLoadedAsync(bool darks, bool defectMap, CancellationToken ct) {
        if (darks || !defectMap) {
            await _guider.SetDarkLibraryEnabledAsync(darks, ct).ConfigureAwait(false);
        } else {
            await _guider.SetDefectMapEnabledAsync(enabled: true, ct).ConfigureAwait(false);
        }
    }

    public Task DeleteLibraryAsync(CancellationToken ct) =>
        _guider.DeleteCalibrationFilesAsync(deleteDarkLibrary: true, deleteDefectMap: false, ct);

    public Task PublishAsync(WsEvent type, JsonObject payload) => _guider.PublishCalibrationEventAsync(type, payload);

    /// <summary>The guider's dark file, or a named copy beside it (<see cref="GuideDarksRules.BinningCopy"/>).</summary>
    internal static string CopyPath(string libraryPath, string name) {
        if (name == GuideDarksRules.GuiderFile) {
            return libraryPath;
        }
        var dir = Path.GetDirectoryName(libraryPath) ?? string.Empty;
        return Path.Combine(dir, Path.GetFileNameWithoutExtension(libraryPath) + "_ara_" + name + Path.GetExtension(libraryPath));
    }

    /// <summary>Can Ara keep files beside the guider's dark file? Not when the guider runs on another computer, and not when
    /// it runs as another user, as the packages set it up: its folder is then closed to Ara. Only trying says so, and a yes
    /// holds until a copy fails: this is asked at every read of the darks.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Any fault of the try says that Ara cannot.")]
    private async Task<bool> CanKeepCopiesAsync(string libraryPath, CancellationToken ct) {
        if (!await _guider.GuiderIsLocalAsync(ct).ConfigureAwait(false)) {
            return false;
        }
        try {
            // The guider's own file is written in place when a copy goes back: the try without one says nothing of it.
            var hasOwn = File.Exists(libraryPath);
            var place = (hasOwn ? "file " : "folder ") + libraryPath;
            if (_keepsCopiesAt == place) {
                return true;
            }
            if (hasOwn) {
                await using var own = new FileStream(libraryPath, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite).ConfigureAwait(false);
            }
            var tried = CopyPath(libraryPath, "try");
            await File.WriteAllBytesAsync(tried, [], ct).ConfigureAwait(false);
            File.Delete(tried);
            _keepsCopiesAt = place;
            return true;
        } catch (Exception) {
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A copy Ara cannot make is answered with false: the build or the switch then does without it.")]
    public async Task<bool> CopyAsync(string libraryPath, string source, string target) {
        var sourcePath = CopyPath(libraryPath, source);
        var targetPath = CopyPath(libraryPath, target);
        try {
            if (!File.Exists(sourcePath)) {
                return false;
            }
            // Ara or the computer can end in the middle of this. A copy gets its name only once it is whole; the guider's own file
            // is written in place.
            var written = target == GuideDarksRules.GuiderFile ? targetPath : UnfinishedCopy(libraryPath);
            File.Copy(sourcePath, written, overwrite: true);
            using (var file = File.OpenHandle(written, FileMode.Open, FileAccess.Write, FileShare.ReadWrite)) {
                RandomAccess.FlushToDisk(file);
            }
            if (written != targetPath) {
                File.Move(written, targetPath, overwrite: true);
            }
            return true;
        } catch (Exception) {
            _keepsCopiesAt = null; // the next read tries again
            if (target != GuideDarksRules.GuiderFile) {
                await RemoveCopyAsync(libraryPath, target).ConfigureAwait(false); // half a copy is no copy
            }
            return false;
        }
    }

    /// <summary>One name for every copy that is being made, so that no more than one is ever left behind. <see cref="Copies"/>
    /// does not list it.</summary>
    internal static string UnfinishedCopy(string libraryPath) => CopyPath(libraryPath, "copy") + ".tmp";

    public bool HasCopy(string libraryPath, string name) => File.Exists(CopyPath(libraryPath, name));

    public IReadOnlyList<string> Copies(string libraryPath) {
        var own = CopyPath(libraryPath, string.Empty); // …_ara_.fit
        var (start, extension) = (Path.GetFileNameWithoutExtension(own), Path.GetExtension(own));
        try {
            return Directory.EnumerateFiles(Path.GetDirectoryName(libraryPath) ?? string.Empty, start + "*" + extension)
                .Select(f => Path.GetFileNameWithoutExtension(f)[start.Length..]).ToList();
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException) {
            return [];
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A copy that stays behind only takes space: the next build writes over it.")]
    public Task RemoveCopyAsync(string libraryPath, string name) {
        try {
            if (name != GuideDarksRules.GuiderFile) {
                File.Delete(UnfinishedCopy(libraryPath));
                File.Delete(CopyPath(libraryPath, name));
            }
        } catch (Exception) {
            // see the justification
        }
        return Task.CompletedTask;
    }
}
