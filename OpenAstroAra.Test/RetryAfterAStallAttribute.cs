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
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Linq;

namespace OpenAstroAra.Test;

/// <summary>For a test in real time: when it fails and the test machine stalled during it (<see cref="StallWatch"/>), it runs
/// again, up to <see cref="Attempts"/> times in all. A failure on a machine that did not stall counts at once, so a real fault is
/// not hidden the way a plain retry hides it.</summary>
[AttributeUsage(AttributeTargets.Method)]
public sealed class RetryAfterAStallAttribute : NUnitAttribute, IRepeatTest {
    internal const int Attempts = 3;

    public TestCommand Wrap(TestCommand command) => new Command(command, WatchTheMachine);

    // The answer ends the watch and says what it saw.
    [SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope", Justification = "The answer disposes it.")]
    private static Func<IReadOnlyList<TimeSpan>> WatchTheMachine() {
        var watch = new StallWatch();
        return () => {
            using (watch) {
                return watch.End();
            }
        };
    }

    internal sealed class Command(TestCommand inner, Func<Func<IReadOnlyList<TimeSpan>>> watch) : DelegatingTestCommand(inner) {
        [SuppressMessage("Design", "CA1031:Do not catch general exception types", Justification = "Whatever a test throws is its result, as in NUnit's own retry.")]
        public override TestResult Execute(TestExecutionContext context) {
            for (var attempt = 1; ; attempt++) {
                var stalls = watch();
                try {
                    context.CurrentResult = innerCommand.Execute(context);
                } catch (Exception ex) {
                    context.CurrentResult ??= context.CurrentTest.MakeTestResult();
                    context.CurrentResult.RecordException(ex);
                }
                var seen = stalls();
                if (context.CurrentResult.ResultState.Status != TestStatus.Failed || seen.Count == 0 || attempt == Attempts) {
                    return context.CurrentResult;
                }
                var (why, output) = (context.CurrentResult.Message, context.CurrentResult.Output);
                context.CurrentResult = context.CurrentTest.MakeTestResult();
                context.CurrentResult.OutWriter.WriteLine(
                    $"Attempt {attempt} failed while the test machine stalled for up to {seen.Max().TotalSeconds:0.0} s, so the test runs again. It said: {why}");
                context.CurrentResult.OutWriter.Write(output);
                context.CurrentRepeatCount++;
            }
        }
    }
}
