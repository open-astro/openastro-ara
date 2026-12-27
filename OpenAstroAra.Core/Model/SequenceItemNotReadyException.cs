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

namespace OpenAstroAra.Core.Model {

    /// <summary>
    /// An item that waits before it starts found, as it started, that it has to wait again (a light whose
    /// cooler stopped at that moment). It did not run and did not fail: the plan asks the triggers and the
    /// conditions again before it.
    /// </summary>
    public sealed class SequenceItemNotReadyException : Exception {

        public SequenceItemNotReadyException() : base("The item is not ready to start yet") {
        }

        public SequenceItemNotReadyException(string message) : base(message) {
        }

        public SequenceItemNotReadyException(string message, Exception inner) : base(message, inner) {
        }
    }
}
