#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #2368 — what the sky means for a run that another reaction paused (a lost device). This reaction parks the mount for it too,
/// but it brings back only the runs it paused itself. The sequencer asks here before it lets such a run go on.
/// The other way round, a device can be lost while this reaction has the run: then the run goes on when it is safe and the
/// device is back.
/// </summary>
public sealed partial class SafetyReactionService {

    // All under _lock.
    private long _badSkies;                          // the turns to unsafe that the policy acts on
    private bool _takesRuns;                         // a reaction pauses the runs now, and has not written them down yet
    private IReadOnlyCollection<Guid> _bringsBack = []; // the automatic resume has them in hand

    /// <summary>Null = the sky reads unsafe now. Else a number that is a new one after each turn to unsafe: the same number
    /// before and after a pause means that the sky was safe all the time. With the policy "take no action" it stays the same.
    /// </summary>
    internal long? GoodSky {
        get {
            long badSkies;
            lock (_lock) {
                if (!ReadsUnsafeLocked()) {
                    return _badSkies;
                }
                badSkies = _badSkies;
            }
            return ParseAction(ReadPolicies()?.OnUnsafe) is UnsafeAction.Ignore ? badSkies : null;
        }
    }

    // A source that is lost, or misses a poll, leaves the conditions unsafe.
    private bool ReadsUnsafeLocked() => _lastSafe == false || (_unsafeSince is not null && _lastSafe is null);

    /// <summary>This reaction paused run <paramref name="id"/> or took its pause over, and has not let go of it.</summary>
    internal bool Has(Guid id) {
        lock (_lock) {
            return _takesRuns || _pausedRunIds.Contains(id) || _bringsBack.Contains(id);
        }
    }

    /// <summary>Whether run <paramref name="id"/> goes on by itself when it is safe again. Behind a dome the person opens it first.</summary>
    internal bool BringsBack(Guid id) {
        lock (_lock) {
            if (_behindDome || !(_pausedRunIds.Contains(id) || _bringsBack.Contains(id))) {
                return false;
            }
        }
        return ReadPolicies() is { AutoResumeWhenSafe: true };
    }

    internal const string WaitsForADeviceTitle = "Safe again — the plan waits for a device";

    private readonly Func<FaultReactionService?>? _faults;
    internal FaultReactionService? LostDevices => _faults?.Invoke();

    /// <summary>How often a plan that waits for a lost device looks whether it is back (tests shorten it).</summary>
    internal TimeSpan DevicePollInterval { get; set; } = TimeSpan.FromSeconds(2);

    /// <summary>It is safe again. Waits, with the mount left in its park, while a device is away that a plan of this reaction
    /// needs. Ends too when Ara gives the device up, or when the person has to act anyway.</summary>
    private async Task WaitForLostDevicesAsync(CancellationToken ct) {
        var told = false;
        while (DomeInTheWayOfAutoResume() is null) {
            Guid[] ids;
            lock (_lock) {
                ids = [.. _pausedRunIds];
            }
            if (LostDevices is not { } faults || faults.DeviceAwayFor(ids) is null) {
                return;
            }
            // A run the person took on or has to, or that Ara gave the device up for, is not waited for.
            ids = [.. (await StillPausedForTheWeatherAsync(ids).ConfigureAwait(false)).Where(id => !WaitsWithoutADevice(id) && !OnlyAPersonEndsThePause(id))];
            if (faults.DeviceAwayFor(ids) is not { } device) {
                return;
            }
            if (!told) {
                told = true;
                LogResumeWaitsForADevice(device);
                await NotifyQuietlyAsync(NotificationSeverity.Warning, WaitsForADeviceTitle,
                    $"It is safe again, but Ara has lost the {Plain(device)}. The plan stays paused and Ara does not move the mount. "
                    + "It goes on by itself when the device is back.", NotificationConditions.Unsafe).ConfigureAwait(false);
            }
            await Task.Delay(DevicePollInterval, ct).ConfigureAwait(false);
        }
    }

    private static string Plain(DeviceType device) => device switch {
        DeviceType.Telescope => "mount",
        DeviceType.Guider => "guider",
        _ => "camera", // no other device pauses a plan
    };

    private bool WaitsWithoutADevice(Guid id) => _sequencerResolver?.Invoke()?.WaitsWithoutADevice(id) == true;

    private bool OnlyAPersonEndsThePause(Guid id) => _sequencerResolver?.Invoke()?.OnlyAPersonEndsThePause(id) == true;

    private Task TellThatThePlanWaitsWithoutADeviceAsync() {
        LogResumeWithoutADevice();
        return NotifyQuietlyAsync(NotificationSeverity.Warning, PlanStaysPausedTitle,
            "A device was lost during the pause, and Ara does not look for it any more. So the plan does not go on by itself, and Ara "
            + "does not move the mount. Get the rig ready (devices connected, mount unparked), then press Resume.", NotificationConditions.Unsafe);
    }

    private bool LacksADevice(IReadOnlyCollection<Guid> ids) =>
        LostDevices?.DeviceAwayFor(ids) is not null || ids.Any(WaitsWithoutADevice);

    /// <summary>A device was lost after the mount left its park: the mount goes back, and the runs wait as before the unpark.</summary>
    private async Task ParkAgainForALostDeviceAsync(IReadOnlyCollection<Guid> ids) {
        lock (_lock) {
            _pausedRunIds.AddRange(ids.Except(_pausedRunIds).ToArray());
        }
        await ParkQuietlyAsync().ConfigureAwait(false);
    }

    [LoggerMessage(Level = LogLevel.Information, Message = "Auto-resume: it is safe, and the run waits for a lost device ({Device})")]
    private partial void LogResumeWaitsForADevice(DeviceType device);

    [LoggerMessage(Level = LogLevel.Information, Message = "Auto-resume: a lost device was given up — the mount is not moved, and the run waits for the person's Resume")]
    private partial void LogResumeWithoutADevice();

    /// <summary>The sky is or was unsafe during a plan's pause, and only the person's Resume takes the plan on.</summary>
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort words: a sequencer that cannot say counts as no such plan; logged, never rethrown.")]
    private async Task<bool> APlanWaitsForThePersonAsync() {
        try {
            return _sequencerResolver?.Invoke() is { } sequencer
                && (await sequencer.ActiveRunIdsAsync(CancellationToken.None).ConfigureAwait(false)).Any(id => sequencer.WaitsForTheSky(id) == SkyHold.WaitsForThePerson);
        } catch (Exception ex) {
            LogRungFailed("plan_waits", ex);
            return false;
        }
    }

    /// <summary>It is safe again, and a paused plan does not go on by itself: the person hears it. False when there is none.</summary>
    private async Task<bool> TellThatAPlanWaitsForThePersonAsync() {
        if (!await APlanWaitsForThePersonAsync().ConfigureAwait(false)) {
            return false;
        }
        await NotifyQuietlyAsync(NotificationSeverity.Warning, PlanStaysPausedTitle,
            "The sky was unsafe while the plan was paused, so the plan does not go on by itself. "
            + "Get the rig ready (devices connected, dome open, mount unparked), then press Resume.", NotificationConditions.Unsafe).ConfigureAwait(false);
        return true;
    }
}
