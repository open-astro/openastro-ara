#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Trigger.Platesolving {

    /// <summary>
    /// NINA's "Center After Drift" (#1195): every <see cref="AfterExposures"/> saved LIGHT frames the
    /// newest one is plate-solved from disk, and when its centre has drifted more than
    /// <see cref="DistanceArcMinutes"/> from the target the trigger re-centres (the §28 capture →
    /// solve → sync → re-slew loop through <see cref="ICenteringExecutor"/>) before the next light.
    ///
    /// Headless re-port: the per-frame solve comes through <see cref="IFrameSolveFeed"/> instead of
    /// NINA's image-save follower. Solving is asynchronous and off the capture path — the newest
    /// measurement may lag the exposure that just finished by a frame, exactly as in NINA. A frame
    /// that does not solve (no solver installed, clouds) is logged once and the trigger stays quiet;
    /// it never fails the run for want of a measurement. Removed in the §0.5 conversion (#242) and
    /// re-ported here so imported plans no longer load it as <c>UnknownSequenceTrigger</c>.
    /// </summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class CenterAfterDriftTrigger : SequenceTrigger, IValidatable {

        public CenterAfterDriftTrigger(IFrameSolveFeed? feed = null, ICenteringExecutor? centeringExecutor = null,
                ITelescopeMediator? telescopeMediator = null, ICameraRole? camera = null, IAutofocusExecutor? autofocusExecutor = null, IGuiderRole? guider = null) : base() {
            this.feed = feed;
            this.centeringExecutor = centeringExecutor;
            this.telescopeMediator = telescopeMediator;
            this.camera = camera;
            this.autofocusExecutor = autofocusExecutor;
            this.guider = guider;
            DistanceArcMinutes = 10;
            AfterExposures = 1;
            Coordinates = new InputCoordinates();
        }

        private CenterAfterDriftTrigger(CenterAfterDriftTrigger cloneMe) : this(cloneMe.feed, cloneMe.centeringExecutor, cloneMe.telescopeMediator, cloneMe.camera, cloneMe.autofocusExecutor, cloneMe.guider) {
            CopyMetaData(cloneMe);
        }

        private readonly IFrameSolveFeed? feed;
        private readonly ICenteringExecutor? centeringExecutor;
        private readonly ITelescopeMediator? telescopeMediator;
        private readonly ICameraRole? camera;
        private readonly IAutofocusExecutor? autofocusExecutor;
        private readonly IGuiderRole? guider;

        public override object Clone() {
            return new CenterAfterDriftTrigger(this) {
                TriggerRunner = (SequentialContainer)(TriggerRunner?.Clone() ?? new SequentialContainer()),
                DistanceArcMinutes = DistanceArcMinutes,
                AfterExposures = AfterExposures,
                // Null-safe: a malformed import could deserialize Coordinates as null.
                Coordinates = Coordinates?.Clone() ?? new InputCoordinates(),
            };
        }

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = ImmutableList.CreateRange(value);
                RaisePropertyChanged();
            }
        }

        private InputCoordinates coordinates = null!;

        /// <summary>The place to stay on when the plan does not say where the mount is (<see cref="PlaceIn"/>).</summary>
        [JsonProperty]
        public InputCoordinates Coordinates {
            get => coordinates;
            set {
                coordinates = value;
                RaisePropertyChanged();
            }
        }

        private Coordinates? Own => Coordinates?.Coordinates is { } set && !ItemUtility.IsUnset(set) ? set : null;

        /// <summary>#2501 — the place to stay on while <paramref name="context"/> runs: where the plan has the mount, for a go-to in a block can
        /// have coordinates of its own. The trigger's own coordinates count only when the plan names no target: in a block with a target NINA
        /// stores a copy of that one. Null: nobody named a place, so there is no drift from it.</summary>
        private Coordinates? PlaceIn(ISequenceContainer? context) => ItemUtility.RecenterTarget(context) ?? Own;

        private double distanceArcMinutes;

        /// <summary>Drift (arc minutes) at or beyond which the next light is preceded by a re-centre.</summary>
        [JsonProperty]
        public double DistanceArcMinutes {
            get => distanceArcMinutes;
            set {
                // Keep the old value on a non-positive import rather than throwing (NINA parity).
                if (value > 0.0) {
                    distanceArcMinutes = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int afterExposures;

        /// <summary>Solve every Nth saved light (1 = every light).</summary>
        [JsonProperty]
        public int AfterExposures {
            get => afterExposures;
            set {
                afterExposures = Math.Max(1, value);
                RaisePropertyChanged();
            }
        }

        private readonly object gate = new();
        private double lastDistanceArcMinutes;
        // #2501 — where the last go-to or re-center took the mount; before the first one, the place of the first light. The next round
        // of the block keeps it: the mount is still there.
        private Coordinates? mountAt;
        // A light was solved. Before that a rig can be without a solver, and each move back would fail and pause the plan.
        private bool solverWorks;
        private long lastSeenSequence = -1;
        private int lightsSinceSolve;
        private Task? solveInFlight;
        // Generation stamp instead of an owned CancellationTokenSource (CA1001: triggers are not
        // disposable): a solve that finishes after its block was torn down is simply discarded.
        private int blockGeneration;
        private bool warnedUnsolved;

        /// <summary>The drift measured by the latest solve (arc minutes); 0 after a re-centre.</summary>
        public double LastDistanceArcMinutes {
            get { lock (gate) { return lastDistanceArcMinutes; } }
            private set {
                lock (gate) { lastDistanceArcMinutes = value; }
                RaisePropertyChanged();
            }
        }

        /// <summary>Test/diagnostic readout: a solve is running.</summary>
        public bool SolveInFlight => Volatile.Read(ref solveInFlight) is { IsCompleted: false };

        public override void SequenceBlockInitialize() {
            // The new generation first, then the reset: a solve of the block before that lands in between is cleared by it.
            Interlocked.Increment(ref blockGeneration);
            ResetSolveState();
            // Frames saved before this block (another target's lights) are not this target's drift.
            lastSeenSequence = feed?.LatestLight?.Sequence ?? -1;
        }

        public override void SequenceBlockTeardown() {
            // Orphan any solve still running for this block: its result must not carry into the next target.
            Interlocked.Increment(ref blockGeneration);
            ResetSolveState();
        }

        /// <summary>Keeps a measured drift, unless its block ended meanwhile. One step under the gate: a block that ends
        /// after the check waits with its reset, and clears this value.</summary>
        private bool TryKeepDrift(double arcMinutes, int generation) {
            lock (gate) {
                if (Volatile.Read(ref blockGeneration) != generation) {
                    return false;
                }
                (lastDistanceArcMinutes, solverWorks) = (arcMinutes, true);
            }
            RaisePropertyChanged(nameof(LastDistanceArcMinutes));
            return true;
        }

        private void ResetSolveState() {
            LastDistanceArcMinutes = 0;
            lightsSinceSolve = 0;
            warnedUnsolved = false;
        }

        public override bool ShouldTrigger(ISequenceItem? previousItem, ISequenceItem? nextItem) {
            // Every saved light advances the solve cadence, whatever comes next in the plan.
            if (feed is not null && previousItem is IExposureItem previous && previous.ImageType == "LIGHT") {
                var latest = feed.LatestLight;
                if (latest is not null && latest.Sequence > lastSeenSequence) {
                    lastSeenSequence = latest.Sequence;
                    lightsSinceSolve++;
                    if (lightsSinceSolve >= AfterExposures && !SolveInFlight) {
                        lightsSinceSolve = 0;
                        StartSolve(latest.FrameId, PlaceIn(previousItem.Parent));
                    }
                }
            }

            var goTo = nextItem is ParallelContainer together ? together.GetItemsSnapshot().FirstOrDefault(item => item is ISkyTargetStep && item.Status != SequenceEntityStatus.DISABLED) : nextItem;
            if (goTo is ISkyTargetStep step && BlockTarget.Find(step) is { } target) {
                mountAt = target;
            }
            if (nextItem is not IExposureItem exposureItem) { return false; }
            if (exposureItem.ImageType != "LIGHT") { return false; }

            var place = PlaceIn(nextItem.Parent);
            double drift;
            lock (gate) {
                // The plan went into or out of a block, and no go-to took the mount to the place of the light.
                if (place is not null && mountAt is not null && solverWorks) {
                    lastDistanceArcMinutes = Math.Max(lastDistanceArcMinutes, ArcMinutes(mountAt, place));
                }
                drift = lastDistanceArcMinutes; // here: a solve that ends now writes the distance of the light before over it
            }
            // Without a place now (a move to an altitude and azimuth since), the drift from the place before counts no more.
            if (drift >= DistanceArcMinutes && place is not null) {
                Logger.Info(string.Create(CultureInfo.InvariantCulture, $"Drift exceeded threshold: {drift:0.##} / {DistanceArcMinutes:0.##} arc minutes"));
                if (!IsVetoedByImminentMeridianFlip(nextItem)) {
                    return true;
                }
                Logger.Warning("CenterAfterDrift should be triggered, however the meridian flip is too close to be executed");
            }
            mountAt ??= place;
            return false;
        }

        private static double ArcMinutes(Coordinates from, Coordinates to) =>
            (from.Transform(Epoch.J2000) - to.Transform(Epoch.J2000)).Distance.ArcMinutes;

        private void StartSolve(Guid frameId, Coordinates? place) {
            var generation = Volatile.Read(ref blockGeneration);
            Volatile.Write(ref solveInFlight, Task.Run(() => MeasureDriftAsync(frameId, place, generation), CancellationToken.None));
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Background measurement boundary: a solver/IO fault must degrade to 'no measurement' (logged), never fault the run loop. Log-and-recover boundary.")]
        private async Task MeasureDriftAsync(Guid frameId, Coordinates? place, int generation) {
            try {
                var solved = feed is null ? null : await feed.SolveFrameAsync(frameId, CancellationToken.None).ConfigureAwait(false);
                if (Volatile.Read(ref blockGeneration) != generation) {
                    return; // the block ended while solving
                }
                if (solved is null) {
                    if (!warnedUnsolved) {
                        warnedUnsolved = true;
                        Logger.Warning($"Center after drift: light frame {frameId} did not plate-solve — drift is not being measured until a frame solves (is a plate solver installed and configured?)");
                    }
                    return;
                }
                if (place is not { } target) {
                    return;
                }
                var distance = ArcMinutes(solved, target);
                if (!TryKeepDrift(distance, generation)) {
                    return; // the block ended while measuring
                }
                Logger.Info(string.Create(CultureInfo.InvariantCulture, $"Drift: {distance:0.##} / {DistanceArcMinutes:0.##} arc minutes"));
            } catch (Exception ex) {
                Logger.Error($"Center after drift: measuring frame {frameId} failed", ex);
            }
        }

        public override async Task Execute(ISequenceContainer context, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (centeringExecutor is null) {
                // Prototype-only construction — fail loudly rather than silently skipping the re-centre.
                throw new SequenceEntityFailedException("Center-after-drift is not wired for sequence execution on this daemon.");
            }
            var target = PlaceIn(context)
                ?? throw new SequenceEntityFailedException("Center-after-drift has no target coordinates.");
            var drift = LastDistanceArcMinutes;
            progress?.Report(new ApplicationStatus {
                Status = string.Create(CultureInfo.InvariantCulture, $"Target drifted {drift:0.#}′ — re-centering"),
            });
            Logger.Info(string.Create(CultureInfo.InvariantCulture, $"Center after drift: {drift:0.##}′ from {target} — re-centering"));
            // A failed re-centre may leave the mount off the target: tried once more, then the run pauses, as a go-to does.
            var block = ItemUtility.GetTargetBlockFrom(context);
            var gate = ItemUtility.GetPauseGate(context);
            try {
                await GoToOrPause.RunAsync(gate, endsBelowHorizon: block is not null, async atTarget => {
                    await OwedGuiding.StopForAsync(gate, step: null, guider, token); // the light that comes next starts it again
                    await RecenterAsync(centeringExecutor, target, atTarget, progress, token);
                }, progress, token, GoToOrPause.PlanFocuses(context) ? autofocusExecutor : null);
            } catch (TargetBelowHorizonException) when (block is not null) {
                Logger.Error($"Center after drift: the target is below the horizon limit, so the rest of {block.Name} is skipped.");
                _ = block.Interrupt();
                throw;
            }
        }

        private async Task RecenterAsync(ICenteringExecutor executor, Coordinates target, bool atTarget, IProgress<ApplicationStatus>? progress, CancellationToken token) {
            progress ??= new Progress<ApplicationStatus>();
            var centered = atTarget ? await executor.CenterAgainAsync(target, null, progress, token) : await executor.CenterAsync(target, progress, token);
            // The generation bump orphans a solve still running for the frame taken BEFORE this
            // re-centre (AfterExposures = 1 starts one on the same boundary that fired); landing late
            // it would write the old drift back and buy a second, needless re-centre.
            Interlocked.Increment(ref blockGeneration);
            if (!centered.Success) {
                // The drift stays measured: a pause that ends this trigger must find it due again on Resume.
                throw CenteringFailedException.For(centered);
            }
            ResetSolveState();
            mountAt = target;
        }

        public override void AfterParentChanged() {
            if (Parent is null) {
                SequenceBlockTeardown();
                return;
            }
            Validate();
            if (Parent.Status == SequenceEntityStatus.RUNNING) {
                SequenceBlockInitialize();
            }
        }

        public bool Validate() {
            var i = new List<string>();
            if (camera?.GetReading() is { Connected: false }) {
                i.Add("Camera not connected");
            }
            if (telescopeMediator?.GetInfo() is { Connected: false }) {
                i.Add("Mount not connected");
            }
            Issues = i;
            return i.Count == 0;
        }

        public override string ToString() {
            return string.Create(CultureInfo.InvariantCulture, $"Trigger: {nameof(CenterAfterDriftTrigger)}, DistanceArcMinutes: {DistanceArcMinutes}, AfterExposures: {AfterExposures}");
        }
    }
}
