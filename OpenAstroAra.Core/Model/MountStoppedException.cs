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

    /// <summary>#2067 — the mount was stopped while a move waited to go out, so the move was not sent, or while a GoTo was on its
    /// way, so it does not arrive. Nobody asks for it again but the user.</summary>
    public class MountStoppedException : SequenceEntityFailedException {

        public MountStoppedException() : base("The mount was stopped.") {
        }

        public MountStoppedException(string message) : base(message) {
        }

        public MountStoppedException(string message, Exception inner) : base(message, inner) {
        }

        /// <summary>A person stopped the mount, and is there. False: Ara parked or stopped it (the weather, a fault, a shutdown).
        /// True when nobody can tell: no clock then parks the mount, and Ara does not move it by itself.</summary>
        public bool ByPerson { get; init; } = true;
    }
}
