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
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace OpenAstroAra.Test {

    /// <summary>
    /// ADR 0014 — <c>OpenAstroAra.Server/ws-events.json</c> is the committed snapshot of the declared WebSocket
    /// events (catalog field name and wire token, plus the payload shape of an event that has a typed record, in <see cref="WsEventCatalog.All"/> order). The client's
    /// generated event names (scripts/generate-ws-events-dart.py) read it. Same pattern as openapi.yaml: this
    /// test fails when the file drifts from the declaration; refresh it locally with
    /// <c>OPENASTROARA_UPDATE_WS_EVENTS=1 dotnet test OpenAstroAra.Test --filter WsEventSnapshotTest</c>.
    /// </summary>
    [TestFixture]
    public class WsEventSnapshotTest {

        private const string UpdateEnvVar = "OPENASTROARA_UPDATE_WS_EVENTS";

        private static string SnapshotPath() {
            for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir != null; dir = dir.Parent) {
                var candidate = Path.Combine(dir.FullName, "OpenAstroAra.Server", "ws-events.json");
                if (File.Exists(candidate) || File.Exists(Path.Combine(dir.FullName, "OpenAstroAra.sln"))) { return candidate; }
            }
            throw new FileNotFoundException("repo root (OpenAstroAra.sln) not found above " + AppContext.BaseDirectory);
        }

        // Field name (snake_case wire name), JSON type and nullability of an event's typed payload record, in
        // declaration order; empty for an event with no record (its payload stays hand-built).
        private static string PayloadShape(string token) =>
            WsEventCatalog.Payloads.TryGetValue(token, out var type) ? ", \"payload\": " + RecordShape(type) : "";

        private static string RecordShape(Type type) {
            var nullability = new NullabilityInfoContext();
            var fields = type.GetProperties(BindingFlags.Public | BindingFlags.Instance).Select(p =>
                $"{{ \"field\": \"{JsonNamingPolicy.SnakeCaseLower.ConvertName(p.Name)}\", {ValueShape(p.PropertyType, nullability.Create(p), $"{type.Name}.{p.Name}")} }}");
            return "[ " + string.Join(", ", fields) + " ]";
        }

        // "type" and "nullable" of one value, then what a compound value holds: "items" of a list, "values" of a map,
        // "record" and "fields" of a nested record. scripts/generate-ws-events-dart.py reads the same four kinds.
        private static string ValueShape(Type declared, NullabilityInfo info, string where) {
            var t = Nullable.GetUnderlyingType(declared) ?? declared;
            var arguments = t.IsGenericType ? t.GetGenericArguments() : Type.EmptyTypes;
            var (json, holds) = t == typeof(string) || IsTextEnum(t) ? ("string", "")
                : t == typeof(bool) ? ("boolean", "")
                : t == typeof(double) || t == typeof(float) || t == typeof(decimal) ? ("number", "")
                : t == typeof(int) || t == typeof(long) || t == typeof(short) ? ("integer", "")
                : t.IsArray ? ("array", $", \"items\": {{ {ValueShape(t.GetElementType()!, info.ElementType!, where)} }}")
                : arguments.Length == 1 && typeof(IEnumerable).IsAssignableFrom(t)
                    ? ("array", $", \"items\": {{ {ValueShape(arguments[0], info.GenericTypeArguments[0], where)} }}")
                : arguments.Length == 2 && arguments[0] == typeof(string) && typeof(IEnumerable).IsAssignableFrom(t)
                    ? ("map", $", \"values\": {{ {ValueShape(arguments[1], info.GenericTypeArguments[1], where)} }}")
                : t.GetMethod("<Clone>$") != null ? ("object", $", \"record\": \"{t.Name}\", \"fields\": {RecordShape(t)}")
                : throw new NotSupportedException($"{where}: no JSON type for {t}");
            var nullable = Nullable.GetUnderlyingType(declared) != null || info.ReadState == NullabilityState.Nullable;
            return $"\"type\": \"{json}\", \"nullable\": {(nullable ? "true" : "false")}{holds}";
        }

        // An enum is text only when it carries its own string converter: a payload is serialized with
        // AraJsonSerializerContext.Default, which does not have the converters Program.cs adds for REST, so any other
        // enum goes out as a number.
        private static bool IsTextEnum(Type t) {
            for (var c = t.IsEnum ? t.GetCustomAttribute<JsonConverterAttribute>()?.ConverterType : null; c != null; c = c.BaseType) {
                if (c == typeof(JsonStringEnumConverter) || (c.IsGenericType && c.GetGenericTypeDefinition() == typeof(JsonStringEnumConverter<>))) { return true; }
            }
            return false;
        }

        internal static string Render() {
            var names = typeof(WsEventCatalog).GetFields(BindingFlags.Public | BindingFlags.Static)
                .Where(f => f.FieldType == typeof(WsEvent))
                .ToDictionary(f => ((WsEvent)f.GetValue(null)!).Token, f => f.Name, StringComparer.Ordinal);
            var sb = new StringBuilder("{\n  \"events\": [\n");
            sb.AppendJoin(",\n", WsEventCatalog.All.Select(e => $"    {{ \"name\": \"{names[e.Token]}\", \"type\": \"{e.Token}\"{PayloadShape(e.Token)} }}"));
            return sb.Append("\n  ]\n}\n").ToString();
        }

        [JsonConverter(typeof(JsonStringEnumConverter<TextState>))]
        private enum TextState { Waiting }

        private enum NumberState { Waiting }

        [SuppressMessage("Performance", "CA1812:Avoid uninstantiated internal classes", Justification = "Only its shape is read.")]
        private sealed record Flip(string? Target, double Seconds);

        [SuppressMessage("Performance", "CA1812:Avoid uninstantiated internal classes", Justification = "Only its shape is read.")]
        private sealed record FakePayload(
            IReadOnlyList<string> Keys, double?[]? RungSeconds, IReadOnlyList<Flip> Flips, Flip? NextFlip,
            IReadOnlyDictionary<string, int> StarsByFilter, TextState State, TextState? LastState);

        [SuppressMessage("Performance", "CA1812:Avoid uninstantiated internal classes", Justification = "Only its shape is read.")]
        private sealed record FakeNumberEnumPayload(NumberState State);

        [SuppressMessage("Performance", "CA1812:Avoid uninstantiated internal classes", Justification = "Only its shape is read.")]
        private sealed record FakeIdPayload(Guid Id);

        [Test]
        public void Fake_payload_with_a_list_a_nested_record_a_map_and_a_text_enum_renders_its_shape() {
            const string flip = "\"record\": \"Flip\", \"fields\": [ { \"field\": \"target\", \"type\": \"string\", \"nullable\": true }, "
                + "{ \"field\": \"seconds\", \"type\": \"number\", \"nullable\": false } ]";
            Assert.That(RecordShape(typeof(FakePayload)), Is.EqualTo("[ " + string.Join(", ", new[] {
                "{ \"field\": \"keys\", \"type\": \"array\", \"nullable\": false, \"items\": { \"type\": \"string\", \"nullable\": false } }",
                "{ \"field\": \"rung_seconds\", \"type\": \"array\", \"nullable\": true, \"items\": { \"type\": \"number\", \"nullable\": true } }",
                "{ \"field\": \"flips\", \"type\": \"array\", \"nullable\": false, \"items\": { \"type\": \"object\", \"nullable\": false, " + flip + " } }",
                "{ \"field\": \"next_flip\", \"type\": \"object\", \"nullable\": true, " + flip + " }",
                "{ \"field\": \"stars_by_filter\", \"type\": \"map\", \"nullable\": false, \"values\": { \"type\": \"integer\", \"nullable\": false } }",
                "{ \"field\": \"state\", \"type\": \"string\", \"nullable\": false }",
                "{ \"field\": \"last_state\", \"type\": \"string\", \"nullable\": true }",
            }) + " ]"));
        }

        [TestCase(typeof(FakeNumberEnumPayload), "FakeNumberEnumPayload.State")]
        [TestCase(typeof(FakeIdPayload), "FakeIdPayload.Id")]
        public void Fake_payload_with_a_type_that_has_no_plain_JSON_shape_is_refused_by_name(Type payload, string field) {
            // An enum without its own string converter leaves the daemon as a number, not as text.
            Assert.That(() => RecordShape(payload), Throws.TypeOf<NotSupportedException>().With.Message.Contains(field));
        }

        [Test]
        public void The_committed_snapshot_matches_the_declared_events() {
            var path = SnapshotPath();
            var generated = Render();
            if (Environment.GetEnvironmentVariable(UpdateEnvVar) == "1") {
                Assert.That(Environment.GetEnvironmentVariable("CI"), Is.Null.Or.Empty,
                    $"{UpdateEnvVar}=1 is for local refreshes only; CI must compare, not rewrite");
                File.WriteAllText(path, generated);
                Assert.Pass($"rewrote {path}");
            }
            Assert.That(File.Exists(path), "ws-events.json is missing; refresh with " + UpdateEnvVar + "=1");
            var committed = File.ReadAllText(path).Replace("\r\n", "\n", StringComparison.Ordinal);
            Assert.That(committed, Is.EqualTo(generated),
                "OpenAstroAra.Server/ws-events.json drifted from WsEventCatalog; refresh with "
                + UpdateEnvVar + "=1 dotnet test OpenAstroAra.Test --filter WsEventSnapshotTest, then rerun scripts/generate-ws-events-dart.py");
        }
    }
}