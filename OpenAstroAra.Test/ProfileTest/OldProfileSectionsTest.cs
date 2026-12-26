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
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Server.Services;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Runtime.Serialization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Xml.Linq;

namespace OpenAstroAra.Test.ProfileTest {

    /// <summary>
    /// #1547: the sections of NINA's old profile object. A section that the daemon neither reads nor
    /// fills from the store goes, and a profile from before that still opens.
    /// </summary>
    [TestFixture]
    public class OldProfileSectionsTest {

        // Written by the profile code as it was with all 27 sections.
        private static readonly string OldProfileFile = SequenceV2Spec.RepoFile("OpenAstroAra.Test/fixtures/old-profile/all-sections.profile");

        [Test]
        public void Every_section_of_the_old_profile_is_used_by_the_daemon() {
            var sections = typeof(IProfile).GetProperties().Select(p => p.Name).Where(n => n.EndsWith("Settings", StringComparison.Ordinal)).ToList();
            var used = Directory.GetFiles(AppContext.BaseDirectory, "OpenAstroAra.*.dll")
                .Where(f => !Path.GetFileName(f).StartsWith("OpenAstroAra.Test", StringComparison.Ordinal) && Path.GetFileName(f) != "OpenAstroAra.Profile.dll")
                .SelectMany(ProfileGettersCalledBy).ToHashSet();

            Assert.That(sections, Is.Not.Empty);
            Assert.That(sections.Except(used), Is.Empty);
        }

        [Test]
        public void An_old_profile_file_with_all_sections_still_opens_with_its_values() {
            using var stream = File.OpenRead(OldProfileFile);
            using var profile = (OpenAstroAra.Profile.Profile)new DataContractSerializer(typeof(OpenAstroAra.Profile.Profile)).ReadObject(stream)!;
            var meta = OpenAstroAra.Profile.Profile.Peek(OldProfileFile);

            Assert.Multiple(() => {
                Assert.That(profile.Name, Is.EqualTo("Old rig"));
                Assert.That(profile.AstrometrySettings.Latitude, Is.EqualTo(12.5));
                Assert.That(profile.FilterWheelSettings.FilterWheelFilters.Single().Name, Is.EqualTo("Ha"));
                Assert.That(profile.FocuserSettings.AutoFocusStepSize, Is.EqualTo(37));
                Assert.That(profile.ImageFileSettings.FilePattern, Is.EqualTo("old FilePattern"));
                Assert.That(profile.TelescopeSettings.SettleTime, Is.EqualTo(9));
                Assert.That(meta?.Name, Is.EqualTo("Old rig"));
            });
        }

        [Test]
        [Category("IO")] // #1265 — real disk
        public async Task A_stored_and_a_shared_profile_with_the_old_sections_still_load() {
            var dir = Directory.CreateTempSubdirectory("ara-old-sections-").FullName;
            try {
                using var repo = new FileProfileRepository(dir, new FileProfileStore(dir));
                var id = repo.Create("Old rig", settings: null, makeActive: true).Id;
                var file = Path.Combine(dir, "profiles", id.ToString("N") + ".json");
                var stored = JsonNode.Parse(await File.ReadAllTextAsync(file))!.AsObject();
                stored["settings"]!["site"]!["latitude_deg"] = 12.5;
                stored["settings"]!["autofocus"]!["step_size"] = 37;
                AddOldSections(stored["settings"]!.AsObject());
                await File.WriteAllTextAsync(file, stored.ToJsonString());

                var read = repo.GetProfile(id)!.Settings;
                Assert.That((read.Site.LatitudeDeg, read.Autofocus.StepSize), Is.EqualTo((12.5, 37)));

                var service = new ProfileShareService(repo);
                var shared = JsonNode.Parse((await service.ExportAsync(id, CancellationToken.None))!.Manifest.GetRawText())!.AsObject();
                AddOldSections(shared["settings"]!.AsObject());
                var preview = await service.ImportPreviewAsync(JsonSerializer.SerializeToElement(shared), CancellationToken.None);
                var imported = await service.ImportCommitAsync(preview.ImportToken, CancellationToken.None);

                Assert.That(repo.GetProfile(imported)!.Settings.Autofocus.StepSize, Is.EqualTo(37));
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        // Each old section under its old name and in Ara's own key style.
        private static void AddOldSections(JsonObject settings) {
            foreach (var section in XDocument.Load(OldProfileFile).Root!.Elements().Where(e => e.HasElements)) {
                var values = new JsonObject(section.Elements().Select(e => KeyValuePair.Create(e.Name.LocalName, (JsonNode?)e.Value)));
                settings[section.Name.LocalName] = values;
                settings[JsonNamingPolicy.SnakeCaseLower.ConvertName(section.Name.LocalName)] = values.DeepClone();
            }
        }

        private static List<string> ProfileGettersCalledBy(string dll) {
            using var pe = new PEReader(File.OpenRead(dll));
            var metadata = pe.GetMetadataReader();
            return metadata.MemberReferences.Select(metadata.GetMemberReference)
                .Where(m => m.Parent.Kind == HandleKind.TypeReference
                    && metadata.GetString(metadata.GetTypeReference((TypeReferenceHandle)m.Parent).Name) is "IProfile" or "Profile")
                .Select(m => metadata.GetString(m.Name))
                .Where(n => n.StartsWith("get_", StringComparison.Ordinal))
                .Select(n => n[4..]).ToList();
        }
    }
}
