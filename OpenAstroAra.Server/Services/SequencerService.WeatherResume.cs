#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1901 — Resume of a run the bad weather paused on a rig with a dome. Ara never opens the dome, so the person's Resume is
/// what takes such a run on: refused while the dome does not read fully open, with nothing moved; else the mount leaves the
/// park the weather sent it to, and the run goes on as after the automatic resume. A run the weather did not pause, and
/// a run on a rig without a dome while a source watches the weather, never comes here. Unless the weather parked the mount while
/// a pause that only a person ends was on its way (#2459): Ara does not bring that run back, so the Resume has to (<see cref="RunState.PausedBehindDome"/>).
/// </summary>
public sealed partial class SequencerService {

    internal const string WeatherUnparkDescription = "Resumed — unparking the mount";

    /// <summary>How often a Resume looks whether the frame in hand has ended (tests shorten it).</summary>
    internal TimeSpan PauseLandsPollInterval { get; set; } = TimeSpan.FromMilliseconds(500);

    /// <summary>How long a Resume waits for the park that is under way.</summary>
    private static readonly TimeSpan ParkEndsLimit = TimeSpan.FromMinutes(5);

    public Task<IReadOnlyList<Guid>> MarkPausedBehindDomeAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(ids);
        var waiting = new List<Guid>();
        foreach (var (id, run) in _runs) {
            if (!IsAbortableRun(run.State) || !run.DaemonPaused) {
                continue;
            }
            if (ids.Contains(id)) {
                run.PausedBehindDome = true;
            }
            if (run.PausedBehindDome && !run.OnlyAPersonEndsThePause) {
                waiting.Add(id);
            }
        }
        return Task.FromResult<IReadOnlyList<Guid>>(waiting);
    }

    /// <summary>Refuses a Resume of a run that waits behind a dome that is not open. True = the run may leave the weather's
    /// park; false = the usual Resume: the weather did not pause this run, or conditions still read unsafe.
    /// <paramref name="settle"/>: see <see cref="SafetyReactionService.ThePersonResumes"/>.</summary>
    private bool AskTheDome(RunState run, out Action<bool>? settle) {
        settle = null;
        if (!run.PausedBehindDome || !IsAbortableRun(run.State) || _safetyReactionResolver?.Invoke() is not { } safety) {
            return false;
        }
        var (line, isUnsafe) = safety.ThePersonResumes(out settle);
        return line is null ? !isUnsafe : throw new RefusalException(RefusalCatalog.DomeNotOpen, line, new Dictionary<string, object?> {
            ["dome"] = line switch {
                SafetyReactionService.DomeClosedLine => "closed",
                SafetyReactionService.DomeNotSeenLine => "not_seen",
                SafetyReactionService.StillUnsafeLine => "still_unsafe",
                _ => "not_fully_open",
            },
        });
    }

    /// <summary>True = a background task brings the mount out of its park and owns the gate; false = it is not parked, nor on
    /// its way there.</summary>
    private bool TryLeaveTheWeatherPark(Guid id, RunState run, SequenceResumeRequestDto? request) {
        if (_telescopeResolver?.Invoke() is not { } mount || !(StillParked(mount) || MovesNow(mount))) {
            return false;
        }
        if (!run.TryClaimResumeThatWaitsForPause()) {
            return true; // a second tap: the first one's task owns the gate
        }
        var goesOn = TakeOnFromTheWeather(id, run);
        RearmTrackingWatchForResume(id);
        _ = Task.Run(() => LeaveTheWeatherParkAsync(id, run, request?.Refocus == true, mount, goesOn), CancellationToken.None);
        return true;
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A mount that cannot be read is treated as one at rest: the unpark itself then says what is wrong. Log-and-recover boundary.")]
    private static bool MovesNow(ITelescopeMediator mount) {
        try {
            return mount.GetInfo() is { Connected: true, Slewing: true };
        } catch (Exception) {
            return false;
        }
    }

    private bool TakeOnFromTheWeather(Guid id, RunState run) {
        if (run.State is not (SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser)) {
            return false; // the last frame still runs
        }
        run.ResumeWaitsForPause = false;
        if (!TakeOnForUser(run, SequenceRunState.Paused) && !TakeOnForUser(run, SequenceRunState.PausedAwaitingUser)) {
            return false;
        }
        run.SetDescription(WeatherUnparkDescription);
        _ = EmitAsync(WsEventCatalog.SequenceResumed, id, run);
        WriteCheckpointIfOwner(run, id);
        return true;
    }

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Mount boundary: an unpark can throw any driver or HTTP exception. Every one must end with the run paused again and an honest reason, never a faulted background task. Log-and-recover boundary.")]
    private async Task LeaveTheWeatherParkAsync(Guid id, RunState run, bool refocus, ITelescopeMediator mount, bool goesOn) {
        string? failure = null;
        var safety = _safetyReactionResolver?.Invoke();
        var stops = mount as IMountMotionControl;
        var stopsAtStart = run.MountStopsAtResume ?? stops?.AbortEpoch;
        try {
            using var move = CancellationTokenSource.CreateLinkedTokenSource(run.Cts.Token);
            // The frame that was in hand when the weather turned may still finish: the mount stays where it is until then.
            while (!goesOn && !(goesOn = TakeOnFromTheWeather(id, run))) {
                if (!IsAbortableRun(run.State)) {
                    run.ReleaseResumeRefinementClaim();
                    return;
                }
                await Task.Delay(PauseLandsPollInterval, move.Token).ConfigureAwait(false);
            }
            // The weather's park may still be under way: an unpark in the middle of it would be undone by its end.
            var parking = System.Diagnostics.Stopwatch.GetTimestamp();
            while (MovesNow(mount) && System.Diagnostics.Stopwatch.GetElapsedTime(parking) < ParkEndsLimit) {
                await Task.Delay(PauseLandsPollInterval, move.Token).ConfigureAwait(false);
            }
            using var watchEnd = new CancellationTokenSource();
            var watch = stops is null ? Task.CompletedTask : WatchForMountStopAsync(stops, stopsAtStart!.Value, move.Cancel, watchEnd.Token);
            try {
                if (run.PauseAskedDuringRefinement || (stops is not null && stops.AbortEpoch != stopsAtStart)) {
                    failure = MountStoppedFailure; // it rained again, or somebody stopped the mount, while the frame ended
                } else if (safety?.DomeInTheWay() is not null) {
                    failure = "the dome is not open any more";
                } else if (!await mount.UnparkTelescope(new Progress<ApplicationStatus>(_ => { }), move.Token).ConfigureAwait(false)) {
                    failure = "the mount did not unpark";
                } else if (safety?.DomeInTheWay() is not null) {
                    failure = "the dome is not open any more";
                } else {
                    mount.SetTrackingEnabled(true);
                }
            } finally {
                await watchEnd.CancelAsync().ConfigureAwait(false);
                await watch.ConfigureAwait(false);
            }
        } catch (Exception ex) when (ex is ObjectDisposedException || (ex is OperationCanceledException && !IsAbortableRun(run.State))) {
            run.ReleaseResumeRefinementClaim(); // Stop or Abort: the run ends through its own token
            return;
        } catch (OperationCanceledException) {
            failure = MountStoppedFailure;
        } catch (Exception ex) {
            LogFlipRecoveryFault(ex, id);
            failure = PlainFailure(ex);
        }
        if (failure is null && stops is not null && stops.AbortEpoch != stopsAtStart) {
            failure = MountStoppedFailure;
        }
        var target = run.PausedTarget;
        if (failure is not null && run.PauseAskedDuringRefinement) {
            run.PausedBehindDome = true; // the weather turned again (its park stopped the unpark), or the person tapped Pause
            EndResumeRefinement(id, run, target);
            return;
        }
        if (failure is not null) {
            var rest = failure == MountStoppedFailure ? "Ara left it where it is"
                : StillParked(mount) ? "The mount is still parked"
                : await RestAgainAsync(mount).ConfigureAwait(false);
            run.PausedBehindDome = true;
            var line = $"Resume could not go on: {failure}. {rest}. Check the mount and the dome, then press Resume";
            // #2067 — a person stopped the mount, and is there: no clock, whose end would park it.
            var person = MountStopWatch.PersonStoppedSince(stops, stopsAtStart);
            run.HeldByMountStop |= person;
            if (run.PauseAgainAfterRecovery(line, needsUser: !person)) {
                AnnouncePause(id, run, needsUser: !person);
                await NotifyFlipResumeAsync(NotificationSeverity.Critical, FlipHoldTitle, line + ".").ConfigureAwait(false);
            }
            return;
        }
        if (safety is not null) {
            await safety.TellThatThePlanGoesOnAsync().ConfigureAwait(false);
        }
        var stoodStill = run.StoppedBeforeMeridian;
        run.StoppedBeforeMeridian = false; // #2406 — the mount tracks again
        run.PausedTarget = null;
        run.SetDescription(ResumedDescription);
        if (target is null || run.Root is not ISequenceContainer root || !ReferenceEquals(target, FindActiveTarget(root))) {
            EndResumeRefinement(id, run, target);
            return;
        }
        var recenter = false;
        try {
            recenter = _centeringResolver?.Invoke() is not null;
            refocus = refocus && _autofocusResolver?.Invoke() is not null;
        } catch (Exception ex) {
            LogResumeRefinementProbeFailed(ex, id);
            refocus = false;
        }
        if (stoodStill && NextFlipTrigger(root) is { } flip && IsFor(flip, target)) {
            AskFlipFirstAlsoInAStep(run, flip); // #2406 — looked at once the mount is back on the target
        }
        // The mount points where its park left it, so the pointing is confirmed by plate solve whatever the tap asked.
        await ResumeRefinementAsync(id, run, target, recenter, refocus).ConfigureAwait(false);
    }
}
