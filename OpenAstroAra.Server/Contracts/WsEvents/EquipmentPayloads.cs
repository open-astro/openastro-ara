#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System.Text.Json.Serialization;

namespace OpenAstroAra.Server.Contracts.WsEvents;

// ADR 0014 step 2, family equipment.*: the typed payloads, tied to their tokens in WsEventCatalog.Payloads. Property
// names serialize snake_case through AraJsonSerializerContext; the wire JSON is the one the senders built by hand
// before (EquipmentEventWireTest compares the two). equipment.fault_action_taken still has a hand-built payload.

/// <summary>Payload of <c>equipment.state_changed</c>. <c>device_type</c> and <c>state</c> are lower-case tokens; the
/// device is null when a disconnect cleared it first. <c>details_ready</c> (the device's details were read) and
/// <c>removed</c> (the device left the list) are true, or not in the JSON at all.</summary>
public sealed record EquipmentStateChangedPayload(
    string DeviceType, string? DeviceId, string? DeviceName, string State,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? DetailsReady = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? Removed = null);

/// <summary>Payload of <c>equipment.connected</c>, <c>equipment.disconnected</c> and
/// <c>equipment.connection_failed</c>: the change the <c>equipment.state_changed</c> before it told of.</summary>
public sealed record EquipmentConnectionPayload(string DeviceType, string? DeviceId, string? DeviceName, string State);

/// <summary>Payload of <c>equipment.fault</c>. <c>kind</c> is <c>EquipmentFaultHub.WireToken</c>; <c>detected_utc</c>
/// is a round-trip ("O") UTC time.</summary>
public sealed record EquipmentFaultPayload(
    string DeviceType, string? DeviceId, string? DeviceName, string Kind, string? Details, string DetectedUtc);

/// <summary>Payload of <c>equipment.filter_wheel.manual_swap</c>: the filter to put in (null once the swap is done or
/// cancelled) and the one that is in. <c>asked_again</c> is true when the filter that is waited for was asked for once more, and is
/// left out otherwise.</summary>
public sealed record FilterWheelManualSwapPayload(
    string DeviceType, int? PendingSlot, string? PendingName, int? CurrentSlot, string? CurrentName,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? AskedAgain = null);

/// <summary>Payload of <c>switch.value_mismatch</c>: the port reads <c>read_back</c>, further from <c>commanded</c>
/// than <c>tolerance_pct</c> of its range.</summary>
public sealed record SwitchValueMismatchPayload(
    string DeviceId, string DeviceName, int PortId, string PortName, double Commanded, double ReadBack, double TolerancePct);