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
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Profile;
using OpenAstroAra.Server.Contracts;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.IO;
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

    public Task<double?> CoolerSetpointAsync(CancellationToken ct) => _guider.GuideCameraCoolerSetpointAsync(ct);

    public Task<int> BinningAsync(CancellationToken ct) => _guider.GuideCameraBinningAsync(ct);

    public Task<int> SetBinningAsync(int binning, CancellationToken ct) => _guider.SetGuideCameraBinningAsync(binning, ct);

    public string CoverKind() {
        // Only the main optics' cover is known to Ara: it covers the guide camera only through an off-axis guider.
        if (!GuiderSettings.UsesGuideCameraRotator(_store.GetPhd2Settings()?.GuiderSetupType)) {
            return "ask";
        }
        var flat = _flat.GetAsync(CancellationToken.None).GetAwaiter().GetResult();
        return flat is { State: EquipmentConnectionState.Connected, Runtime.HasCover: true } ? "device" : "ask";
    }

    public async Task<bool> SetCoverAsync(bool open, CancellationToken ct) {
        await _flat.ApplyFlatPanelAsync(new FlatPanelRequestDto(OpenCover: open, LightOn: open ? null : false), idempotencyKey: null, ct)
            .ConfigureAwait(false);
        var until = DateTimeOffset.UtcNow + CoverTimeout;
        while (DateTimeOffset.UtcNow < until) {
            await Task.Delay(TimeSpan.FromSeconds(1), ct).ConfigureAwait(false);
            var state = (await _flat.GetAsync(ct).ConfigureAwait(false))?.Runtime;
            if (state is not null && state.State != "cover_moving" && state.CoverOpen == open && !(open is false && state.LightOn)) {
                return true;
            }
        }
        return false;
    }

    public async Task<GuideDarksLightSample> LightSampleAsync(int shortMs, int longMs, CancellationToken ct) {
        IGuideCapture capture = _guider;
        using var stopped = CancellationTokenSource.CreateLinkedTokenSource(ct);
        // ADR 0016: the test frames ask the custody module, and never take the camera from a running activity.
        var claim = await capture.TakeCameraIfFreeAsync(CameraUse.GuideDarks, _ => stopped.CancelAsync(), ct).ConfigureAwait(false);
        var workDir = Path.Combine(Path.GetTempPath(), "ara-guide-darks-" + Guid.NewGuid().ToString("N"));
        try {
            Directory.CreateDirectory(workDir);
            var link = capture.ConnectedLink();
            var (shortPixels, _, _) = await FrameAsync(link, shortMs, workDir, stopped.Token).ConfigureAwait(false);
            var (longPixels, width, height) = await FrameAsync(link, longMs, workDir, stopped.Token).ConfigureAwait(false);
            var stars = StarDetector.Detect(longPixels, width, height,
                new StarDetectionParams { Sensitivity = 8.0, NoiseReduction = 0, IsAutoFocus = true }, CancellationToken.None).DetectedStars;
            return new GuideDarksLightSample(Mean(shortPixels), Mean(longPixels), stars);
        } finally {
            await claim.ReleaseAsync().ConfigureAwait(false);
            try { Directory.Delete(workDir, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }

    private async Task<(ushort[] Pixels, int Width, int Height)> FrameAsync(IGuideCaptureLink link, int exposureMs, string workDir, CancellationToken ct) {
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
        return _decoder.Decode(localPath);
    }

    internal static double Mean(ushort[] pixels) {
        ArgumentNullException.ThrowIfNull(pixels);
        if (pixels.Length == 0) {
            return 0;
        }
        long sum = 0;
        foreach (var p in pixels) {
            sum += p;
        }
        return (double)sum / pixels.Length;
    }

    public Task<string?> BuildAsync(int minMs, int maxMs, int frames, CancellationToken ct) =>
        _guider.BuildGuideDarksAsync(minMs, maxMs, frames, ct);

    /// <summary>The kept copy of the guider's dark file for one binning, beside it.</summary>
    internal static string CopyPath(string libraryPath, int binning) {
        var dir = Path.GetDirectoryName(libraryPath) ?? string.Empty;
        var name = Path.GetFileNameWithoutExtension(libraryPath);
        return Path.Combine(dir, name + "_ara_bin" + binning.ToString(CultureInfo.InvariantCulture) + Path.GetExtension(libraryPath));
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A copy Ara cannot make (another computer, a file it may not read) only means that binning's darks are not kept.")]
    public async Task<bool> KeepCopyAsync(string libraryPath, int binning) {
        try {
            if (!await _guider.GuiderIsLocalAsync(CancellationToken.None).ConfigureAwait(false) || !File.Exists(libraryPath)) {
                return false;
            }
            File.Copy(libraryPath, CopyPath(libraryPath, binning), overwrite: true);
            return true;
        } catch (Exception) {
            return false;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A copy Ara cannot put back means the switch waits for a build, never a daemon fault.")]
    public async Task<bool> PutCopyInPlaceAsync(string libraryPath, int binning) {
        try {
            var copy = CopyPath(libraryPath, binning);
            if (!await _guider.GuiderIsLocalAsync(CancellationToken.None).ConfigureAwait(false) || !File.Exists(copy)) {
                return false;
            }
            File.Copy(copy, libraryPath, overwrite: true);
            return true;
        } catch (Exception) {
            return false;
        }
    }
}
