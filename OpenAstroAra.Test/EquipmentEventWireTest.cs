#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// ADR 0014 — the <c>equipment.*</c> events leave the daemon as the same bytes as before their payloads had
    /// records. The <c>Old*</c> methods build the JSON as the senders did until then; each test sends an event through
    /// the real sender and compares the whole frame the WebSocket would send with the old one.
    /// </summary>
    [TestFixture]
    [SuppressMessage("Globalization", "CA1308:Normalize strings to uppercase", Justification = "As the old senders did: the wire has its tokens in lower case.")]
    public class EquipmentEventWireTest {

        private static readonly string?[] Texts = { null, "", "EQ6-R", "7\" \\ <Ha> & O'III + 3nm", "H\u03b1 \u00e9 \t\u2028 \U0001F52D", "cut \ud83d" };

        private Recorder _ws = null!;

        private sealed class Recorder : IWsBroadcaster {
            public List<(string Type, JsonElement Payload)> Events { get; } = new();
            public long CurrentSequence => 0;
            public Task PublishAsync(WsEvent eventType, JsonElement payload, CancellationToken ct) {
                Events.Add((eventType.Token, payload));
                return Task.CompletedTask;
            }
        }

        [SetUp]
        public void SetUp() => _ws = new Recorder();

        private static JsonObject OldState(DeviceType type, string? id, string? name, EquipmentConnectionState state) => new() {
            ["device_type"] = type.ToString().ToLowerInvariant(),
            ["device_id"] = id,
            ["device_name"] = name,
            ["state"] = state.ToString().ToLowerInvariant(),
        };

        private static JsonObject OldSwap(int? pendingSlot, string? pendingName, int? currentSlot, string? currentName) => new() {
            ["device_type"] = "filterwheel",
            ["pending_slot"] = pendingSlot,
            ["pending_name"] = pendingName,
            ["current_slot"] = currentSlot,
            ["current_name"] = currentName,
        };

        private static JsonObject OldFault(EquipmentFaultEvent fault) => new() {
            ["device_type"] = fault.DeviceType.ToString().ToLowerInvariant(),
            ["device_id"] = fault.DeviceId,
            ["device_name"] = fault.DeviceName,
            ["kind"] = EquipmentFaultHub.WireToken(fault.Kind),
            ["details"] = fault.Details,
            ["detected_utc"] = fault.DetectedUtc.UtcDateTime.ToString("O", CultureInfo.InvariantCulture),
        };

        /// <summary>The bytes WebSocketEndpoints sends, with a fixed time and number.</summary>
        private static string Wire(string type, JsonElement payload) => Encoding.UTF8.GetString(JsonSerializer.SerializeToUtf8Bytes(
            new WsEventEnvelopeDto(type, DateTimeOffset.UnixEpoch, 7, payload), AraJsonSerializerContext.Default.WsEventEnvelopeDto));

        private static string Wire(string type, JsonObject oldPayload) {
            using var doc = JsonDocument.Parse(oldPayload.ToJsonString());
            return Wire(type, doc.RootElement);
        }

        private string[] Sent() => _ws.Events.Select(e => Wire(e.Type, e.Payload)).ToArray();

        [Test]
        public void A_connection_change_is_the_same_bytes_for_every_device_state_and_name() {
            var publisher = new EquipmentEventPublisher(_ws);
            var old = new List<string>();
            void Change(DeviceType type, string? id, string? name, EquipmentConnectionState state) {
                publisher.StateChanged(type, id, name, state);
                var payload = OldState(type, id, name, state);
                old.Add(Wire("equipment.state_changed", payload));
                var alias = state switch {
                    EquipmentConnectionState.Connected => "equipment.connected",
                    EquipmentConnectionState.Disconnected => "equipment.disconnected",
                    EquipmentConnectionState.Error => "equipment.connection_failed",
                    _ => null,
                };
                if (alias is not null) { old.Add(Wire(alias, payload)); }
            }
            foreach (var type in Enum.GetValues<DeviceType>()) {
                foreach (var state in Enum.GetValues<EquipmentConnectionState>()) { Change(type, "dev-1", "EQ6-R", state); }
            }
            foreach (var text in Texts) { Change(DeviceType.Camera, text, text, EquipmentConnectionState.Connected); }

            Assert.That(Sent(), Is.EqualTo(old));
        }

        [Test]
        public void Details_ready_and_removed_are_the_same_bytes_and_each_carries_its_own_flag_only() {
            var publisher = new EquipmentEventPublisher(_ws);
            var old = new List<string>();
            foreach (var text in Texts) {
                publisher.DetailsReady(DeviceType.Telescope, text, text);
                var ready = OldState(DeviceType.Telescope, text, text, EquipmentConnectionState.Connected);
                ready["details_ready"] = true;
                old.Add(Wire("equipment.state_changed", ready));
                publisher.Removed(DeviceType.FlatDevice, text, text);
                var removed = OldState(DeviceType.FlatDevice, text, text, EquipmentConnectionState.Disconnected);
                removed["removed"] = true;
                old.Add(Wire("equipment.state_changed", removed));
            }

            Assert.That(Sent(), Is.EqualTo(old));
        }

        [Test]
        public void A_hand_swap_is_the_same_bytes_with_and_without_a_filter_to_put_in() {
            var publisher = new EquipmentEventPublisher(_ws);
            var old = new List<string>();
            void Swap(int? pendingSlot, string? pendingName, int? currentSlot, string? currentName) {
                publisher.ManualFilterSwap(pendingSlot, pendingName, currentSlot, currentName);
                old.Add(Wire("equipment.filter_wheel.manual_swap", OldSwap(pendingSlot, pendingName, currentSlot, currentName)));
            }
            Swap(null, null, null, null);
            Swap(null, null, 0, "L");
            foreach (var text in Texts) { Swap(1, text, 0, text); }

            Assert.That(Sent(), Is.EqualTo(old));
        }

        [Test]
        public void A_fault_is_the_same_bytes_for_every_kind_text_and_time_zone() {
            var hub = new EquipmentFaultHub(_ws);
            var at = new DateTimeOffset(2026, 7, 10, 23, 30, 15, 250, TimeSpan.FromHours(-3));
            var faults = Enum.GetValues<EquipmentFaultKind>()
                .Select(kind => new EquipmentFaultEvent(DeviceType.FilterWheel, "efw-1", "EFW", kind, "3 probes failed", at))
                .Concat(Texts.Select(text => new EquipmentFaultEvent(DeviceType.Switch, text, text, EquipmentFaultKind.OpError, text, at.AddTicks(1))))
                .ToList();

            foreach (var fault in faults) { hub.Publish(fault); }

            Assert.That(Sent(), Is.EqualTo(faults.Select(f => Wire("equipment.fault", OldFault(f)))));
        }

        [Test]
        public void The_equipment_payloads_are_these_bytes() {
            var publisher = new EquipmentEventPublisher(_ws);
            publisher.StateChanged(DeviceType.Dome, null, null, EquipmentConnectionState.Connecting);
            publisher.DetailsReady(DeviceType.Telescope, "dev-1", "EQ6-R");
            publisher.Removed(DeviceType.Focuser, "foc-1", null);
            publisher.ManualFilterSwap(null, null, 1, "Ha");
            new EquipmentFaultHub(_ws).Publish(new EquipmentFaultEvent(DeviceType.Camera, "cam-1", "ASI2600",
                EquipmentFaultKind.TrackingLost, null, new DateTimeOffset(2026, 7, 10, 4, 0, 0, TimeSpan.Zero)));

            Assert.That(_ws.Events.Select(e => e.Payload.GetRawText()), Is.EqualTo(PinnedPayloads));
        }

        private static readonly string[] PinnedPayloads = {
            "{\"device_type\":\"dome\",\"device_id\":null,\"device_name\":null,\"state\":\"connecting\"}",
            "{\"device_type\":\"telescope\",\"device_id\":\"dev-1\",\"device_name\":\"EQ6-R\",\"state\":\"connected\",\"details_ready\":true}",
            "{\"device_type\":\"focuser\",\"device_id\":\"foc-1\",\"device_name\":null,\"state\":\"disconnected\",\"removed\":true}",
            "{\"device_type\":\"filterwheel\",\"pending_slot\":null,\"pending_name\":null,\"current_slot\":1,\"current_name\":\"Ha\"}",
            "{\"device_type\":\"camera\",\"device_id\":\"cam-1\",\"device_name\":\"ASI2600\",\"kind\":\"tracking_lost\",\"details\":null,\"detected_utc\":\"2026-07-10T04:00:00.0000000Z\"}",
        };

        [TestCase("equipment.state_changed", "EquipmentStateChangedPayload")]
        [TestCase("equipment.connected", "EquipmentConnectionPayload")]
        [TestCase("equipment.disconnected", "EquipmentConnectionPayload")]
        [TestCase("equipment.connection_failed", "EquipmentConnectionPayload")]
        [TestCase("equipment.fault", "EquipmentFaultPayload")]
        [TestCase("equipment.filter_wheel.manual_swap", "FilterWheelManualSwapPayload")]
        [TestCase("switch.value_mismatch", "SwitchValueMismatchPayload")]
        [TestCase("telescope.slew_started", "TelescopeSlewStartedPayload")]
        [TestCase("telescope.slew_complete", "TelescopeSlewCompletePayload")]
        [TestCase("telescope.slew_aborted", "TelescopeSlewAbortedPayload")]
        public void Slew_and_equipment_events_have_a_declared_payload_record(string token, string record) {
            Assert.That(WsEventCatalog.Payloads.GetValueOrDefault(token)?.Name, Is.EqualTo(record));
        }
    }
}