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
using OpenAstroAra.PlateSolving;
using System;

namespace OpenAstroAra.Sequencer.SequenceItem.Platesolving {

    /// <summary>A go-to with centering that failed. The message names the step that failed and what to check: a slew the
    /// mount did not make and a picture that did not match the sky need different things from the user.</summary>
    public class CenteringFailedException : SequenceEntityFailedException {

        public CenteringFailedException() : base("The target is not centered.") {
        }

        public CenteringFailedException(string message) : base(message) {
        }

        public CenteringFailedException(string message, Exception inner) : base(message, inner) {
        }

        /// <summary>The mount did not make the slew, so no picture was taken.</summary>
        public bool MountRefused { get; private init; }

        /// <summary>What the stars of the picture that did not match the sky looked like.</summary>
        public FrameStars Stars { get; private init; }

        public static CenteringFailedException For(CenteringResult result) => new(Text(result)) {
            MountRefused = result.FailedStep == CenteringStep.Slew,
            Stars = result.Stars,
        };

        private static string Text(CenteringResult result) => result switch {
            { FailedStep: CenteringStep.Slew } =>
                "The mount did not make the slew to the target. Check the mount (connected, unparked, not at a limit) and the target altitude (above the horizon).",
            { Stars: FrameStars.Blurred } => FrameStarsJudge.Cause(FrameStars.Blurred) + " Focus the telescope.",
            { Stars: FrameStars.HardlyAny } => FrameStarsJudge.Cause(FrameStars.HardlyAny)!,
            { FailedStep: CenteringStep.Rotate } =>
                "The camera did not reach its angle: the picture could not be matched to the sky, or the rotator did not turn to the angle within the rotation tolerance. "
                    + "Check the rotator (connected, moving, rotation tolerance) and the plate solve (solver set up, focus, exposure).",
            { PictureMatched: true } =>
                "The pictures were matched to the sky, but the telescope did not settle on the target. Check the mount and the centering threshold.",
            _ => "The picture could not be matched to the sky. Check the plate solve (solver set up, focus, exposure).",
        };
    }
}
