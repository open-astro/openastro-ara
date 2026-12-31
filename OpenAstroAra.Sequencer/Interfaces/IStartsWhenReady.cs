#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem {

    /// <summary>
    /// An item that can have to wait before it starts (a light for a cold sensor, a filter change for a lost wheel).
    /// The strategy of its block asks it right before it runs. In a sequential block the mount tracks on meanwhile, so the wait is cut in short pieces: after each one the
    /// pause gate, the triggers (a meridian flip) and the block's conditions have their turn before it is asked again.
    /// </summary>
    public interface IStartsWhenReady {

        /// <summary>True when the item can start now. Otherwise it waits up to about 30 s and returns false, also
        /// when it became ready meanwhile: the triggers come first.</summary>
        Task<bool> WaitUntilReady(IProgress<ApplicationStatus> progress, CancellationToken token);
    }
}
