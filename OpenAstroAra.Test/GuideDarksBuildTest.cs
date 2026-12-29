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
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2321 — the one guide dark build: what it covers, what it leaves behind when it stops or fails, and what the
    /// record says afterwards. The guider is a model of the real one's dark file (<see cref="FakeGuideDarksRig"/>).</summary>
    [TestFixture]
    public class GuideDarksBuildTest {

        private static readonly DateTimeOffset Now = new(2026, 12, 26, 20, 0, 0, TimeSpan.Zero);
        private static readonly int[] OnlyTwo = [2];
        private static readonly int[] Both = [1, 2];
        private static readonly int[] OnlyOne = [1];
        private static readonly int[] AraLengths = [500, 1000, 1500, 2000, 2500, 3000, 3500, 4000];
        private static readonly string Before = GuideDarksRules.BeforeBuild(1);

        private static (GuideDarksService Svc, FakeGuideDarksRig Rig, InMemoryProfileStore Store) Make(int focal = 400, Func<RigHolding, RunningRoutine?>? running = null,
                TimeSpan? cameraRetry = null, TimeSpan? putBackRetry = null) {
            var rig = new FakeGuideDarksRig { Profile = FakeGuideDarksRig.ProfileSettings(focal) };
            var store = new InMemoryProfileStore();
            return (new GuideDarksService(rig, store, () => Now, running: running) {
                FactsAge = TimeSpan.Zero, PutBackRetry = putBackRetry ?? TimeSpan.FromMilliseconds(20), CameraRetry = cameraRetry ?? TimeSpan.FromMinutes(1),
            }, rig, store);
        }

        /// <summary>The record of a build of these darks at 1×1, on the camera, gain and temperature in use.</summary>
        private static GuideDarksRecordDto Put(InMemoryProfileStore store, int min = 500, int max = 4000, DateTimeOffset? at = null) {
            var record = new GuideDarksRecordDto("uid:cam-1|", 50, null, [new GuideDarkSetDto(1, min, max, at ?? Now, true)]);
            store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = record });
            return record;
        }

        private static async Task UntilAsync(Func<bool> there, string what) {
            var until = DateTimeOffset.UtcNow + TimeSpan.FromSeconds(10);
            while (!there()) {
                Assert.That(DateTimeOffset.UtcNow, Is.LessThan(until), what);
                await Task.Delay(10).ConfigureAwait(false);
            }
        }

        /// <summary>The guider's link drops in the build's <paramref name="at"/>th exposure.</summary>
        private static void DropLinkIn(FakeGuideDarksRig rig, int at) {
            var taken = 0;
            rig.OnExposure = _ => {
                if (++taken != at) {
                    return Task.CompletedTask;
                }
                rig.StillBuilds = !rig.KnowsCancel;
                rig.Connected = false;
                throw new InvalidOperationException("no answer from the guider");
            };
        }

        private static async Task BuildAsync(GuideDarksService svc, GuideDarksBuildRequestDto? request = null) {
            await svc.StartAsync(request, CancellationToken.None).ConfigureAwait(false);
            svc.Continue();
            await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
        }

        private static string[] List(params string[] calls) => calls;

        private static Task<GuideDarksDto> StateAsync(GuideDarksService svc) => svc.GetAsync(CancellationToken.None);

        /// <summary>Stops the build in its <paramref name="after"/>th exposure.</summary>
        private static async Task StopInAsync(GuideDarksService svc, FakeGuideDarksRig rig, int after, GuideDarksBuildRequestDto? request = null) {
            var taken = 0;
            Task? stop = null;
            rig.OnExposure = _ => {
                if (++taken == after) {
                    stop = svc.StopAsync();
                }
                return Task.CompletedTask;
            };
            await BuildAsync(svc, request).ConfigureAwait(false);
            Assert.That(stop, Is.Not.Null, "the build never got to the exposure it is stopped in");
            await stop!.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false);
        }

        // ── stopping and failing ──

        [TestCase(true, true)]
        [TestCase(true, false)]
        [TestCase(false, true)]
        [TestCase(false, false)]
        public async Task A_stopped_build_leaves_every_dark_the_guider_had(bool knowsCancel, bool keepsCopies) {
            var (svc, rig, store) = Make();
            using (svc) {
                (rig.KnowsCancel, rig.KeepsCopies) = (knowsCancel, keepsCopies);
                var record = Put(store, max: 6000);
                var had = rig.Has(1, "old", [.. AraLengths, 6000]);
                await StopInAsync(svc, rig, after: 3).ConfigureAwait(false);

                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Stopped));
                Assert.That(rig.File!.ToString(), Is.EqualTo(knowsCancel || keepsCopies ? had.ToString()
                    : "bin1 500:new 1000:new 1500:new 2000:old 2500:old 3000:old 3500:old 4000:old 6000:old"), "only darks that match are mixed");
                Assert.That(rig.InUse, Is.EqualTo(rig.File), "and they are in use again");
                Assert.That(store.GetCalibrationState().GuideDarks, Is.EqualTo(record), "a stopped build writes no record");
                Assert.That(rig.Files.Keys, Is.EquivalentTo(List(GuideDarksRules.GuiderFile)), "no copy stays behind");
                Assert.That(rig.Events.Select(e => e.Type), Is.EqualTo(List("guider.dark_library.started")
                    .Concat(rig.Events.Where(e => e.Type.EndsWith("progress", StringComparison.Ordinal)).Select(e => e.Type))
                    .Append("guider.dark_library.failed")));
                Assert.That(rig.Claimed, Is.False);
            }
        }

        // The guider does not say at which gain or temperature its darks were taken: without a record they are not mixed with new
        // ones. The packaged guider up to 3.1.0 then gets one call, which a Stop cannot end.
        [Test]
        public async Task Darks_without_a_record_are_never_mixed_with_new_ones() {
            var (svc, rig, _) = Make();
            using (svc) {
                (rig.KnowsCancel, rig.KeepsCopies) = (false, false);
                rig.Has(1, "old", AraLengths);
                await StopInAsync(svc, rig, after: 3).ConfigureAwait(false);
                Assert.That(rig.File!.ByMs.Values.Distinct(), Is.EqualTo(List("new")));
                Assert.That(rig.InUse, Is.EqualTo(rig.File));
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("finished_anyway"));
            }
        }

        // ── darks that cannot be put back at once ──

        [TestCase(true)]
        [TestCase(false)]
        public async Task Darks_from_before_a_lost_link_are_put_back_when_the_guider_answers_again(bool knowsCancel) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.KnowsCancel = knowsCancel;
                var had = rig.Has(1, "old", AraLengths);
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc).ConfigureAwait(false);

                var dto = await StateAsync(svc);
                Assert.That((dto.State, dto.MessageReason), Is.EqualTo((GuideDarksService.Failed, "darks_not_back")));
                Assert.That(rig.Files[Before], Is.EqualTo(had));

                // The guider went on with its call, and writes its file at the end of it.
                rig.Connected = true;
                if (!knowsCancel) {
                    await Task.Delay(200);
                    Assert.That(rig.Files.Keys, Does.Contain(Before), "not while the guider still builds");
                    rig.Files[GuideDarksRules.GuiderFile] = new FakeGuideDarksRig.Darks(2, new Dictionary<int, string> { [500] = "new" });
                    rig.StillBuilds = false;
                }
                await UntilAsync(() => !rig.Files.ContainsKey(Before), "the darks never came back");
                await UntilAsync(() => StateAsync(svc).Result.MessageReason is null, "the page still says that they are not back");
                Assert.That((rig.Binning, rig.File, rig.InUse), Is.EqualTo((1, had, had)));
                Assert.That((await StateAsync(svc)).Message, Does.Contain("no answer from the guider").And.Not.Contain("not back"));
            }
        }

        [Test]
        public async Task Darks_that_a_full_disk_kept_from_coming_back_come_back_later() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.KnowsCancel = false;
                var had = rig.Has(1, "old", AraLengths);
                rig.OnExposure = ms => {
                    if (ms != 1500) {
                        return Task.CompletedTask;
                    }
                    rig.CopiesWork = false;
                    throw new InvalidOperationException("the camera is gone");
                };
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("darks_not_back"));
                Assert.That(rig.Files[Before], Is.EqualTo(had));
                rig.CopiesWork = true;
                await UntilAsync(() => !rig.Files.ContainsKey(Before), "the darks never came back");
                Assert.That(rig.File, Is.EqualTo(had));
            }
        }

        [Test]
        public async Task A_new_build_puts_the_waiting_darks_back_first_and_never_writes_over_their_copy() {
            var rig = new FakeGuideDarksRig { Profile = FakeGuideDarksRig.ProfileSettings(400), KnowsCancel = false };
            using var svc = new GuideDarksService(rig, new InMemoryProfileStore(), () => Now) { FactsAge = TimeSpan.Zero, PutBackRetry = TimeSpan.FromHours(1) };
            var had = rig.Has(1, "old", AraLengths);
            DropLinkIn(rig, at: 3);
            await BuildAsync(svc).ConfigureAwait(false);
            (rig.Connected, rig.StillBuilds, rig.CopiesWork) = (true, false, false);

            var built = rig.Built().Count;
            await BuildAsync(svc).ConfigureAwait(false);
            Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("darks_not_back"));
            Assert.That((rig.Built().Count, rig.Files[Before]), Is.EqualTo((built, had)), "nothing was built over them");

            rig.CopiesWork = true;
            await StopInAsync(svc, rig, after: 2).ConfigureAwait(false);
            Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)), "a stopped second build puts back the darks from before the first");
            Assert.That(rig.Files.Keys, Is.EquivalentTo(List(GuideDarksRules.GuiderFile)));
        }

        [Test]
        public async Task A_copy_left_behind_when_Ara_ended_in_a_build_is_put_back() {
            var (svc, rig, _) = Make();
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                rig.Files[Before] = had;
                rig.Has(1, "half", 500, 1000);
                await StateAsync(svc);
                await UntilAsync(() => !rig.Files.ContainsKey(Before), "the darks never came back");
                Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)));
            }
        }

        // A slow disk must not hold up the page and Stop.
        [Test]
        public async Task Looking_for_a_copy_left_behind_holds_up_nothing() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Has(1, "old", AraLengths);
                bool? answered = null;
                rig.OnCopies = () => answered = Task.Run(() => svc.RunTask.IsCompleted).Wait(TimeSpan.FromSeconds(5));
                await StateAsync(svc);
                Assert.That(answered, Is.True);
            }
        }

        [Test]
        public async Task A_copy_that_went_back_while_Ara_looked_for_it_is_not_taken_up_again() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Files[Before] = rig.Has(1, "old", AraLengths);
                var loads = 0;
                rig.OnLoad = () => loads++;
                // Another page reads meanwhile, and that read puts the darks back.
                rig.OnCopies = () => Task.Run(async () => {
                    await StateAsync(svc);
                    await UntilAsync(() => !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the darks never came back");
                }).Wait(TimeSpan.FromSeconds(15));
                await StateAsync(svc);
                await Task.Delay(200);
                Assert.That(rig.Files.Keys, Is.EqualTo(List(GuideDarksRules.GuiderFile)));
                Assert.That(loads, Is.EqualTo(1));
            }
        }

        // Ara ended in the middle of a build, and the guider goes on with it. It says no to a test frame meanwhile.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_build_the_guider_still_runs_from_before_is_ended_or_named(bool knowsCancel) {
            var (svc, rig, _) = Make();
            using (svc) {
                (rig.KnowsCancel, rig.StillBuilds) = (knowsCancel, true);
                await BuildAsync(svc).ConfigureAwait(false);
                if (!knowsCancel) {
                    Assert.That(((await StateAsync(svc)).State, (await StateAsync(svc)).MessageReason), Is.EqualTo((GuideDarksService.Failed, "earlier_build")));
                    Assert.That(rig.Calls, Is.Empty, "nothing is asked of a guider that is in a build");
                    rig.StillBuilds = false;
                    await BuildAsync(svc).ConfigureAwait(false);
                }
                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Done));
            }
        }

        // Every default build of two binnings takes 2×2 first, so a power cut often leaves the camera there.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_copy_left_behind_at_the_other_binning_brings_the_binning_back_too(bool recorded) {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                rig.Files[Before] = had;
                if (recorded) {
                    Put(store);
                }
                rig.Has(2, "half", 500, 1000);
                rig.Binning = 2;
                await StateAsync(svc);
                await UntilAsync(() => !rig.Files.ContainsKey(Before), "the darks never came back");
                Assert.That((rig.Binning, rig.File, rig.InUse), Is.EqualTo((1, had, had)));
            }
        }

        // Taken for 1×1, the camera would stay at 2×2 with the darks of 1×1.
        [Test]
        public async Task A_copy_left_behind_waits_until_the_guider_says_its_binning() {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                rig.Files[Before] = had;
                rig.Has(2, "half", 500, 1000);
                (rig.Binning, rig.CameraOff) = (2, true);
                await StateAsync(svc);
                await Task.Delay(200);
                Assert.That(rig.Files.ContainsKey(Before), Is.True);
                rig.CameraOff = false;
                await StateAsync(svc);
                await UntilAsync(() => !rig.Files.ContainsKey(Before), "the darks never came back");
                Assert.That((rig.Binning, rig.File, rig.InUse), Is.EqualTo((1, had, had)));
            }
        }

        // Everything that puts back acts on the profile that the guider has open.
        [TestCase(true)]
        [TestCase(false)]
        public async Task What_waits_for_one_profile_leaves_another_profile_alone(bool hadDarks) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                var had = hadDarks ? rig.Has(1, "old", AraLengths) : null;
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc).ConfigureAwait(false);
                var (first, path, files) = (rig.Active, rig.LibraryPath, rig.Files);
                Assert.That(rig.Binning, Is.EqualTo(2), "the link dropped at the other binning");

                var others = new FakeGuideDarksRig.Darks(2, AraLengths.ToDictionary(ms => ms, _ => "theirs"));
                rig.OpenOther(Guid.NewGuid(), "/darks/PHD2_dark_lib_2.fit", new() { [GuideDarksRules.GuiderFile] = others }, binning: 2);
                var calls = rig.Calls.Count;
                (rig.OnExposure, rig.Connected, rig.StillBuilds) = (null, true, false);
                await Task.Delay(200);
                Assert.That((rig.Binning, rig.File, rig.InUse), Is.EqualTo((2, others, others)));
                Assert.That(rig.Calls.Skip(calls), Is.Empty, "nothing was asked of the guider");

                // The other profile can build meanwhile, and the message of its build stays.
                await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Done));

                rig.OpenOther(first, path, files, binning: 2);
                await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before), "the first profile never got back what it had");
                await UntilAsync(() => !svc.IsRunning, "putting back never ended");
                Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)));
                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Done));
            }
        }

        // The Ara profile changes first, and the guider's own a moment later (or on another computer, at the same path).
        [Test]
        public async Task What_waits_needs_both_the_profile_and_the_guiders_file_to_be_its_own() {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.Has(1, "old", AraLengths);
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc).ConfigureAwait(false);
                var (first, path) = (rig.Active, rig.LibraryPath);
                var calls = rig.Calls.Count;
                (rig.KeepsCopies, rig.Active) = (false, Guid.NewGuid());
                rig.Connected = true;
                await Task.Delay(200);
                (rig.Active, rig.LibraryPath) = (first, "/darks/PHD2_dark_lib_2.fit");
                await Task.Delay(200);
                Assert.That(rig.Calls.Skip(calls), Is.Empty);
                (rig.KeepsCopies, rig.LibraryPath) = (true, path);
                await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before), "the darks never came back");
            }
        }

        [Test]
        public async Task Putting_back_later_waits_for_a_routine_and_then_holds_the_guide_camera() {
            RunningRoutine? holder = null;
            var (svc, rig, _) = Make(focal: 2000, running: _ => holder);
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc).ConfigureAwait(false);
                var calls = rig.Calls.Count;
                holder = new("polar alignment", "polar_align"); // it is between two frames: the guider reads as free
                rig.Connected = true;
                await Task.Delay(200);
                Assert.That(rig.Calls.Skip(calls), Is.Empty, "the camera stays with the routine");

                (bool Running, bool Claimed)? during = null;
                string? build = null;
                rig.OnBinning = async () => {
                    during = (svc.IsRunning, rig.Claimed);
                    try {
                        await svc.StartAsync(null, CancellationToken.None).ConfigureAwait(false);
                    } catch (RefusalException ex) {
                        build = ex.Message;
                    }
                };
                holder = null;
                await UntilAsync(() => !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the darks never came back");
                Assert.That(during, Is.EqualTo((true, true)), "guiding, a plan and the other uses are refused meanwhile");
                Assert.That(build, Does.Contain("Try again in a moment"));
                Assert.That((rig.Binning, rig.InUse, rig.Claimed), Is.EqualTo((1, had, false)));
            }
        }

        // Changing the binning takes the guider's equipment off and on, and the late put-back runs only after a link that has
        // dropped once already.
        [Test]
        public async Task A_link_that_drops_while_Ara_puts_back_leaves_it_waiting([Values] bool late, [Values] bool keepsCopies,
                [Values("the binning", "its answer", "no answer, link up", "the loading", "the loading, no answer, link up")] string lostIn) {
            // A guider that is there and still says 2×2 gets its next try after the wait.
            var (svc, rig, _) = Make(focal: 2000, cameraRetry: lostIn == "no answer, link up" ? TimeSpan.FromMilliseconds(100) : null);
            using (svc) {
                rig.KeepsCopies = keepsCopies;
                var had = rig.Has(1, "old", AraLengths);
                var drops = 0;
                var (linkUp, inLoading) = (lostIn.EndsWith("link up", StringComparison.Ordinal), lostIn.StartsWith("the loading", StringComparison.Ordinal));
                void Drop() {
                    drops++;
                    (rig.OnBinning, rig.OnLoad) = (null, null);
                    rig.Connected = linkUp;
                    throw new GuiderRpcException("set_profile_setup", PHD2Guider.NoAnswerCode, "Unable to get response from phd2");
                }
                void DropInPutBack() {
                    if (inLoading) {
                        rig.OnLoad = Drop;
                        return;
                    }
                    rig.OnBinning = () => {
                        if (rig.Binning == 2) {
                            rig.Binning = lostIn == "its answer" ? 1 : 2;
                            Drop();
                        }
                        return Task.CompletedTask;
                    };
                }
                if (late) {
                    DropLinkIn(rig, at: 3);
                    await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                    DropInPutBack();
                    rig.Connected = true;
                    await UntilAsync(() => drops > 0 && !svc.IsRunning, "the link never dropped again");
                } else {
                    DropInPutBack();
                    await StopInAsync(svc, rig, after: 2, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                }
                Assert.That(drops, Is.EqualTo(1));
                if (!linkUp) {
                    Assert.That(rig.Files.ContainsKey(Before), Is.EqualTo(keepsCopies), "the copy stays until binning and darks are back");
                    var dto = await StateAsync(svc);
                    Assert.That(dto.Message ?? "", keepsCopies ? Does.Contain("Ara kept a copy") : Does.Not.Contain("kept a copy"));
                    Assert.That(dto.Message ?? "", inLoading ? Does.Not.Contain("binning") : Does.Contain("puts it back when the guider and its camera are connected"));
                }

                (rig.OnExposure, rig.Connected) = (null, true);
                await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before) && !svc.IsRunning, "nothing was tried again");
                Assert.That(rig.File, Is.EqualTo(had));
                if (keepsCopies) {
                    Assert.That(rig.InUse, Is.EqualTo(had));
                }
                await UntilAsync(() => StateAsync(svc).Result.Message?.Contains("back", StringComparison.Ordinal) != true, "the page still says that something is not back");
            }
        }

        [TestCase(false)]
        [TestCase(true)]
        public async Task A_binning_that_the_guider_refused_is_not_asked_for_again(bool fullDisk) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.KnowsCancel = false;
                var had = rig.Has(1, "old", AraLengths);
                rig.OnBinning = () => rig.Binning == 1 ? Task.CompletedTask : throw new GuiderRpcException("set_profile_setup", 1, "not now");
                rig.OnExposure = _ => {
                    rig.CopiesWork = !fullDisk;
                    throw new InvalidOperationException("the camera is gone");
                };
                await BuildAsync(svc).ConfigureAwait(false);
                await Task.Delay(200);
                Assert.That(rig.Files.ContainsKey(Before), Is.EqualTo(fullDisk));
                rig.CopiesWork = true;
                await UntilAsync(() => !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the darks never came back");
                Assert.That(rig.File, Is.EqualTo(had));
                Assert.That(rig.Calls.Count(c => c == "bin 1"), Is.EqualTo(1));
                await UntilAsync(() => StateAsync(svc).Result.Message?.Contains("kept a copy", StringComparison.Ordinal) != true, "the page still says that the darks are not back");
                Assert.That((await StateAsync(svc)).Message, Does.EndWith("The guider did not put the guide camera's binning back to 1×1."));
            }
        }

        // The guider took the binning from before, and then its camera did not come back.
        [TestCase(true)]
        [TestCase(false)]
        public async Task A_camera_that_does_not_connect_again_did_not_refuse_the_binning(bool keepsCopies) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.KeepsCopies = keepsCopies;
                var had = rig.Has(1, "old", AraLengths);
                rig.OnBinning = () => {
                    if (rig.Binning == 1) {
                        return Task.CompletedTask;
                    }
                    (rig.Binning, rig.CameraOff, rig.InUse) = (1, true, null);
                    throw new GuiderRpcException("set_connected", 1, "the guider's equipment did not reconnect after the change of binning.");
                };
                await StopInAsync(svc, rig, after: 2, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                rig.OnExposure = null;
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo(keepsCopies ? "darks_not_back" : "binning_not_restored"));
                Assert.That((await StateAsync(svc)).Message, Does.Contain("puts it back when the guider and its camera are connected"));
                await Task.Delay(200);
                Assert.That(rig.Calls.Count(c => c == "bin 1"), Is.EqualTo(1), "not every few seconds: each try takes the guider's equipment off");

                rig.CameraOff = false;
                await UntilAsync(() => rig.InUse is not null && !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the darks never came back");
                Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)));
                Assert.That(rig.Calls.Count(c => c == "bin 1"), Is.EqualTo(1), "the binning is back already");
                await UntilAsync(() => StateAsync(svc).Result.Message is null, "the page still says that something is not back");
            }
        }

        [Test]
        public async Task A_camera_that_stays_away_is_connected_again_from_time_to_time() {
            var rig = new FakeGuideDarksRig();
            using var svc = new GuideDarksService(rig, new InMemoryProfileStore(), () => Now) {
                FactsAge = TimeSpan.Zero, PutBackRetry = TimeSpan.FromMilliseconds(20), CameraRetry = TimeSpan.FromMilliseconds(100),
            };
            var had = rig.Has(1, "old", AraLengths);
            var tries = 0;
            rig.OnBinning = () => {
                if (rig.Binning == 1) {
                    return Task.CompletedTask;
                }
                rig.CameraOff = ++tries < 3;
                return rig.CameraOff ? throw new GuiderRpcException("set_connected", 1, "the guider's equipment did not reconnect.") : Task.CompletedTask;
            };
            await StopInAsync(svc, rig, after: 2, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
            await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the binning never came back");
            Assert.That((tries, rig.InUse), Is.EqualTo((3, had)));
        }

        /// <summary>The guider refuses to take its equipment off, so it stays at 2×2 and says so. The list gets the time of each
        /// try to go back.</summary>
        private static List<long> NeverLetsGo(FakeGuideDarksRig rig, Action? inTry = null) {
            var tries = new List<long>();
            rig.OnBinning = () => {
                if (rig.Binning == 1) {
                    return Task.CompletedTask; // the build goes to 2×2
                }
                lock (tries) {
                    tries.Add(Environment.TickCount64);
                }
                inTry?.Invoke();
                throw new GuiderRpcException("set_connected", 1, "cannot disconnect equipment now");
            };
            return tries;
        }

        private static int Count(List<long> tries) {
            lock (tries) {
                return tries.Count;
            }
        }

        [Test]
        public async Task A_guider_that_never_lets_go_of_its_equipment_is_not_tried_every_few_seconds() {
            var wait = TimeSpan.FromMilliseconds(300);
            var (svc, rig, _) = Make(focal: 2000, cameraRetry: wait);
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                var tries = NeverLetsGo(rig);
                await StopInAsync(svc, rig, after: 2, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                await UntilAsync(() => Count(tries) >= 4, "Ara stopped trying");
                lock (tries) {
                    // 20 ms for a coarse clock.
                    Assert.That(tries.Zip(tries.Skip(1), (a, b) => b - a), Is.All.GreaterThanOrEqualTo(wait.TotalMilliseconds - 20));
                }

                rig.OnBinning = null;
                await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the binning never came back");
                Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)));
            }
        }

        // The wait is a minute here: only a try that comes at once is in time.
        [TestCase("the camera is away and comes back")]
        [TestCase("the camera is away only just after the try")]
        [TestCase("the link drops and comes back")]
        [TestCase("the binning changes")]
        public async Task A_binning_that_is_known_again_or_new_is_put_back_at_once(string what) {
            var justAfter = what.EndsWith("just after the try", StringComparison.Ordinal);
            var (svc, rig, _) = Make(focal: 2000, putBackRetry: TimeSpan.FromMilliseconds(justAfter ? 500 : 20));
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                var tries = NeverLetsGo(rig, inTry: () => rig.CameraOff = justAfter);
                await StopInAsync(svc, rig, after: 2, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                if (!justAfter) {
                    await Task.Delay(200);
                    (rig.CameraOff, rig.Connected) = (what.StartsWith("the camera", StringComparison.Ordinal), !what.StartsWith("the link", StringComparison.Ordinal));
                    await Task.Delay(200);
                }
                Assert.That(Count(tries), Is.EqualTo(1));

                rig.OnBinning = null;
                if (what == "the binning changes") {
                    rig.Binning = 3;
                }
                (rig.CameraOff, rig.Connected) = (false, true);
                await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before) && !svc.IsRunning, "Ara waited");
                Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)));
            }
        }

        [Test]
        public async Task A_new_build_of_a_person_does_not_wait_for_the_next_try() {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.Has(1, "old", AraLengths);
                var tries = NeverLetsGo(rig);
                await StopInAsync(svc, rig, after: 2, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                Assert.That(Count(tries), Is.EqualTo(1));
                (rig.OnBinning, rig.OnExposure) = (null, null);
                await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyOne)).ConfigureAwait(false);
                Assert.That(((await StateAsync(svc)).State, rig.Binning), Is.EqualTo((GuideDarksService.Done, 1)));
            }
        }

        [Test]
        public async Task A_new_build_that_waits_for_the_binning_alone_does_not_speak_of_a_copy() {
            var rig = new FakeGuideDarksRig { KeepsCopies = false };
            using var svc = new GuideDarksService(rig, new InMemoryProfileStore(), () => Now) { FactsAge = TimeSpan.Zero, PutBackRetry = TimeSpan.FromHours(1) };
            rig.Has(1, "old", AraLengths);
            DropLinkIn(rig, at: 3);
            await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
            (rig.Connected, rig.StillBuilds) = (true, false);
            rig.OnBinning = () => {
                rig.Connected = false;
                throw new InvalidOperationException("no answer from the guider");
            };
            var built = rig.Built().Count;
            await BuildAsync(svc).ConfigureAwait(false);
            var dto = await StateAsync(svc);
            Assert.That((dto.State, dto.MessageReason, rig.Built().Count), Is.EqualTo((GuideDarksService.Failed, "binning_not_restored", built)));
            Assert.That(dto.Message, Does.Not.Contain("copy"));
        }

        // A profile is opened between the first look at what waits and the claim. After the claim none is.
        [Test]
        public async Task A_profile_opened_just_before_the_put_back_is_left_alone() {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc).ConfigureAwait(false);
                var (first, path, files) = (rig.Active, rig.LibraryPath, rig.Files);
                var others = new FakeGuideDarksRig.Darks(2, AraLengths.ToDictionary(ms => ms, _ => "theirs"));
                var calls = rig.Calls.Count;
                var opened = false;
                rig.OnClaim = () => {
                    rig.OnClaim = null;
                    rig.OpenOther(Guid.NewGuid(), "/darks/PHD2_dark_lib_2.fit", new() { [GuideDarksRules.GuiderFile] = others }, binning: 2);
                    opened = true;
                };
                rig.Connected = true;
                await UntilAsync(() => opened && !svc.IsRunning, "putting back never began");
                await Task.Delay(100);
                Assert.That((rig.Binning, rig.File, rig.InUse, rig.Claimed), Is.EqualTo((2, others, others, false)));
                Assert.That(rig.Calls.Skip(calls), Is.Empty, "nothing was asked of the guider");

                rig.OpenOther(first, path, files, binning: 2);
                await UntilAsync(() => rig.Binning == 1 && !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the first profile never got back what it had");
                Assert.That((rig.File, rig.InUse), Is.EqualTo((had, had)));
            }
        }

        // The darks are all there: only putting them back is not done yet. At 400 mm those are for 1×1 alone, and the guider
        // is at 2×2 only until its binning is back.
        [TestCase(false, 2000)]
        [TestCase(true, 2000)]
        [TestCase(false, 400)]
        public async Task Darks_that_wait_to_be_put_back_ask_for_no_build(bool fullDisk, int focal) {
            RunningRoutine? holder = null;
            var (svc, rig, _) = Make(focal, running: _ => holder);
            using (svc) {
                await BuildAsync(svc).ConfigureAwait(false);
                if (fullDisk) {
                    // The binning is back, and the guider's file still holds the darks of the other one.
                    rig.KnowsCancel = false;
                    var taken = 0;
                    rig.OnExposure = _ => {
                        if (++taken < 3) {
                            return Task.CompletedTask;
                        }
                        rig.CopiesWork = false;
                        throw new InvalidOperationException("the camera is gone");
                    };
                } else {
                    DropLinkIn(rig, at: 3);
                }
                await BuildAsync(svc, focal == 400 ? new GuideDarksBuildRequestDto(Binnings: OnlyTwo) : null).ConfigureAwait(false);
                holder = new("a sequence", "plan");
                rig.Connected = true;

                var binning = fullDisk ? 1 : 2;
                var answer = await svc.BeforeSwitchAsync(binning, 3000, CancellationToken.None);
                Assert.That((answer.Allowed, answer.BuildScheduled), Is.EqualTo((false, false)));

                (holder, rig.CopiesWork) = (null, true);
                await UntilAsync(() => !rig.Files.ContainsKey(Before) && !svc.IsRunning, "the darks never came back");
                Assert.That((await StateAsync(svc)).MissingReason, Is.Null);
                Assert.That((await svc.BeforeSwitchAsync(focal == 400 ? 1 : binning, 3000, CancellationToken.None)).Allowed, Is.True);
            }
        }

        [Test]
        public async Task An_exposure_without_darks_asks_for_a_build_also_while_darks_wait() {
            var (svc, rig, _) = Make(focal: 2000, running: _ => new("a sequence", "plan"));
            using (svc) {
                rig.Has(1, "old", AraLengths);
                rig.Files[Before] = rig.File!;
                await StateAsync(svc);
                Assert.That((await svc.BeforeSwitchAsync(1, 9000, CancellationToken.None)).BuildScheduled, Is.True);
                // The guide camera is at 1×1 and only the darks wait: 2×2 is a wish of its own.
                Assert.That((await svc.BeforeSwitchAsync(2, 1000, CancellationToken.None)).BuildScheduled, Is.True);
            }
        }

        // ── a guider whose file Ara cannot copy (the packages) ──

        [TestCase(true)]
        [TestCase(false)]
        public async Task Without_copies_a_lost_link_says_that_the_darks_may_be_gone_and_no_longer_counts_them(bool knowsCancel) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                (rig.KnowsCancel, rig.KeepsCopies) = (knowsCancel, false);
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None)).Matching, Is.True);

                DropLinkIn(rig, at: 3);
                await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                // The guider ends its call and writes its file.
                rig.Files[GuideDarksRules.GuiderFile] = new FakeGuideDarksRig.Darks(2, AraLengths.ToDictionary(ms => ms, _ => "new"));
                (rig.InUse, rig.Connected, rig.StillBuilds) = (null, true, false);
                await UntilAsync(() => rig.Binning == 1 && !svc.IsRunning, "the binning never came back");

                var dto = await StateAsync(svc);
                Assert.That((dto.Missing, dto.MessageReason), Is.EqualTo((true, "darks_may_be_gone")));
                Assert.That(dto.Message, Does.Contain("no answer from the guider").And.Contain("may be gone"));
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None)).Matching, Is.False);
                Assert.That((await svc.BeforeSwitchAsync(1, 1000, CancellationToken.None)).Allowed, Is.False);
            }
        }

        // The file can be the one from before or the new one. Both match only when the new darks do for the old ones too.
        [TestCase(50, 500, true)]
        [TestCase(30, 500, false)]
        [TestCase(50, 1000, false)]
        public async Task Darks_that_may_be_gone_stay_on_the_record_only_when_the_new_ones_do_for_them(int gainBefore, int min, bool stays) {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.KeepsCopies = false;
                rig.Has(1, "old", AraLengths);
                store.PutCalibrationState(store.GetCalibrationState() with { GuideDarks = Put(store) with { Gain = gainBefore } });
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc, new GuideDarksBuildRequestDto(MinExposureMs: min)).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("darks_may_be_gone"));
                Assert.That(store.GetCalibrationState().GuideDarks!.Sets, Has.Count.EqualTo(stays ? 1 : 0));
            }
        }

        // Ara ended in a build at the other binning, and the guider wrote its file after that. The record knows nothing of it.
        [Test]
        public async Task A_dark_file_of_another_binning_does_not_count_whatever_the_record_says() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.KeepsCopies = false;
                Put(store);
                rig.Has(2, "new", AraLengths);
                rig.InUse = null;
                Assert.That((await StateAsync(svc)).MissingReason, Is.EqualTo("binning"));
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None)).Reason, Is.EqualTo("binning"));
                Assert.That((await svc.BeforeSwitchAsync(1, 1000, CancellationToken.None)).Allowed, Is.False);
                await rig.DeleteLibraryAsync(CancellationToken.None);
                Assert.That((await svc.MatchAsync(1, 1000, CancellationToken.None)).Reason, Is.EqualTo("none"));
            }
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_build_stopped_at_the_other_binning_puts_binning_and_darks_back(bool knowsCancel) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.KnowsCancel = knowsCancel;
                var had = rig.Has(1, "old", AraLengths);
                await StopInAsync(svc, rig, after: 2).ConfigureAwait(false);

                Assert.That(rig.Binning, Is.EqualTo(1));
                Assert.That(rig.File, Is.EqualTo(had));
                Assert.That(rig.InUse, Is.EqualTo(had));
            }
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_build_that_fails_half_way_puts_back_what_was_there(bool knowsCancel) {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                rig.KnowsCancel = knowsCancel;
                var had = rig.Has(1, "old", AraLengths);
                var record = Put(store);
                var taken = 0;
                rig.OnExposure = _ => ++taken == 11 ? throw new InvalidOperationException("the camera is gone") : Task.CompletedTask;
                await BuildAsync(svc).ConfigureAwait(false);

                var dto = await StateAsync(svc);
                Assert.That((dto.State, dto.Message), Is.EqualTo((GuideDarksService.Failed, "The guide darks could not be built: the camera is gone")));
                Assert.That((rig.Binning, rig.File, rig.InUse), Is.EqualTo((1, had, had)));
                Assert.That(store.GetCalibrationState().GuideDarks, Is.EqualTo(record), "a failed build does not touch the record");
            }
        }

        [Test]
        public async Task A_first_build_that_is_stopped_leaves_no_half_library() {
            var (svc, rig, _) = Make();
            using (svc) {
                (rig.KnowsCancel, rig.KeepsCopies) = (false, false);
                await StopInAsync(svc, rig, after: 3).ConfigureAwait(false);
                Assert.That((rig.File, rig.InUse), Is.EqualTo(((FakeGuideDarksRig.Darks?)null, (FakeGuideDarksRig.Darks?)null)));
            }
        }

        // The guider's replacing call drops the darks in use at its start. Where Ara cannot put the file back, darks of another
        // gain may not be mixed with new ones either: the whole binning is one call then.
        [Test]
        public async Task An_old_guider_without_copies_gets_one_call_when_its_darks_are_of_another_gain() {
            var (svc, rig, store) = Make();
            using (svc) {
                (rig.KnowsCancel, rig.KeepsCopies) = (false, false);
                rig.Has(1, "old", AraLengths);
                store.PutCalibrationState(store.GetCalibrationState() with {
                    GuideDarks = new GuideDarksRecordDto("uid:cam-1|", 30, null, [new GuideDarkSetDto(1, 500, 4000, Now)]),
                });
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That(rig.Built(), Is.EqualTo(List("build 1 500-4000")));
            }
        }

        [Test]
        public async Task An_old_guider_is_stopped_between_two_exposures_and_the_page_says_so() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.KnowsCancel = false;
                var shooting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                rig.OnExposure = _ => { shooting.TrySetResult(); return goOn.Task; };
                await svc.StartAsync(null, CancellationToken.None);
                svc.Continue();
                await shooting.Task.WaitAsync(TimeSpan.FromSeconds(10));
                var stop = svc.StopAsync();
                var dto = await StateAsync(svc);
                Assert.That((dto.State, dto.Stopping), Is.EqualTo((GuideDarksService.Building, "after_frame_set")));
                goOn.SetResult();
                await stop.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(rig.Built(), Has.Count.EqualTo(1), "no exposure after the one in progress");
                Assert.That((await StateAsync(svc)).Stopping, Is.Null);
            }
        }

        [Test]
        public async Task A_stop_in_the_last_exposure_of_an_old_guider_says_that_the_darks_are_built() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.KnowsCancel = false;
                await StopInAsync(svc, rig, after: AraLengths.Length).ConfigureAwait(false);
                var dto = await StateAsync(svc);
                Assert.That((dto.State, dto.MessageReason), Is.EqualTo((GuideDarksService.Done, "finished_anyway")));
                Assert.That(store.GetCalibrationState().GuideDarks, Is.Not.Null);
            }
        }

        [Test]
        public async Task A_cover_that_was_closing_when_the_build_stopped_is_opened_again() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Cover = "device";
                rig.OnCover = async open => { if (!open) { _ = svc.StopAsync(); await Task.Yield(); } };
                await svc.StartAsync(null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(rig.Calls, Is.EqualTo(List("close cover", "open cover")));
            }
        }

        // By day the main optics are covered: a build must not open them to light and weather.
        [Test]
        public async Task A_cover_that_was_closed_before_the_build_stays_closed() {
            var (svc, rig, _) = Make();
            using (svc) {
                (rig.Cover, rig.CoverIsOpen) = ("device", false);
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Done));
                Assert.That((rig.Calls, rig.CoverIsOpen), Is.EqualTo((List("close cover", "light check", "build 1 500-4000", "copy file to bin1_new", "copy bin1_new to bin1"), false)));
            }
        }

        // An app waits 10 s for an answer. The state says that the build still ends.
        [Test]
        public async Task Stop_answers_long_before_an_app_gives_up() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.KnowsCancel = false;
                var shooting = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                rig.OnExposure = _ => { shooting.TrySetResult(); return goOn.Task; };
                await svc.StartAsync(null, CancellationToken.None);
                svc.Continue();
                await shooting.Task.WaitAsync(TimeSpan.FromSeconds(10));
                await svc.StopAsync().WaitAsync(TimeSpan.FromSeconds(6));
                Assert.That((await StateAsync(svc)).Stopping, Is.EqualTo("after_frame_set"));
                goOn.SetResult();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
            }
        }

        [Test]
        public async Task The_guide_exposure_is_put_back() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.OnExposure = ms => { rig.Exposure = ms; return Task.CompletedTask; };
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That(rig.Exposure, Is.EqualTo(1000));
            }
        }

        [Test]
        public async Task Without_room_for_a_copy_of_the_darks_nothing_is_built() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.CopiesWork = false;
                rig.Has(1, "old", AraLengths);
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("no_copy"));
                Assert.That(rig.Built(), Is.Empty);
            }
        }

        // ── the darklibrary route ──

        [Test]
        public async Task The_dark_library_route_writes_the_record_the_Checklist_reads() {
            var (svc, rig, store) = Make();
            using (svc) {
                Assert.That((await StateAsync(svc)).MissingReason, Is.EqualTo("none"));
                var accepted = await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(FrameCount: 7), "key", CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));

                Assert.That((accepted.OperationType, accepted.IdempotencyKey), Is.EqualTo(("guider.dark_library.build", "key")));
                Assert.That(rig.Calls[0], Is.EqualTo("light check"));
                Assert.That((await StateAsync(svc)).Missing, Is.False);
                var state = store.GetCalibrationState();
                Assert.That(state.GuideDarks!.Sets.Single(), Is.EqualTo(new GuideDarkSetDto(1, 500, 4000, Now, Kept: true)));
                Assert.That(state.DarkLibrary, Is.EqualTo(new GuiderCalibrationEntryDto(true, Now)));
                var complete = rig.Events.Single(e => e.Type == "guider.dark_library.complete").Payload;
                Assert.That((complete["frame_count"]!.GetValue<int>(), complete["exposure_count"]!.GetValue<int>()), Is.EqualTo((7, 8)));
            }
        }

        [Test]
        public async Task The_dark_library_route_keeps_the_exposures_it_was_not_asked_to_replace() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Has(1, "old", 1000, 6000);
                rig.InUse = null; // there, and not in use: the guider adds to what it uses
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(MinExposureMs: 1000, MaxExposureMs: 1500), null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(rig.File!.ToString(), Is.EqualTo("bin1 1000:new 1500:new 6000:old"));
            }
        }

        // The record has one range for each binning. Darks that match and are loaded must not fall out of it.
        [TestCase(4500, 4500, 0, 500, 4500, false, TestName = "Added_darks_join_the_record: they touch")]
        [TestCase(1000, 1500, 0, 500, 4000, false, TestName = "Added_darks_join_the_record: they lie within")]
        [TestCase(6000, 6000, 0, 500, 4000, false, TestName = "Added_darks_join_the_record: a gap")]
        [TestCase(6000, 6000, 6000, 6000, 6000, true, TestName = "Added_darks_join_the_record: a gap, and only they cover the exposure in use")]
        public async Task Added_darks_join_the_record(int min, int max, int inUse, int from, int to, bool chosen) {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.Has(1, "old", AraLengths);
                Put(store, at: Now.AddDays(-10));
                rig.Profile = rig.Profile! with { GuideExposureMs = inUse };
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(MinExposureMs: min, MaxExposureMs: max), null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                var set = store.GetCalibrationState().GuideDarks!.Sets.Single();
                Assert.That((set.MinExposureMs, set.MaxExposureMs, set.Chosen, set.Kept), Is.EqualTo((from, to, chosen, true)));
                Assert.That(set.BuiltAtUtc, Is.EqualTo(chosen ? Now : Now.AddDays(-10)), "as old as its oldest darks");
                Assert.That((await svc.BeforeSwitchAsync(1, 2000, CancellationToken.None)).Allowed, Is.EqualTo(!chosen));
            }
        }

        [Test]
        public async Task Darks_that_are_too_old_do_not_make_added_ones_old() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.Has(1, "old", AraLengths);
                Put(store, at: Now.AddDays(-91));
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(MinExposureMs: 1000, MaxExposureMs: 2000), null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(store.GetCalibrationState().GuideDarks!.Sets.Single(), Is.EqualTo(new GuideDarkSetDto(1, 1000, 2000, Now, true, true)));
            }
        }

        [Test]
        public async Task The_dark_library_route_stops_at_light_and_keeps_the_darks() {
            var (svc, rig, _) = Make();
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                rig.Frames = (FakeGuideDarksRig.SmallCamera with { Sky = 2100 }).Pair();
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(rig.File, Is.EqualTo(had));
                Assert.That(rig.Events[^1].Type, Is.EqualTo("guider.dark_library.failed"));
                Assert.That(rig.Events[^1].Payload["error"]!.GetValue<string>(), Does.Contain("sees light"));
            }
        }

        [Test]
        public async Task A_retry_of_the_dark_library_request_that_runs_is_accepted_and_another_is_not() {
            var (svc, rig, _) = Make();
            using (svc) {
                var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                rig.OnExposure = _ => goOn.Task;
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), "a", CancellationToken.None);
                Assert.That((await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), "a", CancellationToken.None)).IdempotencyKey, Is.EqualTo("a"));
                await Assert.ThatAsync(() => svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), "b", CancellationToken.None),
                    Throws.InstanceOf<CalibrationBuildInProgressException>());
                goOn.SetResult();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(rig.Built(), Has.Count.EqualTo(1));
            }
        }

        // The guider builds a defect map: the claim is refused.
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_build_that_is_refused_leaves_what_the_page_shows_of_the_last_one(bool darkLibraryRoute) {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Cover = "device";
                rig.Frames = (FakeGuideDarksRig.SmallCamera with { Sky = 2100 }).Pair();
                await svc.StartAsync(null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                var last = await StateAsync(svc);
                Assert.That(last.State, Is.EqualTo(GuideDarksService.Failed));
                Assert.That(last.Message, Is.Not.Null);
                rig.Claimed = true;
                await Assert.ThatAsync(() => darkLibraryRoute
                        ? svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None)
                        : svc.StartAsync(null, CancellationToken.None),
                    Throws.InstanceOf<CalibrationBuildInProgressException>());
                var after = await StateAsync(svc);
                Assert.That((after.State, after.Message, after.MessageReason), Is.EqualTo((last.State, last.Message, last.MessageReason)));
            }
        }

        // It begins just after the request found the rig free.
        [Test]
        public async Task A_build_is_refused_while_the_darks_from_before_begin_to_be_put_back() {
            using var begun = new ManualResetEventSlim();
            var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var (asks, held) = (0, true);
            RunningRoutine? Running(RigHolding needs) {
                if (Volatile.Read(ref asks) == 0) {
                    return null;
                }
                if (Environment.CurrentManagedThreadId == Volatile.Read(ref asks)) {
                    Volatile.Write(ref held, false);
                    Assert.That(begun.Wait(TimeSpan.FromSeconds(10)), Is.True, "putting back never began");
                    return null;
                }
                return Volatile.Read(ref held) ? new RunningRoutine("the plan", "plan") : null;
            }
            var (svc, rig, _) = Make(focal: 2000, running: Running);
            using var darks = svc;
            rig.Has(1, "old", AraLengths);
            DropLinkIn(rig, at: 3);
            await BuildAsync(darks);
            var built = rig.Built().Count;
            rig.OnBinning = () => {
                begun.Set();
                return goOn.Task;
            };
            Volatile.Write(ref asks, Environment.CurrentManagedThreadId);
            rig.Connected = true;
            try {
                await Assert.ThatAsync(() => darks.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None), Refuses(RigOccupancy.GuideDarksPutBackToken));
            } finally {
                Volatile.Write(ref asks, -1);
                goOn.SetResult();
            }
            await UntilAsync(() => rig.Binning == 1 && !darks.IsRunning, "putting back never ended");
            Assert.That(rig.Built(), Has.Count.EqualTo(built));
        }

        [Test]
        public async Task A_bad_dark_library_request_is_refused_before_the_guider_is_asked_for() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Connected = false;
                await Assert.ThatAsync(() => svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(FrameCount: 0), null, CancellationToken.None),
                    Throws.InstanceOf<ArgumentException>());
                await Assert.ThatAsync(() => svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(MinExposureMs: 5000, MaxExposureMs: 1000), null, CancellationToken.None),
                    Throws.InstanceOf<ArgumentException>());
                await Assert.ThatAsync(() => svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None),
                    Throws.InstanceOf<InvalidOperationException>());
            }
        }

        // ── the choice ──

        [Test]
        public async Task The_choices_start_at_what_Ara_guides_with() {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.Exposures = [100, 500, 1000, 4000, 6000];
                var dto = await StateAsync(svc);
                Assert.That((dto.ExposureMinMs, dto.ExposureMaxMs), Is.EqualTo((500, 4000)));
                Assert.That(dto.Binnings, Is.EqualTo(Both));
                Assert.That(dto.Choices!.ExposuresMs, Is.EqualTo(rig.Exposures), "the guider's own list");
                Assert.That(dto.Choices.Binnings, Is.EqualTo(Both));
                // (0.5 + 1 + 4) s × 5 + 20 s, twice, and 5 s of test frames.
                Assert.That(dto.EstimateSec, Is.EqualTo(100));
            }
        }

        [Test]
        public async Task A_guide_exposure_between_two_the_guider_offers_gets_the_longer_ones_dark() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Profile = rig.Profile! with { GuideExposureMs = 5500 };
                Assert.That((await StateAsync(svc)).ExposureMaxMs, Is.EqualTo(6000));
            }
        }

        [Test]
        public async Task A_chosen_range_and_binning_are_what_is_built() {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                var had = rig.Has(1, "old", AraLengths);
                await BuildAsync(svc, new GuideDarksBuildRequestDto(1000, 2000, OnlyTwo)).ConfigureAwait(false);

                Assert.That(rig.Built(), Is.EqualTo(List("build 2 1000-2000")));
                Assert.That((rig.Binning, rig.File, rig.InUse), Is.EqualTo((1, had, had)), "the binning in use keeps its darks");
                Assert.That(rig.Files["bin2"].Binning, Is.EqualTo(2), "the new ones wait beside them");
                var record = store.GetCalibrationState().GuideDarks!;
                Assert.That(record.Sets.Single(), Is.EqualTo(new GuideDarkSetDto(2, 1000, 2000, Now, Kept: true, Chosen: true)));
                Assert.That(record.LiveBinning, Is.EqualTo(1));
            }
        }

        // The person chose less than Ara may pick from. Ara then stays within it, and does not ask again every night.
        [Test]
        public async Task Darks_the_person_chose_are_not_missing_and_Ara_stays_within_them() {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                rig.Profile = rig.Profile! with { GuideExposureMs = 1500 };
                await BuildAsync(svc, new GuideDarksBuildRequestDto(1000, 2000, OnlyOne)).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MissingReason, Is.Null);

                var longer = await svc.BeforeSwitchAsync(1, 4000, CancellationToken.None);
                var binned = await svc.BeforeSwitchAsync(2, 1500, CancellationToken.None);
                Assert.That((longer.Allowed, longer.BuildScheduled, binned.Allowed, binned.BuildScheduled), Is.EqualTo((false, false, false, false)));
                Assert.That((await StateAsync(svc)).MissingReason, Is.Null);

                rig.Profile = rig.Profile! with { GuideExposureMs = 3000 };
                Assert.That((await StateAsync(svc)).MissingReason, Is.EqualTo("exposure"), "the exposure in use has no dark");
                Assert.That(store.GetCalibrationState().GuideDarks!.PendingBinnings, Is.Empty);
            }
        }

        [TestCase(3000, 1000, null)]
        [TestCase(0, 1000, null)]
        [TestCase(1000, 700_000, null)]
        [TestCase(1100, 1200, null)]
        [TestCase(null, null, 3)]
        public async Task A_choice_the_guider_cannot_build_is_refused(int? min, int? max, int? binning) {
            var (svc, rig, _) = Make();
            using (svc) {
                var request = new GuideDarksBuildRequestDto(min, max, binning is int b ? [b] : null);
                await Assert.ThatAsync(() => svc.StartAsync(request, CancellationToken.None), Throws.InstanceOf<ArgumentOutOfRangeException>());
                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Idle));
            }
        }

        [Test]
        public async Task A_choice_can_be_changed_while_the_build_waits_for_the_cap() {
            var (svc, rig, _) = Make();
            using (svc) {
                await svc.StartAsync(null, CancellationToken.None);
                var dto = await svc.StartAsync(new GuideDarksBuildRequestDto(1000, 2000), CancellationToken.None);
                Assert.That((dto.State, dto.ExposureMinMs, dto.ExposureMaxMs), Is.EqualTo((GuideDarksService.WaitingCap, 1000, 2000)));
                svc.Continue();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That(rig.Built(), Is.EqualTo(List("build 1 1000-2000")));
            }
        }

        [Test]
        public async Task A_camera_that_refuses_the_only_binning_chosen_gets_darks_for_the_one_in_use() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.MaxBinning = 1;
                await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyTwo)).ConfigureAwait(false);
                var dto = await StateAsync(svc);
                Assert.That((dto.State, dto.MessageReason), Is.EqualTo((GuideDarksService.Done, "no_bin_two")));
                Assert.That(store.GetCalibrationState().GuideDarks!.Sets.Single().Binning, Is.EqualTo(1));
                Assert.That(dto.Choices!.Binnings, Is.EqualTo(OnlyOne), "2×2 is not offered again");
            }
        }

        // ── darks for one binning at a time (the packaged guider: another user's folder) ──

        [Test]
        public async Task Without_copies_only_the_binning_in_use_is_built() {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.KeepsCopies = false;
                var dto = await StateAsync(svc);
                Assert.That(dto.Binnings, Is.EqualTo(OnlyOne));
                Assert.That(dto.Choices!.OneBinning, Is.True);
                Assert.That(dto.Choices.Binnings, Is.EqualTo(Both));
                await Assert.ThatAsync(() => svc.StartAsync(new GuideDarksBuildRequestDto(Binnings: Both), CancellationToken.None),
                    Throws.InstanceOf<ArgumentOutOfRangeException>());
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That(rig.Built(), Is.EqualTo(List("build 1 500-4000")));
                Assert.That((await StateAsync(svc)).MissingReason, Is.Null, "2×2 darks cannot be there too, so they are not missing");
            }
        }

        // Ara wanted 2×2 and had no darks for it. The darks that are built next are those, and Ara guides at 2×2 with them.
        [Test]
        public async Task Without_copies_the_binning_Ara_waits_for_is_built_and_stays_in_use() {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                rig.KeepsCopies = false;
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await svc.BeforeSwitchAsync(2, 1000, CancellationToken.None)).BuildScheduled, Is.True);
                var dto = await StateAsync(svc);
                Assert.That((dto.MissingReason, dto.Binnings.Single()), Is.EqualTo(("pending", 2)));

                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((rig.Binning, rig.InUse?.Binning), Is.EqualTo((2, 2)));
                Assert.That(store.GetCalibrationState().GuideDarks!.LiveBinning, Is.EqualTo(2));
                Assert.That((await StateAsync(svc)).MissingReason, Is.Null);
                Assert.That((await svc.BeforeSwitchAsync(2, 1000, CancellationToken.None)).Allowed, Is.True);
            }
        }

        // ── what the guider has ──

        [Test]
        public async Task Darks_Ara_did_not_build_are_shown_and_not_counted() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Has(1, "someone's", AraLengths);
                var dto = await StateAsync(svc);
                Assert.That((dto.Missing, dto.MissingReason), Is.EqualTo((true, "unrecorded")));
                Assert.That(dto.Loaded, Is.EqualTo(new GuideDarksLoadedDto(8, 500, 4000)));
            }
        }

        [Test]
        public async Task A_record_does_not_count_when_the_guiders_file_is_gone_or_another() {
            var (svc, rig, _) = Make();
            using (svc) {
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MissingReason, Is.Null);
                rig.Has(1, "someone's", 1000, 2000);
                Assert.That((await StateAsync(svc)).MissingReason, Is.EqualTo("unrecorded"));
                await rig.DeleteLibraryAsync(CancellationToken.None);
                Assert.That((await StateAsync(svc)).MissingReason, Is.EqualTo("none"));
            }
        }

        [Test]
        public async Task Deleting_the_guiders_darks_drops_the_record_and_the_copies() {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That(rig.Files.Keys, Does.Contain("bin2"));
                await svc.ForgetAsync();
                Assert.That(store.GetCalibrationState().GuideDarks, Is.Null);
                Assert.That(rig.Files.Keys, Is.EquivalentTo(List(GuideDarksRules.GuiderFile)));
            }
        }

        [Test]
        public async Task Deleted_darks_do_not_come_back_from_a_build_that_ended_early() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Has(1, "old", AraLengths);
                DropLinkIn(rig, at: 3);
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("darks_not_back"));
                rig.Files.TryRemove(GuideDarksRules.GuiderFile, out var _);
                await svc.ForgetAsync();
                Assert.That((await StateAsync(svc)).MessageReason, Is.Null, "nothing waits any more");
                rig.Connected = true;
                await Task.Delay(200);
                Assert.That(rig.Files, Is.Empty);
            }
        }

        [Test]
        public async Task A_build_of_one_binning_keeps_the_others_darks_only_for_the_same_gain() {
            var (svc, rig, store) = Make(focal: 2000);
            using (svc) {
                await BuildAsync(svc).ConfigureAwait(false);
                await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyOne)).ConfigureAwait(false);
                Assert.That(store.GetCalibrationState().GuideDarks!.Sets.Select(s => s.Binning), Is.EqualTo(Both));
                rig.Profile = FakeGuideDarksRig.ProfileSettings(gain: 30);
                await BuildAsync(svc, new GuideDarksBuildRequestDto(Binnings: OnlyOne)).ConfigureAwait(false);
                Assert.That(store.GetCalibrationState().GuideDarks!.Sets.Select(s => s.Binning), Is.EqualTo(OnlyOne));
            }
        }

        [Test]
        public async Task Darks_built_while_another_profile_was_opened_are_not_on_its_record() {
            var (svc, rig, store) = Make();
            using (svc) {
                rig.OnExposure = _ => { rig.Active = Guid.Empty; return Task.CompletedTask; };
                await BuildAsync(svc).ConfigureAwait(false);
                Assert.That((await StateAsync(svc)).MessageReason, Is.EqualTo("profile_changed"));
                Assert.That(store.GetCalibrationState().GuideDarks, Is.Null);
                Assert.That(store.GetCalibrationState().DarkLibrary.Valid, Is.False);
            }
        }

        // ── progress ──

        [TestCase(true)]
        [TestCase(false)]
        public async Task Progress_counts_over_the_whole_build_and_it_starts_and_ends_once(bool knowsCancel) {
            var (svc, rig, _) = Make(focal: 2000);
            using (svc) {
                rig.KnowsCancel = knowsCancel;
                GuideDarksProgressDto? eleventh = null;
                var taken = 0;
                rig.OnExposure = async _ => {
                    if (++taken == 11) {
                        eleventh = (await StateAsync(svc).ConfigureAwait(false)).Progress;
                    }
                };
                await BuildAsync(svc).ConfigureAwait(false);

                Assert.That(eleventh, Is.EqualTo(new GuideDarksProgressDto(Binning: 1, ExposureMs: 1500, ExposureIndex: 11, ExposureCount: 16, Frame: 1, FrameCount: 5)));
                var progress = rig.Events.Where(e => e.Type == "guider.dark_library.progress").Select(e => e.Payload["exposure_index"]!.GetValue<int>());
                Assert.That(progress, Is.EqualTo(Enumerable.Range(1, 16)));
                Assert.That((rig.Events[0].Type, rig.Events[^1].Type), Is.EqualTo(("guider.dark_library.started", "guider.dark_library.complete")));
                Assert.That(rig.Events, Has.Count.EqualTo(18));
            }
        }

        // ── one user of the guide camera ──

        [Test]
        public async Task A_build_is_refused_while_a_routine_uses_the_guide_camera_also_after_the_cap() {
            RunningRoutine? holder = new("a sequence", "plan");
            var asked = RigHolding.None;
            var (svc, rig, _) = Make(running: holding => { asked = holding; return holder; });
            using (svc) {
                await Assert.ThatAsync(() => svc.StartAsync(null, CancellationToken.None), Refuses("plan"));
                await Assert.ThatAsync(() => svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None), Refuses("plan"));
                Assert.That(asked, Is.EqualTo(RigHolding.GuideCamera));
                rig.OffAxis = true;
                await Assert.ThatAsync(() => svc.StartAsync(null, CancellationToken.None), Refuses("plan"));
                Assert.That(asked, Is.EqualTo(RigHolding.GuideCamera | RigHolding.MainCamera), "the cap of an off-axis guider covers the main camera too");

                holder = null;
                await svc.StartAsync(null, CancellationToken.None);
                holder = new("polar alignment", "polar_align");
                Assert.That(() => svc.Continue(), Refuses("polar_align"));
                Assert.That(rig.Calls, Is.Empty);
            }
        }

        [Test]
        public async Task A_second_build_is_refused_with_the_declared_reason() {
            var (svc, rig, _) = Make();
            using (svc) {
                var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                rig.OnExposure = _ => goOn.Task;
                await svc.StartAsync(null, CancellationToken.None);
                svc.Continue();
                await Assert.ThatAsync(() => svc.StartAsync(null, CancellationToken.None), Refuses("guide_darks"));
                goOn.SetResult();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
            }
        }

        // The binning in use is not known: a build for another one would change it.
        [TestCase(true)]
        [TestCase(false)]
        public async Task No_build_is_accepted_while_the_guider_does_not_say_its_binning(bool cameraOff) {
            var (svc, rig, _) = Make();
            using (svc) {
                (rig.Binning, rig.KeepsCopies, rig.Silent, rig.CameraOff) = (2, false, !cameraOff, cameraOff);
                await Assert.ThatAsync(() => svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None), RefusesForTheBinning());
                await Assert.ThatAsync(() => svc.StartAsync(null, CancellationToken.None), RefusesForTheBinning());
                (rig.Silent, rig.CameraOff) = (false, false);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That((rig.Calls.Count, rig.Binning), Is.EqualTo((0, 2)));
                await svc.BuildLibraryAsync(new BuildDarkLibraryRequestDto(), null, CancellationToken.None);
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That((rig.Binning, rig.File!.Binning), Is.EqualTo((2, 2)));
            }
        }

        [Test]
        public async Task A_camera_that_goes_while_the_build_waits_for_the_cap_ends_it_with_nothing_changed() {
            var (svc, rig, _) = Make();
            using (svc) {
                rig.Binning = 2;
                await svc.StartAsync(new GuideDarksBuildRequestDto(Binnings: OnlyTwo), CancellationToken.None);
                rig.CameraOff = true;
                svc.Continue();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
                Assert.That((await StateAsync(svc)).State, Is.EqualTo(GuideDarksService.Failed));
                Assert.That(rig.Calls, Is.EqualTo(List("light check")));
            }
        }

        [Test]
        public async Task What_needs_the_guide_camera_is_refused_while_a_build_runs() {
            var (svc, rig, _) = Make();
            using (svc) {
                Assert.That(() => svc.ThrowIfBuilding("A plan can't start"), Throws.Nothing);
                await svc.StartAsync(null, CancellationToken.None);
                Assert.That(() => svc.ThrowIfBuilding("A plan can't start"), Throws.Nothing, "a build that waits for a cap uses nothing");
                var goOn = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                rig.OnExposure = _ => goOn.Task;
                svc.Continue();
                Assert.That(() => svc.ThrowIfBuilding("A plan can't start"), Refuses("guide_darks"));
                Assert.That(svc.CoversMainOptics, Is.False);
                rig.OffAxis = true;
                Assert.That(svc.CoversMainOptics, Is.True);
                goOn.SetResult();
                await svc.RunTask.WaitAsync(TimeSpan.FromSeconds(10));
            }
        }

        internal static NUnit.Framework.Constraints.IResolveConstraint RefusesForTheBinning() =>
            Throws.InstanceOf<RefusalException>().With.Property(nameof(RefusalException.Cause)).EqualTo(RefusalCatalog.GuideBinningUnknown);

        internal static NUnit.Framework.Constraints.IResolveConstraint Refuses(string routine) =>
            Throws.InstanceOf<RefusalException>()
                .With.Property(nameof(RefusalException.Cause)).EqualTo(RefusalCatalog.AnotherRoutineRunning)
                .And.Matches<RefusalException>(ex => ex is not null && (string?)ex.Parameters["routine"] == routine);
    }
}
