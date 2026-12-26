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

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>
    /// Hands on a step's reports before <see cref="Report"/> returns, and so in their order. <see cref="Progress{T}"/>
    /// queues each one to the thread pool: on a busy SBC a run then read "paused" with the text of the step before,
    /// and two reports could swap, so that the older text stayed for the whole pause.
    /// The handler runs on the step's own thread, so keep it short: no disk, no network.
    /// </summary>
    public sealed class InOrderProgress<T>(Action<T> handler) : IProgress<T> {

        public void Report(T value) => handler(value);
    }
}
