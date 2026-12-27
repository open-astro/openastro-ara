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
using OpenAstroAra.Server.Services;
using System.Text.Json;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Verifies the lightweight §38.1-body inspector counts instructions +
    /// targets without instantiating the library's full sequencer graph.
    /// </summary>
    [TestFixture]
    public class SequenceBodyInspectorTest {

        private static JsonElement Parse(string json) => JsonDocument.Parse(json).RootElement;

        [Test]
        public void Inspect_returns_zero_for_empty_object() {
            var body = Parse("{}");
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.InstructionCount, Is.EqualTo(0));
            Assert.That(stats.TargetCount, Is.EqualTo(0));
        }

        [Test]
        public void Inspect_returns_zero_for_non_object_body() {
            Assert.That(SequenceBodyInspector.Inspect(Parse("[]")).InstructionCount, Is.EqualTo(0));
            Assert.That(SequenceBodyInspector.Inspect(Parse("\"string\"")).InstructionCount, Is.EqualTo(0));
            Assert.That(SequenceBodyInspector.Inspect(Parse("42")).TargetCount, Is.EqualTo(0));
        }

        [Test]
        public void Inspect_counts_the_steps_of_a_NINA_file_and_not_its_lists_of_steps() {
            // Cool, unpark, slew, expose, warm, park: each list NINA keeps them in names their type too.
            var body = Parse(System.IO.File.ReadAllText(SequenceV2Spec.RepoFile("OpenAstroAra.Test/fixtures/nina-import/area_containers.json")));
            Assert.That(SequenceBodyInspector.Inspect(body).InstructionCount, Is.EqualTo(6));
        }

        [Test]
        public void Inspect_counts_NINA_instruction_types() {
            var body = Parse("""
                {
                    "schemaVersion": "openastroara-sequence-v1",
                    "$type": "NINA.Sequencer.Container.SequentialContainer, NINA.Sequencer",
                    "items": [
                        { "$type": "NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer" },
                        { "$type": "NINA.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec, NINA.Sequencer" },
                        { "$type": "NINA.Sequencer.SequenceItem.Camera.CoolCamera, NINA.Sequencer" }
                    ]
                }
                """);
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.InstructionCount, Is.EqualTo(3));
            Assert.That(stats.TargetCount, Is.EqualTo(0));
        }

        [Test]
        public void Inspect_counts_DeepSkyObjectContainer_as_target() {
            var body = Parse("""
                {
                    "$type": "NINA.Sequencer.Container.SequenceRootContainer, NINA.Sequencer",
                    "items": [
                        {
                            "$type": "NINA.Sequencer.Container.DeepSkyObjectContainer, NINA.Sequencer",
                            "name": "M31",
                            "items": [
                                { "$type": "NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer" }
                            ]
                        },
                        {
                            "$type": "NINA.Sequencer.Container.DeepSkyObjectContainer, NINA.Sequencer",
                            "name": "M42",
                            "items": [
                                { "$type": "NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer" },
                                { "$type": "NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer" }
                            ]
                        }
                    ]
                }
                """);
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.TargetCount, Is.EqualTo(2));
            Assert.That(stats.InstructionCount, Is.EqualTo(3));
        }

        [Test]
        public void Inspect_recognizes_OpenAstroAra_namespace_variants() {
            // Library project is renamed OpenAstroAra.Sequencer; the inspector
            // matches both NINA-namespaced and ARA-namespaced $type values.
            var body = Parse("""
                {
                    "$type": "OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer"
                }
                """);
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.InstructionCount, Is.EqualTo(1));
        }

        [Test]
        public void Inspect_does_not_count_container_types_as_instructions() {
            // Containers nest items but aren't themselves instructions.
            var body = Parse("""
                {
                    "$type": "NINA.Sequencer.Container.SequentialContainer, NINA.Sequencer"
                }
                """);
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.InstructionCount, Is.EqualTo(0));
        }

        [Test]
        public void Inspect_counts_slew_holding_containers_as_targets() {
            // §36 multi-target night plans: the client emits target blocks as plain
            // SequentialContainers each holding that target's own slew. The session
            // ROOT holds no slew directly (its target blocks do), so a two-target
            // plan counts exactly 2 — the root and the inner "Imaging" loop
            // containers contribute nothing.
            var body = Parse("""
                {
                    "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                    "Items": { "$values": [
                        { "$type": "OpenAstroAra.Sequencer.SequenceItem.Telescope.UnparkScope, OpenAstroAra.Sequencer" },
                        {
                            "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                            "Name": "M 42",
                            "Items": { "$values": [
                                { "$type": "OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec, OpenAstroAra.Sequencer" },
                                {
                                    "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                                    "Name": "Imaging",
                                    "Items": { "$values": [
                                        { "$type": "OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer" }
                                    ] }
                                }
                            ] }
                        },
                        {
                            "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                            "Name": "M 31",
                            "Items": { "$values": [
                                { "$type": "OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec, OpenAstroAra.Sequencer" }
                            ] }
                        }
                    ] }
                }
                """);
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.TargetCount, Is.EqualTo(2),
                "one per target block; neither the root nor the Imaging loop counts");
        }

        [Test]
        public void Inspect_counts_a_center_and_rotate_container_as_a_target() {
            // A target with a framing angle: the client writes Center and Rotate in place of the slew.
            var body = Parse("""
                {
                    "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                    "Items": { "$values": [
                        {
                            "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                            "Name": "M 42",
                            "Items": { "$values": [
                                { "$type": "OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate, OpenAstroAra.Sequencer" }
                            ] }
                        },
                        {
                            "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                            "Name": "M 31",
                            "Items": { "$values": [
                                { "$type": "OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate, OpenAstroAra.Sequencer" }
                            ] }
                        }
                    ] }
                }
                """);
            Assert.That(SequenceBodyInspector.Inspect(body).TargetCount, Is.EqualTo(2));
        }

        [Test]
        public void Inspect_counts_a_target_with_a_slew_and_a_center_and_rotate_once() {
            // Autofocus without guiding: a blind slew, the focus, then Center and Rotate.
            var body = Parse("""
                {
                    "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                    "Name": "M 42",
                    "Items": { "$values": [
                        { "$type": "OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec, OpenAstroAra.Sequencer" },
                        { "$type": "OpenAstroAra.Sequencer.SequenceItem.Autofocus.RunAutofocus, OpenAstroAra.Sequencer" },
                        { "$type": "OpenAstroAra.Sequencer.SequenceItem.Platesolving.CenterAndRotate, OpenAstroAra.Sequencer" }
                    ] }
                }
                """);
            Assert.That(SequenceBodyInspector.Inspect(body).TargetCount, Is.EqualTo(1));
        }

        [TestCase("Telescope.SlewScopeToRaDec")]
        [TestCase("Platesolving.CenterAndRotate")]
        public void Inspect_counts_a_deep_sky_target_with_its_go_to_in_an_inner_container_once(string goTo) {
            // A common NINA target: its go-to sits in a "Target preparation" container of its own.
            var body = Parse($$"""
                {
                    "$type": "OpenAstroAra.Sequencer.Container.DeepSkyObjectContainer, OpenAstroAra.Sequencer",
                    "Name": "M 42",
                    "Items": { "$values": [
                        {
                            "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer",
                            "Name": "Target preparation",
                            "Items": { "$values": [
                                { "$type": "OpenAstroAra.Sequencer.SequenceItem.{{goTo}}, OpenAstroAra.Sequencer" }
                            ] }
                        }
                    ] }
                }
                """);
            var stats = SequenceBodyInspector.Inspect(body);
            Assert.That(stats.TargetCount, Is.EqualTo(1));
            Assert.That(stats.InstructionCount, Is.EqualTo(1));
        }
    }
}