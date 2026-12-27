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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>A guide-darks rig that holds darks as openastro-guider does: one file per profile, written at the end of each
    /// call; darks in use in memory; darks of one frame size only. It stands in for a guider that knows
    /// <c>cancel_dark_build</c> (<see cref="KnowsCancel"/>) or for 3.1.0, whose replacing call drops the darks in use at its
    /// start and which finishes the call it is in.</summary>
    internal sealed class FakeGuideDarksRig : IGuideDarksRig {

        /// <summary>Darks by exposure (ms), each with a mark that says when it was taken.</summary>
        public sealed record Darks(int Binning, IReadOnlyDictionary<int, string> ByMs) {
            public override string ToString() => $"bin{Binning} " + string.Join(' ', ByMs.OrderBy(d => d.Key).Select(d => $"{d.Key}:{d.Value}"));
        }

        // Hot pixels and all, and small, so that each test stays quick.
        public static readonly GuideCameraFrames SmallCamera = new() { Width = 320, Height = 240 };

        /// <summary>The guider's file for the guider profile it has open: <see cref="OpenOther"/> opens another.</summary>
        public string LibraryPath = "/darks/PHD2_dark_lib_1.fit";

        public readonly List<string> Calls = [];
        public readonly List<(string Type, JsonObject Payload)> Events = [];
        public ConcurrentDictionary<string, Darks> Files = [];

        public Phd2SettingsDto? Profile = ProfileSettings();
        public Guid Active = Guid.NewGuid();
        /// <summary>The link to the guider. The copies beside its file need none.</summary>
        public volatile bool Connected = true;
        /// <summary>The guider goes on with a build whose link dropped.</summary>
        public volatile bool StillBuilds;
        public bool Busy;
        public bool OffAxis;
        public double? Setpoint;
        public int Binning = 1;
        public int MaxBinning = 2;
        public int Exposure = 1000;
        public string Cover = "ask";
        public bool CoverMoves = true;
        public bool CoverIsOpen = true;
        public GuideDarksTestFrames Frames = SmallCamera.Pair();
        public bool KeepsCopies = true;
        public bool CopiesWork = true;
        public bool KnowsCancel = true;
        public bool SaysItsDarks = true;
        /// <summary>The guider is connected and gives no answer about its binning.</summary>
        public bool Silent;
        /// <summary>The guider answers that its camera is not connected when it is asked for the binning.</summary>
        public volatile bool CameraOff;
        public bool DefectMapInUse;
        public IReadOnlyList<int> Exposures = GuideDarksRules.GuiderExposuresMs;
        public string Mark = "new";
        public bool Claimed;

        /// <summary>The darks in use; null when none.</summary>
        public Darks? InUse;

        /// <summary>Runs while the cover moves (open or close).</summary>
        public Func<bool, Task>? OnCover;

        /// <summary>Runs while the guider changes its binning.</summary>
        public Func<Task>? OnBinning;

        /// <summary>Runs while the guider takes its darks in use, or out of use.</summary>
        public Action? OnLoad;

        /// <summary>Runs once, after the copies are listed and before the caller has the list.</summary>
        public Action? OnCopies;

        /// <summary>Runs just before the guide camera is claimed.</summary>
        public Action? OnClaim;

        /// <summary>Another Ara profile is opened, and the guider profile that goes with it, with its own files.</summary>
        public void OpenOther(Guid profile, string libraryPath, ConcurrentDictionary<string, Darks> files, int binning) {
            (Active, LibraryPath, Files, Binning) = (profile, libraryPath, files, binning);
            InUse = File is { } file && file.Binning == Binning ? file : null;
        }

        /// <summary>Runs while the guider takes an exposure (ms).</summary>
        public Func<int, Task>? OnExposure;

        // 3.76 µm at 2000 mm: 0.39″/px, so Ara may bin 2×2.
        public static Phd2SettingsDto ProfileSettings(int focal = 2000, int gain = 50) =>
            new("localhost", 4400, "", false, 0, 0, 0, 0, 0,
                GuideFocalLength: focal, GuidePixelSize: 3.76, GuiderCamera: "Alpaca Camera", GuiderCameraAlpacaUniqueId: "cam-1",
                GuideCameraGain: gain);

        /// <summary>The guider starts with a file of these exposures, in use.</summary>
        public Darks Has(int binning, string mark, params int[] ms) {
            var darks = new Darks(binning, ms.ToDictionary(x => x, _ => mark));
            Files[GuideDarksRules.GuiderFile] = darks;
            InUse = darks;
            return darks;
        }

        public Darks? File => Files.GetValueOrDefault(GuideDarksRules.GuiderFile);

        public IReadOnlyList<string> Built() {
            lock (Calls) {
                return Calls.Where(c => c.StartsWith("build", StringComparison.Ordinal)).ToList();
            }
        }

        public Phd2SettingsDto? Settings() => Profile;
        public Guid? ProfileId() => Active;
        public bool GuiderConnected() => Connected;
        public bool GuiderBusy() => Busy;
        public void ThrowIfOutOfStep() { }
        public bool SharesMainOptics() => OffAxis;
        public Task<double?> CoolerSetpointAsync(CancellationToken ct) => Task.FromResult(Setpoint);

        public Task<GuideDarksFacts?> FactsAsync(CancellationToken ct) {
            if (!Connected) {
                return Task.FromResult<GuideDarksFacts?>(null);
            }
            if (Silent) {
                throw new GuiderRpcException("get_camera_binning", PHD2Guider.NoAnswerCode, "no answer");
            }
            GuideDarksLibrary? library = null;
            if (SaysItsDarks) {
                library = new GuideDarksLibrary(LibraryPath, File is not null, File?.Binning == Binning, InUse is not null, DefectMapInUse,
                    InUse?.ByMs.Count ?? 0, InUse?.ByMs.Keys.Min() ?? 0, InUse?.ByMs.Keys.Max() ?? 0);
            }
            return Task.FromResult<GuideDarksFacts?>(new GuideDarksFacts(CameraOff ? null : Binning, Exposures, library, KeepsCopies));
        }

        public async Task<int> SetBinningAsync(int binning, CancellationToken ct, bool quiet = false) {
            ThrowWithoutLink();
            Add($"bin {binning}");
            if (OnBinning is { } during) {
                await during().ConfigureAwait(false);
            }
            Binning = Math.Min(binning, MaxBinning);
            // The camera is connected again: darks of another frame size go out of use.
            InUse = File is { } file && file.Binning == Binning && InUse is not null ? file : null;
            return Binning;
        }

        public Task<int?> ExposureAsync(CancellationToken ct) => Task.FromResult<int?>(Connected ? Exposure : null);

        public Task SetExposureAsync(int exposureMs, CancellationToken ct) {
            Add($"exposure {exposureMs}");
            Exposure = exposureMs;
            return Task.CompletedTask;
        }

        public string CoverKind() => Cover;

        public Task<bool> CoverOpenAsync(CancellationToken ct) => Task.FromResult(CoverIsOpen);

        public async Task<bool> SetCoverAsync(bool open, CancellationToken ct) {
            Add(open ? "open cover" : "close cover");
            if (OnCover is { } during) {
                await during(open).ConfigureAwait(false);
            }
            ct.ThrowIfCancellationRequested();
            CoverIsOpen = CoverMoves ? open : CoverIsOpen;
            return CoverMoves;
        }

        public Task<GuideDarksTestFrames> LightSampleAsync(int shortMs, int longMs, CancellationToken ct) {
            if (StillBuilds) {
                throw new GuiderRpcException("capture_single_frame", 1, "dark-frame capture in progress");
            }
            Add("light check");
            return Task.FromResult(Frames);
        }

        public IDisposable ClaimBuild(bool puttingBack = false) {
            OnClaim?.Invoke();
            if (Claimed) {
                throw new CalibrationBuildInProgressException();
            }
            Claimed = true;
            return new Claim(this);
        }

        private sealed class Claim(FakeGuideDarksRig rig) : IDisposable {
            private bool _released;
            public void Dispose() {
                if (!_released) {
                    _released = true;
                    rig.Claimed = false;
                }
            }
        }

        public Task<bool> CanCancelBuildAsync(CancellationToken ct) {
            StillBuilds &= !KnowsCancel;
            return Task.FromResult(KnowsCancel);
        }

        public Task<bool> GuiderTakesDarksAsync(CancellationToken ct) => Task.FromResult(Connected && StillBuilds);

        public Task<bool> GuiderFreeAsync(CancellationToken ct) => Task.FromResult(Connected && !StillBuilds);

        private void ThrowWithoutLink() {
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
        }

        public async Task<GuideDarksBuilt> BuildAsync(GuideDarksCall part, Action<GuideDarksFrame> onFrame, CancellationToken ct) {
            Add($"build {Binning} {part.MinMs}-{part.MaxMs}{(part.Clear ? "" : " added")}");
            var taken = Exposures.Where(ms => ms >= part.MinMs && ms <= part.MaxMs).ToList();
            var fresh = new Dictionary<int, string>();
            if (!KnowsCancel && part.Clear) {
                InUse = null;
            }
            foreach (var ms in taken) {
                onFrame(new GuideDarksFrame(fresh.Count + 1, ms, 1, part.Frames));
                if (OnExposure is { } during) {
                    await during(ms).ConfigureAwait(false);
                }
                if (KnowsCancel) {
                    ct.ThrowIfCancellationRequested();
                }
                fresh[ms] = Mark;
            }
            if (!part.Clear && InUse is { } more) {
                foreach (var (ms, mark) in more.ByMs) {
                    fresh.TryAdd(ms, mark);
                }
            }
            Files[GuideDarksRules.GuiderFile] = new Darks(Binning, fresh);
            InUse = File;
            DefectMapInUse = false;
            return new GuideDarksBuilt(LibraryPath, 7, taken);
        }

        public Task SetLoadedAsync(bool darks, bool defectMap, CancellationToken ct) {
            ThrowWithoutLink();
            OnLoad?.Invoke();
            InUse = darks && File is { } file && file.Binning == Binning ? file : null;
            DefectMapInUse = defectMap;
            return Task.CompletedTask;
        }

        public Task DeleteLibraryAsync(CancellationToken ct) {
            ThrowWithoutLink();
            Add("delete library");
            Files.TryRemove(GuideDarksRules.GuiderFile, out _);
            InUse = null;
            return Task.CompletedTask;
        }

        public Task<bool> CopyAsync(string libraryPath, string source, string target) {
            Add($"copy {Name(source)} to {Name(target)}");
            // A copy a test did not make itself stands for any darks.
            if (!CopiesWork || !KeepsCopies) {
                return Task.FromResult(false);
            }
            if (Files.TryGetValue(source, out var darks)) {
                Files[target] = darks;
            }
            return Task.FromResult(true);
        }

        public bool HasCopy(string libraryPath, string name) => Files.ContainsKey(name);

        public IReadOnlyList<string> Copies(string libraryPath) {
            var copies = Files.Keys.Where(name => name != GuideDarksRules.GuiderFile).ToList();
            Interlocked.Exchange(ref OnCopies, null)?.Invoke();
            return copies;
        }

        public Task RemoveCopyAsync(string libraryPath, string name) {
            Files.TryRemove(name, out _);
            return Task.CompletedTask;
        }

        public Task PublishAsync(WsEvent type, JsonObject payload) {
            lock (Events) {
                Events.Add((type.Token, payload));
            }
            return Task.CompletedTask;
        }

        private static string Name(string copy) => copy == GuideDarksRules.GuiderFile ? "file" : copy;

        private void Add(string call) {
            lock (Calls) { Calls.Add(call); }
        }
    }
}
