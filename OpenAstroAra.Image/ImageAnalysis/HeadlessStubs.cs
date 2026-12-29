#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

// Phase 0.5p2 net10.0 conversion: the NINA-inherited ImageAnalysis algorithms
// (StarDetection, StarAnnotator, BahtinovAnalysis, ContrastDetection,
// DebayeredImage, ImageUtility) were deeply WPF/BitmapSource-coupled and
// have been deleted. Per playbook §line-2105 the replacement is OpenCvSharp4-
// based, which is a substantial follow-up (lands when autofocus / star
// analysis features are wired into the headless server).
//
// These minimal stub interfaces + types preserve the call surface so the
// rest of the Image project (ImageData/, Interfaces/) compiles. Real impls
// drop in later behind these names.

using OpenAstroAra.Core.Model;
using OpenAstroAra.Image.Interfaces;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Image.ImageAnalysis {

    public class StarDetectionParams {
        public double Sensitivity { get; set; }
        public int NoiseReduction { get; set; }
        public int InnerCropRatio { get; set; }
        public int OuterCropRatio { get; set; }
        public bool UseROI { get; set; }

        /// <summary>A frame of an autofocus. Only then the detector measures the dark middle of wide stars, for the
        /// §59.10 collimation check (<see cref="DetectedStar.DonutOutlineDiameter"/> and what goes with it).</summary>
        public bool IsAutoFocus { get; set; }
        public int MaxNumberOfStars { get; set; }
        public string? PixelSampling { get; set; }
    }

    public class StarDetectionResult {
        public int DetectedStars { get; set; }

        /// <summary>#1723 — candidates rejected only because their peak reached the saturation level.
        /// Not part of <see cref="DetectedStars"/>. With a star cap, only the candidates measured.</summary>
        public int ClippedStars { get; set; }
        public double AverageHFR { get; set; }
        public double HFRStdDev { get; set; }
        public IReadOnlyList<DetectedStar> StarList { get; set; } = new List<DetectedStar>();

        /// <summary>Set by a caller that knows the frame's native scale when the blob count is implausible
        /// for the frame area: the threshold sat in the noise and the "stars" are speckle (a camera left at
        /// its power-on gain read one real star and 21,000 noise blobs with HFR 2 px, 2026-10-03). The HFR
        /// of such a frame measures nothing. The detector itself leaves it false.</summary>
        public bool NoiseFlooded { get; set; }
    }

    public class DetectedStar {
        public double Position { get; set; }
        public double HFR { get; set; }
        public double AverageBrightness { get; set; }
        public double MaxBrightness { get; set; }
        public double Background { get; set; }

        /// <summary>Recover the (x, y) pixel centre from the row-major packed <see cref="Position"/>
        /// (= round(y)·width + round(x), the way StarDetector.Measure writes it). Kept beside Position so the
        /// pack/unpack contract lives in one place — a caller that hand-decodes it would silently mislocate
        /// every star if the packing ever changed. width·height stays well under int.MaxValue for any real
        /// (binned) live/analysis frame, so the int cast is safe.</summary>
        public (int X, int Y) Unpack(int width) {
            int idx = (int)Position;
            return (idx % width, idx / width);
        }

        // §59.3/§59.4 Smart Focus shape metrics — the per-star half of the feature vector that a
        // defocus→offset inverse map is trained on. Derived from the same flux-weighted blob moments as
        // HFR (see StarDetector.Measure), so they cost one extra pass, no re-detection.

        /// <summary>Full-Width-at-Half-Maximum in pixels, from the flux-weighted second moment
        /// (FWHM = 2√(2 ln 2)·σ for the equivalent Gaussian). Grows monotonically with defocus.</summary>
        public double FWHM { get; set; }

        /// <summary>Minor/major principal-axis ratio of the flux distribution, in (0, 1]: 1 ≈ a round
        /// star, → 0 an elongated one. The §59.4 asymmetry/tilt signal (guiding drift, tilt, coma).</summary>
        public double Roundness { get; set; }

        /// <summary>Direction of the star's long axis in the picture, degrees in [0, 180): 0 along +x (columns),
        /// 90 along +y (rows, downwards). An axis, not a vector: 10° and 190° are the same line. Meaningless for a
        /// round star (<see cref="Roundness"/> near 1).</summary>
        public double ElongationAngleDeg { get; set; }

        /// <summary>Background-corrected peak-to-background ratio, (peak − background) / max(1, background)
        /// — the scale-invariant central brightness that collapses as a refractor defocuses. The 1-ADU
        /// denominator floor keeps it bounded on an all-dark/bias-free frame.</summary>
        public double PeakToBackground { get; set; }

        /// <summary>§59.3/§59.10 — outer diameter (pixels) of the defocused donut: the full extent of the
        /// star's flux ring, from the half-max outer edge of its radial surface-brightness profile. On an
        /// obstructed scope (SCT/RC/Newtonian) this is the donut's outer ring; on a refractor / in-focus star
        /// it degrades to roughly the FWHM extent. 0 for a sub-pixel blob.</summary>
        public double DonutOuterDiameter { get; set; }

        /// <summary>§59.3/§59.10 — inner diameter (pixels) of the donut hole: the central-obstruction shadow,
        /// from the half-max inner edge of the radial profile. &gt; 0 only when the star images as a ring with a
        /// dark centre (a defocused obstructed scope); 0 for a refractor or an in-focus star whose profile
        /// peaks at the centre.</summary>
        public double DonutInnerDiameter { get; set; }

        /// <summary>§59.3 — donut ring thickness (pixels) = <see cref="DonutOuterDiameter"/> −
        /// <see cref="DonutInnerDiameter"/>. Derived, not stored: the per-star value is the difference, while
        /// the frame-level median of it is a distinct statistic (the median of differences ≠ the difference of
        /// medians) that <see cref="FocusFeatureVector"/> carries separately.</summary>
        public double RingThickness => DonutOuterDiameter - DonutInnerDiameter;

        /// <summary>§59.4 — central-obstruction shadow depth in [0, 1]: how dark the donut hole is relative to
        /// the ring peak, (ringPeak − holeMean) / ringPeak. 1 for a background-dark hole (well-obstructed scope
        /// / heavier defocus), lower as the hole fills in, and exactly 0 for a star with no hole (a refractor or
        /// an in-focus star, where <see cref="DonutInnerDiameter"/> is 0).</summary>
        public double DonutShadowDepth { get; set; }

        /// <summary>§59.10 — X component (pixels, image frame) of the obstruction shadow's offset: the centre of the
        /// dark hole minus the centre of the doughnut's outer outline (see <see cref="DonutShadow"/>). About 0 on a
        /// collimated telescope; otherwise it points to where the shadow sits. 0 for a star with no closed ring
        /// (<see cref="DonutOutlineDiameter"/> is 0). Noisy on a single star: the §59.10 verdict averages many.</summary>
        public double DonutCentroidOffsetX { get; set; }

        /// <summary>§59.10 — Y component (pixels, image frame, down) of the obstruction shadow's offset. See
        /// <see cref="DonutCentroidOffsetX"/>.</summary>
        public double DonutCentroidOffsetY { get; set; }

        /// <summary>§59.10 — diameter (pixels) of the doughnut's outer outline, the length the shadow's offset is
        /// compared to; 0 when the star has no closed, round ring with a shadow in it. Unlike
        /// <see cref="DonutInnerDiameter"/>, which reads a profile about the star's centre, it still finds a shadow
        /// that lies well off the centre. Measured only near the middle of the picture and with
        /// <see cref="StarDetectionParams.IsAutoFocus"/>, 0 elsewhere.</summary>
        public double DonutOutlineDiameter { get; set; }

        /// <summary>§59.10 — X component (pixels, image frame) of how lopsided the ring's brightness is: the centre of
        /// the star's light minus the centre of the outer outline. Coma from a tilted mirror makes one side of the ring
        /// bright; the seeing does not wash this out, as it does the hole of a small doughnut.</summary>
        public double DonutLopsidedX { get; set; }

        /// <summary>§59.10 — Y component (pixels, image frame, down). See <see cref="DonutLopsidedX"/>.</summary>
        public double DonutLopsidedY { get; set; }

        /// <summary>§59.10 — magnitude (pixels) of the obstruction-shadow decentering vector
        /// (<see cref="DonutCentroidOffsetX"/>, <see cref="DonutCentroidOffsetY"/>). Derived. A per-star
        /// convenience only: the collimation verdict averages the signed vector components (which cancel random
        /// error), NOT this magnitude (whose per-star noise would not cancel).</summary>
        public double DonutCentroidOffset => Math.Sqrt((DonutCentroidOffsetX * DonutCentroidOffsetX) + (DonutCentroidOffsetY * DonutCentroidOffsetY));

        /// <summary>§59.3 — skew (third standardized moment) of the star's radial flux profile. Skew reads
        /// the tail direction: positive = flux concentrated inward with a soft OUTWARD halo (long right
        /// tail), negative = flux packed against a hard bright outer shell (tail pointing inward); ≈ 0 for
        /// a radially symmetric flux distribution. On a rig with spherical aberration this signature flips
        /// sign between the intra- and extra-focal sides of focus — the raw material for the §59.3
        /// side-of-focus classifier. The sign convention is rig-specific (depends on the aberration sign),
        /// so consumers must LEARN it from a calibration sweep's labelled arms, never assume it.</summary>
        public double RadialProfileSkew { get; set; }

        /// <summary>§59.3 (#1139) — the rim-vs-core asymmetry coefficient, (rim − core) / (rim + core) of the mean
        /// surface brightness in the core (r &lt; 0.3·R90) and the rim (0.6·R90 ≤ r ≤ 0.9·R90), R90 being the
        /// radius holding 90% of the star's light. −1 = all the light in the core (a soft halo around it),
        /// +1 = all at the rim (or a dark obstruction hole), ≈ 0 = an evenly lit disc. Like the skew it tells
        /// the two sides of focus apart on a rig with spherical aberration, with a sign the side classifier
        /// learns per rig; unlike the skew it is bounded and reads the core from the frame, so an obstruction
        /// shadow below the detection threshold still counts. Not a focus measure: 0 on a star under 3 px
        /// (R90), where there is no rim and core to compare.</summary>
        public double RimCoreAsymmetry { get; set; }
    }

    public interface IStarDetection {
        Task<StarDetectionResult> Detect(IRenderedImage image, string format,
            StarDetectionParams parameters, IProgress<ApplicationStatus> progress, CancellationToken token);
    }

    public interface IStarAnnotator {
        /// <summary>Draw the detected stars onto the 8-bit, one-byte-per-pixel display buffer <paramref name="source"/>
        /// (row-major, <paramref name="width"/> × <paramref name="height"/>) and return the annotated copy.</summary>
        Task<byte[]> GetAnnotatedImage(StarDetectionParams parameters, StarDetectionResult result, byte[] source, int width, int height);
    }
}