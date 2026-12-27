#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// §48.1 auto-flats prompt flow. The flat automation is the §39.5 matching-flats
/// machinery, which regenerates tonight's exact per-filter geometry (focus, gain,
/// offset) from the run's own catalog session — since §48.3 each per-filter block is a
/// native <c>FlatPanelFlats</c> auto-exposure set (panel flavor) or, since §48.4, a
/// <c>SkyFlats</c> twilight set (sky flavor) driven by the §48.7 flat_panel / sky_flat policy.
/// So: on run start the
/// profile's <c>calibration_capture_default</c> decides — "ask" emits the
/// <c>sequence.auto_flats_prompt</c> WS event for WILMA's dialog, "panel_at_end"/
/// "sky_at_twilight" auto-decide, "never" stays silent. The decision (from the profile
/// or the §48.1 decide endpoint) is remembered on the run; when the run COMPLETES,
/// "panel_at_end" generates the §39.5 panel-flats sequence and starts it immediately, and
/// (since §48.4) "sky_at_twilight" generates the sky-flats sequence and ALSO starts it
/// immediately — the sky sequence carries its own <c>WaitForSunAltitude</c> gate, so starting
/// it just parks the run on the wait until the next dawn. A run that ends by day starts none
/// (#1185): the telescope would move by itself in the evening, when nobody asked for it. Nor does a run that
/// ends while another one is live, and a plan that starts ends such flats: both would use the one telescope.
/// One singleton serves both
/// <see cref="ISequencerService"/> and <see cref="IAutoFlatsService"/> (§8.1 pattern).
/// </summary>
public sealed partial class SequencerService : IAutoFlatsService {

    private readonly IProfileStore? _profileStore;
    private readonly Func<ICalibrationService?>? _calibrationResolver;
    private readonly INotificationService? _notifications;

    internal const string ChoicePanelAtEnd = "panel_at_end";
    internal const string ChoiceSkyAtTwilight = "sky_at_twilight";
    internal const string ChoiceLater = "later";

    public async Task<OperationAcceptedDto> ProvideDecisionAsync(Guid sequenceId, AutoFlatsDecisionRequestDto request, string? idempotencyKey, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        var choice = request.Choice?.Trim().ToLowerInvariant() switch {
            ChoicePanelAtEnd => ChoicePanelAtEnd,
            ChoiceSkyAtTwilight => ChoiceSkyAtTwilight,
            ChoiceLater or "never" => ChoiceLater,
            _ => throw new ArgumentException($"unknown auto-flats choice '{request.Choice}'", nameof(request)),
        };

        if (_runs.TryGetValue(sequenceId, out var run) && !IsTerminal(run.State)) {
            run.AutoFlatsChoice = choice == ChoiceLater ? null : choice;
        }
        // A decision for an unknown/finished run still records the preference
        // below when asked — the user answered the dialog; losing the "remember"
        // because the run raced to completion would be surprising.

        if (request.Remember) {
            PersistCaptureDefaultQuietly(choice == ChoiceLater ? "never" : choice);
        }

        await EmitAutoFlatsEventAsync(WsEventCatalog.SequenceAutoFlatsDecided, new JsonObject {
            ["sequence_id"] = sequenceId.ToString(),
            ["choice"] = choice,
            ["remembered"] = request.Remember,
            ["source"] = "user",
        }).ConfigureAwait(false);
        LogAutoFlatsDecided(sequenceId, choice, request.Remember);
        return PlaceholderEquipmentHelpers.Accepted("sequence.auto-flats-decision", idempotencyKey);
    }

    // Sync profile read on the start path — the choice must land on the run
    // BEFORE the worker launches (#735 race). Fail toward asking, never toward
    // silently skipping calibration.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort profile read on the start path: a store fault degrades to the ask default; logged, never thrown into StartAsync.")]
    private string ResolveAutoFlatsToken() {
        try {
            return _profileStore?.GetSafetyPolicies().CalibrationCaptureDefault ?? "ask";
        } catch (Exception ex) {
            LogAutoFlatsPolicyReadFailed(ex);
            return "ask";
        }
    }

    // Background WS announcement only — the run's choice was already set
    // synchronously by StartCore.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Background announce boundary: a WS fault must never affect the run that just started; logged, never rethrown.")]
    private async Task EmitAutoFlatsAnnouncementAsync(Guid sequenceId, Guid runId, string token) {
        try {
            switch (token) {
                case ChoicePanelAtEnd:
                case ChoiceSkyAtTwilight:
                    await EmitAutoFlatsEventAsync(WsEventCatalog.SequenceAutoFlatsDecided, new JsonObject {
                        ["sequence_id"] = sequenceId.ToString(),
                        ["choice"] = token,
                        ["remembered"] = true,
                        ["source"] = "profile",
                    }).ConfigureAwait(false);
                    break;
                case "never":
                    break;
                default:
                    await EmitAutoFlatsEventAsync(WsEventCatalog.SequenceAutoFlatsPrompt, new JsonObject {
                        ["sequence_id"] = sequenceId.ToString(),
                        ["run_id"] = runId.ToString(),
                    }).ConfigureAwait(false);
                    break;
            }
        } catch (Exception ex) {
            LogAutoFlatsAnnounceFailed(ex, sequenceId);
        }
    }

    // Fired from the worker's finally when a COMPLETED run carries a choice.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "End-of-night automation boundary: a generation/start fault posts a notification and never throws into the worker teardown.")]
    internal async Task ExecuteAutoFlatsAsync(Guid sequenceId, Guid sessionId, string choice, DateTimeOffset? at = null) {
        try {
            var calibration = _calibrationResolver?.Invoke();
            if (calibration is null) {
                return;
            }
            var skyFlavor = choice != ChoicePanelAtEnd;
            var dawn = skyFlavor ? FindNextDawn(at ?? DateTimeOffset.UtcNow) : NextDawn.Now;
            var noDawn = dawn is NextDawn.SunIsUp or NextDawn.None;
            var generated = await calibration.GenerateMatchingFlatsAsync(
                sessionId,
                // The user asked for flats tonight: a filter is skipped only when its flats were
                // verified at the lights' rotator angle, never on an assumed match (no rotator).
                // With no dawn to take them at, the plan alone says whether any flats are missing.
                new MatchingFlatsRequestDto(OverrideFrameCount: null, OverrideTargetAdu: null, GenerateOnly: noDawn,
                    Flavor: skyFlavor ? "sky" : "panel", ReshootAssumedCoverage: true),
                idempotencyKey: null,
                CancellationToken.None).ConfigureAwait(false);
            if (noDawn && generated.TotalFlatFrames > 0) {
                LogAutoFlatsNoDawn(sequenceId, dawn);
                await NotifySkyFlatsNotTakenAsync(dawn).ConfigureAwait(false);
                return;
            }
            if (generated.GeneratedSequenceId is not Guid flatsId || generated.TotalFlatFrames <= 0) {
                LogAutoFlatsNothingToCapture(sequenceId, sessionId);
                // No sequence for another reason (no sequence store wired): nothing true to tell
                // the user about their flats.
                if (generated.Steps.Count > 0) {
                    return;
                }
                // The session has lights (the generator would have thrown otherwise), so an empty
                // plan means every filter is already covered by flats verified at the same setup.
                await NotifyAutoFlatsQuietlyAsync("Tonight's flats are already covered",
                    "Every filter you imaged tonight already has flats taken through the same setup (filter and rotator angle), "
                    + "so no new flats were captured. Capture them again from Calibration if anything in the optical train changed.").ConfigureAwait(false);
                return;
            }

            // Both flavors auto-start now: the §48.4 sky sequence carries its own twilight wait
            // (WaitForSunAltitude) + slew, so starting it immediately just parks the run on the
            // wait until dawn brightens.
            // announce:false — the flats run must not prompt about calibrating the calibration,
            // nor re-tag itself for a second execute pass.
            if (!StartCore(flatsId, announceAutoFlats: false, nextDawnOnly: skyFlavor)) {
                await SkyFlatsGiveWayAsync(flatsId).ConfigureAwait(false);
                return;
            }
            LogAutoFlatsStarted(sequenceId, flatsId, generated.TotalFlatFrames);
            if (skyFlavor) {
                await NotifyAutoFlatsQuietlyAsync("Twilight sky flats armed",
                    $"Your sequence completed and \"{generated.GeneratedSequenceName}\" is running — {(dawn == NextDawn.Now ? "" : "it waits for the next dawn, then ")}"
                    + $"the telescope moves to the sky-flat position and takes {generated.TotalFlatFrames} matching flats, adapting the exposure to the sky. "
                    + "If the mount is parked, unpark it first: Ara does not unpark it by itself, and the run would pause.").ConfigureAwait(false);
            } else {
                await NotifyAutoFlatsQuietlyAsync("End-of-session flats started",
                    $"Your sequence completed and \"{generated.GeneratedSequenceName}\" is now capturing {generated.TotalFlatFrames} matching flats — "
                    + "each filter replays tonight's focus position, gain, and offset. Light your flat panel if it isn't already on.").ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogAutoFlatsExecuteFailed(ex, sequenceId, sessionId);
            await NotifyAutoFlatsQuietlyAsync("End-of-session flats could not be prepared",
                "Your sequence completed, but generating the matching-flats sequence failed. "
                + "You can still capture them anytime: Image Library → tonight's session → \"Capture Matching Flats\".").ConfigureAwait(false);
        }
    }

    /// <summary>#1185 — when sky flats that Ara starts by itself can be taken.</summary>
    internal enum NextDawn {
        /// <summary>It is dawn, and bright enough.</summary>
        Now,
        /// <summary>Within a day, with no daylight before it. Also with no site set: the go-to then refuses for that.</summary>
        Ahead,
        /// <summary>The sun is up: too late.</summary>
        SunIsUp,
        /// <summary>Not within a day: a polar night, where the plan would wait for weeks and then move the telescope.</summary>
        None,
    }

    private NextDawn FindNextDawn(DateTimeOffset now) =>
        _profileStore?.GetSiteSettings() is { } site && TelescopeService.HasSite(site.LatitudeDeg, site.LongitudeDeg)
            ? FindNextDawn(now, site.LatitudeDeg, site.LongitudeDeg, CalibrationSequenceBuilder.MorningWaitSunDeg(_profileStore.GetSafetyPolicies().SkyFlatSunAltitude))
            : NextDawn.Ahead;

    /// <param name="fromSunDeg">The sun altitude the plan's wait for the morning ends at.</param>
    internal static NextDawn FindNextDawn(DateTimeOffset now, double latitudeDeg, double longitudeDeg, double fromSunDeg) {
        double Sun(DateTimeOffset at) {
            var (ra, dec) = SiteAstrometry.SunEquatorialDeg(at);
            return SiteAstrometry.AltitudeFromHourAngleDeg(dec, latitudeDeg, SiteAstrometry.LocalSiderealTimeDeg(at, longitudeDeg) - ra);
        }
        if (Sun(now) > -AstroUtil.SunUpperLimbApparentHorizonAltitude) {
            return NextDawn.SunIsUp;
        }
        for (var at = now; at < now.AddDays(1); at = at.AddMinutes(10)) {
            if (Sun(at) > fromSunDeg && Sun(at.AddMinutes(1)) > Sun(at)) {
                return at == now ? NextDawn.Now : NextDawn.Ahead;
            }
        }
        return NextDawn.None;
    }

    private const string SkyFlatsTooLateTitle = "Too late for twilight flats this morning";
    private const string SkyFlatsTooLateMessage = "The sun is up, so Ara did not take them and the telescope did not move. You can start them from Calibration in the evening.";

    /// <summary>The client has these words in its own language (<see cref="NotificationConditions"/>). A warning, because
    /// Simple Mode shows nothing less.</summary>
    private Task NotifySkyFlatsNotTakenAsync(NextDawn why) => why == NextDawn.None
        ? NotifyAutoFlatsQuietlyAsync("No dawn for sky flats today",
            "The sun stays too low here today, so Ara did not take them and the telescope did not move. You can take flats with a panel or screen from Calibration.",
            NotificationConditions.SkyFlatsNoDawn)
        : NotifyAutoFlatsQuietlyAsync(SkyFlatsTooLateTitle, SkyFlatsTooLateMessage, NotificationConditions.SkyFlatsTooLate);

    internal const string WaitsForSkyFlatsDescription = "Waiting for the twilight flats to stop";
    internal const string SkyFlatsMountNotAtRest = "The plan did not start: the telescope still turned for the twilight flats and did not come to rest. Check the telescope, then start the plan again.";
    internal const string SkyFlatsNotOver = "The plan did not start: the twilight flats did not stop in time. Wait a moment, then start the plan again.";

    /// <summary>How long a plan waits for the flats to stop. Their last frame may take 20 s to save, and a mount 2 s or more
    /// to come to rest.</summary>
    internal TimeSpan SkyFlatsStopLimit { get; set; } = TimeSpan.FromSeconds(30);

    /// <summary>For tests: ends that wait as the limit does, at the moment the test chooses. Never set by the daemon.</summary>
    internal CancellationToken SkyFlatsTimeUp { get; set; }

    // #1185 — what the canceled steps of such flats left moving.
    private readonly LeftMoves _skyFlatsMoves = new();

    /// <summary>#1185 — a plan starts: sky flats that Ara started by itself end first, or they would turn the telescope away
    /// from it at dawn. Comes back when their last step has ended, the mount stands still if they had turned it, and a filter
    /// wheel, focuser or rotator they had moved is at rest; or when the new run is stopped.</summary>
    /// <returns>Null: the plan may begin. Else why it may not: they did not let go within <see cref="SkyFlatsStopLimit"/>.</returns>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Whatever keeps the flats from being confirmed over, the plan must not begin beside them, and its run must say so.")]
    private async Task<string?> EndOwnSkyFlatsAsync(Guid startedId, RunState started) {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(started.Cts.Token, SkyFlatsTimeUp);
        limit.CancelAfter(SkyFlatsStopLimit);
        var workers = new List<Task>();
        foreach (var (id, flats) in _runs) {
            if (id == startedId || !flats.NextDawnOnly) {
                continue;
            }
            var framesTaken = flats.OnlyEndsTheNight();
            if (await RequestCancelAsync(id, SequenceRunState.Stopped).ConfigureAwait(false) && !framesTaken) {
                await SkyFlatsGiveWayAsync(id).ConfigureAwait(false);
            }
            if (flats.Worker is { } worker) {
                workers.Add(worker);
            }
        }
        try {
            var letGo = LetGoAsync(workers, limit.Token);
            if (!letGo.IsCompleted) {
                started.SetDescription(WaitsForSkyFlatsDescription);
                await EmitAsync(WsEventCatalog.SequenceProgress, startedId, started).ConfigureAwait(false);
            }
            await letGo.ConfigureAwait(false);
            return null;
        } catch (Exception ex) {
            if (started.Cts.IsCancellationRequested) {
                return null; // the worker's own end says that it was stopped
            }
            var mount = workers.TrueForAll(w => w.IsCompleted) && _skyFlatsMoves.HasMountMove;
            LogAutoFlatsNotOver(ex, startedId, mount);
            return mount ? SkyFlatsMountNotAtRest : SkyFlatsNotOver;
        }
    }

    private async Task LetGoAsync(List<Task> workers, CancellationToken limit) {
        var steps = Task.WhenAll(workers);
        await steps.WaitAsync(limit).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        if (!steps.IsCompleted) {
            limit.ThrowIfCancellationRequested();
        }
        await _skyFlatsMoves.EndAsync(limit).ConfigureAwait(false);
    }

    // The flats whose notice is out: a plan that starts at the same moment sees them, and they see it.
    private readonly ConcurrentDictionary<Guid, byte> _skyFlatsGaveWay = new();

    private Task SkyFlatsGiveWayAsync(Guid flatsId) {
        if (!_skyFlatsGaveWay.TryAdd(flatsId, 0)) {
            return Task.CompletedTask;
        }
        LogAutoFlatsGiveWay(flatsId);
        return NotifyAutoFlatsQuietlyAsync("Twilight flats canceled: another plan is running",
            "You can start them from Calibration when the other plan is over.",
            NotificationConditions.SkyFlatsOtherPlan);
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Preference persistence is best-effort; a store fault must not fail the decision. Logged.")]
    private void PersistCaptureDefaultQuietly(string token) {
        try {
            if (_profileStore is null) {
                return;
            }
            var policy = _profileStore.GetSafetyPolicies();
            _profileStore.PutSafetyPolicies(policy with { CalibrationCaptureDefault = token });
        } catch (Exception ex) {
            LogAutoFlatsPersistFailed(ex, token);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "WS publish is best-effort; a broadcaster fault must not fail the prompt/decision flow. Logged.")]
    private async Task EmitAutoFlatsEventAsync(WsEvent eventType, JsonObject payload) {
        if (_ws is null) {
            return;
        }
        try {
            using var doc = JsonDocument.Parse(payload.ToJsonString());
            await _ws.PublishAsync(eventType, doc.RootElement.Clone(), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogAutoFlatsWsFailed(ex, eventType);
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Notification store faults must never mask the flats automation outcome itself (the §58.7 precedent). Logged.")]
    private async Task NotifyAutoFlatsQuietlyAsync(string title, string message, string? notTaken = null) {
        if (_notifications is null) {
            return;
        }
        try {
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: notTaken is null ? NotificationSeverity.Info : NotificationSeverity.Warning,
                Category: NotificationCategory.Sequence,
                Title: title,
                Message: message,
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: notTaken is null ? null : NotificationConditions.RelatedEntityType,
                RelatedEntityId: notTaken), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogAutoFlatsNotifyFailed(ex);
        }
    }

    [LoggerMessage(EventId = 4801, Level = LogLevel.Information, Message = "§48 auto-flats decision for sequence {SequenceId}: {Choice} (remember={Remember})")]
    private partial void LogAutoFlatsDecided(Guid sequenceId, string choice, bool remember);

    [LoggerMessage(EventId = 4802, Level = LogLevel.Warning, Message = "§48 profile read failed for the calibration capture default; prompting")]
    private partial void LogAutoFlatsPolicyReadFailed(Exception exception);

    [LoggerMessage(EventId = 4803, Level = LogLevel.Warning, Message = "§48 auto-flats announce failed for sequence {SequenceId} (the run is unaffected)")]
    private partial void LogAutoFlatsAnnounceFailed(Exception exception, Guid sequenceId);

    [LoggerMessage(EventId = 4804, Level = LogLevel.Information, Message = "§48 end-of-session flats started: run of sequence {SequenceId} → flats sequence {FlatsSequenceId} ({Frames} frames)")]
    private partial void LogAutoFlatsStarted(Guid sequenceId, Guid flatsSequenceId, int frames);

    [LoggerMessage(EventId = 4805, Level = LogLevel.Information, Message = "§48 sky flats after sequence {SequenceId} not started: next dawn = {Dawn}")]
    private partial void LogAutoFlatsNoDawn(Guid sequenceId, NextDawn dawn);

    [LoggerMessage(EventId = 4806, Level = LogLevel.Information, Message = "§48 nothing to capture: session {SessionId} of sequence {SequenceId} — every filter already has flats from the same setup")]
    private partial void LogAutoFlatsNothingToCapture(Guid sequenceId, Guid sessionId);

    [LoggerMessage(EventId = 4807, Level = LogLevel.Error, Message = "§48 end-of-session flats execution failed for sequence {SequenceId} / session {SessionId}")]
    private partial void LogAutoFlatsExecuteFailed(Exception exception, Guid sequenceId, Guid sessionId);

    [LoggerMessage(EventId = 4808, Level = LogLevel.Warning, Message = "§48 persisting calibration_capture_default='{Token}' failed (best-effort)")]
    private partial void LogAutoFlatsPersistFailed(Exception exception, string token);

    [LoggerMessage(EventId = 4809, Level = LogLevel.Warning, Message = "§48 WS publish of {EventType} failed (best-effort)")]
    private partial void LogAutoFlatsWsFailed(Exception exception, string eventType);

    [LoggerMessage(EventId = 4810, Level = LogLevel.Warning, Message = "§48 flats notification post failed (best-effort)")]
    private partial void LogAutoFlatsNotifyFailed(Exception exception);

    [LoggerMessage(EventId = 4811, Level = LogLevel.Information, Message = "§48 sky flats {FlatsSequenceId} not taken: another plan is running")]
    private partial void LogAutoFlatsGiveWay(Guid flatsSequenceId);

    [LoggerMessage(EventId = 4812, Level = LogLevel.Error, Message = "§48 the plan {SequenceId} was not started: the sky flats did not let go in time (the mount did not come to rest: {Mount})")]
    private partial void LogAutoFlatsNotOver(Exception exception, Guid sequenceId, bool mount);
}