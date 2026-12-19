#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// The guide settings that follow what they depend on while the user has not tuned them, as PHD2's own: the
/// aggressiveness follows the axis's algorithm (RA Hysteresis 0.7, Dec Resist Switch 1.0, Lowpass2 0.8) and the
/// minimum move follows the guide image scale (PHD2's wizard formula). A value the user changed stays. Pure.
/// </summary>
public static class GuidingDefaults {

    /// <summary><paramref name="phd2"/> after the algorithms change from <paramref name="before"/> to
    /// <paramref name="after"/> (null algorithm = the axis's default one): an aggressiveness still at the old
    /// algorithm's default takes the new one's.</summary>
    public static Phd2SettingsDto FollowAlgorithms(Phd2SettingsDto phd2, GuiderAdvancedSettingsDto? before, GuiderAdvancedSettingsDto after) =>
        phd2 with {
            RaAggressiveness = GuidingUnits.FollowAlgorithm(phd2.RaAggressiveness, before?.RaAlgorithm, after.RaAlgorithm, dec: false),
            DecAggressiveness = GuidingUnits.FollowAlgorithm(phd2.DecAggressiveness, before?.DecAlgorithm, after.DecAlgorithm, dec: true),
        };

    /// <summary>The guide image scale the profile's guide optics give, or null when either is unset.</summary>
    public static double? GuideScale(Phd2SettingsDto phd2) => GuidingUnits.ImageScale(phd2.GuidePixelSize, phd2.GuideFocalLength);

    /// <summary><paramref name="after"/> when its guide optics differ from <paramref name="before"/>'s: each
    /// minimum move this write left as it was and that was a default for the old optics (the 0.15 fallback, or
    /// the formula's value for them) becomes the formula's value for the new optics. Same optics, or a minimum
    /// move the write itself changes: <paramref name="after"/> as it is.</summary>
    public static Phd2SettingsDto FollowGuideOptics(Phd2SettingsDto before, Phd2SettingsDto after) {
        var oldScale = GuideScale(before);
        var newScale = GuideScale(after);
        if (oldScale == newScale) {
            return after;
        }
        var fresh = GuidingUnits.DefaultMinMovePx(newScale);
        var ra = after.MinimumMove == before.MinimumMove && GuidingUnits.IsDefaultMinMove(before.MinimumMove, oldScale)
            ? fresh : after.MinimumMove;
        var dec = after.DecMinimumMove == before.DecMinimumMove
            && (before.DecMinimumMove is not { } d || GuidingUnits.IsDefaultMinMove(d, oldScale))
            ? fresh : after.DecMinimumMove;
        return after with { MinimumMove = ra, DecMinimumMove = dec };
    }
}
