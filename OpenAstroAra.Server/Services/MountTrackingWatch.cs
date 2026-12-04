#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Services;

/// <summary>The watch's read on the mount after one refresh-tick observation.</summary>
public enum TrackingWatchVerdict {
    /// <summary>Nothing to report — not armed, mount in motion/parked, or an episode already reported.</summary>
    Idle,

    /// <summary>Inside the post-command grace window — observations sync expectations, never accuse.</summary>
    Suppressed,

    /// <summary>Tracking reads off while expected on, but not for long enough to call it lost —
    /// a single flapped read (the per-field read maps a transient failure to <c>false</c>) must
    /// not fire a fault (§42.2).</summary>
    Degraded,

    /// <summary>Tracking silently dropped: off for the threshold streak with no daemon command
    /// that explains it. The caller publishes <see cref="Contracts.EquipmentFaultKind.TrackingLost"/>
    /// exactly once per episode.</summary>
    Lost,

    /// <summary>Tracking is back on after a fired episode (the §42.3 re-enable succeeded, or the
    /// user fixed it) — the watch re-arms for a fresh episode.</summary>
    Recovered,
}

/// <summary>
/// §42.2 — detects a mount silently dropping tracking (the "Alpaca <c>Tracking = false</c>
/// unexpectedly" row): tracking was observed on, reads off for
/// <see cref="DefaultDropThreshold"/> consecutive refresh ticks (≈6 s at the 2 s tick — the
/// per-field read maps transient failures to <c>false</c>, so single-tick firing is unsafe),
/// and no daemon-issued command explains it. A tick inside a guide pulse is not counted (#1732). Commands that legitimately change tracking
/// (SetTracking, Park, slews, axis moves) are noted BEFORE dispatch and arm a
/// <see cref="DefaultCommandGraceTicks"/>-tick grace window during which observations update
/// expectations instead of accusing; an observed slew or park is likewise never a drop.
/// Fires once per episode; only an observed tracking=true (or a deliberate tracking-off /
/// park command, or <see cref="Rearm"/> on the user's Resume) re-arms — a §42.3 re-enable the
/// mount rejects must NOT re-fire and loop the reaction service.
///
/// 2026-12-03 rig — for 2 s after a tracking write AlpacaBridge answers with the value it was
/// just given, so a read inside the grace window cannot prove a re-enable worked: only
/// <see cref="ConfirmedOnTicks"/> (tracking=true reads after the window) can.
///
/// 2026-12-03 review — a Tracking read that threw says nothing (the per-field read used to map it to
/// <c>false</c>): it neither adds to the drop streak nor ends it, so a link blip is never a stop. A
/// re-armed episode (the user's Resume) still reports <see cref="TrackingWatchVerdict.Recovered"/> on the
/// first fresh tracking read, so the fault the stop raised is cleared.
///
/// Not internally synchronized — the owning TelescopeService mutates it only under its
/// connection gate (the same discipline as <see cref="DeviceConnectionProbe"/>).
/// </summary>
public sealed class MountTrackingWatch {

    /// <summary>Consecutive tracking-off observations before the drop is declared.</summary>
    public const int DefaultDropThreshold = 3;

    /// <summary>Refresh ticks of grace after any mount command (≈10 s at the 2 s tick) —
    /// covers the window where the command's effect hasn't reached the polled state yet
    /// (e.g. a slew commanded but <c>Slewing</c> not asserted).</summary>
    public const int DefaultCommandGraceTicks = 5;

    /// <summary>Consecutive tracking-off ticks a guide pulse may explain (≈30 s at the 2 s tick).</summary>
    public const int MaxPulseHoldTicks = 15;

    private readonly int _threshold;
    private readonly int _graceTicks;
    private bool _expectTracking;
    // What the in-flight command said tracking should become (null = the last command carries
    // no tracking intent). Held for the grace window so a stale read that raced the command's
    // device write can't resurrect the expectation the command just set (review finding): the
    // GET behind a refresh tick has no ordering guarantee against the command's PUT, so a
    // tracking=true read arriving mid-grace after a deliberate off may predate the write.
    private bool? _commandedTracking;
    private int _dropStreak;
    private int _graceRemaining;
    private int _pulseHeldTicks;
    private bool _episodeFired;
    // Stop Mount: some mounts stop tracking on an abort. Inside its grace window a tracking-off read
    // then says the user's stop took tracking with it, not that tracking was lost.
    private bool _stopCommanded;
    // The user's Resume after a reported loss: the episode may fire again, and a tracking read still ends
    // it as Recovered (so the fault it raised is cleared).
    private bool _rearmed;
    // 2026-12-04 review — a park or tracking-off command ended a reported loss: the next tick reports
    // Recovered once, so the fault it raised is cleared and the mount chip is not left red.
    private bool _endedByCommand;

    /// <summary>2026-12-03 review — counts every mount command the watch is told of (tracking, park, home,
    /// slew, axis move, Stop Mount). A recovery that turns tracking back on stops once this moves by more
    /// than its own writes: the user took the mount over.</summary>
    public long CommandGeneration { get; private set; }

    /// <summary>2026-12-03 review — consecutive tracking=false reads that did not throw, after the grace
    /// window, on a mount neither slewing nor parked. A failed read leaves it as it is.</summary>
    public int ConfirmedOffTicks { get; private set; }

    /// <summary>Consecutive tracking=true reads AFTER the grace window: a re-enable counts as
    /// working only once these come. Reads inside the window never count (the bridge's echo); any
    /// command, or an off, slewing or parked read, starts the count again.</summary>
    public int ConfirmedOnTicks { get; private set; }

    public MountTrackingWatch(int threshold = DefaultDropThreshold, int graceTicks = DefaultCommandGraceTicks) {
        _threshold = threshold < 1 ? 1 : threshold;
        _graceTicks = graceTicks < 0 ? 0 : graceTicks;
    }

    /// <summary>A deliberate SetTracking command. Tracking-off clears any fired episode
    /// (the user/daemon chose off — the next on starts fresh); tracking-on does NOT — a
    /// rejected §42.3 re-enable must not re-fire, only an observed recovery re-arms.</summary>
    public void NoteTrackingCommanded(bool enabled) {
        _expectTracking = enabled;
        _commandedTracking = enabled;
        _dropStreak = 0;
        _graceRemaining = _graceTicks;
        _stopCommanded = false;
        ConfirmedOnTicks = 0;
        ConfirmedOffTicks = 0;
        CommandGeneration++;
        if (!enabled) {
            _endedByCommand |= _episodeFired;
            _episodeFired = false;
            _rearmed = false;
        }
    }

    /// <summary>A park/home command — parking legitimately ends with tracking off.</summary>
    public void NoteParkCommanded() {
        _expectTracking = false;
        _commandedTracking = false; // parking ends with tracking off
        _dropStreak = 0;
        _graceRemaining = _graceTicks;
        _endedByCommand |= _episodeFired;
        _episodeFired = false;
        _rearmed = false;
        _stopCommanded = false;
        ConfirmedOnTicks = 0;
        ConfirmedOffTicks = 0;
        CommandGeneration++;
    }

    /// <summary>Any other motion command (slew, unpark, axis move, abort) — arms the grace
    /// window without changing what tracking state is expected afterwards.</summary>
    public void NoteMotionCommanded() {
        _commandedTracking = null; // motion carries no tracking intent — supersede any stale one
        _dropStreak = 0;
        _graceRemaining = _graceTicks;
        _stopCommanded = false;
        ConfirmedOnTicks = 0;
        ConfirmedOffTicks = 0;
        CommandGeneration++;
    }

    /// <summary>Stop Mount — as <see cref="NoteMotionCommanded"/>, but a mount whose abort also stops
    /// tracking is not accused: a tracking-off read inside the grace window makes off expected.</summary>
    public void NoteStopCommanded() {
        NoteMotionCommanded();
        _stopCommanded = true;
    }

    /// <summary>The user's Resume: a fired episode may fire again, so a mount still stopped after the
    /// Resume is caught again. What tracking is expected stays as it is, so a deliberate tracking-off
    /// (or a park seen since) stays quiet. The episode stays open until a tracking read, which reports
    /// <see cref="TrackingWatchVerdict.Recovered"/> (the fault it raised is cleared).</summary>
    public void Rearm() {
        if (!_episodeFired) {
            return;
        }
        _rearmed = true;
        _dropStreak = 0;
    }

    /// <summary>Fresh session — called at connect adoption and on connection-lost trip.</summary>
    public void Reset() {
        _pulseHeldTicks = 0;
        _expectTracking = false;
        _commandedTracking = null;
        _dropStreak = 0;
        _graceRemaining = 0;
        _episodeFired = false;
        _endedByCommand = false;
        _rearmed = false;
        _stopCommanded = false;
        ConfirmedOnTicks = 0;
        ConfirmedOffTicks = 0;
    }

    /// <summary>One call per refresh tick with the freshly-read runtime state. <paramref name="trackingKnown"/>
    /// false = the Tracking read threw (<paramref name="tracking"/> is then only a fallback).</summary>
    public TrackingWatchVerdict Observe(bool tracking, bool slewing, bool parked, bool pulseGuiding = false, bool trackingKnown = true) {
        if (_endedByCommand) {
            // The rest of this tick is skipped: the command's grace window starts on the next one.
            _endedByCommand = false;
            return TrackingWatchVerdict.Recovered;
        }
        if (_graceRemaining > 0) {
            _graceRemaining--;
            _dropStreak = 0;
            if (!trackingKnown) {
                if (_graceRemaining == 0) {
                    _commandedTracking = null;
                    _stopCommanded = false;
                }
                return TrackingWatchVerdict.Suppressed; // a failed read syncs nothing
            }
            // Sync expectations from whatever the command settled into — but an observation may
            // only move the expectation TOWARD the commanded direction: a tracking=true read
            // arriving mid-grace after a deliberate off can be a stale GET that raced the
            // command's PUT, and letting it win would poison the expectation and fire a
            // spurious TrackingLost right after the user's own command (review finding).
            if (parked) {
                _expectTracking = false;
            } else if (tracking && !slewing && _commandedTracking != false) {
                _expectTracking = true;
            } else if (!tracking && !slewing && _stopCommanded) {
                _expectTracking = false; // the user's Stop Mount took tracking with it
            }
            if (!tracking || slewing || parked) {
                ConfirmedOnTicks = 0;
            }
            if (_graceRemaining == 0) {
                _commandedTracking = null; // grace over — the command's effect is now settled state
                _stopCommanded = false;
            }
            return TrackingWatchVerdict.Suppressed;
        }
        if (slewing || parked) {
            ConfirmedOnTicks = 0;
            ConfirmedOffTicks = 0;
            _dropStreak = 0;
            if (parked) {
                _expectTracking = false;
            }
            return TrackingWatchVerdict.Idle;
        }
        if (tracking) {
            // Arms the watch even for handset/driver-initiated tracking the daemon never commanded.
            _expectTracking = true;
            _dropStreak = 0;
            _pulseHeldTicks = 0;
            ConfirmedOnTicks++;
            ConfirmedOffTicks = 0;
            if (_episodeFired) {
                _episodeFired = false;
                _rearmed = false;
                return TrackingWatchVerdict.Recovered;
            }
            return TrackingWatchVerdict.Idle;
        }
        if (!trackingKnown) {
            // A failed read is neither on nor off: the streak and both counts stay as they are.
            return _expectTracking && (!_episodeFired || _rearmed) ? TrackingWatchVerdict.Degraded : TrackingWatchVerdict.Idle;
        }
        ConfirmedOnTicks = 0;
        // 2026-12-04 review — an iOptron reads tracking off for the length of a guide pulse (#1732): that read
        // is not a fresh real off for the stop's recheck, which then waits for one or times out.
        if (!pulseGuiding) {
            ConfirmedOffTicks++;
        }
        if (!_expectTracking || (_episodeFired && !_rearmed)) {
            return TrackingWatchVerdict.Idle;
        }
        // #1732 — an iOptron reads Tracking false for the length of a guide pulse. Such a tick says nothing
        // either way: the streak is held, not cleared, so a real drop under constant pulsing still adds up.
        // The hold is bounded, so a pulse flag that never clears cannot hide a drop for good.
        if (pulseGuiding && _pulseHeldTicks < MaxPulseHoldTicks) {
            _pulseHeldTicks++;
            return TrackingWatchVerdict.Degraded;
        }
        _dropStreak++;
        if (_dropStreak >= _threshold) {
            _episodeFired = true;
            _rearmed = false;
            _dropStreak = 0;
            return TrackingWatchVerdict.Lost;
        }
        return TrackingWatchVerdict.Degraded;
    }
}
