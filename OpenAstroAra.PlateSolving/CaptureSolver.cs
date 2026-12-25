#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Profile.Interfaces;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.PlateSolving {

    public class CaptureSolver : ICaptureSolver {
        private IImagingMediator imagingMediator;
        private IFilterWheelMediator filterWheelMediator;

        public CaptureSolver(IPlateSolver plateSolver,
                IPlateSolver blindSolver,
                IImagingMediator imagingMediator,
                IFilterWheelMediator filterWheelMediator) {
            this.imagingMediator = imagingMediator;
            this.filterWheelMediator = filterWheelMediator;
            this.ImageSolver = new ImageSolver(plateSolver, blindSolver);
        }

        public IImageSolver ImageSolver { get; set; }

        public async Task<PlateSolveResult> Solve(CaptureSequence seq, CaptureSolverParameter parameter, IProgress<PlateSolveProgress>? solveProgress, IProgress<ApplicationStatus>? progress, CancellationToken ct) {
            var remainingAttempts = parameter.Attempts;
            PlateSolveResult plateSolveResult;
            do {
                remainingAttempts--;
                var oldFilter = filterWheelMediator.GetInfo()?.SelectedFilter;
                progress?.Report(new ApplicationStatus() { Status = Loc.Instance["LblCameraStateExposing"] });
                var renderedImage = await imagingMediator.CaptureAndPrepareImage(seq, new PrepareImageParameters(detectStars: false), ct, progress);
                progress?.Report(new ApplicationStatus() { Status = string.Empty });

                if (renderedImage == null) {
                    plateSolveResult = new PlateSolveResult() { Success = false }; ;
                } else {
                    Task filterChangeTask = Task.CompletedTask;
                    if (oldFilter != null) {
                        filterChangeTask = filterWheelMediator.ChangeFilter(oldFilter, token: ct);
                    }

                    solveProgress?.Report(
                        new PlateSolveProgress {
                            Thumbnail = await renderedImage.GetThumbnail()
                        }
                    );

                    ct.ThrowIfCancellationRequested();

                    plateSolveResult = await ImageSolver.Solve(renderedImage.RawImageData, parameter, progress, ct);
                    if (renderedImage.RawImageData?.MetaData?.Image?.ExposureStart is DateTime start && start > DateTime.MinValue) {
                        plateSolveResult.ExposureStart = start.ToUniversalTime();
                    }

                    solveProgress?.Report(
                        new PlateSolveProgress {
                            PlateSolveResult = plateSolveResult
                        }
                    );

                    try {
                        await filterChangeTask;
                    } catch (SequenceEntityFailedException ex) {
                        // §42.2 — ChangeFilter now fails loudly on an unconfirmed change. This
                        // restore runs AFTER the exposure, so the solve of the already-captured
                        // frame is valid regardless; like CenteringSolver's finally-restore it is
                        // best-effort and must not mask the solve result.
                        Logger.Warning($"Restoring filter after plate-solve capture failed: {ex.Message}");
                    }

                    if (!plateSolveResult.Success
                            && (parameter.StarCheck == StarCheck.StopWhenBlurred || (parameter.StarCheck == StarCheck.NameTheCause && remainingAttempts <= 0))) {
                        plateSolveResult.Stars = await Task.Run(() => FrameStarsJudge.Judge(renderedImage.RawImageData, parameter, ct), CancellationToken.None);
                        if (parameter.StarCheck == StarCheck.StopWhenBlurred && plateSolveResult.Stars == FrameStars.Blurred) {
                            Logger.Warning("Plate solve: the stars are blurred, so the same exposure is not tried again");
                            return plateSolveResult;
                        }
                    }

                    if (!plateSolveResult.Success && remainingAttempts > 0) {
                        // Say why it waits: a bare "Waiting 01:15" read like the plan had stalled.
                        await CoreUtil.Wait(parameter.ReattemptDelay, true, progress, "No plate solve, trying again in", ct);
                    }
                }
            } while (!plateSolveResult.Success && remainingAttempts > 0);
            return plateSolveResult;
        }
    }
}