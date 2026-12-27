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
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

// #2321 — the one guide dark build. The guider holds one dark file per profile and writes it at the end of each call. What
// a stopped or failed build may not do is leave the person with fewer darks than before, so everything it changes is put
// back: the binning, the exposure, the file and what was loaded.
//
// - A guider with cancel_dark_build throws away the call it is in; its file and its loaded darks stay. One call per binning.
// - An older guider (3.1.0 and earlier) finishes its call. Each exposure is then a call of its own and Stop acts between
//   two. The file is written by each of them, and a call that replaces drops the loaded darks at its start: that is safe
//   only when the file can be put back (Ara keeps a copy beside it), or when each call adds to darks that are of the same
//   camera, gain and temperature. Otherwise the whole binning is one call, which leaves the file alone until its end.
public sealed partial class GuideDarksService {

    /// <summary>A build that ended early, with its reason for the app.</summary>
    [SuppressMessage("Design", "CA1032:Implement standard exception constructors", Justification = "Private to the build, and nothing without its reason.")]
    private sealed class BuildEndedException(string reason, string message) : Exception(message) {
        public string Reason { get; } = reason;
    }

    /// <summary>What a build has changed on the guider so far.</summary>
    private sealed class Changes {
        public GuideDarksLibrary? Before { get; set; }
        public int StartBinning { get; set; }
        /// <summary>The binning now; null until the build knows it.</summary>
        public int? Binning { get; set; }
        public int? ExposureMs { get; set; }
        public string? Path { get; set; }
        public bool HasBackup { get; set; }
        /// <summary>A call began: an older guider may have dropped its loaded darks.</summary>
        public bool CallBegan { get; set; }
        public bool FileWritten { get; set; }
        public List<int> NewCopies { get; } = [];
        public int GuiderProfileId { get; set; }
        public SortedSet<int> Built { get; } = [];
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background build boundary: the guider, the cover and the frame fetch can throw anything; the build ends failed with the reason, never an unobserved task fault.")]
    private async Task RunAsync(BuildPlan plan, Guid? profile, bool useCover, IDisposable claim, CancellationToken ct) {
        var changes = new Changes();
        var closedCover = false;
        try {
            await PublishQuietlyAsync(WsEventCatalog.GuiderDarkLibraryStarted, new JsonObject {
                ["frame_count"] = plan.Frames,
                ["clear_existing"] = !plan.KeepOthers,
                ["load_after"] = plan.LoadAfter,
            }).ConfigureAwait(false);
            string outcome;
            string? message = null, reason = null;
            try {
                if (useCover) {
                    closedCover = true;
                    if (!await _rig.SetCoverAsync(open: false, ct).ConfigureAwait(false)) {
                        throw new BuildEndedException("cover_not_closed", "The cover did not close. Close it, or put the cap on the guide scope, then try again.");
                    }
                }
                changes.ExposureMs = await ExposureQuietlyAsync(ct).ConfigureAwait(false);
                await CheckLightAsync(ct).ConfigureAwait(false);
                (message, reason) = await BuildAllAsync(plan, profile, changes, ct).ConfigureAwait(false);
                outcome = Done;
            } catch (OperationCanceledException) when (ct.IsCancellationRequested) {
                outcome = Stopped;
            } catch (BuildEndedException ex) {
                outcome = Failed;
                (message, reason) = (ex.Message, ex.Reason);
            } catch (Exception ex) {
                LogBuildFailed(ex);
                outcome = Failed;
                message = "The guide darks could not be built: " + ex.Message;
            }
            if (outcome != Done && !await PutBackAsync(changes).ConfigureAwait(false)) {
                (message, reason) = ((message is null ? "" : message + " ")
                    + $"The guide camera's binning could not be put back to {changes.StartBinning}×{changes.StartBinning}. Reconnect the guider.",
                    message is null ? "binning_not_restored" : null);
            }
            await PutExposureBackAsync(changes).ConfigureAwait(false);
            claim.Dispose();
            _facts = null;
            lock (_gate) {
                _state = outcome == Done && closedCover ? OpeningCover : outcome;
                _message = message;
                _messageReason = reason;
            }
            await PublishEndAsync(outcome, message, plan, changes).ConfigureAwait(false);
        } finally {
            claim.Dispose();
            // A cover that did not get all the way there is opened again too.
            if (closedCover) {
                var opened = await OpenCoverQuietlyAsync().ConfigureAwait(false);
                lock (_gate) {
                    if (_state == OpeningCover) {
                        _state = Done;
                    }
                    if (!opened && _message is null) {
                        _message = "The cover did not open again. Open it before you image.";
                        _messageReason = "cover_not_opened";
                    }
                }
            }
        }
    }

    private async Task CheckLightAsync(CancellationToken ct) {
        lock (_gate) {
            _state = Checking;
        }
        var light = GuideDarksLightCheck.Judge(await _rig.LightSampleAsync(GuideDarksRules.LightCheckShortMs, GuideDarksRules.LightCheckLongMs, ct)
            .ConfigureAwait(false));
        LogLightCheck(light.Seen ?? "nothing", light.Stars, light.SoftStars, light.ShortMedian, light.LongMedian, light.RegionRise);
        if (light.Seen is { } seen) {
            throw new BuildEndedException(seen, seen == "stars"
                ? "The guide camera sees stars. Cover the guide scope fully, then try again."
                : "The guide camera sees light. Cover the guide scope fully, then try again.");
        }
    }

    /// <summary>Every binning of the plan, then the record. Returns what the person should know about darks that were
    /// built.</summary>
    private async Task<(string? Message, string? Reason)> BuildAllAsync(BuildPlan plan, Guid? profile, Changes changes, CancellationToken ct) {
        var settings = _rig.Settings();
        var before = Record();
        var camera = GuideDarksRules.CameraKey(settings);
        var gain = settings?.GuideCameraGain ?? 0;
        var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
        var facts = await _rig.FactsAsync(ct).ConfigureAwait(false) ?? throw new InvalidOperationException("the guider did not answer.");
        var canCancel = await _rig.CanCancelBuildAsync(ct).ConfigureAwait(false);
        var library = changes.Before = facts.Library;
        var start = changes.StartBinning = facts.Binning;
        changes.Binning = start;
        changes.Path = library?.Path;
        if (!plan.OneBinning && library is { Exists: true, Path: { } file }) {
            changes.HasBackup = await _rig.CopyAsync(file, GuideDarksRules.GuiderFile, GuideDarksRules.BeforeBuild).ConfigureAwait(false);
            if (!changes.HasBackup) {
                throw new BuildEndedException("no_copy", "Ara could not keep a copy of the darks that the guider has. Check the free space on the rig, then try again.");
            }
        }
        var sameCamera = before is null || before.Sets.Count == 0 || GuideDarksRules.SameCamera(before, camera, gain, setpoint);
        // The binning in use is built last, so the guider ends with darks for what it guides with.
        var order = plan.Binnings.Where(b => b != start).Concat(plan.Binnings.Where(b => b == start)).ToList();
        var sets = new List<GuideDarkSetDto>();
        var refused = new List<int>();
        for (var i = 0; i < order.Count || sets.Count == 0; i++) {
            // Every binning asked for was refused: the darks are built for the one in use.
            var binning = i < order.Count ? order[i] : start;
            lock (_gate) {
                _steps = Math.Max(order.Count, 1);
                _step = Math.Min(i + 1, _steps);
                _state = Building;
                _progress = null;
            }
            ct.ThrowIfCancellationRequested();
            if (binning != changes.Binning) {
                changes.Binning = await SetBinningAsync(binning, changes).ConfigureAwait(false);
                if (changes.Binning != binning) {
                    // The camera cannot bin this way: Ara never picks it.
                    refused.Add(binning);
                    LogBinningRefused(binning, changes.Binning.Value);
                    if (binning == start) {
                        throw new InvalidOperationException($"the guide camera stayed at {changes.Binning}×{changes.Binning}.");
                    }
                    continue;
                }
            }
            var calls = Calls(plan, library, binning == start, canCancel, sameCamera);
            await BuildBinningAsync(plan, calls, binning, sets.Count, Math.Max(1, order.Count - refused.Count), changes, ct).ConfigureAwait(false);
            var kept = false;
            if (!plan.OneBinning && changes.Path is { } path) {
                kept = await _rig.CopyAsync(path, GuideDarksRules.GuiderFile, GuideDarksRules.BinningCopy(binning, isNew: true)).ConfigureAwait(false);
                if (kept) {
                    changes.NewCopies.Add(binning);
                }
            }
            sets.Add(new GuideDarkSetDto(binning, plan.MinMs, plan.MaxMs, _clock(), kept, plan.Chosen));
        }
        var live = await SettleAsync(plan, changes, sets, start).ConfigureAwait(false);
        var twoRefused = refused.Contains(2) || (before is { BinTwoUnsupported: true } && before.CameraKey == camera);
        if (!plan.OneBinning && before is not null && sameCamera) {
            // The darks of a binning this build left alone are still there.
            sets.AddRange(before.Sets.Where(s => s.Kept && sets.All(n => n.Binning != s.Binning)));
        }
        if (_rig.ProfileId() != profile) {
            return ("Another profile was opened during the build, so Ara did not note these darks for it.", "profile_changed");
        }
        Save(new GuideDarksRecordDto(camera, gain, setpoint, [.. sets.OrderBy(s => s.Binning)], LiveBinning: live, LibraryPath: changes.Path,
                BinTwoUnsupported: twoRefused, PendingBinnings: []),
            new GuiderCalibrationEntryDto(Valid: true, LastBuiltAt: _clock()));
        LogBuilt(sets.Count, plan.MinMs, plan.MaxMs);
        if (refused.Contains(2) && order.Count == refused.Count) {
            return ($"The guide camera cannot bin 2×2. The darks are for {start}×{start}.", "no_bin_two");
        }
        return ct.IsCancellationRequested
            ? ("The guider could not stop any more. The darks are built.", "finished_anyway")
            : (null, null);
    }

    /// <summary>The calls that build one binning (see the top of this file).</summary>
    private static List<GuideDarksCall> Calls(BuildPlan plan, GuideDarksLibrary? library, bool inUse, bool canCancel, bool sameCamera) {
        // Darks of another binning have another frame size: the guider cannot add to those.
        var adds = inUse && library is { Exists: true, Compatible: true };
        var clear = !(plan.KeepOthers && adds);
        GuideDarksCall Call(int min, int max, bool replace) =>
            new(min, max, plan.Frames, replace, plan.Notes, plan.LoadAfter, canCancel);
        var canPutBack = !plan.OneBinning || library is { Exists: false };
        if (canCancel || plan.ExposuresMs.Count == 0 || !(canPutBack || (adds && sameCamera))) {
            return [Call(plan.MinMs, plan.MaxMs, clear)];
        }
        return plan.ExposuresMs.Select((ms, i) => Call(ms, ms, replace: canPutBack && clear && i == 0)).ToList();
    }

    private async Task BuildBinningAsync(BuildPlan plan, List<GuideDarksCall> calls, int binning, int binningsDone, int binnings, Changes changes, CancellationToken ct) {
        if (!calls[0].Clear && changes.Before is { Loaded: false }) {
            // The guider adds to the darks it has loaded, not to its file.
            await _rig.SetLoadedAsync(darks: true, defectMap: false, ct).ConfigureAwait(false);
        }
        var perBinning = Math.Max(1, plan.ExposuresMs.Count);
        var done = 0;
        foreach (var call in calls) {
            ct.ThrowIfCancellationRequested();
            var first = binningsDone * perBinning + done;
            lock (_gate) {
                _stopWaitsForSet = !call.CanCancel;
            }
            changes.CallBegan = true;
            var built = await _rig.BuildAsync(call,
                frame => OnFrame(new GuideDarksProgressDto(binning, frame.ExposureMs, first + Math.Max(1, frame.ExposureIndex),
                    binnings * perBinning, frame.Frame, frame.FrameCount)), ct).ConfigureAwait(false);
            changes.FileWritten = true;
            changes.Path = built.Path ?? changes.Path;
            changes.GuiderProfileId = built.GuiderProfileId;
            changes.Built.UnionWith(built.ExposuresMs);
            done++;
        }
    }

    private void OnFrame(GuideDarksProgressDto progress) {
        lock (_gate) {
            if (_state != Building) {
                return;
            }
            _progress = progress;
        }
        _ = PublishQuietlyAsync(WsEventCatalog.GuiderDarkLibraryProgress, new JsonObject {
            ["exposure_index"] = progress.ExposureIndex,
            ["exposure_count"] = progress.ExposureCount,
            ["exposure_ms"] = progress.ExposureMs,
            ["frame"] = progress.Frame,
            ["frame_count"] = progress.FrameCount,
        });
    }

    /// <summary>After the last call: the new copies count, the guider is on the binning it guided with and has that binning's
    /// darks. Where darks for one binning exist at a time, it stays on theirs. Returns the binning of the guider's file.</summary>
    private async Task<int> SettleAsync(BuildPlan plan, Changes changes, List<GuideDarkSetDto> sets, int start) {
        var live = changes.Binning ?? start;
        if (!plan.OneBinning && live != start) {
            changes.Binning = await SetBinningAsync(start, changes).ConfigureAwait(false);
            if (changes.Binning != start) {
                throw new InvalidOperationException($"the guide camera did not go back to {start}×{start}.");
            }
        }
        if (changes.Path is { } path) {
            if (!plan.OneBinning && sets.All(s => s.Binning != start) && changes.HasBackup
                    && await _rig.CopyAsync(path, GuideDarksRules.BeforeBuild, GuideDarksRules.GuiderFile).ConfigureAwait(false)) {
                live = start;
                await LoadBeforeQuietlyAsync(changes).ConfigureAwait(false);
            }
            foreach (var binning in changes.NewCopies) {
                var name = GuideDarksRules.BinningCopy(binning, isNew: true);
                if (!await _rig.CopyAsync(path, name, GuideDarksRules.BinningCopy(binning)).ConfigureAwait(false)) {
                    var i = sets.FindIndex(s => s.Binning == binning);
                    sets[i] = sets[i] with { Kept = false };
                }
                await _rig.RemoveCopyAsync(path, name).ConfigureAwait(false);
            }
            changes.NewCopies.Clear();
            await _rig.RemoveCopyAsync(path, GuideDarksRules.BeforeBuild).ConfigureAwait(false);
            changes.HasBackup = false;
        }
        return live;
    }

    /// <summary>A build that stopped or failed: the guider gets back the binning, the dark file and the loaded darks it had.
    /// False when the binning is not back.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Each step of putting back is best-effort and must not keep the next one from running; a fault is logged.")]
    private async Task<bool> PutBackAsync(Changes changes) {
        if (changes.Binning is not int now) {
            return true; // it ended before it changed anything
        }
        var binningBack = true;
        var reconnected = false;
        if (now != changes.StartBinning) {
            reconnected = true;
            try {
                binningBack = await _rig.SetBinningAsync(changes.StartBinning, CancellationToken.None).ConfigureAwait(false) == changes.StartBinning;
            } catch (Exception ex) {
                binningBack = false;
                LogBinningNotRestored(changes.StartBinning, ex);
            }
        }
        try {
            if (changes.FileWritten && changes.Path is { } path) {
                if (changes.HasBackup) {
                    await _rig.CopyAsync(path, GuideDarksRules.BeforeBuild, GuideDarksRules.GuiderFile).ConfigureAwait(false);
                } else if (changes.Before is { Exists: false }) {
                    await _rig.DeleteLibraryAsync(CancellationToken.None).ConfigureAwait(false);
                }
            }
        } catch (Exception ex) {
            LogDarksNotRestored(ex);
        }
        if (changes.CallBegan || reconnected) {
            await LoadBeforeQuietlyAsync(changes).ConfigureAwait(false);
        }
        if (changes.Path is { } copies) {
            foreach (var binning in changes.NewCopies) {
                await _rig.RemoveCopyAsync(copies, GuideDarksRules.BinningCopy(binning, isNew: true)).ConfigureAwait(false);
            }
            await _rig.RemoveCopyAsync(copies, GuideDarksRules.BeforeBuild).ConfigureAwait(false);
        }
        return binningBack;
    }

    /// <summary>The guider corrects its frames with what it did before the build: its darks, its defect map or nothing.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Loading the earlier darks again is best-effort: the file is there, and the page shows what is loaded.")]
    private async Task LoadBeforeQuietlyAsync(Changes changes) {
        if (changes.Before is not { } before) {
            return;
        }
        try {
            await _rig.SetLoadedAsync(before.Loaded, before.DefectMapLoaded, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogDarksNotRestored(ex);
        }
    }

    // A change that is under way may already have happened when it throws: the build then does not know the binning, and puts
    // it back.
    private async Task<int> SetBinningAsync(int binning, Changes changes) {
        changes.Binning = 0;
        return await _rig.SetBinningAsync(binning, CancellationToken.None).ConfigureAwait(false);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The exposure is read to put it back; a guider that does not say it keeps its own.")]
    private async Task<int?> ExposureQuietlyAsync(CancellationToken ct) {
        try {
            return await _rig.ExposureAsync(ct).ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Putting the exposure back is best-effort: the profile's exposure is sent again before guiding.")]
    private async Task PutExposureBackAsync(Changes changes) {
        if (changes.ExposureMs is not int before) {
            return;
        }
        try {
            if (await _rig.ExposureAsync(CancellationToken.None).ConfigureAwait(false) is int now && now != before) {
                await _rig.SetExposureAsync(before, CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogExposureNotRestored(before, ex);
        }
    }

    private Task PublishEndAsync(string outcome, string? message, BuildPlan plan, Changes changes) {
        if (outcome != Done) {
            return PublishQuietlyAsync(WsEventCatalog.GuiderDarkLibraryFailed, new JsonObject { ["error"] = message ?? "The dark build was stopped." });
        }
        var exposures = new JsonArray();
        foreach (var ms in changes.Built) {
            exposures.Add(ms);
        }
        return PublishQuietlyAsync(WsEventCatalog.GuiderDarkLibraryComplete, new JsonObject {
            ["profile_id"] = changes.GuiderProfileId,
            ["dark_library_path"] = changes.Path,
            ["frame_count"] = plan.Frames,
            ["exposure_count"] = changes.Built.Count,
            ["exposures_ms"] = exposures,
        });
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "An event that cannot be sent must never end the build.")]
    private async Task PublishQuietlyAsync(WsEvent type, JsonObject payload) {
        try {
            await _rig.PublishAsync(type, payload).ConfigureAwait(false);
        } catch (Exception ex) {
            LogEventNotSent(type.Token, ex);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Opening the cover after a build is best-effort: a fault is told to the person, never a daemon fault.")]
    private async Task<bool> OpenCoverQuietlyAsync() {
        try {
            return await _rig.SetCoverAsync(open: true, CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogCoverOpenFailed(ex);
            return false;
        }
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: the camera answered {Got}x{Got} when asked for {Binning}x{Binning}; that binning is skipped")]
    private partial void LogBinningRefused(int binning, int got);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: the light check sees {Seen}: {Stars} sharp and {SoftStars} soft star(s), median {ShortMedian} then {LongMedian}, largest rise of a region {RegionRise}")]
    private partial void LogLightCheck(string seen, int stars, int softStars, int shortMedian, int longMedian, int regionRise);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks built for {Binnings} binning(s), {MinMs}-{MaxMs} ms")]
    private partial void LogBuilt(int binnings, int minMs, int maxMs);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the build failed")]
    private partial void LogBuildFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the cover did not open after the build")]
    private partial void LogCoverOpenFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the guider's binning could not be put back to {Binning}x{Binning}")]
    private partial void LogBinningNotRestored(int binning, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the guide exposure could not be put back to {ExposureMs} ms")]
    private partial void LogExposureNotRestored(int exposureMs, Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the darks the guider had before the build could not be put back")]
    private partial void LogDarksNotRestored(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the event {Type} could not be sent")]
    private partial void LogEventNotSent(string type, Exception ex);
}
