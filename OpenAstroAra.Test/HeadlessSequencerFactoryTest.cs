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
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Services;
using System.Linq;
using System.Text.Json;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §38k-2 — verifies <see cref="HeadlessSequencerFactory"/> constructs
    /// with empty backing lists, exposes the four <c>ICollectionView</c>
    /// properties without throwing, and feeds through
    /// <see cref="SequenceBodyDeserializer"/> for the unknown-type
    /// graceful-degradation path end-to-end (i.e. with the real factory
    /// instead of the §38k-1 Moq stand-in).
    /// </summary>
    [TestFixture]
    public class HeadlessSequencerFactoryTest {

        [Test]
        public void Constructs_with_no_arguments_yielding_empty_lists() {
            var factory = new HeadlessSequencerFactory();
            Assert.That(factory.Items, Is.Empty);
            Assert.That(factory.Conditions, Is.Empty);
            Assert.That(factory.Containers, Is.Empty);
            Assert.That(factory.Triggers, Is.Empty);
            Assert.That(factory.DateTimeProviders, Is.Empty);
        }

        [Test]
        public void Exposes_non_null_ICollectionView_properties() {
            var factory = new HeadlessSequencerFactory();
            Assert.That(factory.ItemsView, Is.Not.Null);
            Assert.That(factory.InstructionsView, Is.Not.Null);
            Assert.That(factory.ConditionsView, Is.Not.Null);
            Assert.That(factory.TriggersView, Is.Not.Null);
        }

        [Test]
        public void ViewFilter_default_is_empty_string_and_round_trips() {
            var factory = new HeadlessSequencerFactory();
            Assert.That(factory.ViewFilter, Is.EqualTo(string.Empty));
            factory.ViewFilter = "imaging";
            Assert.That(factory.ViewFilter, Is.EqualTo("imaging"));
        }

        // The GetXxx<T>() default-fallback path needs a generic call site
        // with a real T : ISequenceX constraint; that's exercised via the
        // SequenceBodyDeserializer integration test below rather than
        // explicitly enumerating each generic method here.

        // §38k-3 — verify WithDefaults() registers the three structural
        // containers and that the JSON converter can now resolve them
        // (instead of falling back to UnknownSequenceContainer).

        [Test]
        public void WithDefaults_registers_the_structural_and_nina_target_containers() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            var typeNames = factory.Containers.Select(c => c.GetType().Name).ToList();
            // Structural containers.
            Assert.That(typeNames, Does.Contain("SequenceRootContainer"));
            Assert.That(typeNames, Does.Contain("SequentialContainer"));
            Assert.That(typeNames, Does.Contain("ParallelContainer"));
            // §38 NINA import-fidelity container prototypes (per-target block + Smart Exposure)
            // so real NINA exports resolve instead of degrading to UnknownSequenceContainer.
            Assert.That(typeNames, Does.Contain("DeepSkyObjectContainer"));
            Assert.That(typeNames, Does.Contain("SmartExposure"));
        }

        [Test]
        public void WithDefaults_registers_the_nina_dither_trigger() {
            // §38 — the most common trigger in real NINA plans. Without the prototype it would
            // degrade to UnknownSequenceTrigger on import; assert it directly so a refactor that
            // drops it fails here, not just in the higher-level import test.
            var factory = HeadlessSequencerFactory.WithDefaults();
            var triggerNames = factory.Triggers.Select(t => t.GetType().Name).ToList();
            Assert.That(triggerNames, Does.Contain("DitherAfterExposures"));
        }

        [Test]
        public void WithDefaults_factory_resolves_SequentialContainer_via_JSON() {
            // End-to-end: the JSON converter's GetContainer<T> reflection
            // lookup hits the registered prototype, clones it, returns a
            // real SequentialContainer rather than UnknownSequenceContainer.
            var factory = HeadlessSequencerFactory.WithDefaults();
            var deserializer = new SequenceBodyDeserializer(factory, logger: null);
            var body = JsonDocument.Parse("""
                {
                    "schemaVersion": "openastroara-sequence-v1",
                    "$type": "OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer"
                }
                """).RootElement.Clone();

            var ok = deserializer.TryDeserialize(body, out var container, out var error);

            Assert.That(ok, Is.True, $"unexpected error: {error}");
            Assert.That(container, Is.Not.Null);
            Assert.That(container!.GetType().Name, Is.EqualTo("SequentialContainer"));
        }

        [Test]
        public void WithDefaults_factory_resolves_SequenceRootContainer_via_JSON() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            var deserializer = new SequenceBodyDeserializer(factory, logger: null);
            var body = JsonDocument.Parse("""
                {
                    "schemaVersion": "openastroara-sequence-v1",
                    "$type": "OpenAstroAra.Sequencer.Container.SequenceRootContainer, OpenAstroAra.Sequencer"
                }
                """).RootElement.Clone();

            var ok = deserializer.TryDeserialize(body, out var container, out _);

            Assert.That(ok, Is.True);
            Assert.That(container!.GetType().Name, Is.EqualTo("SequenceRootContainer"));
        }

        // §38k-4 — verify utility instructions register and resolve via JSON.

        [Test]
        public void WithDefaults_registers_utility_instructions() {
            // Items list grows over §38k-N PRs as we wire instruction
            // prototypes — assert on presence of the §38k-4 utility entries
            // rather than exact count so equipment-bound additions (§38k-9+)
            // don't break this fixture.
            var factory = HeadlessSequencerFactory.WithDefaults();
            var typeNames = factory.Items.Select(i => i.GetType().Name).ToList();
            Assert.That(typeNames, Does.Contain("Annotation"));
            Assert.That(typeNames, Does.Contain("WaitForTimeSpan"));
        }

        [Test]
        public void WithDefaults_factory_resolves_Annotation_via_prototype_lookup() {
            // Annotation is an ISequenceItem, not ISequenceContainer — items
            // get resolved via SequenceItemCreationConverter when a container's
            // Items array references them. Verify the prototype lookup here;
            // the full container-with-items-children path lands when we have
            // a real NINA sequence fixture to test against (§38k-6+).
            var factory = HeadlessSequencerFactory.WithDefaults();
            var prototype = factory.GetItem<Annotation>();
            Assert.That(prototype, Is.Not.Null);
            Assert.That(prototype, Is.InstanceOf<Annotation>());
        }

        [Test]
        public void WithDefaults_factory_resolves_WaitForTimeSpan_via_prototype_lookup() {
            // Same shape as Annotation — instructions don't deserialize from
            // a root $type body; the container's Items array references them.
            // Verify the prototype is wired so the SequenceItemCreationConverter
            // can find it once a container's Items list lands.
            var factory = HeadlessSequencerFactory.WithDefaults();
            var prototype = factory.GetItem<WaitForTimeSpan>();
            Assert.That(prototype, Is.Not.Null);
            Assert.That(prototype, Is.InstanceOf<WaitForTimeSpan>());
        }

        // §38k-7 — verify condition prototypes register and resolve.

        [Test]
        public void WithDefaults_registers_condition_prototypes() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            Assert.That(factory.Conditions, Has.Count.EqualTo(7));
            var typeNames = factory.Conditions.Select(c => c.GetType().Name).ToList();
            Assert.That(typeNames, Does.Contain("LoopCondition"));
            Assert.That(typeNames, Does.Contain("TimeSpanCondition"));
            Assert.That(typeNames, Does.Contain("AboveHorizonCondition"));
            Assert.That(typeNames, Does.Contain("AltitudeCondition"));
            Assert.That(typeNames, Does.Contain("TimeCondition"));
            Assert.That(typeNames, Does.Contain("SafetyMonitorCondition"));
            Assert.That(typeNames, Does.Contain("LoopWhileUnsafe"));
        }

        // Every client-generated target block carries an AboveHorizonCondition; unregistered it
        // became an UnknownSequenceCondition whose failed check skipped the whole block.
        [Test]
        public void WithDefaults_factory_resolves_AboveHorizonCondition_via_prototype_lookup() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            Assert.That(factory.GetCondition<AboveHorizonCondition>(), Is.InstanceOf<AboveHorizonCondition>());
            Assert.That(factory.GetCondition<AltitudeCondition>(), Is.InstanceOf<AltitudeCondition>());
        }

        [Test]
        public void WithDefaults_factory_resolves_LoopCondition_via_prototype_lookup() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            var prototype = factory.GetCondition<LoopCondition>();
            Assert.That(prototype, Is.Not.Null);
            Assert.That(prototype, Is.InstanceOf<LoopCondition>());
        }

        [Test]
        public void WithDefaults_factory_resolves_TimeSpanCondition_via_prototype_lookup() {
            var factory = HeadlessSequencerFactory.WithDefaults();
            var prototype = factory.GetCondition<TimeSpanCondition>();
            Assert.That(prototype, Is.Not.Null);
            Assert.That(prototype, Is.InstanceOf<TimeSpanCondition>());
        }

        [Test]
        public void WithDefaults_factory_still_degrades_for_unknown_type() {
            // Even with structural containers registered, an unknown $type
            // (e.g. an equipment-bound instruction we haven't wired yet)
            // still falls back to UnknownSequenceContainer rather than
            // throwing — preserves the §38k-1 graceful-degradation invariant.
            var factory = HeadlessSequencerFactory.WithDefaults();
            var deserializer = new SequenceBodyDeserializer(factory, logger: null);
            var body = JsonDocument.Parse("""
                {
                    "schemaVersion": "openastroara-sequence-v1",
                    "$type": "Fictional.Namespace.NoSuchContainer, Fictional.Assembly"
                }
                """).RootElement.Clone();

            var ok = deserializer.TryDeserialize(body, out var container, out _);

            Assert.That(ok, Is.True);
            Assert.That(container!.GetType().Name, Is.EqualTo("UnknownSequenceContainer"));
        }

        [Test]
        public void Pairs_with_SequenceBodyDeserializer_for_unknown_type_path() {
            // End-to-end: with the real HeadlessSequencerFactory in place
            // (rather than the §38k-1 Moq), the deserializer still
            // gracefully degrades on an unknown $type.
            var factory = new HeadlessSequencerFactory();
            var deserializer = new SequenceBodyDeserializer(factory, logger: null);
            var body = JsonDocument.Parse("""
                {
                    "schemaVersion": "openastroara-sequence-v1",
                    "$type": "Fictional.Namespace.NoSuchContainer, Fictional.Assembly"
                }
                """).RootElement.Clone();

            var ok = deserializer.TryDeserialize(body, out var container, out var error);

            Assert.That(ok, Is.True, $"unexpected error: {error}");
            Assert.That(container, Is.Not.Null);
            Assert.That(container!.GetType().Name, Is.EqualTo("UnknownSequenceContainer"));
        }

        // A daemon without the astrometry natives must still boot: the AboveHorizonCondition prototype
        // runs a NOVAS transform in its constructor, which surfaces as a TypeInitializationException the
        // first time and a DllNotFoundException underneath; a mismatched library surfaces as
        // BadImageFormatException (wrong architecture) or EntryPointNotFoundException (an older build).
        // WithDefaults builds every list through Instantiate, which asks this predicate.
        [Test]
        public void IsMissingNativeLibrary_is_true_for_the_four_native_faults_and_false_for_anything_else() {
            Assert.That(HeadlessSequencerFactory.IsMissingNativeLibrary(
                new System.TypeInitializationException("NOVAS", new System.DllNotFoundException("libsupernovas.so"))), Is.True);
            Assert.That(HeadlessSequencerFactory.IsMissingNativeLibrary(new System.DllNotFoundException("libsupernovas.so")), Is.True);
            Assert.That(HeadlessSequencerFactory.IsMissingNativeLibrary(new System.BadImageFormatException("libsupernovas.so")), Is.True);
            Assert.That(HeadlessSequencerFactory.IsMissingNativeLibrary(new System.EntryPointNotFoundException("novas_transform")), Is.True);
            Assert.That(HeadlessSequencerFactory.IsMissingNativeLibrary(new System.InvalidOperationException("bug")), Is.False);
        }

        [Test]
        public void WithDefaults_skips_an_astrometry_prototype_whose_native_library_is_missing() {
            // The real build path: AltitudeCondition's constructor is overridden to fault as on a daemon
            // without the natives. The list is today's conditions without it, and is not built outside Instantiate.
            var expected = HeadlessSequencerFactory.WithDefaults().Conditions
                .Select(c => c.GetType().Name).Where(n => n != nameof(AltitudeCondition)).ToList();
            var overrides = new System.Collections.Generic.Dictionary<System.Type, System.Func<object>> {
                [typeof(AltitudeCondition)] = () => throw new System.DllNotFoundException("libsupernovas.so"),
            };
            var f = HeadlessSequencerFactory.WithDefaults(overrides);
            Assert.That(f.Conditions.Select(c => c.GetType().Name), Is.EqualTo(expected));
            Assert.That(f.Conditions.Select(c => c.GetType().Name), Does.Contain("TimeCondition"));
        }
    }
}