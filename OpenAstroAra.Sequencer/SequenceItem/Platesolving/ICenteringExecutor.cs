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
using OpenAstroAra.Core.Model;
using OpenAstroAra.PlateSolving;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Platesolving {

    /// <summary>
    /// §28 — the sequencer-side seam for plate-solve centering, following the
    /// <c>IMeridianFlipExecutor</c> pattern: the instruction
    /// (<see cref="CenterAndRotate"/>) owns the *decision to centre* at its point
    /// in the plan, this seam owns the *orchestration* (the §28 capture →
    /// plate-solve → sync → re-slew loop, implemented server-side by the
    /// CenteringService, which is not referenceable from this project).
    ///
    /// Splitting it behind an interface keeps the instruction unit-testable
    /// without a solver/mount, and lets a null executor (prototype-only
    /// construction) fail loudly at execution instead of silently skipping the
    /// centre.
    /// </summary>
    public interface ICenteringExecutor {

        /// <summary>
        /// Slew to <paramref name="target"/>, then centre the mount on it via the
        /// capture → plate-solve → sync → re-slew loop. Returns an Ok result when centering
        /// converged within the profile's threshold; otherwise a failed result naming the step (slew
        /// refused, or attempts exhausted) (the caller fails the instruction — an un-centred target
        /// would quietly ruin every subsequent frame). Implementations may also
        /// throw for unrecoverable failures (no solver installed, no camera).
        /// </summary>
        Task<CenteringResult> CenterAsync(Coordinates target, IProgress<ApplicationStatus> progress, CancellationToken token);

        /// <summary>
        /// Slew to <paramref name="target"/>, rotate the camera to <paramref name="positionAngleDeg"/> there (solve → sync rotator →
        /// move by the folded delta, looping until within the profile's rotation tolerance —
        /// NINA's rotate-first order), then centre on <paramref name="target"/> exactly like
        /// <see cref="CenterAsync"/>. A 180°-rotated field is the same framing, so deltas fold
        /// into (-90°, +90°]. Returns a failed <see cref="CenteringResult"/> naming the step when the slew is refused or either half fails to converge within the
        /// profile's attempts; throws for unrecoverable failures (no solver, no rotator wired).
        /// </summary>
        Task<CenteringResult> CenterAndRotateAsync(Coordinates target, double positionAngleDeg,
            IProgress<ApplicationStatus> progress, CancellationToken token);

        /// <summary>
        /// Centre again where the mount stands, after an autofocus for blurred stars: as <see cref="CenterAsync"/>, or as
        /// <see cref="CenterAndRotateAsync"/> when <paramref name="positionAngleDeg"/> is given, but without the opening slew.
        /// Only for a mount that has just slewed to <paramref name="target"/>.
        /// </summary>
        Task<CenteringResult> CenterAgainAsync(Coordinates target, double? positionAngleDeg,
            IProgress<ApplicationStatus> progress, CancellationToken token);
    }

    /// <summary>The step of a Center &amp; Rotate that failed.</summary>
    public enum CenteringStep { None, Slew, Rotate, Centre }

    /// <summary>Outcome of <see cref="ICenteringExecutor.CenterAsync"/> and <see cref="ICenteringExecutor.CenterAndRotateAsync"/>: success, or the step that failed.</summary>
    /// <param name="Stars">What the stars of the picture that did not match the sky looked like.</param>
    /// <param name="PictureMatched">The centring step only: the pictures matched the sky, but the telescope did not settle on the target.</param>
    /// <param name="Camera">The camera's angle in the picture that ended a centering that worked; null when it is not known.</param>
    public readonly record struct CenteringResult(CenteringStep FailedStep = CenteringStep.None, FrameStars Stars = FrameStars.NotJudged, bool PictureMatched = false,
            CameraAngle? Camera = null) {
        public bool Success => FailedStep == CenteringStep.None;
        public static readonly CenteringResult Ok = new(CenteringStep.None);
        public static CenteringResult Failed(CenteringStep step) => new(step);
    }
}