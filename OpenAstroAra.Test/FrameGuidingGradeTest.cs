#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Data.Sqlite;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using CaptureSequence = OpenAstroAra.Equipment.Model.CaptureSequence;
using DeviceType = OpenAstroAra.Server.Contracts.DeviceType;

namespace OpenAstroAra.Test {

    /// <summary>Star stretch direction in RA/Dec terms and the night-relative flags.</summary>
    [TestFixture]
    public class FrameGuidingGradeTest {

        private static readonly double[] SteadyThreeArcsecNight = [3.0, 3.1, 2.9, 3.2, 3.0];

        [Test]
        public void A_star_stretched_along_the_rows_has_its_axis_at_zero_and_along_the_columns_at_ninety() {
            Assert.That(StarDetector.ElongationAngleFromMoments(4, 1, 0), Is.EqualTo(0).Within(1e-9));
            Assert.That(StarDetector.ElongationAngleFromMoments(1, 4, 0), Is.EqualTo(90).Within(1e-9));
            Assert.That(StarDetector.ElongationAngleFromMoments(2, 2, 1), Is.EqualTo(45).Within(1e-9));
            Assert.That(StarDetector.ElongationAngleFromMoments(2, 2, -1), Is.EqualTo(135).Within(1e-9));
        }

        [Test]
        public void Stars_that_share_a_direction_give_one_axis_and_scattered_ones_give_none() {
            // 175° and 5° are the same line: their common axis is 0°, not 90°.
            var axis = StarElongation.CommonAxisDeg(new[] { (175.0, 0.7), (5.0, 0.7), (0.0, 0.8) });
            Assert.That(axis, Is.Not.Null);
            Assert.That(Math.Min(axis!.Value, 180 - axis.Value), Is.LessThan(1e-6));
            Assert.That(StarElongation.CommonAxisDeg(new[] { (0.0, 0.7), (45.0, 0.7), (90.0, 0.7), (135.0, 0.7) }), Is.Null,
                "coma in four corners is not a guiding stretch");
            Assert.That(StarElongation.CommonAxisDeg(new[] { (30.0, 1.0), (60.0, 1.0) }), Is.Null, "round stars have no axis");
        }

        [Test]
        public void The_stretch_reads_as_ra_or_dec_through_the_solves_rotation() {
            // North up (position angle 0): North-South runs along the columns (90°).
            var north = SkyAxes.NorthAxisImageDeg(0, flipped: false);
            Assert.That(north, Is.EqualTo(90).Within(1e-9));
            Assert.That(SkyAxes.Classify(90, north), Is.EqualTo("dec"));
            Assert.That(SkyAxes.Classify(0, north), Is.EqualTo("ra"));
            Assert.That(SkyAxes.Classify(45, north), Is.EqualTo("between"));
            // The camera turned by 30°: a stretch along the rows is now 60° from North-South, so RA.
            var turned = SkyAxes.NorthAxisImageDeg(30, flipped: false);
            Assert.That(turned, Is.EqualTo(60).Within(1e-9));
            Assert.That(SkyAxes.Classify(60, turned), Is.EqualTo("dec"));
            Assert.That(SkyAxes.Classify(150, turned), Is.EqualTo("ra"));
            // A mirrored picture turns the other way.
            Assert.That(SkyAxes.NorthAxisImageDeg(30, flipped: true), Is.EqualTo(120).Within(1e-9));
        }

        [Test]
        public void A_frame_is_flagged_only_when_far_above_its_own_nights_median() {
            var night = new[] { 0.8, 0.9, 0.85, 0.95, 0.9, 0.88 };
            Assert.That(NightOutlier.IsHigh(2.0, night), Is.True);
            Assert.That(NightOutlier.IsHigh(1.1, night), Is.False, "a bit worse than usual is not flagged");
            Assert.That(NightOutlier.IsHigh(5.0, night.Take(4).ToList()), Is.False, "too few frames to judge");
            // A rig that guides at 3″ every night: 3.4″ is a normal frame there.
            Assert.That(NightOutlier.IsHigh(3.4, SteadyThreeArcsecNight), Is.False);
        }

        [Test]
        public void A_frames_grade_carries_its_axis_and_night_flags() {
            var session = Guid.NewGuid();
            var t0 = DateTimeOffset.UtcNow;
            FrameGuidingRow Row(int i, double rms, double ecc, double? elong = null, double? north = null) =>
                new(Guid.NewGuid(), session, t0.AddMinutes(i), "M31", rms * 0.8, rms * 0.6, rms, rms * 2, null, ecc, elong, north);
            var night = Enumerable.Range(0, 6).Select(i => Row(i, 0.8 + 0.02 * i, 0.3)).ToList();
            var bad = Row(9, 2.4, 0.7, elong: 2, north: 90);
            night.Add(bad);

            var grade = FrameGuidingGrade.Build(bad, night)!;
            Assert.That(grade.ElongationAxis, Is.EqualTo("ra"));
            Assert.That(grade.RmsHigh, Is.True);
            Assert.That(grade.ElongationHigh, Is.True);
            Assert.That(grade.RaRmsArcsec, Is.EqualTo(2.4 * 0.8).Within(1e-9));
            Assert.That(grade.NightMedianRmsArcsec, Is.Not.Null);

            var calm = FrameGuidingGrade.Build(night[2], night)!;
            Assert.That(calm.RmsHigh, Is.False);
            Assert.That(calm.ElongationAxis, Is.Null, "no solve near it: the direction stays in picture terms");
        }

        [Test]
        public void A_solve_near_the_frame_gives_its_north_axis_and_a_far_or_old_one_does_not() {
            var now = DateTimeOffset.UtcNow;
            var memo = new SkyOrientationMemo(() => now);
            Assert.That(memo.NorthAxisFor(10, 41), Is.Null);
            memo.Record(10, 41, positionAngleDeg: 30, flipped: false);
            Assert.That(memo.NorthAxisFor(10.2, 41.1), Is.EqualTo(60).Within(1e-9));
            Assert.That(memo.NorthAxisFor(20, 41), Is.Null, "another field");
            now = now.AddHours(13);
            Assert.That(memo.NorthAxisFor(10, 41), Is.Null, "last night's solve");
        }
    }

    /// <summary>A light records its guiding in the FITS header and the catalog; the catalog grades it.</summary>
    [TestFixture]
    [Category("IO")] // real disk + loopback HTTP / SQLite
    public class FrameGuidingCaptureTest {

        private sealed class FixedRecorder(GuidingFrameStats? stats) : IFrameGuidingRecorder {
            public int Started;
            public int Stopped;
            public Guid StartFrameRecording() {
                Started++;
                return Guid.NewGuid();
            }
            public GuidingFrameStats? StopFrameRecording(Guid handle) {
                Stopped++;
                return stats;
            }
        }

        private sealed class UnsettledOnceRecorder : IFrameGuidingRecorder {
            private bool _unsettled = true;
            public Guid StartFrameRecording() => Guid.NewGuid();
            public GuidingFrameStats? StopFrameRecording(Guid handle) => null;
            public bool TakeStartedUnsettled() {
                var was = _unsettled;
                _unsettled = false;
                return was;
            }
        }

        [Test]
        public void Only_the_first_light_after_an_unsettled_dither_is_marked_started_unsettled() {
            var recorder = new UnsettledOnceRecorder();
            var first = new FrameGuidingCapture(recorder);
            first.Begin();
            first.End();
            var second = new FrameGuidingCapture(recorder);
            second.Begin();
            second.End();

            Assert.That(first.StartedUnsettled, Is.True);
            Assert.That(second.StartedUnsettled, Is.Null);
        }

        [Test]
        public async Task A_light_frame_writes_its_guiding_to_the_fits_header_and_the_catalog() {
            await using var box = ScriptedAlpacaDevice.Start(path =>
                path.EndsWith("/imageready", StringComparison.Ordinal) ? "true"
                : path.EndsWith("/imagearray", StringComparison.Ordinal) ? "[[100,200],[300,400]],\"Type\":2,\"Rank\":2"
                : null);
            var dir = Directory.CreateTempSubdirectory("ara-guid-").FullName;
            try {
                FrameDto? row = null;
                GuidingFrameStats? stored = null;
                double? storedNorth = null;
                var frames = new Mock<IFrameRepository>();
                frames.Setup(f => f.InsertAsync(It.IsAny<FrameDto>(), It.IsAny<CancellationToken>()))
                    .Callback<FrameDto, CancellationToken>((f, _) => row = f)
                    .Returns(Task.CompletedTask);
                frames.Setup(f => f.UpdateFrameGuidingAsync(It.IsAny<Guid>(), It.IsAny<GuidingFrameStats?>(), It.IsAny<bool?>(),
                        It.IsAny<double?>(), It.IsAny<CancellationToken>()))
                    .Callback<Guid, GuidingFrameStats?, bool?, double?, CancellationToken>((_, g, _, n, _) => { stored = g; storedNorth = n; })
                    .Returns(Task.CompletedTask);
                var stats = new GuidingFrameStats(0.61, 0.42, 0.74, 1.9, 40);
                var recorder = new FixedRecorder(stats);
                using var svc = new CameraService(frames: frames.Object, fallbackFramesDir: dir) {
                    FrameGuiding = recorder,
                    SkyNorthImageDeg = (_, _) => 75,
                };
                await svc.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto(
                    UniqueId: "Camera-under-test", Name: "Sim Camera", Type: DeviceType.Camera,
                    HostName: box.BaseUri.Host, IpAddress: box.BaseUri.Host, IpPort: box.BaseUri.Port,
                    AlpacaDeviceNumber: 0, UseHttps: false)), null, CancellationToken.None);
                var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
                while ((await svc.GetAsync(CancellationToken.None)) is not { State: EquipmentConnectionState.Connected, Capabilities: not null }) {
                    Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "camera never connected");
                    await Task.Delay(50);
                }

                await svc.CaptureImage(new CaptureSequence { ExposureTime = 0.01, ImageType = "LIGHT" },
                    CancellationToken.None, null, "M42");
                await svc.FinishPendingSavesAsync();

                Assert.That(recorder.Started, Is.EqualTo(1));
                Assert.That(recorder.Stopped, Is.EqualTo(1));
                Assert.That(stored, Is.EqualTo(stats), "the catalog row gets the frame's guiding");
                Assert.That(storedNorth, Is.EqualTo(75));
                var header = Encoding.ASCII.GetString(await File.ReadAllBytesAsync(row!.FilePath));
                Assert.That(header, Does.Match(@"GUIDRMS\s*=\s*0\.74"));
                Assert.That(header, Does.Match(@"GUIDRMSR=\s*0\.61"));
                Assert.That(header, Does.Match(@"GUIDRMSD=\s*0\.42"));
                Assert.That(header, Does.Match(@"GUIDPEAK=\s*1\.9"));

                // A dark is not guided: no recording, no keys.
                await svc.CaptureImage(new CaptureSequence { ExposureTime = 0.01, ImageType = "DARK" },
                    CancellationToken.None, null, "M42");
                await svc.FinishPendingSavesAsync();
                Assert.That(recorder.Started, Is.EqualTo(1));
                Assert.That(Encoding.ASCII.GetString(await File.ReadAllBytesAsync(row!.FilePath)), Does.Not.Contain("GUIDRMS"));
            } finally {
                Directory.Delete(dir, recursive: true);
            }
        }

        [Test]
        public async Task The_catalog_keeps_a_frames_guiding_and_grades_it_against_its_night() {
            var dbDir = Path.Combine(Path.GetTempPath(), $"oara-guid-{Guid.NewGuid():N}");
            Directory.CreateDirectory(dbDir);
            try {
                var db = new SqliteAraDatabase(dbDir, logger: null);
                await db.InitializeAsync(CancellationToken.None);
                var repo = new SqliteFrameRepository(db, new InMemoryProfileStore());
                var session = Guid.NewGuid();
                await using (var conn = db.OpenConnection()) {
                    await using var cmd = conn.CreateCommand();
                    cmd.CommandText = """
                        INSERT INTO sessions (id, profile_id, sequence_json, started_at, ended_at,
                            recovery_needed, last_completed_instruction_id, current_target_id, frame_count)
                        VALUES ($id, NULL, NULL, $t, $t, 0, NULL, NULL, 0);
                        """;
                    cmd.Parameters.AddWithValue("$id", session.ToString());
                    cmd.Parameters.AddWithValue("$t", DateTimeOffset.UtcNow.ToString("O", CultureInfo.InvariantCulture));
                    await cmd.ExecuteNonQueryAsync();
                }
                var t0 = DateTimeOffset.UtcNow.AddHours(-1);
                var ids = new List<Guid>();
                for (var i = 0; i < 7; i++) {
                    var id = Guid.NewGuid();
                    ids.Add(id);
                    await repo.InsertAsync(new FrameDto(id, session, "M31", FrameType.Light, "L", 120, 100, 10, -10,
                        t0.AddMinutes(3 * i), $"/tmp/{id:N}.fits", 1, 10, 10, 16, 2.0, 50, i == 6 ? 0.7 : 0.3, null, null, null, 0,
                        Array.Empty<string>()), CancellationToken.None);
                    var rms = i == 6 ? 2.5 : 0.8 + 0.01 * i;
                    await repo.UpdateFrameGuidingAsync(id, new GuidingFrameStats(rms * 0.9, rms * 0.4, rms, rms * 2, 30),
                        null, i == 6 ? 90 : null, CancellationToken.None);
                }
                await repo.UpdateStarElongationAsync(ids[6], 85, CancellationToken.None);

                var bad = (await repo.GetAsync(ids[6], CancellationToken.None))!.Guiding!;
                Assert.That(bad.TotalRmsArcsec, Is.EqualTo(2.5));
                Assert.That(bad.RaRmsArcsec, Is.EqualTo(2.25).Within(1e-9));
                Assert.That(bad.ElongationAngleDeg, Is.EqualTo(85));
                Assert.That(bad.ElongationAxis, Is.EqualTo("dec"));
                Assert.That(bad.RmsHigh, Is.True);
                Assert.That(bad.ElongationHigh, Is.True);
                var calm = (await repo.GetAsync(ids[1], CancellationToken.None))!.Guiding!;
                Assert.That(calm.RmsHigh, Is.False);
            } finally {
                SqliteConnection.ClearAllPools();
                try { Directory.Delete(dbDir, recursive: true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
    }
}
