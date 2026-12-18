#region "copyright"
/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"

using System;

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary>
    /// The guiding defaults PHD2 uses and the unit changes a dither needs. Ara keeps the dither in main-camera
    /// pixels (what the user sees move between frames) and the settle tolerance in arc-seconds (the same on any
    /// guide scope); the guider's dither RPC wants both in guide-camera pixels. Pure.
    /// </summary>
    public static class GuidingUnits {

        /// <summary>Arc-seconds per pixel for a 1 µm pixel behind 1 mm of focal length.</summary>
        public const double ArcsecPerUmPerMm = 206.265;

        /// <summary>The minimum move when the guide image scale is unknown (PHD2's wizard floor).</summary>
        public const double FallbackMinMovePx = 0.15;

        /// <summary>A dither of 5 main-camera pixels: enough to move hot pixels and walking noise off the stack.</summary>
        public const double DefaultDitherMainPx = 5.0;

        /// <summary>Settled when the guide error stays inside 1.5″.</summary>
        public const double DefaultSettleArcsec = 1.5;

        /// <summary>The widest a dither's settle tolerance grows from the recent guiding RMS.</summary>
        public const double MaxSettleArcsec = 4.0;

        /// <summary>The axis algorithms PHD2 picks for a new profile.</summary>
        public const string DefaultRaAlgorithm = "Hysteresis";
        public const string DefaultDecAlgorithm = "Resist Switch";

        /// <summary>PHD2's default aggressiveness (0..1) for an algorithm, or null when it has none (Lowpass,
        /// ZFilter, Predictive PEC). A null or blank algorithm is the axis's default one: RA Hysteresis 0.7,
        /// Dec Resist Switch 1.0. Values from openastro-guider's guide_algorithm_*.cpp.</summary>
        public static double? DefaultAggressiveness(string? algorithm, bool dec) {
            var name = string.IsNullOrWhiteSpace(algorithm) ? (dec ? DefaultDecAlgorithm : DefaultRaAlgorithm) : algorithm.Trim();
            return name switch {
                "Hysteresis" => 0.7,
                "Resist Switch" => 1.0,
                "Lowpass2" => 0.8,
                _ => null,
            };
        }

        /// <summary>The aggressiveness after an axis's algorithm changes from <paramref name="before"/> to
        /// <paramref name="after"/>: the new algorithm's default when the value was the old algorithm's default
        /// (the user had not tuned it), otherwise the value as it is.</summary>
        public static double FollowAlgorithm(double value, string? before, string? after, bool dec) {
            var oldDefault = DefaultAggressiveness(before, dec);
            var newDefault = DefaultAggressiveness(after, dec);
            return oldDefault is { } o && newDefault is { } n && Math.Abs(value - o) < 1e-9 ? n : value;
        }

        /// <summary>Arc-seconds per pixel, or null when either value is unknown (0 or less).</summary>
        public static double? ImageScale(double pixelSizeUm, double focalLengthMm) =>
            pixelSizeUm > 0 && focalLengthMm > 0 && double.IsFinite(pixelSizeUm) && double.IsFinite(focalLengthMm)
                ? ArcsecPerUmPerMm * pixelSizeUm / focalLengthMm
                : null;

        /// <summary>PHD2's wizard minimum move for a guide image scale: max(0.1515 + 0.1548 / scale, 0.15) px,
        /// to two decimals; 0.15 when the scale is unknown.</summary>
        public static double DefaultMinMovePx(double? guideScaleArcsecPerPx) =>
            guideScaleArcsecPerPx is > 0 and var s && double.IsFinite(s)
                ? Math.Round(Math.Max(0.1515 + (0.1548 / s), FallbackMinMovePx), 2)
                : FallbackMinMovePx;

        /// <summary>True when <paramref name="minMovePx"/> is a default, not the user's own: the fallback, or the
        /// formula's value for <paramref name="guideScaleArcsecPerPx"/>.</summary>
        public static bool IsDefaultMinMove(double minMovePx, double? guideScaleArcsecPerPx) =>
            Math.Abs(minMovePx - FallbackMinMovePx) < 1e-9 || Math.Abs(minMovePx - DefaultMinMovePx(guideScaleArcsecPerPx)) < 1e-9;

        /// <summary>A dither of <paramref name="mainPx"/> main-camera pixels in guide-camera pixels, as PHD2 does
        /// it: × main scale ÷ guide scale. With either scale unknown the number goes through as it is (one main
        /// pixel taken as one guide pixel, the old behaviour) — the guider still dithers, by a size the user can
        /// correct once the optics are entered.</summary>
        public static double DitherGuidePx(double mainPx, double? mainScaleArcsecPerPx, double? guideScaleArcsecPerPx) =>
            mainScaleArcsecPerPx is > 0 and var m && guideScaleArcsecPerPx is > 0 and var g ? mainPx * m / g : mainPx;

        /// <summary>The settle tolerance a dither uses: the setting, or twice the recent guiding RMS when that is
        /// larger (a night of poor seeing never settles inside a tight setting), the RMS part capped at
        /// <see cref="MaxSettleArcsec"/>.</summary>
        public static double SettleToleranceArcsec(double settingArcsec, double? recentRmsArcsec) =>
            recentRmsArcsec is > 0 and var rms && double.IsFinite(rms)
                ? Math.Max(settingArcsec, Math.Min(2 * rms, MaxSettleArcsec))
                : settingArcsec;

        /// <summary>A settle tolerance in arc-seconds as guide-camera pixels. With the guide scale unknown the
        /// number goes through as pixels (the old unit), so a guider that has not reported its scale yet still
        /// settles on a sane value.</summary>
        public static double SettleGuidePx(double arcsec, double? guideScaleArcsecPerPx) =>
            guideScaleArcsecPerPx is > 0 and var g && double.IsFinite(g) ? arcsec / g : arcsec;
    }
}
