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

namespace OpenAstroAra.Sequencer.Connections;

/// <summary>What the filter wheel says now. <see cref="Filter"/> is null when the wheel is not connected, when it turns and when
/// it does not say which filter it is on. While a person is asked to change it by hand it is the filter from before. The default
/// value is not connected.</summary>
/// <param name="MayComeBack">#2450 — the wheel is not connected, but it is being connected, or it was lost and Ara tries to get it
/// back. False when nobody connected one, or the person disconnected it.</param>
public readonly record struct FilterWheelReading(bool Connected, FilterInfo? Filter, bool MayComeBack = false);

/// <summary>
/// The Sequencer's one view of the rig's filter wheel (#1545, ADR 0023), motorised or changed by hand; the Server's
/// <c>FilterWheelRouter</c> implements it in front of the two.
/// </summary>
public interface IFilterWheelRole {
    /// <summary>The current reading, without a call to the device. It never throws: a plan may still ask while the daemon
    /// stops, and then the wheel is not connected.</summary>
    FilterWheelReading GetReading();

    /// <summary>Changes to the filter that the plan asks for and returns when it is in place. The wheel finds it among its own
    /// (<see cref="AskedFilter"/>). A wheel changed by hand waits for the person, without a time limit.</summary>
    /// <returns>Null: it is the filter that was asked for. Else the filter that is in now, with the name that the wheel has for it,
    /// or an empty one: only its position is the one that was asked for.</returns>
    /// <exception cref="EquipmentRefusedException">The wheel is not connected, has no such filter, or does not say which filters
    /// it has: nothing was sent. Also not connected: the connection that the change went to is over, whether or not there is a new one.</exception>
    /// <exception cref="SequenceEntityFailedException">The wheel failed the change or did not confirm it.</exception>
    /// <exception cref="OperationCanceledException"><paramref name="token"/> was cancelled.</exception>
    Task<FilterInfo?> ChangeFilter(FilterInfo filter, IProgress<ApplicationStatus>? progress = null, CancellationToken token = default);
}