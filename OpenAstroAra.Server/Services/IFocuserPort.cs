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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// What the daemon's own routines (autofocus, filter offsets, the frame's record) need from the focuser beside the
/// Sequencer's <see cref="IFocuserRole"/>: where it stands (#1545, ADR 0023 rule 9). <see cref="FocuserService"/> implements it.
/// </summary>
public interface IFocuserPort : IFocuserRole {
    /// <summary>Where the focuser stands, without a call to the device; null when it is not connected or does not say.
    /// A focuser that only knows steps has no position and stands at 0.</summary>
    int? GetPosition();

    /// <summary>#2437 — a focuser is connected, being connected, or was lost and Ara tries to get it back. False when nobody
    /// connected one, or the person disconnected it.</summary>
    bool MayComeBack { get; }

    /// <summary>Moves as <see cref="IFocuserRole.MoveToAsync"/> and returns where the focuser came to rest.</summary>
    /// <exception cref="OpenAstroAra.Core.Model.SequenceEntityFailedException">As <see cref="IFocuserRole.MoveToAsync"/>, or the
    /// focuser moved and does not say where it is. Use <see cref="IFocuserRole.MoveToAsync"/> where that does not matter.</exception>
    Task<int> MoveAndReadAsync(int position, CancellationToken ct);
}