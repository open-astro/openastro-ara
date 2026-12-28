#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.PlateSolving.Interfaces;

/// <summary>What centering asks of the mount (#1545, ADR 0023 rule 9); the Server's <c>TelescopeService</c> implements it.</summary>
public interface IPlateSolveMount {
    Coordinates GetCurrentPosition();

    /// <summary>True when the mount took <paramref name="coordinates"/> as where it points. False is an answer to act on, not a
    /// failure: not every mount can sync, and centering then adds the error to its next slew.</summary>
    Task<bool> Sync(Coordinates coordinates, CancellationToken token);

    /// <summary>True when the mount settled on <paramref name="coords"/>.</summary>
    Task<bool> SlewToCoordinatesAsync(Coordinates coords, MoveAsker asker, CancellationToken token);
}