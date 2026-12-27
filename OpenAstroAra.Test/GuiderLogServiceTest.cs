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
using System;
using System.IO;
using System.Linq;
using System.Text;

namespace OpenAstroAra.Test {

    /// <summary>#1874 — <see cref="GuiderLogService"/> over a folder like the guider's: guide logs beside debug logs.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk: not part of the quick unit run
    public class GuiderLogServiceTest {

        private const string Older = "PHD2_GuideLog_2026-10-03_200500.txt";
        private const string Newer = "PHD2_GuideLog_2026-10-04_003122.txt";
        private const string DebugLog = "PHD2_DebugLog_2026-10-04_003122.txt";
        private static readonly string[] NewestFirst = { Newer, Older };
        private static readonly DateTime Dawn = new(2026, 10, 4, 5, 0, 0, DateTimeKind.Utc);

        private string _root = null!;
        private string _dir = null!;
        private GuiderLogService _svc = null!;

        [SetUp]
        public void SetUp() {
            _root = Path.Combine(Path.GetTempPath(), "ara-guide-logs-" + Path.GetRandomFileName());
            _dir = Path.Combine(_root, "PHD2");
            Directory.CreateDirectory(_dir);
            _svc = new GuiderLogService(_dir);
        }

        [TearDown]
        public void TearDown() {
            if (!OperatingSystem.IsWindows()) {
                File.SetUnixFileMode(_dir, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
            }
            Directory.Delete(_root, recursive: true);
        }

        private string Write(string name, string text, DateTime? writtenUtc = null) {
            var path = Path.Combine(_dir, name);
            File.WriteAllText(path, text);
            File.SetLastWriteTimeUtc(path, writtenUtc ?? Dawn);
            return path;
        }

        [Test]
        public void The_list_holds_the_guide_logs_only_newest_first() {
            Write(Older, "older", Dawn.AddDays(-1));
            Write(Newer, "newer!", Dawn);
            Write(DebugLog, "debug");
            Write("notes.txt", "mine");

            var logs = _svc.List();

            Assert.That(logs.Select(l => l.Name), Is.EqualTo(NewestFirst));
            Assert.That(logs[0].SizeBytes, Is.EqualTo(6));
            Assert.That(logs[0].ModifiedUtc, Is.EqualTo(new DateTimeOffset(Dawn)));
        }

        [Test]
        public void A_missing_folder_is_an_empty_list() {
            Assert.That(new GuiderLogService(Path.Combine(_root, "none")).List(), Is.Empty);
            Assert.That(new GuiderLogService(null).List(), Is.Empty, "a host with no guider of its own");
        }

        [Test]
        [Platform(Exclude = "Win")]
        public void A_folder_Ara_may_not_read_is_an_error_not_an_empty_list() {
            Write(Newer, "newer");
            File.SetUnixFileMode(_dir, UnixFileMode.None);
            if (Environment.UserName == "root") {
                Assert.Ignore("root reads every folder");
            }

            Assert.That(() => _svc.List(), Throws.InstanceOf<UnauthorizedAccessException>());
        }

        [Test]
        public void One_log_comes_back_as_it_was_when_asked_for() {
            var path = Write(Newer, "Guiding Begins\n");
            using var stream = _svc.Open(Newer);
            Assert.That(stream, Is.Not.Null);

            // The guider goes on writing while the log is sent.
            using (var guider = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite)) {
                guider.Write(Encoding.UTF8.GetBytes("1,2.0,\"Mount\"\n"));
            }

            using var reader = new StreamReader(stream!);
            Assert.That(reader.ReadToEnd(), Is.EqualTo("Guiding Begins\n"));
        }

        [TestCase("../secret.txt")]
        [TestCase("../PHD2_GuideLog_2026-01-01_000000.txt")]
        [TestCase("PHD2_GuideLog_/../" + Newer)]
        [TestCase("PHD2_GuideLog_2026-01-02_000000.txt")]
        [TestCase(DebugLog)]
        [TestCase("*")]
        [TestCase("")]
        public void Only_a_listed_name_opens(string name) {
            Write(Newer, "newer");
            Write(DebugLog, "debug");
            File.WriteAllText(Path.Combine(_root, "secret.txt"), "secret");
            File.WriteAllText(Path.Combine(_root, "PHD2_GuideLog_2026-01-01_000000.txt"), "outside");

            Assert.That(_svc.Open(name), Is.Null);
        }

        [Test]
        public void An_absolute_path_opens_nothing() {
            var path = Write(Newer, "newer");

            Assert.That(_svc.Open(path), Is.Null);
            using var stream = _svc.Open(Newer);
            Assert.That(stream, Is.Not.Null, "its name does");
        }

        [Test]
        [Platform(Exclude = "Win")]
        public void A_link_is_not_a_log() {
            var secret = Path.Combine(_root, "secret.txt");
            File.WriteAllText(secret, "secret");
            File.CreateSymbolicLink(Path.Combine(_dir, Newer), secret);

            Assert.That(_svc.List(), Is.Empty);
            Assert.That(_svc.Open(Newer), Is.Null);
        }

        [TestCase(true)]
        [TestCase(false)]
        [Platform(Exclude = "Win")]
        public void A_link_put_in_place_of_a_listed_log_is_not_followed(bool toAnAbsolutePath) {
            var log = Write(Newer, "newer");
            File.WriteAllText(Path.Combine(_root, "secret.txt"), "secret");
            var svc = new GuiderLogService(_dir) {
                Listed = () => {
                    File.Delete(log);
                    File.CreateSymbolicLink(log, toAnAbsolutePath ? Path.Combine(_root, "secret.txt") : Path.Combine("..", "secret.txt"));
                },
            };

            using var stream = svc.Open(Newer);
            Assert.That(stream, Is.Null);
        }
    }
}
