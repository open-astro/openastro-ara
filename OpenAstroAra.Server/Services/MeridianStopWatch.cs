#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2044 — with the meridian flip off and "Stop before meridian" set to N minutes, nothing else stops a mount that
/// tracks into the pier (the flip trigger is inert with AutoFlip off). Every tick this watch reads the profile and
/// the mount; when the target is N minutes or less before the meridian and the mount tracks, it stops tracking
/// (<see cref="ITelescopeMediator.SetTrackingEnabled"/>), pauses the active runs
/// (<see cref="ISequencerService.PauseActiveRunsAsync(CancellationToken)"/>) and publishes
/// <see cref="WsEventCatalog.TelescopeLimitReached"/>. It runs with or without a plan, never slews or parks, and
/// does nothing with the flip on. One trip per approach: it re-arms once the target is outside the window again
/// (past the meridian, or a slew elsewhere), so a user who turns tracking back on inside the window is not fought. It
/// re-arms too when a run was started or resumed since (#2344): the plan's go-to turns tracking on again, and nothing else
/// would stop that mount before the pier.
/// <para>Three watches share the job and none covers another's case: the flip trigger stops before the meridian with
/// the flip on (<c>meridian_pause_min</c>), this one with the flip off (<c>stop_before_meridian_min</c>), and
/// <see cref="MountClearanceWatch"/> at the clearance altitude with either. As that one does, this watch stops guiding
/// too (a guider chasing the star would push the mount on), and a stop the mount did not take is sent again each tick,
/// past the meridian too, until it is taken, tracking reads off or the mount points elsewhere: the mount never tracks
/// on because one write failed. The runs are paused and the event is sent once.</para>
/// </summary>
public sealed partial class MeridianStopWatch : BackgroundService {

    /// <summary>The tick. The smallest stop-before is 5 min, so 15 s costs at most a quarter of a minute.</summary>
    public static readonly TimeSpan DefaultInterval = TimeSpan.FromSeconds(15);

    /// <summary>The <c>limit</c> token of the event payload.</summary>
    public const string StopBeforeMeridianLimit = "stop_before_meridian";

    // A sidereal hour of hour angle passes in this many solar hours.
    private const double SolarPerSiderealHour = 0.99726956633;

    private readonly IProfileStore _profiles;
    private readonly ITelescopeMediator _telescope;
    private readonly Func<ISequencerService?> _sequencer;
    private readonly IWsBroadcaster? _ws;
    private readonly ILogger<MeridianStopWatch> _logger;
    private readonly TimeSpan _interval;
    // How far (RA or Dec, degrees) the mount may read from where the failed stop found it and still be on the same target.
    private const double SameTargetDeg = 1.0;

    private readonly IGuiderService? _guider;
    private readonly INotificationService? _notifications;
    private bool _tripped;
    // The sequencer's RunsSetGoing when the watch tripped.
    private long _runsSetGoingAtTrip;
    // Where the mount pointed when its tracking did not stop; null when nothing is owed.
    private Coordinates? _stopOwedAt;

    public MeridianStopWatch(IProfileStore profiles, ITelescopeMediator telescope, Func<ISequencerService?> sequencer,
            IWsBroadcaster? ws, ILogger<MeridianStopWatch> logger, TimeSpan? interval = null,
            IGuiderService? guider = null, INotificationService? notifications = null) {
        _profiles = profiles;
        _telescope = telescope;
        _sequencer = sequencer;
        _ws = ws;
        _logger = logger;
        _interval = interval ?? DefaultInterval;
        _guider = guider;
        _notifications = notifications;
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A background watch: a profile, mount or broadcaster fault on one tick is logged and the next tick tries again; it must never end the loop.")]
    protected override async Task ExecuteAsync(CancellationToken stoppingToken) {
        using var timer = new PeriodicTimer(_interval);
        while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false)) {
            try {
                await TickAsync(stoppingToken).ConfigureAwait(false);
            } catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) {
                return;
            } catch (Exception ex) {
                LogTickFailed(ex);
            }
        }
    }

    /// <summary>One look at the profile and the mount (internal for tests).</summary>
    internal async Task TickAsync(CancellationToken ct) {
        var policies = _profiles.GetSafetyPolicies();
        var stopBefore = !policies.MeridianFlipAuto && policies.StopBeforeMeridianMin is int n && n > 0 ? n : (int?)null;
        if (stopBefore is null) {
            _tripped = false;
            _stopOwedAt = null;
            return;
        }
        var info = _telescope.GetInfo();
        if (_stopOwedAt is { } owedAt) {
            // The last stop did not take: the mount still tracks toward (or past) the meridian.
            if (info.Connected && info.TrackingEnabled && !info.AtPark && SameTarget(info.Coordinates, owedAt)) {
                if (info.Slewing) {
                    return;
                }
                var taken = _telescope.SetTrackingEnabled(false);
                await StopGuidingQuietlyAsync().ConfigureAwait(false);
                LogStopRepeated(taken);
                if (taken) {
                    _stopOwedAt = null;
                }
                return;
            }
            if (info.Connected) {
                _stopOwedAt = null; // tracking reads off, the mount is parked, or it points elsewhere
            }
        }
        if (MinutesToMeridian(info) is not double minutes || minutes > stopBefore.Value) {
            _tripped = false;
            return;
        }
        var sequencer = _sequencer();
        var runsSetGoing = sequencer?.RunsSetGoing ?? 0;
        if ((_tripped && runsSetGoing == _runsSetGoingAtTrip) || !info.TrackingEnabled || info.Slewing || info.AtPark) {
            return;
        }
        _tripped = true;
        _runsSetGoingAtTrip = runsSetGoing;
        var stopped = _telescope.SetTrackingEnabled(false);
        _stopOwedAt = stopped ? null : info.Coordinates;
        await StopGuidingQuietlyAsync().ConfigureAwait(false);
        var paused = sequencer is not null ? (await sequencer.PauseActiveRunsAsync(ct).ConfigureAwait(false)).Count : 0;
        var detail = Detail(stopBefore.Value, stopped, paused);
        LogTripped(detail);
        // The event goes out first: an app that shows it knows the notice that follows is about the same stop.
        try {
            if (_ws is not null) {
                var payload = new TelescopeLimitReachedPayload(StopBeforeMeridianLimit, stopBefore.Value, stopped, paused, detail);
                await _ws.PublishAsync(WsEventCatalog.TelescopeLimitReached,
                    JsonSerializer.SerializeToElement(payload, AraJsonSerializerContext.Default.TelescopeLimitReachedPayload),
                    ct).ConfigureAwait(false);
            }
        } finally {
            await NotifyQuietlyAsync(stopped, paused, detail).ConfigureAwait(false);
        }
    }

    // The event reaches only an app that is open on a live link. The notice stays in the list, so an app opened in the
    // morning, and Full's bell, say why the mount stopped, as they do for the clearance limit.
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort step: a notification store fault must not end the watch's tick; logged, never rethrown.")]
    private async Task NotifyQuietlyAsync(bool trackingStopped, int runsPaused, string detail) {
        if (_notifications is null) {
            return;
        }
        try {
            // A plan goes back to its own target on Resume, wherever the person slewed. A run that waited for the user already
            // was not paused by this stop, and does the same.
            var planWaits = runsPaused > 0 || _sequencer()?.HasUnfinishedRun == true;
            await _notifications.CreateAsync(new NotificationDto(
                Id: Guid.NewGuid(),
                PostedUtc: DateTimeOffset.UtcNow,
                Severity: NotificationSeverity.Critical,
                Category: NotificationCategory.Safety,
                Title: trackingStopped
                    ? "Meridian limit reached: tracking stopped"
                    : "Meridian limit reached: the mount did NOT stop tracking",
                Message: detail
                    + (!trackingStopped ? ""
                        : planWaits ? " Skip this target, or wait until it is past the meridian. Then resume the plan."
                        : " Slew to another target before you turn tracking back on."),
                Read: false,
                Dismissed: false,
                DismissedUtc: null,
                Payload: null,
                RelatedEntityType: NotificationConditions.RelatedEntityType,
                RelatedEntityId: NotificationConditions.MeridianLimit), CancellationToken.None).ConfigureAwait(false);
        } catch (Exception ex) {
            LogNotifyFailed(ex);
        }
    }

    private static bool SameTarget(Coordinates? now, Coordinates then) =>
        now is not null && Math.Abs(now.Dec - then.Dec) <= SameTargetDeg
            && Math.Abs(AstroUtil.EuclidianModulus(now.RADegrees - then.RADegrees + 180, 360) - 180) <= SameTargetDeg;

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort step: a disconnected or faulting guider must not keep the runs from being paused or the stop from being reported; logged, never rethrown.")]
    private async Task StopGuidingQuietlyAsync() {
        if (_guider is null) {
            return;
        }
        try {
            var guider = await _guider.GetAsync(CancellationToken.None).ConfigureAwait(false);
            if (guider is { State: EquipmentConnectionState.Connected } && guider.Runtime.State != "stopped") {
                await _guider.StopGuidingAsync(null, CancellationToken.None).ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogStopGuidingFailed(ex);
        }
    }

    /// <summary>Solar minutes until the pointing reaches the upper meridian (0 to 24 h; just past it reads ~24 h), or
    /// null when it cannot be said: not connected, no position, no site (sidereal time NaN), or the JNOW transform's
    /// natives missing.</summary>
    internal static double? MinutesToMeridian(TelescopeInfo info) {
        if (!info.Connected || info.Coordinates is null || double.IsNaN(info.SiderealTime)) {
            return null;
        }
        try {
            var ra = info.Coordinates.Transform(Epoch.JNOW).RA;
            return AstroUtil.EuclidianModulus(ra - info.SiderealTime, 24) * 60 * SolarPerSiderealHour;
        } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException
                or BadImageFormatException or TypeInitializationException) {
            return null;
        }
    }

    internal static string Detail(int minutes, bool trackingStopped, int runsPaused) =>
        (trackingStopped
            ? string.Create(CultureInfo.InvariantCulture, $"Tracking stopped {minutes} min before the meridian (meridian flip off).")
            : string.Create(CultureInfo.InvariantCulture, $"The mount did not stop tracking {minutes} min before the meridian (meridian flip off); Ara keeps trying, but stop it by hand."))
        + (runsPaused > 0 ? " Plan paused." : "") + " Ara didn't move the mount.";

    [LoggerMessage(Level = LogLevel.Warning, Message = "Meridian stop (#2044): {Detail}")]
    private partial void LogTripped(string detail);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Meridian stop (#2044): the mount still tracked after the stop; the stop was sent again (taken={Taken})")]
    private partial void LogStopRepeated(bool taken);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Meridian stop (#2044): guiding could not be stopped")]
    private partial void LogStopGuidingFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Meridian stop (#2044): the notification could not be posted")]
    private partial void LogNotifyFailed(Exception ex);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Meridian stop watch tick failed (#2044); retrying next tick")]
    private partial void LogTickFailed(Exception ex);
}
