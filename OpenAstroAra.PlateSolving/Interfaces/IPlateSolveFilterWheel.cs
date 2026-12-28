#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.PlateSolving.Interfaces;

/// <summary>The plate solvers' one view of the filter wheel (#1545, ADR 0023 rule 9); the Server's <c>FilterWheelRouter</c> implements it.</summary>
public interface IPlateSolveFilterWheel {
    /// <summary>The filter in the light path; null when there is no wheel or the filter is not known.</summary>
    FilterInfo? SelectedFilter { get; }

    /// <summary>Returns when the filter is in place.</summary>
    /// <exception cref="SequenceEntityFailedException">The filter was not changed, or the change was not confirmed.</exception>
    Task<FilterInfo> ChangeFilter(FilterInfo inputFilter, IProgress<ApplicationStatus>? progress = null, CancellationToken token = default);
}