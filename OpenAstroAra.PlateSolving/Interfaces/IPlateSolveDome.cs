#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.PlateSolving.Interfaces;

/// <summary>What centering asks of the dome (#1545, ADR 0023 rule 9); the Server's <c>DomeService</c> implements it.</summary>
public interface IPlateSolveDome {
    /// <summary>A dome is connected and can turn to an azimuth.</summary>
    bool CanTurn { get; }
}