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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>Sets up a mocked <see cref="IFocuserPort"/> so that its members agree with each other, as the service's do.</summary>
    internal static class FocuserPortMock {

        /// <summary>NaN is a focuser without a temperature probe. A focuser that is not connected has no position.</summary>
        internal static void SetupReading(this Mock<IFocuserPort> focuser, Func<int> position, double temperature = double.NaN, bool connected = true) {
            focuser.Setup(f => f.GetReading()).Returns(connected ? new FocuserReading(true, double.IsNaN(temperature) ? null : temperature) : default);
            focuser.Setup(f => f.GetPosition()).Returns(() => connected ? position() : null);
        }

        /// <summary>One focuser behind both kinds of move.</summary>
        internal static void SetupMoves(this Mock<IFocuserPort> focuser, Func<int, CancellationToken, Task<int>> move) {
            focuser.Setup(f => f.MoveToAsync(It.IsAny<int>(), It.IsAny<CancellationToken>())).Returns<int, CancellationToken>(move);
            focuser.Setup(f => f.MoveAndReadAsync(It.IsAny<int>(), It.IsAny<CancellationToken>())).Returns<int, CancellationToken>(move);
        }
    }
}