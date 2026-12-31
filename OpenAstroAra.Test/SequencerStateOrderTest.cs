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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.Serialization;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>What a run says of itself comes after what it stands for. The fake event channel holds the daemon inside an
    /// event: it presses Resume there and waits for the answer, or it keeps the first step from starting. So the earliest
    /// moment at which anybody can act on the event is met on every run, and no test here depends on a delay.</summary>
    [TestFixture]
    [NonParallelizable] // HeldStep keeps its hold in static fields: the plan is built by the deserializer
    public class SequencerStateOrderTest {

        private static readonly TimeSpan Soon = TimeSpan.FromSeconds(15);
        private static readonly SequenceStartRequestDto StartReq = new(DryRun: false, StartFromInstructionIndex: null, ContinueOnRecoverableErrors: false);

        /// <summary>Every step of the plan. The first runs until the test ends it; the next one holds the run until the abort,
        /// so a test looks at a run that stands still and needs no end of it.</summary>
        private sealed class HeldStep : SequenceItem {
            internal static TaskCompletionSource Reached = null!;
            internal static TaskCompletionSource Release = null!;
            internal static TaskCompletionSource NextReached = null!;
            internal static Action<HeldStep, IProgress<ApplicationStatus>>? LastWords;
            private static int _entered;

            internal static void Reset() {
                Reached = new(TaskCreationOptions.RunContinuationsAsynchronously);
                Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
                NextReached = new(TaskCreationOptions.RunContinuationsAsynchronously);
                LastWords = null;
                Volatile.Write(ref _entered, 0);
            }

            public HeldStep() { }

            private HeldStep(HeldStep cloneMe) : base(cloneMe) { }

            public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
                if (Interlocked.Increment(ref _entered) == 1) {
                    Reached.TrySetResult();
                    await Release.Task.WaitAsync(token);
                    LastWords?.Invoke(this, progress);
                    return;
                }
                NextReached.TrySetResult();
                await Task.Delay(Timeout.InfiniteTimeSpan, token);
            }

            public override object Clone() => new HeldStep(this);
        }

        private sealed class OrderedEvents : IWsBroadcaster {
            private Func<Task>? _onPaused;
            private readonly TaskCompletionSource _answered = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public long CurrentSequence => 0;

            /// <summary>The run's start event is out when this ends; its first step comes after it.</summary>
            public Task Started { get; set; } = Task.CompletedTask;

            /// <summary>Runs <paramref name="act"/> inside the next <c>sequence.paused</c>; the task ends when it is done.</summary>
            public Task OnNextPaused(Func<Task> act) {
                Volatile.Write(ref _onPaused, act);
                return _answered.Task;
            }

            public Task PublishAsync(WsEvent eventType, JsonElement payload, CancellationToken ct) {
                if (eventType == WsEventCatalog.SequencePaused && Interlocked.Exchange(ref _onPaused, null) is { } act) {
                    WaitForTheAnswer(act);
                    _answered.TrySetResult();
                }
                return eventType == WsEventCatalog.SequenceStarted ? Started : Task.CompletedTask;
            }

            // On another thread, as a request is. The daemon's thread waits here, so nothing of the pause is written meanwhile.
            private static void WaitForTheAnswer(Func<Task> act) => Task.Run(act).Wait(Soon);
        }

        private sealed class OnePlan(Guid id, JsonElement body) : ISequenceService {
            public Task<SequenceDto?> GetAsync(Guid asked, CancellationToken ct) => Task.FromResult<SequenceDto?>(asked == id
                ? new SequenceDto(id, "Night", null, DateTimeOffset.UnixEpoch, DateTimeOffset.UnixEpoch, body, null) : null);
            public Task<SequenceDto?> ReplaceRunBodyAsync(Guid asked, JsonElement b, CancellationToken ct) => GetAsync(asked, ct);
            public Task<CursorPage<SequenceListItemDto>> ListAsync(int limit, string? cursor, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDto> CreateAsync(SequenceCreateRequestDto request, string? idempotencyKey, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceUpdateResult> UpdateAsync(Guid asked, SequenceUpdateRequestDto request, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceDeleteResult> DeleteAsync(Guid asked, CancellationToken ct) => throw new NotSupportedException();
            public Task<SequenceShareDto?> ShareExportAsync(Guid asked, CancellationToken ct) => throw new NotSupportedException();
        }

        private sealed class Bench : IDisposable {
            public readonly Guid Id = Guid.NewGuid();
            public readonly OrderedEvents Events = new();
            public readonly UnattendedShutdownService Shutdown;
            public readonly Mock<ITelescopeMediator> Mount = new();
            public readonly SequencerService Svc;
            /// <summary>What a re-centre does; by default it works at once.</summary>
            public Func<Task<PlateSolveResult>> Centre = () => Task.FromResult(new PlateSolveResult { Success = true });
            /// <summary>Runs in a Resume after the daemon has noted that the user is there, and before it takes the run on.</summary>
            public Action DuringAResume = () => { };
            private int _centred;

            public int Centred => Volatile.Read(ref _centred);

            /// <summary>One target (or a block without one) with two steps, so that a pause lands between them, and a step after
            /// the target.</summary>
            public Bench(bool withTarget = true, bool inParallel = false) {
                HeldStep.Reset();
                var factory = HeadlessSequencerFactory.WithDefaults(profileService: new HeadlessProfileService());
                factory.Items.Add(new HeldStep());
                var target = new DeepSkyObjectContainer(new HeadlessProfileService()) { Name = "M31" };
                target.Target.InputCoordinates = new InputCoordinates(new Coordinates(Angle.ByHours(0.71), Angle.ByDegree(41.3), Epoch.J2000));
                SequentialContainer block = withTarget ? target : new SequentialContainer { Name = "Setup" };
                if (inParallel) {
                    var sideBySide = new ParallelContainer { Name = "Side by side" };
                    sideBySide.Items.Add(new HeldStep());
                    block.Items.Add(sideBySide);
                } else {
                    block.Items.Add(new HeldStep());
                }
                block.Items.Add(new HeldStep());
                var root = new SequentialContainer { Name = "Night" };
                root.Items.Add(block);
                root.Items.Add(new HeldStep());
                using var doc = JsonDocument.Parse(new SequenceJsonConverter(factory).Serialize(root));
                var plan = new OnePlan(Id, doc.RootElement.Clone());
                var centering = new Mock<ICenteringService>();
                centering.Setup(c => c.CenterOnTarget(It.IsAny<Coordinates>(), It.IsAny<CenterOptions>(), It.IsAny<IProgress<PlateSolveProgress>?>(),
                        It.IsAny<IProgress<ApplicationStatus>?>(), It.IsAny<CancellationToken>()))
                    .Returns(() => { Interlocked.Increment(ref _centred); return Centre(); });
                Mount.Setup(m => m.GetInfo()).Returns(new OpenAstroAra.Equipment.Equipment.MyTelescope.TelescopeInfo { Connected = true });
                Shutdown = new UnattendedShutdownService(sequencerResolver: () => Svc);
                Svc = new SequencerService(new SequenceBodyDeserializer(factory), Events, () => plan, checkpoint: null,
                    unattendedShutdown: Shutdown, centeringResolver: () => centering.Object, telescopeResolver: () => Mount.Object,
                    telescopeServiceResolver: () => { DuringAResume(); return null; });
            }

            public SequenceRunState? State => Now?.State;

            public string? Text => Now?.CurrentInstructionDescription;

            private SequenceRunStateDto? Now => Svc.GetRunStateAsync(Id, CancellationToken.None).GetAwaiter().GetResult();

            public async Task StartAsync() {
                await Svc.StartAsync(Id, StartReq, null, CancellationToken.None);
                await HeldStep.Reached.Task.WaitAsync(Soon);
            }

            public Task<OperationAcceptedDto> ResumeAsync() => Svc.ResumeAsync(Id, null, null, CancellationToken.None);

            public Task<int> HoldForUserAsync() => Svc.HoldRunsForUserAsync(new List<Guid> { Id }, "test", "Look at the rig", CancellationToken.None);

            public async Task UntilAsync(SequenceRunState state) {
                using var limit = new CancellationTokenSource(Soon);
                while (State != state) {
                    await Task.Delay(10, limit.Token);
                }
            }

            public void Dispose() {
                Svc.AbortAsync(Id, null, CancellationToken.None).GetAwaiter().GetResult(); // no step of this plan runs after it
                Shutdown.Dispose();
            }
        }

        [Test]
        public async Task A_Resume_at_the_moment_the_pause_is_told_goes_back_to_the_target() {
            using var bench = new Bench();
            await bench.StartAsync();
            var resumed = bench.Events.OnNextPaused(bench.ResumeAsync);

            await bench.Svc.PauseAsync(bench.Id, null, CancellationToken.None);
            HeldStep.Release.SetResult();

            await resumed.WaitAsync(Soon);
            await HeldStep.NextReached.Task.WaitAsync(Soon);
            Assert.That(bench.Centred, Is.EqualTo(1), "the target of the pause was known, so the mount was put back on it before the next step");
        }

        // On a busy machine the run read "paused" with "Resuming guiding", and not yet with what the user has to do.
        [TestCase(false)]
        [TestCase(true)]
        public async Task What_a_step_says_can_be_read_at_once_and_so_with_the_pause_it_asks_for(bool inParallel) {
            const string lastWords = "Guiding did not come back, press Resume";
            using var bench = new Bench(inParallel: inParallel);
            var late = new List<string>();
            HeldStep.LastWords = (step, progress) => {
                for (var i = 1; i <= 200; i++) { // many: one alone can be delivered in time by luck
                    Say($"Settling, {i} s");
                }
                Say(lastWords);
                ItemUtility.GetPauseGate(step.Parent)!.RequestPause(PauseKind.AwaitingUser);

                void Say(string text) {
                    progress.Report(new ApplicationStatus { Status = text });
                    if (bench.Text is var read && read != text) {
                        late.Add($"said \"{text}\", read \"{read}\"");
                    }
                }
            };
            await bench.StartAsync();
            string? withThePause = null;
            var paused = bench.Events.OnNextPaused(() => { withThePause = bench.Text; return Task.CompletedTask; });

            HeldStep.Release.SetResult();
            await paused.WaitAsync(Soon);

            Assert.That(late, Is.Empty);
            Assert.That(withThePause, Is.EqualTo(lastWords));
            await bench.Svc.AbortAsync(bench.Id, null, CancellationToken.None);
        }

        // A park counted after the pause is not the failed flip's own (#1589), so the count has to be there when a Resume can come.
        [Test]
        public async Task The_mounts_stops_are_counted_before_the_run_reads_paused() {
            using var bench = new Bench();
            SequenceRunState? whenCounted = null;
            bench.Mount.As<IMountMotionControl>().SetupGet(m => m.AbortEpoch).Returns(() => { whenCounted ??= bench.State; return 7; });
            await bench.StartAsync();

            await bench.Svc.PauseAsync(bench.Id, null, CancellationToken.None);
            HeldStep.Release.SetResult();
            await bench.UntilAsync(SequenceRunState.Paused);

            Assert.That(whenCounted, Is.EqualTo(SequenceRunState.Running));
        }

        [TestCase("at a step")]
        [TestCase("after a pause of the daemon")]
        [TestCase("during a re-centre")]
        public async Task A_Resume_at_the_moment_the_run_asks_for_the_user_leaves_no_shutdown_clock(string held) {
            using var bench = new Bench();
            await bench.StartAsync();
            Task resumed;
            switch (held) {
                case "at a step":
                    resumed = bench.Events.OnNextPaused(bench.ResumeAsync);
                    Assert.That(await bench.HoldForUserAsync(), Is.EqualTo(1));
                    HeldStep.Release.SetResult();
                    break;
                case "after a pause of the daemon":
                    await bench.Svc.PauseActiveRunsAsync(CancellationToken.None);
                    HeldStep.Release.SetResult();
                    await bench.UntilAsync(SequenceRunState.Paused);
                    resumed = bench.Events.OnNextPaused(bench.ResumeAsync);
                    Assert.That(await bench.HoldForUserAsync(), Is.EqualTo(1));
                    break;
                default:
                    var solve = new TaskCompletionSource<PlateSolveResult>(TaskCreationOptions.RunContinuationsAsynchronously);
                    bench.Centre = () => solve.Task;
                    await bench.Svc.PauseAsync(bench.Id, null, CancellationToken.None);
                    HeldStep.Release.SetResult();
                    await bench.UntilAsync(SequenceRunState.Paused);
                    await bench.ResumeAsync();
                    resumed = bench.Events.OnNextPaused(bench.ResumeAsync);
                    Assert.That(await bench.HoldForUserAsync(), Is.EqualTo(1));
                    bench.Centre = () => Task.FromResult(new PlateSolveResult { Success = true });
                    solve.SetResult(new PlateSolveResult { Success = true });
                    break;
            }

            await resumed.WaitAsync(Soon);
            await HeldStep.NextReached.Task.WaitAsync(Soon);
            Assert.That(bench.Shutdown.IsCountingDown, Is.False, "the user is there: the clock of a rig nobody looks after must not run");
        }

        // #2409 — the same for a Stop or an Abort: nobody is waited for.
        [Test]
        public async Task An_Abort_just_before_the_shutdown_clock_starts_leaves_no_clock() {
            using var bench = new Bench();
            await bench.StartAsync();
            var told = bench.Events.OnNextPaused(() => Task.CompletedTask); // the clock is started before the event
            bench.Shutdown.WaitFromMinutes = minutes => { // read as the clock is about to start
                bench.Svc.AbortAsync(bench.Id, null, CancellationToken.None).Wait(Soon);
                return TimeSpan.FromMinutes(minutes);
            };

            await bench.HoldForUserAsync();
            HeldStep.Release.SetResult();

            await told.WaitAsync(Soon);
            Assert.That(bench.Shutdown.IsCountingDown, Is.False);
        }

        // The clock starts after the state, so a Resume that follows the state at once has no clock to stop yet. It takes the
        // run on before the clock starts, or only after that (it waits for the mount first).
        [TestCase(false)]
        [TestCase(true)]
        public async Task A_Resume_just_before_the_shutdown_clock_starts_leaves_no_clock(bool takesTheRunOnLater) {
            using var bench = new Bench();
            await bench.StartAsync();
            using var arrived = new ManualResetEventSlim();
            if (takesTheRunOnLater) {
                var told = bench.Events.OnNextPaused(() => Task.CompletedTask); // the clock is started before the event
                bench.DuringAResume = () => {
                    arrived.Set();
                    told.Wait(Soon);
                };
            }
            bench.Shutdown.WaitFromMinutes = minutes => { // read as the clock is about to start
                var resume = Task.Run(bench.ResumeAsync);
                Assert.That(takesTheRunOnLater ? arrived.Wait(Soon) : resume.Wait(Soon), Is.True);
                return TimeSpan.FromMinutes(minutes);
            };

            await bench.HoldForUserAsync();
            HeldStep.Release.SetResult();

            await HeldStep.NextReached.Task.WaitAsync(Soon);
            Assert.That(bench.Shutdown.IsCountingDown, Is.False, "the run goes on, so nobody is waited for");
        }

        [Test]
        public async Task A_skip_before_the_first_step_counts_no_run() {
            using var bench = new Bench();
            var told = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            bench.Events.Started = told.Task;
            await bench.Svc.StartAsync(bench.Id, StartReq, null, CancellationToken.None);
            await bench.UntilAsync(SequenceRunState.Running);

            var skipped = await bench.Svc.SkipActiveRunsAsync(CancellationToken.None);

            Assert.That(skipped, Is.Zero, "no step ran, so nothing was skipped");
            told.SetResult();
            await HeldStep.Reached.Task.WaitAsync(Soon); // the target runs all the same
        }

        [TestCase(true)]
        [TestCase(false)]
        public async Task A_skip_counts_a_run_whose_step_it_ended(bool inATarget) {
            using var bench = new Bench(inATarget);
            await bench.StartAsync();

            Assert.That(await bench.Svc.SkipActiveRunsAsync(CancellationToken.None), Is.EqualTo(1));

            await HeldStep.NextReached.Task.WaitAsync(Soon); // the first step was never released
        }
    }
}
