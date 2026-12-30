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
//   camera, gain and temperature (darks without a record are not known to be). Otherwise the whole binning is one call, which
//   leaves the file alone until its end.
// - A guider whose link drops in a call goes on with it, and writes its file at the end. What cannot be put back now stays
//   beside the file and is put back as soon as the guider answers again (PutBackLaterAsync), also after a restart of Ara.
//   Every step of that acts on the profile the guider has open, so it waits for the profile the build ran on. Where Ara
//   cannot keep a copy, the darks from before may be gone: Ara says so, and no longer counts them.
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
        /// <summary>The guider answered and did not take the binning from before: it is not asked again.</summary>
        public bool BinningRefused { get; set; }
        /// <summary>The guide camera did not connect again after the change of binning. While the guider goes on without it,
        /// Ara tries only from this moment on (<see cref="Environment.TickCount64"/>).</summary>
        public long NextTryWithoutCamera { get; set; }
        public bool CameraStaysAway => NextTryWithoutCamera != 0;
        /// <summary>The binning that the guider said after a try that failed; null once it did not say it. While it stays the
        /// same, the next try waits too: the guider may never let go of its equipment.</summary>
        public int? BinningAfterTry { get; set; }
        /// <summary>A call or a change of binning began: the darks that were loaded may be out of use.</summary>
        public bool Unloaded { get; set; }
        /// <summary>A call wrote the guider's file, or may have: the guider never said how it ended.</summary>
        public bool FileWritten { get; set; }
        /// <summary>That call replaced the darks that were there.</summary>
        public bool Replaced { get; set; }
        /// <summary>The new darks do for the record's as well: the same camera, gain, temperature and binning, and no exposure
        /// less.</summary>
        public bool RecordHolds { get; set; }
        public List<int> NewCopies { get; } = [];
        public int GuiderProfileId { get; set; }
        public SortedSet<int> Built { get; } = [];
    }

    /// <summary>What a stopped or failed build could not put back. <c>Waits</c>: Ara tries again. <c>DarksGone</c>: there is
    /// no copy, and the guider may have written over the darks from before.</summary>
    private readonly record struct Leftovers(bool BinningOff, bool DarksOff, bool DarksGone, bool Waits);

    /// <summary>A build whose changes are not all put back, the Ara profile it ran on, and what the page said of it without
    /// that. <c>Found</c>: a copy beside the guider's file that an earlier run of Ara left. Its path names the guider
    /// profile, and which Ara profile that was is not known.</summary>
    private sealed record Waiting(Changes Changes, Guid? Profile, string? Message, string? Reason, bool Found = false);

    private const string DarksNotBack = "The darks from before are not back yet. Ara kept a copy, and puts it back when the guider and its camera are connected and the rig has free space.";
    private const string DarksMayBeGone = "The darks from before may be gone: Ara cannot keep a copy of them on this rig.";

    private static string BinningNotBack(Changes changes) => changes.BinningRefused
        ? $"The guider did not put the guide camera's binning back to {changes.StartBinning}×{changes.StartBinning}."
        : $"The guide camera's binning is not back to {changes.StartBinning}×{changes.StartBinning} yet. Ara puts it back when the guider and its camera are connected.";

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background build boundary: the guider, the cover and the frame fetch can throw anything; the build ends failed with the reason, never an unobserved task fault.")]
    private async Task RunAsync(BuildPlan plan, Guid? profile, bool useCover, IDisposable claim, CancellationToken ct) {
        var changes = new Changes();
        var openCover = false;
        var capped = false;
        Waiting? blockedBy = null;
        try {
            await PublishQuietlyAsync(WsEventCatalog.GuiderDarkLibraryStarted, new JsonObject {
                ["frame_count"] = plan.Frames,
                ["clear_existing"] = !plan.KeepOthers,
                ["load_after"] = plan.LoadAfter,
            }).ConfigureAwait(false);
            string outcome;
            string? message = null, reason = null;
            try {
                await EndEarlierBuildAsync(ct).ConfigureAwait(false);
                if (!await PutBackWaitingAsync(inBuild: true).ConfigureAwait(false)) {
                    // A new build must not write over the only copy of the darks from before.
                    lock (_gate) {
                        blockedBy = _waiting.FirstOrDefault(MayBeHere);
                    }
                    // Without a copy only the binning can wait.
                    throw blockedBy is { Changes: { HasBackup: false } bare } ? new BuildEndedException("binning_not_restored", BinningNotBack(bare))
                        : new BuildEndedException("darks_not_back", DarksNotBack);
                }
                if (useCover) {
                    // A cover that is closed already stays closed after the build too.
                    openCover = await _rig.CoverOpenAsync(ct).ConfigureAwait(false);
                    if (!await _rig.SetCoverAsync(open: false, ct).ConfigureAwait(false)) {
                        throw new BuildEndedException("cover_not_closed", "The cover did not close. Close it, or put the cap on the guide scope, then try again.");
                    }
                }
                changes.ExposureMs = await ExposureQuietlyAsync(ct).ConfigureAwait(false);
                var covered = await CheckLightAsync(ct).ConfigureAwait(false);
                if (!useCover) {
                    capped = true;
                    _cap?.PutOn(covered);
                }
                (message, reason) = await BuildAllAsync(plan, profile, changes, ct).ConfigureAwait(false);
                outcome = Done;
                if (capped && _cap is not null) {
                    await LookBehindCapAsync(ct).ConfigureAwait(false);
                }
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
            var left = outcome == Done ? default : await PutBackAsync(changes).ConfigureAwait(false);
            if (capped && left != default) {
                _cap?.PutOn(null); // the guider has other darks or another binning now than at the light check
            }
            if (left.DarksGone && !changes.RecordHolds && _rig.ProfileId() == profile && Record() is { Sets.Count: > 0 } record) {
                // Darks that may not be there any more are not counted: a match must be known.
                Save(record with { Sets = [] });
            }
            var waiting = left.Waits ? new Waiting(changes, profile, message, reason) : null;
            (message, reason) = WithLeftovers(message, reason, left, changes);
            await PutExposureBackAsync(changes).ConfigureAwait(false);
            claim.Dispose();
            _facts = null;
            lock (_gate) {
                _copiesSettled++;
                _state = outcome == Done && openCover ? OpeningCover : outcome;
                _message = message;
                _messageReason = reason;
                if (waiting is not null) {
                    WaitLocked(waiting);
                }
                // A build that did not begin because darks still wait speaks of those.
                _messageOf = waiting ?? blockedBy ?? (reason == "darks_not_back" ? _waiting.FirstOrDefault(MayBeHere) : null);
            }
            await PublishEndAsync(outcome, message, plan, changes).ConfigureAwait(false);
        } finally {
            claim.Dispose();
            // A cover that did not get all the way there is opened again too.
            if (openCover) {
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

    /// <summary>The guider goes on with a build whose link dropped, or that an earlier run of Ara began. Nothing knows that build
    /// any more, so it is ended. A guider that cannot end one says no to all that a new build needs: the person hears why.</summary>
    private async Task EndEarlierBuildAsync(CancellationToken ct) {
        if (!await _rig.GuiderTakesDarksAsync(ct).ConfigureAwait(false)) {
            return;
        }
        if (await _rig.CanCancelBuildAsync(ct).ConfigureAwait(false)) { // asked by ending it
            var until = Environment.TickCount64 + (long)EndEarlierWait.TotalMilliseconds;
            while (Environment.TickCount64 < until) {
                if (!await _rig.GuiderTakesDarksAsync(ct).ConfigureAwait(false)) {
                    return;
                }
                await Task.Delay(TimeSpan.FromMilliseconds(200), ct).ConfigureAwait(false);
            }
        }
        throw new BuildEndedException("earlier_build", "The guider still takes the darks of an earlier build. Try again in a few minutes.");
    }

    private async Task<GuideDarksTestFrames> CheckLightAsync(CancellationToken ct) {
        lock (_gate) {
            _state = Checking;
        }
        var frames = await _rig.LightSampleAsync(GuideDarksRules.LightCheckShortMs, GuideDarksRules.LightCheckLongMs, ct).ConfigureAwait(false);
        var light = GuideDarksLightCheck.Judge(frames);
        LogLightCheck(light.Seen ?? "nothing", light.Stars, light.SoftStars, light.ShortMedian, light.LongMedian, light.RegionRise);
        if (light.Seen is { } seen) {
            _cap?.SawLight();
            throw new BuildEndedException(seen, seen == "stars"
                ? "The guide camera sees stars. Cover the guide scope fully, then try again."
                : "The guide camera sees light. Cover the guide scope fully, then try again.");
        }
        return frames;
    }

    /// <summary>#2438 — what the guide camera shows behind the cap with the new darks in use: the guider takes them off every
    /// frame from now on, so the frames of the light check do not compare. It never changes how the build ended.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The darks are built. Without this look Ara reminds of the cap, and cannot tell that it is still on.")]
    private async Task LookBehindCapAsync(CancellationToken ct) {
        try {
            var frames = await _rig.LightSampleAsync(GuideDarksRules.LightCheckShortMs, GuideDarksRules.LightCheckLongMs, ct).ConfigureAwait(false);
            if (GuideDarksLightCheck.Judge(frames).Seen is null) {
                _cap?.PutOn(frames);
            } else {
                _cap?.SawLight(); // it is off already
            }
        } catch (Exception ex) {
            _cap?.PutOn(null);
            LogNoLook(ex);
        }
    }

    /// <summary>#2438 — guiding did not start: does the guide camera see only black, as behind the cap of the guide darks? It
    /// takes no frame when no such cap is known, and any fault is a no.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A look after a start that failed already; without an answer the person gets the guider's own reason.")]
    public async Task<bool> SeesOnlyBlackAsync(CancellationToken ct) {
        if (_cap is not { CanLook: true } cap) {
            return false;
        }
        try {
            using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
            limit.CancelAfter(LookLimit);
            var frames = await _rig.LightSampleAsync(GuideDarksRules.LightCheckShortMs, GuideDarksRules.LightCheckLongMs, limit.Token).ConfigureAwait(false);
            return cap.Look(frames, GuideDarksRules.LightCheckLongMs) == GuideScopeView.Black;
        } catch (Exception ex) {
            LogNoLook(ex);
            return false;
        }
    }

    /// <summary>How long that look may hold up the answer to a start that failed.</summary>
    private static readonly TimeSpan LookLimit = TimeSpan.FromSeconds(20);

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide scope: no look at whether the cap is on")]
    private partial void LogNoLook(Exception ex);

    /// <summary>Every binning of the plan, then the record. Returns what the person should know about darks that were
    /// built.</summary>
    private async Task<(string? Message, string? Reason)> BuildAllAsync(BuildPlan plan, Guid? profile, Changes changes, CancellationToken ct) {
        var settings = _rig.Settings();
        var before = Record();
        var camera = GuideDarksRules.CameraKey(settings);
        var gain = settings?.GuideCameraGain ?? 0;
        var setpoint = await SetpointQuietlyAsync(ct).ConfigureAwait(false);
        var facts = await _rig.FactsAsync(ct).ConfigureAwait(false) ?? throw new InvalidOperationException("the guider did not answer.");
        // The camera can have gone while the build waited for the cap.
        var start = facts.Binning ?? throw new InvalidOperationException("the guider does not say the guide camera's binning.");
        var canCancel = await _rig.CanCancelBuildAsync(ct).ConfigureAwait(false);
        var library = changes.Before = facts.Library;
        changes.StartBinning = start;
        changes.Binning = start;
        changes.Path = library?.Path;
        if (library?.Path is { } at && _rig.Copies(at).Any(n => GuideDarksRules.BeforeBuildBinning(n) is not null)) {
            throw new BuildEndedException("darks_not_back", DarksNotBack);
        }
        if (!plan.OneBinning && library is { Exists: true, Path: { } file }) {
            // Decided here for the whole build: the copies need no link to the guider.
            changes.HasBackup = facts.KeepsCopies && await _rig.CopyAsync(file, GuideDarksRules.GuiderFile, GuideDarksRules.BeforeBuild(start)).ConfigureAwait(false);
            if (!changes.HasBackup) {
                throw new BuildEndedException("no_copy", "Ara could not keep a copy of the darks that the guider has. Check the free space on the rig, then try again.");
            }
        }
        var sameCamera = before is { Sets.Count: > 0 } && GuideDarksRules.SameCamera(before, camera, gain, setpoint);
        // The darks in the guider's file, when they are the record's and still match: only those may be mixed with new ones.
        var inFile = sameCamera && before!.LiveBinning == start && !OtherDarksLoaded(before, facts)
            ? before.Sets.FirstOrDefault(s => s.Binning == start) : null;
        // The binning in use is built last, so the guider ends with darks for what it guides with.
        var order = plan.Binnings.Where(b => b != start).Concat(plan.Binnings.Where(b => b == start)).ToList();
        changes.RecordHolds = inFile is not null && order.All(b => b == start) && plan.MinMs <= inFile.MinExposureMs && plan.MaxMs >= inFile.MaxExposureMs;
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
            var calls = Calls(plan, library, binning == start, canCancel, inFile is not null);
            await BuildBinningAsync(plan, calls, binning, sets.Count, Math.Max(1, order.Count - refused.Count), changes, ct).ConfigureAwait(false);
            var kept = false;
            if (!plan.OneBinning && changes.Path is { } path) {
                kept = await _rig.CopyAsync(path, GuideDarksRules.GuiderFile, GuideDarksRules.BinningCopy(binning, isNew: true)).ConfigureAwait(false);
                if (kept) {
                    changes.NewCopies.Add(binning);
                }
            }
            var set = new GuideDarkSetDto(binning, plan.MinMs, plan.MaxMs, _clock(), kept, plan.Chosen);
            sets.Add(plan.KeepOthers && !calls[0].Clear && binning == start ? Joined(set, inFile, settings, facts) : set);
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

    /// <summary>What the file covers after <paramref name="built"/> joined the darks of <paramref name="earlier"/>. The record
    /// has one range for each binning: both together when no exposure between them is without a dark; else the earlier one,
    /// unless only the new darks cover the exposure in use.</summary>
    private GuideDarkSetDto Joined(GuideDarkSetDto built, GuideDarkSetDto? earlier, Phd2SettingsDto? settings, GuideDarksFacts facts) {
        static bool Has(GuideDarkSetDto set, int ms) => ms >= set.MinExposureMs && ms <= set.MaxExposureMs;
        if (earlier is null || _clock() - earlier.BuiltAtUtc > TimeSpan.FromDays(GuideDarksRules.MaxAgeDays)
                || (Has(built, earlier.MinExposureMs) && Has(built, earlier.MaxExposureMs))) {
            return built;
        }
        var (min, max) = (Math.Min(built.MinExposureMs, earlier.MinExposureMs), Math.Max(built.MaxExposureMs, earlier.MaxExposureMs));
        if (GuideDarksRules.Exposures(facts.ExposuresMs, min, max).All(ms => Has(built, ms) || Has(earlier, ms))) {
            var range = DefaultRange(settings, facts);
            // As old as its oldest darks.
            return built with { MinExposureMs = min, MaxExposureMs = max, BuiltAtUtc = earlier.BuiltAtUtc, Chosen = min > range.MinMs || max < range.MaxMs };
        }
        return settings is { GuideExposureMs: > 0 and var now } && Has(built, now) && !Has(earlier, now) ? built : earlier with { Kept = built.Kept };
    }

    /// <summary>The calls that build one binning (see the top of this file). <paramref name="known"/>: the darks in the
    /// guider's file are of this camera, gain and temperature.</summary>
    private static List<GuideDarksCall> Calls(BuildPlan plan, GuideDarksLibrary? library, bool inUse, bool canCancel, bool known) {
        // Darks of another binning have another frame size: the guider cannot add to those.
        var adds = inUse && library is { Exists: true, Compatible: true };
        var clear = !(plan.KeepOthers && adds);
        GuideDarksCall Call(int min, int max, bool replace) =>
            new(min, max, plan.Frames, replace, plan.Notes, plan.LoadAfter, canCancel);
        var canPutBack = !plan.OneBinning || library is { Exists: false };
        if (canCancel || plan.ExposuresMs.Count == 0 || !(canPutBack || (adds && known))) {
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
            changes.Unloaded = true;
            GuideDarksBuilt built;
            try {
                built = await _rig.BuildAsync(call,
                    frame => OnFrame(new GuideDarksProgressDto(binning, frame.ExposureMs, first + Math.Max(1, frame.ExposureIndex),
                        binnings * perBinning, frame.Frame, frame.FrameCount)), ct).ConfigureAwait(false);
            } catch (Exception ex) when (ex is not (OperationCanceledException or GuiderRpcException { Code: not PHD2Guider.NoAnswerCode })) {
                // The guider did not say that the call ended: it can still write its file.
                changes.FileWritten = true;
                changes.Replaced |= call.Clear;
                throw;
            }
            changes.FileWritten = true;
            changes.Replaced |= call.Clear;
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
                    && await _rig.CopyAsync(path, GuideDarksRules.BeforeBuild(start), GuideDarksRules.GuiderFile).ConfigureAwait(false)) {
                live = start;
                await LoadBeforeAsync(changes).ConfigureAwait(false);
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
            await _rig.RemoveCopyAsync(path, GuideDarksRules.BeforeBuild(start)).ConfigureAwait(false);
            changes.HasBackup = false;
        }
        return live;
    }

    /// <summary>A build that stopped or failed: the guider gets back the binning, the dark file and the loaded darks it had.
    /// Returns what is not back. The copy of the darks from before goes only once they are.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Each step of putting back is best-effort and must not keep the next one from running; a fault is logged.")]
    private async Task<Leftovers> PutBackAsync(Changes changes) {
        if (changes.Binning is not int now) {
            return default; // it ended before it changed anything
        }
        // A guider whose link dropped may still be in its call: its file is then written after this.
        var free = await _rig.GuiderFreeAsync(CancellationToken.None).ConfigureAwait(false);
        var binningBack = now == changes.StartBinning;
        if (!binningBack && free && !changes.BinningRefused) {
            changes.Unloaded = true;
            var answered = true;
            try {
                // The first try that fails says so in a notification; the ones after it, once a minute, do not.
                binningBack = await _rig.SetBinningAsync(changes.StartBinning, CancellationToken.None, quiet: changes.CameraStaysAway).ConfigureAwait(false) == changes.StartBinning;
                if (binningBack) {
                    changes.Binning = changes.StartBinning;
                }
            } catch (Exception ex) {
                LogBinningNotRestored(changes.StartBinning, ex);
                // Only an answer to the change itself refuses it. A camera that did not connect again may well be at that binning.
                answered = IsBinningRefusal(ex);
                changes.BinningAfterTry = answered ? null : (await FactsQuietlyAsync(CancellationToken.None, fresh: true).ConfigureAwait(false))?.Binning;
                changes.NextTryWithoutCamera = Environment.TickCount64 + (long)CameraRetry.TotalMilliseconds;
            }
            // The link can drop in that call: it takes the guider's equipment off and on. A guider that is gone refused nothing.
            free = answered && await _rig.GuiderFreeAsync(CancellationToken.None).ConfigureAwait(false);
            changes.BinningRefused = !binningBack && free;
        }
        var darksBack = true;
        var copy = GuideDarksRules.BeforeBuild(changes.StartBinning);
        if (changes.FileWritten && changes.Path is { } path) {
            if (changes.HasBackup && _rig.HasCopy(path, copy)) {
                darksBack = await _rig.CopyAsync(path, copy, GuideDarksRules.GuiderFile).ConfigureAwait(false) && free;
            } else if (changes.Before is { Exists: false }) {
                try {
                    await _rig.DeleteLibraryAsync(CancellationToken.None).ConfigureAwait(false);
                } catch (Exception ex) {
                    LogDarksNotRestored(ex);
                }
            }
        }
        if (darksBack && changes.Unloaded) {
            // They are back once the guider has them in use, and the copy stays until then.
            darksBack = (free && await LoadBeforeAsync(changes).ConfigureAwait(false)) || !changes.HasBackup;
        }
        if (changes.Path is { } copies) {
            foreach (var binning in changes.NewCopies) {
                await _rig.RemoveCopyAsync(copies, GuideDarksRules.BinningCopy(binning, isNew: true)).ConfigureAwait(false);
            }
            changes.NewCopies.Clear();
            if (darksBack && changes.HasBackup) {
                await _rig.RemoveCopyAsync(copies, copy).ConfigureAwait(false);
            }
        }
        return new Leftovers(!binningBack, !darksBack, DarksGone: changes is { Replaced: true, HasBackup: false, Before.Exists: true },
            Waits: !darksBack || !(binningBack || changes.BinningRefused));
    }

    private static bool IsBinningRefusal(Exception ex) =>
        ex is GuiderRpcException { RpcMethod: PHD2Guider.ProfileSetupSetter, Code: not PHD2Guider.NoAnswerCode };

    /// <summary>What the page says of a build that ended, with what is not back yet.</summary>
    private static (string? Message, string? Reason) WithLeftovers(string? message, string? reason, Leftovers left, Changes changes) {
        if (left.BinningOff) {
            reason = message is null ? "binning_not_restored" : null;
            message = (message is null ? "" : message + " ") + BinningNotBack(changes);
        }
        return left.DarksOff ? ((message is null ? "" : message + " ") + DarksNotBack, "darks_not_back")
            : left.DarksGone ? ((message is null ? "" : message + " ") + DarksMayBeGone, "darks_may_be_gone")
            : (message, reason);
    }

    private void WaitLocked(Waiting waiting) {
        _waiting.Add(waiting);
        if (!_putBackLoops) {
            _putBackLoops = true;
            _ = PutBackLaterAsync();
        }
    }

    /// <summary>It can belong to the profile that is open: whether it does, the path the guider reports says.</summary>
    private bool MayBeHere(Waiting waiting) => waiting.Found || waiting.Profile == _rig.ProfileId();

    /// <summary>The guide camera is at <paramref name="binning"/> only until Ara can put the binning from before back.</summary>
    private bool WaitsToLeave(int binning) {
        lock (_gate) {
            return _waiting.Any(w => MayBeHere(w) && w.Changes.StartBinning != binning && w.Changes.Binning != w.Changes.StartBinning);
        }
    }

    private bool WaitsForThisProfile() {
        lock (_gate) {
            return _waiting.Any(MayBeHere);
        }
    }

    /// <summary>Puts back what builds could not, as soon as the guider answers on their profile, takes no darks and nothing else
    /// uses the guide camera.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background boundary: whatever one try throws, the next one comes, and a copy that stays is found again after a restart.")]
    private async Task PutBackLaterAsync() {
        while (true) {
            await Task.Delay(PutBackRetry).ConfigureAwait(false);
            lock (_gate) {
                if (_disposed || _waiting.Count == 0) {
                    _putBackLoops = false;
                    return;
                }
            }
            try {
                await PutBackWaitingAsync(inBuild: false).ConfigureAwait(false);
            } catch (Exception ex) {
                LogDarksNotRestored(ex);
            }
        }
    }

    /// <summary>Puts back what an earlier build on this profile could not. True when nothing waits for it (any more).</summary>
    private async Task<bool> PutBackWaitingAsync(bool inBuild) {
        await _putBack.WaitAsync().ConfigureAwait(false);
        IDisposable? claim = null;
        try {
            if (!WaitsForThisProfile()) {
                return true;
            }
            var (known, waiting) = await WaitsHereAsync(inBuild).ConfigureAwait(false);
            if (!known || waiting is null) {
                return known; // none: what waits is of another guider profile
            }
            if (!inBuild) {
                // Never under a routine: the guider takes its camera off and on for the binning.
                if (_running?.Invoke(RigHolding.GuideCamera) is not null) {
                    return false;
                }
                lock (_gate) {
                    if (_disposed || RunningLocked) {
                        return false; // a build that runs does it first
                    }
                    // From here on the guide camera is in use, as in a build, and no other profile is opened.
                    claim = _rig.ClaimBuild(puttingBack: true);
                    _puttingBack = true;
                }
                if ((await WaitsHereAsync(inBuild).ConfigureAwait(false)).Waiting != waiting) {
                    return false; // another profile was opened just before that
                }
            }
            var left = await PutBackAsync(waiting.Changes).ConfigureAwait(false);
            _facts = null;
            lock (_gate) {
                _copiesSettled++;
                if (!left.Waits) {
                    _waiting.Remove(waiting);
                    if (!left.BinningOff) {
                        LogPutBackLater();
                    }
                }
                if (!inBuild && _state is Failed or Stopped && ReferenceEquals(_messageOf, waiting)) {
                    (_message, _messageReason) = WithLeftovers(waiting.Message, waiting.Reason, left, waiting.Changes);
                }
            }
            return !left.Waits;
        } finally {
            _puttingBack = false;
            claim?.Dispose();
            _putBack.Release();
        }
    }

    /// <summary>What waits for the profile that the guider has open; not <c>Known</c> while the guider does not answer, guides
    /// or takes darks, or while the next try has to wait. A build that a person starts does not wait when the binning is known.</summary>
    private async Task<(bool Known, Waiting? Waiting)> WaitsHereAsync(bool inBuild) {
        if (!_rig.GuiderConnected() || _rig.GuiderBusy() || !await _rig.GuiderFreeAsync(CancellationToken.None).ConfigureAwait(false)
                || await FactsQuietlyAsync(CancellationToken.None, fresh: true).ConfigureAwait(false) is not { } facts) {
            lock (_gate) {
                _waiting.ForEach(w => w.Changes.BinningAfterTry = null);
            }
            return (false, null);
        }
        lock (_gate) {
            var here = _waiting.FirstOrDefault(w => MayBeHere(w) && w.Changes.Path == facts.Library?.Path);
            if (here is not null) {
                var atOnce = false;
                if (facts.Binning is int now) {
                    here.Changes.Binning = now; // it can be back already: the guider took it, and its camera connected later
                    atOnce = inBuild || now != here.Changes.BinningAfterTry || now == here.Changes.StartBinning;
                } else {
                    here.Changes.BinningAfterTry = null;
                }
                if (!atOnce && Environment.TickCount64 < here.Changes.NextTryWithoutCamera) {
                    return (false, null); // each try takes the guider's equipment off and on
                }
            }
            return (here is not null || facts.Library is not null, here);
        }
    }

    /// <summary>A copy from before a build that this run of Ara knows nothing of: Ara ended in the middle of it. It is taken up
    /// once the guider says the binning, which may have to go back too.</summary>
    private void NoteCopyLeftBehind(GuideDarksFacts? facts) {
        if (facts is not { KeepsCopies: true, Binning: int now, Library: { Path: { } path } library }) {
            return;
        }
        bool KnownLocked() => _disposed || RunningLocked || _waiting.Any(w => w.Changes.Path == path && MayBeHere(w));
        int ended;
        lock (_gate) {
            if (KnownLocked()) {
                return;
            }
            ended = _copiesSettled;
        }
        // Looked for without the gate: a slow disk must not hold up the page and Stop.
        if (_rig.Copies(path).Select(GuideDarksRules.BeforeBuildBinning).FirstOrDefault(b => b is not null) is not int start) {
            return;
        }
        lock (_gate) {
            if (KnownLocked() || ended != _copiesSettled) {
                return; // that copy was a build's own, and may be gone by now: the next read looks again
            }
            WaitLocked(new Waiting(new Changes {
                StartBinning = start,
                Binning = now,
                Before = library with { Exists = true, Loaded = !library.DefectMapLoaded },
                Path = path,
                HasBackup = true,
                Unloaded = true,
                FileWritten = true,
            }, null, null, null, Found: true));
        }
    }

    /// <summary>How many builds and put-backs have ended: each may have taken its copy away. Guarded by _gate.</summary>
    private int _copiesSettled;

    /// <summary>The guider corrects its frames with what it did before the build: its darks, its defect map or nothing. False
    /// when the guider gave no answer or is gone after it.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Loading the earlier darks again is best-effort: the file is there, and the page shows what is loaded.")]
    private async Task<bool> LoadBeforeAsync(Changes changes) {
        if (changes.Before is not { } before) {
            return true;
        }
        try {
            await _rig.SetLoadedAsync(before.Loaded, before.DefectMapLoaded, CancellationToken.None).ConfigureAwait(false);
            return true;
        } catch (Exception ex) {
            LogDarksNotRestored(ex);
            return ex is not GuiderRpcException { Code: PHD2Guider.NoAnswerCode }
                && await _rig.GuiderFreeAsync(CancellationToken.None).ConfigureAwait(false);
        }
    }

    // A change that is under way may already have happened when it throws: the build then does not know the binning, and puts
    // it back.
    private async Task<int> SetBinningAsync(int binning, Changes changes) {
        changes.Binning = 0;
        changes.Unloaded = true;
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
        Justification = "Putting the exposure back is best-effort: the guider's own dark build leaves its exposure alone.")]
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

    [LoggerMessage(Level = LogLevel.Information, Message = "Guide darks: the guider has again what it had before the build that ended early")]
    private partial void LogPutBackLater();

    [LoggerMessage(Level = LogLevel.Warning, Message = "Guide darks: the event {Type} could not be sent")]
    private partial void LogEventNotSent(string type, Exception ex);
}
