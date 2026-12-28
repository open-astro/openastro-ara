#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary>How a stop of guiding ended.</summary>
    public enum GuiderStopOutcome {
        /// <summary>It guided, and says that it stopped.</summary>
        Stopped,

        /// <summary>It says that it does not guide: there was nothing to stop.</summary>
        WasNotGuiding,

        NotConnected,

        /// <summary>It did not say whether it guides, so no stop was sent.</summary>
        StateNotKnown,

        /// <summary>The stop was sent, and the guider refused it or did not say that it stopped.</summary>
        Failed,
    }

    /// <summary>A stop of guiding and, when it did not work, why.</summary>
    public readonly record struct GuiderStop(GuiderStopOutcome Outcome, string? Reason = null);

    /// <summary>Why a dither was not made.</summary>
    public enum GuiderDitherFailure {
        None,
        NotConnected,
        NotGuiding,

        /// <summary>The guider did not say whether it guides.</summary>
        StateNotKnown,

        /// <summary>It calibrates, or somebody paused it: <see cref="PHD2Guider.LastSettleError"/> says which.</summary>
        Busy,

        /// <summary>The guider refused the dither; <see cref="PHD2Guider.LastSettleError"/> has its words.</summary>
        Rejected,
    }

    public sealed partial class PHD2Guider {
        private const string NotConnectedText = "the guider is not connected";

        /// <summary>The verdict of a settle that the guider can no longer give: its connection dropped.</summary>
        public const string LinkLostWhileSettlingError = "the connection to the guider was lost before it settled";

        /// <summary>Why the last <see cref="Dither"/> returned false; <see cref="GuiderDitherFailure.None"/> when it was sent.</summary>
        public GuiderDitherFailure LastDitherFailure { get; private set; }

        /// <summary>The guider's own words for a refusal, or that it did not answer. Null when it did as asked.</summary>
        private static string? ReasonOf(PhdMethodResponse? response) =>
            response is null || response.error?.code == NoAnswerCode ? "the guider did not answer"
            : response.error is not { } error ? null
            : string.IsNullOrWhiteSpace(error.message) ? $"the guider refused it (code {error.code})"
            : error.message;
    }
}
