#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §38.7 disk-shipped sequence templates: drop a JSON file under
    /// <c>{profileDir}/sequences/templates/</c> and the
    /// <see cref="PlaceholderSequenceTemplateService"/> picks it up alongside
    /// the hardcoded built-ins, with disk-name collisions overriding built-ins.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class DiskSequenceTemplateTest {

        private static readonly string[] ExpectedBuiltinTemplateNames = { "single-target-lrgb", "single-target-narrowband", "all-night-dso-roster" };

        private string _profileDir = string.Empty;
        private string _templatesDir = string.Empty;

        [SetUp]
        public void SetUp() {
            _profileDir = Path.Combine(Path.GetTempPath(), $"oara-tpl-{Guid.NewGuid():N}");
            _templatesDir = Path.Combine(_profileDir, "sequences", "templates");
            Directory.CreateDirectory(_templatesDir);
        }

        [TearDown]
        public void TearDown() {
            try { Directory.Delete(_profileDir, recursive: true); } catch (System.IO.IOException) { } catch (System.UnauthorizedAccessException) { }
        }

        [Test]
        public async Task ListAsync_returns_builtins_when_disk_dir_empty() {
            var svc = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, seedStarterTemplates: false);
            var list = await svc.ListAsync(CancellationToken.None);
            Assert.That(list, Has.Count.EqualTo(3));
            Assert.That(list.Select(t => t.Name),
                Is.EquivalentTo(ExpectedBuiltinTemplateNames));
            Assert.That(list, Is.All.Matches<SequenceTemplateDto>(t => t is { IsBuiltIn: true }));
        }

        [Test]
        public async Task ListAsync_merges_disk_templates_with_builtins() {
            var diskJson = """
                {
                    "name": "comet-2026-x1",
                    "category": "comet",
                    "description": "Comet C/2026 X1 nightly schedule",
                    "isBuiltIn": false,
                    "body": { "schemaVersion": "openastroara-sequence-v1", "kind": "comet" }
                }
                """;
            await File.WriteAllTextAsync(Path.Combine(_templatesDir, "comet-2026-x1.json"), diskJson);

            var svc = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, seedStarterTemplates: false);
            var list = await svc.ListAsync(CancellationToken.None);

            Assert.That(list, Has.Count.EqualTo(4));
            Assert.That(list.Select(t => t.Name), Does.Contain("comet-2026-x1"));
            var disk = list.First(t => t.Name == "comet-2026-x1");
            Assert.That(disk.Category, Is.EqualTo("comet"));
            Assert.That(disk.IsBuiltIn, Is.False);
        }

        [Test]
        public async Task ListAsync_disk_template_overrides_builtin_with_same_name() {
            // .deb-shipped template can update a built-in without a code change.
            var diskJson = """
                {
                    "name": "single-target-lrgb",
                    "category": "single-target",
                    "description": "OVERRIDDEN: better LRGB defaults",
                    "isBuiltIn": false,
                    "body": { "schemaVersion": "openastroara-sequence-v1" }
                }
                """;
            await File.WriteAllTextAsync(Path.Combine(_templatesDir, "single-target-lrgb.json"), diskJson);

            var svc = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, seedStarterTemplates: false);
            var list = await svc.ListAsync(CancellationToken.None);

            // Still 3 entries (override doesn't duplicate)
            Assert.That(list, Has.Count.EqualTo(3));
            var lrgb = list.First(t => t.Name == "single-target-lrgb");
            Assert.That(lrgb.Description, Is.EqualTo("OVERRIDDEN: better LRGB defaults"));
            Assert.That(lrgb.IsBuiltIn, Is.False);
        }

        [Test]
        public async Task ListAsync_skips_invalid_disk_files() {
            await File.WriteAllTextAsync(Path.Combine(_templatesDir, "bad.json"), "{ not valid json");
            var svc = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, seedStarterTemplates: false);
            var list = await svc.ListAsync(CancellationToken.None);
            Assert.That(list, Has.Count.EqualTo(3));  // built-ins only
        }

        // What macOS writes beside a file it copies to a disk of another system: not JSON, starts with zeros.
        private static readonly byte[] MacCompanion = [0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00];

        [Test]
        public async Task ListAsync_skips_macOS_companion_files_and_still_logs_a_broken_template() {
            var companion = Path.Combine(_templatesDir, "._comet.json");
            await File.WriteAllBytesAsync(companion, MacCompanion);
            await File.WriteAllTextAsync(Path.Combine(_templatesDir, "comet.json"), "{ not valid json");
            var log = new CapturingLogger();
            var svc = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, log, seedStarterTemplates: false);

            await svc.ListAsync(CancellationToken.None);

            Assert.That(log.Warnings, Has.Count.EqualTo(1), "one line, for the real template");
            Assert.That(log.Warnings[0], Does.Contain("comet.json").And.Not.Contain("._comet.json"));
            Assert.That(File.Exists(companion), Is.True, "skipped, not deleted");
        }

        [Test]
        public void Seeding_does_not_copy_macOS_companion_files() {
            var shipped = Path.Combine(_profileDir, "shipped");
            Directory.CreateDirectory(shipped);
            File.WriteAllText(Path.Combine(shipped, "comet.json"), "{}");
            File.WriteAllBytes(Path.Combine(shipped, "._comet.json"), MacCompanion);

            _ = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, shippedTemplatesDir: shipped);

            Assert.That(Directory.GetFiles(_templatesDir).Select(Path.GetFileName).Single(), Is.EqualTo("comet.json"));
        }

        private sealed class CapturingLogger : Microsoft.Extensions.Logging.ILogger<PlaceholderSequenceTemplateService> {
            public System.Collections.Generic.List<string> Warnings { get; } = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(Microsoft.Extensions.Logging.LogLevel logLevel) => true;
            public void Log<TState>(Microsoft.Extensions.Logging.LogLevel logLevel, Microsoft.Extensions.Logging.EventId eventId,
                TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                if (logLevel == Microsoft.Extensions.Logging.LogLevel.Warning) Warnings.Add(formatter(state, exception));
            }
        }

        [Test]
        public void TemplateExists_includes_disk_templates() {
            var diskJson = """
                {
                    "name": "lunar-mosaic",
                    "category": "moon",
                    "description": "",
                    "isBuiltIn": false,
                    "body": { "schemaVersion": "openastroara-sequence-v1" }
                }
                """;
            File.WriteAllText(Path.Combine(_templatesDir, "lunar-mosaic.json"), diskJson);

            var svc = new PlaceholderSequenceTemplateService(Mock.Of<ISequenceService>(), _profileDir, seedStarterTemplates: false);

            Assert.That(svc.TemplateExists("lunar-mosaic"), Is.True);
            Assert.That(svc.TemplateExists("nonexistent"), Is.False);
            Assert.That(svc.TemplateExists("single-target-lrgb"), Is.True);  // built-in
        }
    }
}