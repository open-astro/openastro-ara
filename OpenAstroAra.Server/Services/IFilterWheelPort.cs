#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Sequencer.Connections;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// What the record of a frame needs from the filter wheel beside the Sequencer's <see cref="IFilterWheelRole"/>: the filter in
/// the light path (#1545, ADR 0023 rule 9). Both wheels and the router in front of them implement it.
/// </summary>
public interface IFilterWheelPort : IFilterWheelRole {
    /// <summary>The name of the filter in the light path; null when it is not certain: no wheel is connected, it turns, a person
    /// was asked to change the filter, or it does not say.</summary>
    string? GetInstalledFilter();
}