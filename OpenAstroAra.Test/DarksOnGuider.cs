#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using Moq;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The guide darks service on a real <see cref="GuiderService"/> (the bench's fake guider at its other end),
    /// through the daemon's own rig. Only the light check is not taken: the fake guider makes no frames.</summary>
    internal static class DarksOnGuider {

        public static GuideDarksService Service(GuiderService guider, IProfileStore? store = null, TimeSpan? cameraRetry = null) {
            var rig = new Rig(new GuideDarksRig(guider, Mock.Of<IPolarAlignFrameFetcher>(), Mock.Of<IGuideFrameDecoder>(),
                Mock.Of<IFlatDeviceService>(), store ?? new InMemoryProfileStore()));
            return new GuideDarksService(rig, store) {
                PutBackRetry = TimeSpan.FromMilliseconds(100), CameraRetry = cameraRetry ?? TimeSpan.FromMinutes(1),
            };
        }

        private sealed class Rig(GuideDarksRig real) : IGuideDarksRig {
            public Task<GuideDarksTestFrames> LightSampleAsync(int shortMs, int longMs, CancellationToken ct) =>
                Task.FromResult(FakeGuideDarksRig.SmallCamera.Pair());

            public Phd2SettingsDto? Settings() => real.Settings();
            public Guid? ProfileId() => real.ProfileId();
            public bool GuiderConnected() => real.GuiderConnected();
            public bool GuiderBusy() => real.GuiderBusy();
            public void ThrowIfOutOfStep() => real.ThrowIfOutOfStep();
            public bool SharesMainOptics() => real.SharesMainOptics();
            public Task<double?> CoolerSetpointAsync(CancellationToken ct) => real.CoolerSetpointAsync(ct);
            public Task<GuideDarksFacts?> FactsAsync(CancellationToken ct) => real.FactsAsync(ct);
            public Task<int> SetBinningAsync(int binning, CancellationToken ct, bool quiet = false) => real.SetBinningAsync(binning, ct, quiet);
            public Task<int?> ExposureAsync(CancellationToken ct) => real.ExposureAsync(ct);
            public Task SetExposureAsync(int exposureMs, CancellationToken ct) => real.SetExposureAsync(exposureMs, ct);
            public string CoverKind() => real.CoverKind();
            public Task<bool> CoverOpenAsync(CancellationToken ct) => real.CoverOpenAsync(ct);
            public Task<bool> SetCoverAsync(bool open, CancellationToken ct) => real.SetCoverAsync(open, ct);
            public IDisposable ClaimBuild(bool puttingBack = false) => real.ClaimBuild(puttingBack);
            public Task<bool> CanCancelBuildAsync(CancellationToken ct) => real.CanCancelBuildAsync(ct);
            public Task<bool> GuiderTakesDarksAsync(CancellationToken ct) => real.GuiderTakesDarksAsync(ct);
            public Task<bool> GuiderFreeAsync(CancellationToken ct) => real.GuiderFreeAsync(ct);
            public Task<GuideDarksBuilt> BuildAsync(GuideDarksCall part, Action<GuideDarksFrame> onFrame, CancellationToken ct) => real.BuildAsync(part, onFrame, ct);
            public Task SetLoadedAsync(bool darks, bool defectMap, CancellationToken ct) => real.SetLoadedAsync(darks, defectMap, ct);
            public Task DeleteLibraryAsync(CancellationToken ct) => real.DeleteLibraryAsync(ct);
            public Task<bool> CopyAsync(string libraryPath, string source, string target) => real.CopyAsync(libraryPath, source, target);
            public bool HasCopy(string libraryPath, string name) => real.HasCopy(libraryPath, name);
            public IReadOnlyList<string> Copies(string libraryPath) => real.Copies(libraryPath);
            public Task RemoveCopyAsync(string libraryPath, string name) => real.RemoveCopyAsync(libraryPath, name);
            public Task PublishAsync(WsEvent type, JsonObject payload) => real.PublishAsync(type, payload);
        }
    }
}
