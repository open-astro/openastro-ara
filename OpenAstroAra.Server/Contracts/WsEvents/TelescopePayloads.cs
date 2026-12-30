#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts.WsEvents;

// ADR 0014 step 2, family telescope.*: the typed payloads, tied to their tokens in WsEventCatalog.Payloads.
// Property names serialize snake_case through AraJsonSerializerContext.

/// <summary>Payload of <c>telescope.slew_started</c>: the target (null for a slew nobody aimed: park, home) and where
/// the mount points now, in hours and degrees. A position the mount does not give is null.</summary>
public sealed record TelescopeSlewStartedPayload(
    double? TargetRaHours, double? TargetDecDegrees, double? RaHours, double? DecDegrees);

/// <summary>Payload of <c>telescope.slew_complete</c>: where the mount ended and how long the slew took.</summary>
public sealed record TelescopeSlewCompletePayload(double? FinalRaHours, double? FinalDecDegrees, double DurationSeconds);

/// <summary>Payload of <c>telescope.slew_aborted</c>: where the mount stopped, and why (a
/// <c>MountStopReasons</c> token).</summary>
public sealed record TelescopeSlewAbortedPayload(double? HaltedRaHours, double? HaltedDecDegrees, string Reason);

/// <summary>Payload of <c>telescope.limit_reached</c> (#2044). <c>limit</c> names the limit that tripped: today only
/// <c>stop_before_meridian</c> (the meridian is <c>minutes</c> or less away, and the flip is off or the plan waits for a
/// person). <c>tracking_stopped</c> is
/// false when the mount did not take the tracking-off command. <c>runs_paused</c> counts the runs a pause was asked
/// on (0 with no plan running). <c>detail</c> is the English sentence. <c>plan_waits</c> (#2406): the flip is on and the plan
/// waits for a person; their Resume turns tracking on and flips first. <c>side_unknown</c> (#2355): with <c>plan_waits</c>, the
/// stop came past the meridian, because nobody can say on which side the mount is.</summary>
public sealed record TelescopeLimitReachedPayload(
    string Limit, int Minutes, bool TrackingStopped, int RunsPaused, string Detail, bool? PlanWaits = null, bool? SideUnknown = null);
