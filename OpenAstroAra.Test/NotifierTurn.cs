#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// One test at a time puts its own sink into the process-wide <c>Notifier</c>. A test in a fixture that runs beside
    /// others takes its turn on its first line and keeps it to its end. [NonParallelizable] on the test alone did not keep
    /// two of them apart: one took the notices of the other. A fixture that carries it as a whole runs alone and needs no turn.
    /// </summary>
    internal static class NotifierTurn {
        private static readonly SemaphoreSlim One = new(1, 1);

        public static async Task<IDisposable> TakeAsync() {
            await One.WaitAsync().ConfigureAwait(false);
            return new Turn();
        }

        private sealed class Turn : IDisposable {
            private int _given;

            public void Dispose() {
                if (Interlocked.Exchange(ref _given, 1) == 0) {
                    One.Release();
                }
            }
        }
    }
}
