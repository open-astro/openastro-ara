#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using NUnit.Framework;
using OpenAstroAra.Server;
using System;
using System.Collections.Generic;
using System.IO;

namespace OpenAstroAra.Test {

    /// <summary>The server id is kept in <c>server.uuid</c>, so the app knows its rig after a restart or an update,
    /// and two rigs never share one.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class ServerIdentityFileTest {

        private static readonly MachineMarks ThisBoard = new("board:1111111111111111", "system:aaaaaaaaaaaaaaaa");
        private static readonly MachineMarks NoSerial = new(null, ThisBoard.System);

        // Runs a copy of the disk, so it brings the same installed system.
        private static readonly MachineMarks OtherBoard = new("board:2222222222222222", ThisBoard.System);
        private static readonly MachineMarks OtherComputer = new(null, "system:bbbbbbbbbbbbbbbb");

        private string _root = null!;
        private string _dir = null!;
        private CapturingLogger _logger = null!;

        private string IdFile => Path.Combine(_dir, "server.uuid");

        [SetUp]
        public void SetUp() {
            _root = _dir = Directory.CreateTempSubdirectory("ara-server-id-").FullName;
            _logger = new CapturingLogger();
        }

        [TearDown]
        public void TearDown() => Directory.Delete(_root, recursive: true);

        private (Guid Id, bool Saved) Start(MachineMarks? machine = null) =>
            ServerIdentityFile.LoadOrCreate(_dir, machine ?? ThisBoard, _logger);

        // Nothing can be written: a folder has the name of the temporary file. True on any OS, and for root.
        private void BlockWrites() => Directory.CreateDirectory(IdFile + ".tmp");

        [Test]
        public void The_id_is_the_same_after_a_restart() {
            _dir = Path.Combine(_root, "new"); // the folder does not exist yet either
            var first = Start();
            var second = Start();

            Assert.Multiple(() => {
                Assert.That(first.Id, Is.Not.EqualTo(Guid.Empty));
                Assert.That(second.Id, Is.EqualTo(first.Id));
                Assert.That(first.Saved && second.Saved, Is.True);
                Assert.That(Directory.GetFiles(_dir), Is.EqualTo(new[] { IdFile }), "no temporary file is left behind");
                Assert.That(_logger.Warnings, Is.Empty);
            });
        }

        [Test]
        public void The_file_of_an_older_build_keeps_its_id() {
            // As written on the rigs: a change to the marks or their hash would give every rig a new id.
            const string id = "a9a538be-a2f9-4c1b-9d3e-5f60718293a4";
            const string file = id + "\nboard:8076ce2ffba436df\nsystem:3eb1bd439947eb76\n";
            File.WriteAllText(IdFile, file);

            var start = Start(ServerIdentityFile.MarksOf("10000000abcdef01\0", "0123456789abcdef0123456789abcdef\n"));

            Assert.That(start, Is.EqualTo((Guid.Parse(id), true)));
            Assert.That(File.ReadAllText(IdFile), Is.EqualTo(file));
        }

        [TestCase("")]
        [TestCase("\n")]
        public void A_file_with_an_id_alone_keeps_it_and_learns_the_machine(string end) {
            var id = Guid.NewGuid();
            File.WriteAllText(IdFile, id + end);

            Assert.That(Start(default(MachineMarks)), Is.EqualTo((id, true)), "a machine without any mark");
            Assert.That(Start(), Is.EqualTo((id, true)));
            Assert.That(File.ReadAllLines(IdFile), Is.EqualTo(new[] { id.ToString(), ThisBoard.Board, ThisBoard.System }));
            Assert.That(Start(OtherBoard).Id, Is.Not.EqualTo(id));
        }

        [TestCase("board:1111111111111111", true)]
        [TestCase("board:2222222222222222", false)]
        public void A_file_with_the_board_alone_learns_the_system(string mark, bool same) {
            var id = Guid.NewGuid();
            File.WriteAllText(IdFile, $"{id}\n{mark}\n");
            Assert.That(Start().Id == id, Is.EqualTo(same));

            File.WriteAllText(IdFile, $"{id}\n{mark}\n");
            Assert.That(Start(NoSerial).Id, Is.EqualTo(id), "nothing says that this is another machine");
            Assert.That(File.ReadAllLines(IdFile), Is.EqualTo(new[] { id.ToString(), mark, ThisBoard.System }));
        }

        [TestCase("")]
        [TestCase("not an id")]
        [TestCase("\0\0\0\0\0\0\0\0")] // what a power cut can leave
        [TestCase("a9a538be-a2f9")]
        [TestCase("00000000-0000-0000-0000-000000000000\nboard:1111111111111111\n")]
        public void A_damaged_file_gets_a_new_id_that_stays(string damaged) {
            File.WriteAllText(IdFile, damaged);

            var first = Start();
            var second = Start();

            Assert.Multiple(() => {
                Assert.That(first.Id, Is.Not.EqualTo(Guid.Empty));
                Assert.That(first.Saved, Is.True);
                Assert.That(second.Id, Is.EqualTo(first.Id));
                Assert.That(_logger.Warnings, Has.Count.EqualTo(1), "said once: the second start finds a good file");
            });
        }

        [Test]
        public void A_copy_on_another_board_gets_its_own_id_and_the_first_keeps_its_own() {
            var first = Start();
            var copied = File.ReadAllText(IdFile);

            var second = Start(OtherBoard);
            Assert.That(second.Id, Is.Not.EqualTo(first.Id));
            Assert.That(second.Saved, Is.True);
            Assert.That(Start(OtherBoard), Is.EqualTo(second));

            File.WriteAllText(IdFile, copied);
            Assert.That(Start(), Is.EqualTo(first));
        }

        [Test]
        public void A_copy_of_the_data_on_another_computer_gets_its_own_id() {
            var first = Start(NoSerial);
            Assert.That(Start(OtherComputer).Id, Is.Not.EqualTo(first.Id));
        }

        [Test]
        public void A_board_that_hides_its_serial_number_at_one_start_keeps_the_id() {
            var first = Start();
            foreach (var hidden in new[] { NoSerial, default }) {
                Assert.That(Start(hidden), Is.EqualTo((first.Id, false)), "it can be a copy, which gets its own id later");
            }
            Assert.That(Start(), Is.EqualTo(first));
            Assert.That(Start(OtherBoard).Id, Is.Not.EqualTo(first.Id), "its serial number is still known");
        }

        [Test]
        public void A_board_that_starts_to_show_its_serial_number_keeps_the_id() {
            var first = Start(NoSerial);
            Assert.That(Start(), Is.EqualTo(first));
            Assert.That(Start(OtherBoard).Id, Is.Not.EqualTo(first.Id));
        }

        [Test]
        public void A_new_system_on_the_same_board_keeps_the_id() {
            var first = Start();
            Assert.That(Start(ThisBoard with { System = OtherComputer.System }), Is.EqualTo(first));
            Assert.That(Start(OtherComputer).Id, Is.EqualTo(first.Id), "the new system is the one that is known now");
        }

        [Test]
        public void A_folder_that_cannot_be_written_still_gives_an_id() {
            // A folder in the place of the file, and a folder under a file.
            Directory.CreateDirectory(IdFile);
            var underAFile = Path.Combine(_root, "file");
            File.WriteAllText(underAFile, "x");

            foreach (var dir in new[] { _root, Path.Combine(underAFile, "data") }) {
                _logger.Warnings.Clear();
                _dir = dir;
                var start = Start();

                Assert.Multiple(() => {
                    Assert.That(start.Id, Is.Not.EqualTo(Guid.Empty), dir);
                    Assert.That(start.Saved, Is.False, dir);
                    Assert.That(_logger.Warnings, Has.Count.EqualTo(1), dir);
                });
            }
        }

        [Test]
        public void An_id_on_disk_counts_as_saved_when_only_the_marks_cannot_be_written() {
            var id = Guid.NewGuid();
            File.WriteAllText(IdFile, id.ToString());
            BlockWrites();

            Assert.That(Start(), Is.EqualTo((id, true)));
            Assert.That(Start(), Is.EqualTo((id, true)));
            Assert.That(_logger.Warnings, Has.Count.EqualTo(2), "once a start");
        }

        [Test]
        public void A_copy_that_cannot_write_its_own_id_does_not_count_as_saved() {
            var first = Start();
            BlockWrites();

            var copy = Start(OtherBoard);
            Assert.That(copy.Id, Is.Not.EqualTo(first.Id));
            Assert.That(copy.Saved, Is.False, "the next start makes another one");
            Assert.That(_logger.Warnings, Has.Count.EqualTo(1));
        }

        [Test]
        [Platform(Exclude = "Win")]
        public void An_id_that_cannot_be_read_now_is_not_replaced() {
            var first = Start();
            File.SetUnixFileMode(IdFile, UnixFileMode.None);
            Assert.That(Start().Id, Is.Not.EqualTo(Guid.Empty));
            File.SetUnixFileMode(IdFile, UnixFileMode.UserRead | UnixFileMode.UserWrite);
            Assert.That(Start(), Is.EqualTo(first));
        }

        [Test]
        public void The_marks_are_hashes_of_the_board_and_the_installed_system() {
            var marks = ServerIdentityFile.MarksOf("10000000abcdef01\0", "0123456789abcdef0123456789abcdef\n");
            Assert.That(marks.Board, Does.StartWith("board:"));
            Assert.That(marks.Board, Does.Not.Contain("abcdef01"), "the serial number itself is not written");
            Assert.That(marks.System, Does.StartWith("system:"));
            Assert.That(marks.System, Does.Not.Contain("0123456789abcdef"));
            Assert.That(ServerIdentityFile.MarksOf("10000000abcdef01", "another system").Board, Is.EqualTo(marks.Board));
            Assert.That(ServerIdentityFile.MarksOf("10000000abcdef02", null).Board, Is.Not.EqualTo(marks.Board));

            foreach (var none in new[] { null, "", "\0", "0000000000000000\0" }) {
                Assert.That(ServerIdentityFile.MarksOf(none, "0123456789abcdef").Board, Is.Null);
                Assert.That(ServerIdentityFile.MarksOf(none, " \n"), Is.EqualTo(default(MachineMarks)));
            }
        }

        private sealed class CapturingLogger : ILogger {
            public List<string> Warnings { get; } = new();
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;
            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) {
                if (logLevel == LogLevel.Warning) {
                    Warnings.Add(formatter(state, exception));
                }
            }
        }
    }
}
