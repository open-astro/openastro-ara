#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts;

/// <summary>
/// The conditions a notification can be about, so a client need not read the English title to know it. Such a
/// notification carries <see cref="RelatedEntityType"/> as its related entity type and one of these ids as its
/// related entity id. Two notifications with the same id are about the same condition: the newer one says how it
/// stands now ("Camera lost", then "Camera recovered"), and a client that already shows the condition from a live
/// event (Simple Mode's message for the meridian stop, for dew) does not show the notification as well.
/// </summary>
public static class NotificationConditions {

    /// <summary>The <c>related_entity_type</c> of a notification about a condition.</summary>
    public const string RelatedEntityType = "condition";

    /// <summary>MeridianStopWatch stopped the mount; the live event is <c>telescope.limit_reached</c>. While a plan waited for a
    /// person with the flip on, the payload has <c>plan_waits</c> and <c>tracking_stopped</c> (#2406), and <c>side_unknown</c> when nobody can say on
    /// which side the mount is past the meridian (#2355).</summary>
    public const string MeridianLimit = "mount.meridian_limit";

    /// <summary>MountClearanceWatch stopped the mount.</summary>
    public const string ClearanceLimit = "mount.clearance_limit";

    /// <summary>The manual filter wheel asks for a filter; the live event is <c>equipment.filter_wheel.manual_swap</c>.</summary>
    public const string ManualFilterSwap = "filter_wheel.manual_swap";

    /// <summary>The run waits for a person to turn the camera (#2344); live, it is the run state's <c>camera_turn</c>.</summary>
    public const string CameraTurn = "sequence.camera_turn";

    /// <summary>The Emergency Stop's outcome; the live event is <c>safety.emergency_stop</c>.</summary>
    public const string EmergencyStop = "safety.emergency_stop";

    /// <summary>Conditions turned unsafe, or safe again.</summary>
    public const string Unsafe = "safety.unsafe";

    /// <summary>The link to the guider service, apart from a guiding fault that pauses a run.</summary>
    public const string GuiderLink = "guider.link";

    /// <summary>The guider does not offer the profile's guide exposure, and Ara set the closest one that it does (#2321). The
    /// payload has <c>asked_ms</c> and <c>used_ms</c>.</summary>
    public const string GuideExposureReplaced = "guider.exposure_replaced";

    /// <summary>Twilight sky flats that Ara starts by itself after a night were not taken: the sun was up already (#1185).</summary>
    public const string SkyFlatsTooLate = "flats.sky_too_late";

    /// <summary>The same flats were not taken because no dawn bright enough for them comes within a day (a polar night).</summary>
    public const string SkyFlatsNoDawn = "flats.sky_no_dawn";

    /// <summary>Flats that Ara starts by itself after a night, twilight or panel, were not started, or were ended, because another plan runs.</summary>
    public const string SkyFlatsOtherPlan = "flats.sky_other_plan";

    /// <summary>A device fault and what Ara did about it, per device type: <c>fault.camera</c>, <c>fault.guider</c>.
    /// The cover and the light of a flat panel are one device (<see cref="DeviceTypeExtensions.Canonical"/>).</summary>
    public static string Fault(DeviceType device) => "fault." + device.Canonical().ToString().ToLowerInvariant();
}
