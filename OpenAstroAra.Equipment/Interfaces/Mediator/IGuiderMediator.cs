#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Interfaces;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Interfaces.Mediator {

    public interface IGuiderMediator : IDeviceMediator<object, IGuiderConsumer, GuiderInfo> {

        Task<bool> Dither(CancellationToken token);

        /// <summary>The verdict of the last <see cref="Dither"/>: null when the guider settled, otherwise why
        /// it did not ("refused" when it was not guiding or not connected; "the guider is calibrating" or
        /// "the guider is paused" when it was busy with one of those, which the Dither instruction parks on
        /// instead of restarting guiding; the guider's own message when it rejected the dither RPC; its
        /// settle error; or "cancelled"). The Dither instruction reads it: a settle error only logs a
        /// warning and the next frame starts (#1894); "refused" from a guider that is not guiding restarts
        /// guiding and parks the run only when that fails; any other refusal parks the run.</summary>
        string? LastDitherError { get; }

        /// <summary>True when the last <see cref="Dither"/> ended unsettled: the guider's settle timed out, Ara
        /// waited one more settle timeout while it guided, and it was still outside the tolerance. The frame that
        /// follows starts unsettled; the per-frame guiding record reads this to mark it. Reset by every Dither
        /// (false after a settled dither, a refusal or a cancel).</summary>
        bool LastDitherStartedUnsettled => false;

        /// <summary>When the guider last reported guiding stopped (its <c>guiding_stopped</c> marker),
        /// null while it is guiding or never has. A Dither that must restart guiding reads it: a long
        /// gap means the mount drifted on tracking alone and the target is re-centered first.</summary>
        DateTimeOffset? GuidingStoppedUtc { get; }

        Guid StartRMSRecording();

        RMS GetRMSRecording(Guid handle);

        RMS StopRMSRecording(Guid handle);

        Task<bool> StartGuiding(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token);

        /// <summary>Why the last start failed, in the guider's own words (e.g. its refusal of the guide RPC), or
        /// null when it gave none. A refused start returns false without throwing, so Start Guiding reads it
        /// for the pause reason (#1875).</summary>
        string? LastStartError { get; }

        /// <summary>True when asking the guider again at once cannot help the last failed start: its calibration ran and
        /// failed, or Ara stopped it. The callers that ask a second time before they pause the run then pause at once.</summary>
        bool LastStartEndedForGood => false;

        /// <summary>#1589: a start of guiding is running, whoever asked for it: picking the star, calibrating or settling.
        /// The mount must not be moved meanwhile. It ends by itself; a calibration that stops moving on is given up.</summary>
        bool IsStartingGuiding => false;

        /// <summary>#2067: a person stopped the mount. A start of guiding that runs ends, whoever asked for it, and the guider stops
        /// calibrating: its pulses move the mount. Guiding that runs goes on. Returns at once.</summary>
        void EndStartAfterMountStop() { }

        /// <summary>#2360: why the calibration the guider made earlier tonight must not be used any more, in plain words that
        /// follow "because" ("the rotator turned"). Null when it may be used, and when there is none of tonight.</summary>
        string? WhyCalibrationNoLongerFits => null;

        /// <summary>#1716: guide on a new calibration. If that fails, put back the guider's saved
        /// calibration, guide on it and warn. False only when neither gives guiding.
        /// #2360: a calibration that no longer fits (<see cref="WhyCalibrationNoLongerFits"/>) is not put back: a new
        /// one is asked for a second time instead, unless the first answer was for good.</summary>
        Task<bool> RecalibrateAndGuide(IProgress<ApplicationStatus> progress, CancellationToken token);

        /// <summary>#1716: the first start of the night (a night starts at local noon) goes through
        /// <see cref="RecalibrateAndGuide"/>; later starts that night reuse the calibration. When it no longer fits, the
        /// guider calibrates again, and a calibration that fails is a start that fails (#2360).</summary>
        Task<bool> StartGuidingCalibratedTonight(IProgress<ApplicationStatus> progress, CancellationToken token);

        /// <summary>#1589 field report: a run's Start Guiding. Like <see cref="StartGuiding"/>, but a calibration
        /// taken on the other side of the pier is never reused: the guider calibrates again.</summary>
        Task<bool> StartGuidingOnThisPierSide(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken token) =>
            StartGuiding(forceCalibration, progress, token);

        /// <summary>#2344: a run asks a person to turn the camera, which stands at this position angle now. An off-axis
        /// guider turns with it, so the calibration no longer counts until <see cref="CameraAngleSeen"/> says that
        /// nobody turned it.</summary>
        void CameraTurnAsked(double positionAngleDeg) { }

        /// <summary>#2344: a run saw the camera at this position angle.</summary>
        void CameraAngleSeen(double positionAngleDeg) { }

        /// <summary>#1589: the calibration the guider holds now, or null when it cannot say. The meridian flip
        /// compares the ones from the two sides of the pier.</summary>
        Task<GuiderCalibrationData?> GetCalibration(CancellationToken token) => Task.FromResult<GuiderCalibrationData?>(null);

        /// <summary>The latest calibration Ara saw the guider measure on this connection, or null: none yet, or a later one
        /// was cleared, failed or put back. <see cref="GetCalibration"/> cannot say this: the guider turns a calibration
        /// itself when it guides on the other side of the pier, and that looks just like a measured one.</summary>
        Task<MeasuredGuiderCalibration?> GetMeasuredCalibration(CancellationToken token) => Task.FromResult<MeasuredGuiderCalibration?>(null);

        /// <summary>#1589: set the guider's "Meridian flip reverses Dec" now. False when it was not set.</summary>
        Task<bool> SetFlipReversesDec(bool reverses, CancellationToken token) => Task.FromResult(false);

        Task<bool> StopGuiding(CancellationToken token);

        Task<bool> AutoSelectGuideStar(CancellationToken token);

        Task<bool> ClearCalibration(CancellationToken token);

        Task<bool> SetShiftRate(SiderealShiftTrackingRate shiftTrackingRate, CancellationToken ct);

        Task<bool> StopShifting(CancellationToken ct);

        LockPosition GetLockPosition();

        event Func<object, EventArgs, Task> Dithered;

        event EventHandler<IGuideStep> GuideEvent;
        event Func<object, EventArgs, Task> GuidingStarted;
        event Func<object, EventArgs, Task> GuidingStopped;
    }
}