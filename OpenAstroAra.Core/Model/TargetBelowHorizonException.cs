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

    /// <summary>A go-to refused because its target is under the profile's horizon limit. No retry and no person at the rig
    /// changes that, so a run skips the target instead of waiting for someone.</summary>
    public class TargetBelowHorizonException : SequenceEntityFailedException {

        public TargetBelowHorizonException() : base("The target is below the horizon limit.") {
        }

        public TargetBelowHorizonException(string message) : base(message) {
        }

        public TargetBelowHorizonException(string message, Exception inner) : base(message, inner) {
        }
    }
}
