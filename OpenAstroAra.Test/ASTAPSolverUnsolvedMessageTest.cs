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
using OpenAstroAra.Core.Utility.Notification;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.PlateSolving.Solvers;
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;

namespace OpenAstroAra.Test {

    /// <summary>Which failed solves post a message. Polar align expects a photo to blur while a knob turns, so the plain
    /// "no match" of its live photos stays quiet; a failure with a reason (no star database) is shown to everyone.</summary>
    [TestFixture]
    [NonParallelizable] // Notifier.Use is process-global
    [Category("IO")] // writes the solver's small answer file
    public class ASTAPSolverUnsolvedMessageTest {

        private sealed class RecordingSink : INotifierSink {
            public List<string> Seen { get; } = new();
            public void Notify(bool isError, string? header, string message) => Seen.Add((isError ? "error: " : "warning: ") + message);
        }

        private RecordingSink _sink = null!;
        private string _answer = null!;

        [SetUp]
        public void SetUp() {
            _answer = Path.Combine(Path.GetTempPath(), "ara-astap-answer-" + Guid.NewGuid().ToString("N") + ".ini");
            _sink = new RecordingSink();
            Notifier.Use(_sink);
        }

        [TearDown]
        public void TearDown() {
            Notifier.Detach(_sink);
            File.Delete(_answer);
        }

        // The solver's own reader, on an answer file as ASTAP writes it; null = ASTAP wrote none.
        private bool Read(string? answer, bool quiet) {
            if (answer is not null) {
                File.WriteAllText(_answer, answer);
            }
            var parameter = new PlateSolveParameter { FocalLength = 200, PixelSize = 3.75, QuietWhenUnsolved = quiet };
            var image = new OpenAstroAra.Image.ImageData.BaseImageData(new ushort[8 * 8], 8, 8, bitDepth: 16, isBayered: false,
                new OpenAstroAra.Image.ImageData.ImageMetaData(), new OpenAstroAra.Server.Services.HeadlessProfileService(), null!, null!);
            var result = (PlateSolveResult)typeof(ASTAPSolver)
                .GetMethod("ReadResult", BindingFlags.Instance | BindingFlags.NonPublic)!
                .Invoke(new ASTAPSolver("/usr/bin/astap_cli"), new object[] { _answer, parameter, PlateSolveImageProperties.Create(parameter, image) })!;
            return result.Success;
        }

        // ASTAP adds advice about the image size to every photo of a small or tall sensor, solved or not.
        [TestCase("PLTSOLVD=F\n")]
        [TestCase("\nPLTSOLVD=F\nCMDLINE=astap_cli -f live-1.fits -r 5\nERROR=Not enough stars.\n")]
        [TestCase("\nPLTSOLVD=F\nERROR=Not enough stars.\nWARNING=Warning, small image dimensions!! \n")]
        [TestCase("\nPLTSOLVD=F\nWARNING=Warning, increase downsampling!! \n")]
        public void A_blurred_photo_posts_a_message_unless_the_caller_expects_it(string answer) {
            Assert.That(Read(answer, quiet: true), Is.False);
            Assert.That(_sink.Seen, Is.Empty, "polar align's live loop shows its own failed solves");

            Assert.That(Read(answer, quiet: false), Is.False);
            Assert.That(_sink.Seen, Has.Count.EqualTo(1), "every other caller still says so");
            Assert.That(_sink.Seen[0], Does.StartWith("warning: "), "a photo that does not match the sky is no equipment error");
            Assert.That(_sink.Seen[0], Does.Contain("could not be matched to the sky").And.Not.Contain("ASTAP").And.Not.Contain("!!"));
        }

        // The night's message list read "ASTAP - Plate solve failed. Warning, increase downsampling!!" as an equipment error.
        [Test]
        public void ASTAPs_own_advice_stays_out_of_a_failure_that_is_shown() {
            Assert.That(Read("PLTSOLVD=F\nERROR=No star database found.\nWARNING=Warning, increase downsampling!! \n", quiet: false), Is.False);

            Assert.That(_sink.Seen, Is.EqualTo(new[] { "error: ASTAP - Plate solve failed." + "\n" + "No star database found." }));
        }

        // ASTAP adds the same advice to a picture that does match: nothing is wrong, and Ara sets the downsampling itself.
        [Test]
        public void ASTAPs_own_advice_about_a_solved_picture_stays_out_of_the_messages() {
            Assert.That(Read("PLTSOLVD=T\nCRPIX1=4\nCRPIX2=4\nCRVAL1=79\nCRVAL2=34\nCD1_1=-0.001\nCD1_2=0\nCD2_1=0\nCD2_2=0.001\nWARNING=Warning, increase downsampling!! \n",
                quiet: false), Is.True);

            Assert.That(_sink.Seen, Is.Empty);
        }

        [TestCase("PLTSOLVD=F\nERROR=No star database found.\n", "No star database found.")]
        [TestCase("PLTSOLVD=F\nERROR=Error reading star database.\n", "Error reading star database.")]
        [TestCase("", "Plate solve failed")] // cut off: the disk was full
        [TestCase(null, "No output file found")]
        public void A_failure_that_is_not_the_photos_fault_is_shown_to_a_quiet_caller_too(string? answer, string says) {
            Assert.That(Read(answer, quiet: true), Is.False);

            Assert.That(_sink.Seen, Has.Count.EqualTo(1));
            Assert.That(_sink.Seen[0], Does.StartWith("error: ").And.Contain(says));
        }
    }
}
