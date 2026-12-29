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
using NUnit.Framework.Interfaces;
using NUnit.Framework.Internal;
using NUnit.Framework.Internal.Commands;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Threading;

namespace OpenAstroAra.Test;

/// <summary>A test in real time runs again only when it failed while the test machine stalled.</summary>
[NonParallelizable] // one case fills the thread pool, which every test of the process shares
public class RetryAfterAStallTest {

    /// <summary>A test body whose first <paramref name="failures"/> runs fail.</summary>
    private sealed class FakeBody(NUnit.Framework.Internal.Test test, int failures) : TestCommand(test) {
        public int Runs { get; private set; }

        public override TestResult Execute(TestExecutionContext context) {
            Runs++;
            context.CurrentResult.SetResult(Runs <= failures ? ResultState.Failure : ResultState.Success, "run " + Runs);
            return context.CurrentResult;
        }
    }

    [TestCase(0, true, 1, TestStatus.Passed)]
    [TestCase(1, true, 2, TestStatus.Passed)]
    [TestCase(9, true, 3, TestStatus.Failed)]
    [TestCase(1, false, 1, TestStatus.Failed)]
    public void Fake_test_that_fails_runs_again_only_after_a_stall_and_at_most_three_times(int failures, bool stalls, int runs, TestStatus ends) {
        var test = TestExecutionContext.CurrentContext.CurrentTest;
        var body = new FakeBody(test, failures);
        var context = new TestExecutionContext { CurrentTest = test, CurrentResult = test.MakeTestResult() };
        TimeSpan[] seen = stalls ? [TimeSpan.FromSeconds(1)] : [];

        var result = new RetryAfterAStallAttribute.Command(body, () => () => seen).Execute(context);

        Assert.That((body.Runs, result.ResultState.Status), Is.EqualTo((runs, ends)));
    }

    // More work than the pool's threads can do in the shortest stall, all of it ahead of the watch's own.
    [Test]
    public void Fake_stall_of_the_thread_pool_is_noticed() {
        const int Each = 100;
        var items = (int)(4 * StallWatch.Shortest.TotalMilliseconds / Each) * Math.Max(Environment.ProcessorCount, ThreadPool.ThreadCount);
        for (var i = 0; i < items; i++) {
            ThreadPool.UnsafeQueueUserWorkItem(static _ => Thread.Sleep(Each), null);
        }
        using var watch = new StallWatch();
        Thread.Sleep(StallWatch.Shortest);

        Assert.That(watch.End(), Is.Not.Empty);
    }
}
