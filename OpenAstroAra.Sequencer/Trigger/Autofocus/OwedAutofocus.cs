#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Sequencer.Interfaces;

namespace OpenAstroAra.Sequencer.Trigger.Autofocus {

    /// <summary>
    /// An autofocus a trigger could not run yet (a parked mount, bad sky, no light frame next). It is kept when
    /// the trigger's block starts again, since an outer loop does that for every pass, until the trigger runs it,
    /// a new run begins, or any other autofocus completes.
    /// </summary>
    internal sealed class OwedAutofocus(IImageHistory? history) {

        private AutofocusHistoryEntry? lastWhenOwed;

        private AutofocusHistoryEntry? Last => history?.AutofocusPoints is { Count: > 0 } points ? points[^1] : null;

        public bool IsOwed { get; private set; }

        public void Owe() {
            if (!IsOwed) {
                IsOwed = true;
                lastWhenOwed = Last;
            }
        }

        public void Clear() => IsOwed = false;

        /// <summary>True, and nothing is owed any more, when an autofocus has completed since this one became owed.</summary>
        public bool ClearIfFocusedSince() {
            if (!IsOwed || Last == lastWhenOwed) {
                return false;
            }
            IsOwed = false;
            return true;
        }
    }
}
