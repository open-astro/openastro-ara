#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System.Globalization;

namespace OpenAstroAra.Server.Services;

/// <summary>What a rig setup must satisfy before it is saved, so a stored value is one the rig obeys.</summary>
internal static class RigSetupValidator {

    /// <summary>NINA's own post-slew settle (#1445), used while the profile sets none.</summary>
    internal const int DefaultSlewSettleSeconds = 5;

    internal const int MaxSlewSettleSeconds = 120;

    /// <summary>The address trimmed, and a blank one cleared.</summary>
    internal static RigSetupDto Tidy(RigSetupDto v) =>
        v with { AlpacaBridgeAddress = string.IsNullOrWhiteSpace(v.AlpacaBridgeAddress) ? null : v.AlpacaBridgeAddress.Trim() };

    /// <summary>The reason a rig setup is refused, or null when it can be saved.</summary>
    internal static string? Error(RigSetupDto v) =>
        SettleError(v.SlewSettleSeconds)
        ?? RotatorRange.Error(v.RotatorMinAngleDeg, v.RotatorMaxAngleDeg)
        ?? AlpacaBridgeAddress.Error(v.AlpacaBridgeAddress);

    private static string? SettleError(int? seconds) =>
        seconds is null or (>= 0 and <= MaxSlewSettleSeconds)
            ? null
            : string.Create(CultureInfo.InvariantCulture,
                $"slew_settle_seconds must be 0 to {MaxSlewSettleSeconds} (got {seconds}).");

    /// <summary>A loaded value a write would refuse (a hand-edited file) reads as not set, so the PUT check never refuses
    /// what a client loaded.</summary>
    internal static RigSetupDto Heal(RigSetupDto v) {
        v = Tidy(v);
        if (SettleError(v.SlewSettleSeconds) is not null) {
            v = v with { SlewSettleSeconds = null };
        }
        if (RotatorRange.Error(v.RotatorMinAngleDeg, v.RotatorMaxAngleDeg) is not null) {
            v = v with { RotatorMinAngleDeg = null, RotatorMaxAngleDeg = null };
        }
        return AlpacaBridgeAddress.Error(v.AlpacaBridgeAddress) is null ? v : v with { AlpacaBridgeAddress = null };
    }
}
