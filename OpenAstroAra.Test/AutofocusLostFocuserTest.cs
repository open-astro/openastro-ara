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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Image.ImageAnalysis;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2437: the focuser drops off USB during the autofocus of a plan. The plan step and the sweep are the real ones.</summary>
    [TestFixture]
    public class AutofocusLostFocuserTest {
        private const int Start = 10_000;
        private const int Best = 9_850;

        /// <summary>A focuser that can be gone, and comes back after it was asked for its place some times.</summary>
        private sealed class DroppingFocuser : IFocuserPort {
            private readonly object _lock = new();
            private int _place = Start;
            private int _looksUntilBack = int.MaxValue;
            private bool _away;
            private readonly List<int> _moves = [];

            public int? DropAtMove { get; set; }
            /// <summary>How often it is asked for its place before it is back.</summary>
            public int AwayFor { get; set; } = int.MaxValue;
            public int? BackAt { get; set; }
            public int MovesToRefuse { get; set; }
            public bool Known { get; set; } = true;
            public Action? OnAway { get; set; }
            /// <summary>The moves made since it came back.</summary>
            public List<int> SinceBack { get; } = [];
            public int[] Moves { get { lock (_lock) { return [.. _moves]; } } }
            public int Place { get { lock (_lock) { return _place; } } }

            public bool MayComeBack => Known;

            public void GoAway(int looks) {
                lock (_lock) {
                    _away = true;
                    _looksUntilBack = looks;
                }
            }

            public FocuserReading GetReading() {
                lock (_lock) {
                    return _away ? default : new FocuserReading(true, null);
                }
            }

            public int? GetPosition() {
                lock (_lock) {
                    if (_away && _looksUntilBack != int.MaxValue && --_looksUntilBack <= 0) {
                        _away = false;
                        _place = BackAt ?? _place;
                        SinceBack.Clear();
                    }
                    return _away ? null : _place;
                }
            }

            public Task MoveToAsync(int position, CancellationToken ct) => MoveAndReadAsync(position, ct);
            public Task MoveByAsync(int steps, CancellationToken ct) => MoveAndReadAsync(Place + steps, ct);

            public Task<int> MoveAndReadAsync(int position, CancellationToken ct) {
                Action? gone = null;
                lock (_lock) {
                    if (!_away && _moves.Count + 1 == DropAtMove) {
                        DropAtMove = null;
                        _place = (_place + position) / 2; // it was under way
                        _away = true;
                        _looksUntilBack = AwayFor;
                        gone = OnAway;
                    }
                    if (!_away && MovesToRefuse > 0) {
                        MovesToRefuse--;
                        throw new SequenceEntityFailedException("the focuser refused the move");
                    }
                    if (!_away) {
                        _place = position;
                        _moves.Add(position);
                        SinceBack.Add(position);
                        return Task.FromResult(position);
                    }
                }
                gone?.Invoke();
                throw new SequenceEntityFailedException("the focuser was removed from USB");
            }
        }

        private static AutofocusSweepService Sweep(DroppingFocuser focuser, List<string>? said = null, TimeSpan? timeout = null,
                FocusCalibrationDto? calibration = null, Func<int, bool>? pictureFails = null, Func<long>? emergencyStops = null) {
            var store = new InMemoryProfileStore();
            store.PutAutofocusSettings(store.GetAutofocusSettings() with { Steps = 4, StepSize = 100, StepSizeAuto = false, RestorePositionOnFailure = true });
            if (calibration is not null) {
                store.PutFocusCalibration(calibration);
            }
            var pictures = 0;
            var frames = new Mock<IAnalysisFrameSource>();
            frames.Setup(f => f.CaptureForAnalysisAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .Returns(() => pictureFails?.Invoke(++pictures) == true
                    ? throw new InvalidOperationException("no picture")
                    : Task.FromResult(new AnalysisFrame(new ushort[16], 4, 4, DateTimeOffset.UnixEpoch)));
            return new AutofocusSweepService(store, focuser, frames.Object,
                metric: (_, _) => {
                    var off = (focuser.Place - Best) / 100.0;
                    return new StarDetectionResult { AverageHFR = 1.5 + 0.2 * off * off, DetectedStars = 42 };
                }, emergencyStops: emergencyStops) { FocuserBackPoll = TimeSpan.FromMilliseconds(5), FocuserBackTimeout = timeout ?? TimeSpan.FromSeconds(20) };
        }

        private sealed class Said(List<string> into) : IProgress<ApplicationStatus> {
            public void Report(ApplicationStatus value) {
                lock (into) {
                    into.Add(value.Status);
                }
            }
        }

        private static (RunAutofocus Step, PauseGate Gate) Plan(AutofocusSweepService sweep) {
            var gate = new PauseGate();
            var step = new RunAutofocus(sweep);
            step.AttachNewParent(new SequenceRootContainer { PauseGate = gate });
            return (step, gate);
        }

        private static async Task PausedAsync(PauseGate gate, Task step) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!gate.IsPauseRequested) {
                Assert.That(step.IsCompleted, Is.False, "the step ended without a pause");
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "the plan did not pause");
                await Task.Delay(5);
            }
        }

        [Test]
        public async Task A_focuser_that_is_gone_for_a_moment_costs_one_try_and_the_plan_goes_on_focused() {
            var focuser = new DroppingFocuser { DropAtMove = 4, AwayFor = 12 };
            var said = new List<string>();
            using var sweep = Sweep(focuser);
            var (step, gate) = Plan(sweep);

            var run = step.Execute(new Said(said), CancellationToken.None);
            await Task.WhenAny(run, Task.Delay(TimeSpan.FromSeconds(15)));

            Assert.That(gate.IsPauseRequested, Is.False, "nobody has to come for a focuser that was away for a moment");
            Assert.That(run.IsCompletedSuccessfully, Is.True);
            Assert.That(focuser.Place, Is.EqualTo(Best).Within(30));
            Assert.That(focuser.SinceBack[1], Is.EqualTo(Start), "back to the start, from above, before the next try");
            Assert.That(focuser.SinceBack[0], Is.GreaterThan(Start));
            Assert.That(said.Count(s => s.Contains("waiting for the focuser", StringComparison.Ordinal)), Is.EqualTo(1));
        }

        // #2500 — the abort that comes with the stop, or a picture that fails because of it.
        [Test]
        public async Task After_an_Emergency_Stop_the_focuser_does_not_go_back_to_the_start([Values] bool aborted) {
            var focuser = new DroppingFocuser();
            using var abort = new CancellationTokenSource();
            var stops = 0L;
            int[] before = [];
            using var sweep = Sweep(focuser, emergencyStops: () => stops, pictureFails: picture => {
                if (picture == 3) {
                    stops++;
                    before = focuser.Moves;
                    if (aborted) {
                        abort.Cancel();
                    }
                }
                return picture >= 3;
            });
            var run = Task.Run(() => sweep.RunAutofocusAsync(new Said([]), abort.Token));
            try {
                await run.WaitAsync(TimeSpan.FromSeconds(15));
            } catch (OperationCanceledException) {
            }

            Assert.That(focuser.Moves, Is.EqualTo(before), "not one move more");
            Assert.That(before, Is.Not.Empty);
        }

        [Test]
        public async Task A_focuser_that_stays_away_pauses_the_plan_and_the_message_names_it() {
            var focuser = new DroppingFocuser { DropAtMove = 4 };
            var said = new List<string>();
            using var sweep = Sweep(focuser, timeout: TimeSpan.FromMilliseconds(60));
            var (step, gate) = Plan(sweep);
            using var stop = new CancellationTokenSource();

            var run = step.Execute(new Said(said), stop.Token);
            await PausedAsync(gate, run);

            Assert.That(gate.PendingKind, Is.EqualTo(PauseKind.AwaitingUser));
            Assert.That(said[^1], Is.EqualTo("Autofocus did not run (the focuser was lost and did not come back — check its cable and its power). Then press Resume to try again."));
            await stop.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => run);
        }

        [Test]
        public async Task A_plan_does_not_wait_for_a_focuser_that_nobody_connected() {
            var focuser = new DroppingFocuser { Known = false };
            focuser.GoAway(int.MaxValue);
            var said = new List<string>();
            using var sweep = Sweep(focuser, timeout: TimeSpan.FromMinutes(5));
            var (step, gate) = Plan(sweep);
            using var stop = new CancellationTokenSource();

            var run = step.Execute(new Said(said), stop.Token);
            await PausedAsync(gate, run);

            Assert.That(said[^1], Does.StartWith("Autofocus failed 3 times (focuser is not connected)"));
            await stop.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => run);
        }

        [Test]
        public async Task A_focuser_that_comes_back_counting_from_zero_is_not_moved_and_the_plan_pauses() {
            var focuser = new DroppingFocuser { DropAtMove = 4, AwayFor = 8, BackAt = 0 };
            var said = new List<string>();
            using var sweep = Sweep(focuser);
            var (step, gate) = Plan(sweep);
            using var stop = new CancellationTokenSource();

            var run = step.Execute(new Said(said), stop.Token);
            await PausedAsync(gate, run);

            Assert.That(focuser.SinceBack, Is.Empty, "a move to the old number would run it into its end");
            Assert.That(said[^1], Does.Contain("it stands at 0 and not near 10000"));
            Assert.That(await sweep.BringFocuserBackAsync(new Said(said), CancellationToken.None), Is.Null, "said once: Resume starts from where it stands");
            Assert.That(focuser.SinceBack, Is.Empty);
            await stop.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => run);
        }

        [Test]
        public async Task A_stop_ends_the_wait_and_the_next_start_of_the_step_still_puts_the_focuser_back() {
            using var stop = new CancellationTokenSource();
            var focuser = new DroppingFocuser { DropAtMove = 4 };
            using var sweep = Sweep(focuser);
            var (step, gate) = Plan(sweep);
            var said = new List<string>();

            // As the pause for a guide camera that dropped with it: the step is stopped, and runs again later.
            var run = step.Execute(new Said(said), stop.Token);
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (!Waits()) {
                Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "the step does not wait for the focuser");
                await Task.Delay(5);
            }
            await stop.CancelAsync();
            await Assert.CatchAsync<OperationCanceledException>(() => run.WaitAsync(TimeSpan.FromSeconds(5)));
            Assert.That(gate.IsPauseRequested, Is.False);

            focuser.GoAway(3);
            await step.Execute(new Said(said), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(15));

            Assert.That(focuser.SinceBack[1], Is.EqualTo(Start));
            Assert.That(focuser.Place, Is.EqualTo(Best).Within(30));

            bool Waits() {
                lock (said) {
                    return said.Any(s => s.Contains("waiting for the focuser", StringComparison.Ordinal));
                }
            }
        }

        [Test]
        public async Task A_focuser_that_answers_but_does_not_go_back_is_not_waited_for() {
            var focuser = new DroppingFocuser { DropAtMove = 4, AwayFor = 1 };
            using var sweep = Sweep(focuser, timeout: TimeSpan.FromMinutes(5));
            Assert.That(await sweep.RunAutofocusAsync(new Said([]), CancellationToken.None), Is.False);
            focuser.MovesToRefuse = 3;

            Assert.That(await sweep.BringFocuserBackAsync(new Said([]), CancellationToken.None).WaitAsync(TimeSpan.FromSeconds(10)), Is.Null,
                "three refused moves: the next try says what is wrong");
            Assert.That(focuser.MovesToRefuse, Is.Zero);
            Assert.That(focuser.SinceBack, Is.Empty);
        }

        [Test]
        public async Task A_full_sweep_that_found_the_focus_after_Smart_Focus_lost_the_focuser_owes_nothing() {
            // Smart Focus takes no picture and cannot put the focuser back; the full sweep after it works.
            var focuser = new DroppingFocuser { MovesToRefuse = 1 };
            using var sweep = Sweep(focuser, calibration: Calibration(), pictureFails: n => n == 1);
            Assert.That(await sweep.RunAutofocusAsync(new Said([]), CancellationToken.None), Is.True);
            Assert.That(focuser.MovesToRefuse, Is.Zero, "the way back was refused");
            var moves = focuser.Moves.Length;

            Assert.That(await sweep.BringFocuserBackAsync(new Said([]), CancellationToken.None), Is.Null);

            Assert.That(focuser.Moves, Has.Length.EqualTo(moves), "the focuser stays in focus");
        }

        private static FocusCalibrationDto Calibration() =>
            new([.. Enumerable.Range(-4, 9).Select(i => FocusCalibrationSampleDto.From(Best + i * 100,
                Features(1.5 + 0.2 * i * i)))], DateTimeOffset.UtcNow, null, "L");

        private static FocusFeatureVector Features(double hfr) => new(42, hfr, hfr * 2.0, 0.9, 8.0, hfr * 2.0, 0, hfr * 2.0, 0, 0);
    }
}
