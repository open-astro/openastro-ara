#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Services;
using System;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>The guider's answers, for tests of what uses it.</summary>
    internal static class GuiderMocks {

        /// <summary>The state in both views of it: the role's reading and the daemon's status.</summary>
        public static void SetupStatus(this Mock<IGuiderPort> guider, Func<GuiderStatus> status) {
            guider.Setup(g => g.GetStatus()).Returns(status);
            guider.Setup(g => g.GetReading()).Returns(() => new GuiderReading(status().Connected));
        }

        /// <summary>A start of guiding that worked, or one that did not and why.</summary>
        public static Task Start(bool guides, string? reason = null, bool endedForGood = false) =>
            guides ? Task.CompletedTask : Task.FromException(new GuidingNotStartedException(reason, endedForGood));

        /// <summary>True when the guider guides after a start asked for through the role.</summary>
        public static async Task<bool> Guides(this Task start) => await start.Refusal() is null;

        /// <summary>Why a command of the role was not done; null when it was.</summary>
        public static async Task<SequenceEntityFailedException?> Refusal(this Task command) {
            try {
                await command;
                return null;
            } catch (SequenceEntityFailedException ex) {
                return ex;
            }
        }
    }
}
