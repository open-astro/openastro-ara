#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using System;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// §45.8 — the live readout stops counting as good when something besides the two knobs moved
    /// (<see cref="PolarAlignShiftWatch"/>). On 2026-12-25 a tester's RA axis turned about 5.5′ during a big knob turn; the
    /// readout, which takes the axis for still, said 2.3′ at Done and the check 29′. From then on the readout's caution is
    /// <see cref="PolarAlignReadoutCautions.MountShifted"/>, it is never steady and in no zone, it is not stored as a result
    /// (nor does an older one stand) nor compared with the check, and a Polar Aligner's motors are held. Nothing moves the
    /// mount: the user's hands are on the knobs. The user taps Measure again (PolarAlignService.MeasureAgain.cs), or Done: the
    /// check measures afresh and stays the final word.
    /// </summary>
    public sealed partial class PolarAlignService {

        // The current readout can no longer be trusted: something besides the knobs moved. From the photo that showed it until the
        // next measurement begins, a run that ends meanwhile included. Guarded by _gate.
        private bool _mountShifted;

        /// <summary>The seed photo as the live photos are told apart from it: where the camera stood when the mount stopped
        /// following the sky, and how sure its roll is. Null when nothing can be watched: the solver gives no roll, or the camera
        /// stands so nearly square to the axis that the readout itself misreads a knob turn
        /// (<see cref="PolarAlignGeometry.ReadoutCosPsiFloor"/>; <see cref="PolarAlignReadoutCautions.AltitudeWeak"/> says so).</summary>
        private (PolarAlignCameraPose Pose, PolarAlignShiftWatch Watch)? WatchForShift(
                PolarAlignSolveOutcome seed, DateTimeOffset stoppedAt, double seedAltErr, double seedAzErr, SiteSettingsDto site) {
            if (seed.PositionAngleJnowDeg is not double roll) {
                LogNoShiftWatch("the solver gave no position angle");
                return null;
            }
            var pose = new PolarAlignCameraPose(seed.RaDegJnow, seed.DecDegJnow, roll, stoppedAt);
            var axis = PolarAlignGeometry.AxisAltAz(seedAltErr, seedAzErr, site.LatitudeDeg);
            var camera = PolarAlignGeometry.PointingAltAz(seed.RaDegJnow, seed.DecDegJnow, site.LatitudeDeg, site.LongitudeDeg, stoppedAt);
            if (Math.Abs(PolarAlignGeometry.ReadoutCosPsi(camera.AzDeg, axis.AzDeg)) < PolarAlignGeometry.ReadoutCosPsiFloor) {
                LogNoShiftWatch("the camera stands too nearly square to the mount axis");
                return null;
            }
            // Alt/az as Dec/RA: the angle between two directions is the same. A roll of one degree moves the axis by its sine.
            var away = PolarAlignGeometry.SeparationDeg(axis.AzDeg, axis.AltDeg, camera.AzDeg, camera.AltDeg);
            var arcminPerDegree = 60.0 * Math.Sin(away * Math.PI / 180.0);
            LogShiftWatch(away, arcminPerDegree, seed.PositionAngleSpreadDeg, seed.Solves);
            return (pose, new PolarAlignShiftWatch((seed.PositionAngleSpreadDeg ?? 0.0) * arcminPerDegree, seed.Solves));
        }

        /// <summary>How far a live photo's whole attitude puts the axis from where the live readout puts it (arcminutes, the
        /// readout's own two components): 0 within the noise while only the two knobs turned.</summary>
        internal static (double AltArcmin, double AzArcmin) ShiftOfReadout(
                double seedAltErr, double seedAzErr, PolarAlignCameraPose seed, PolarAlignCameraPose now,
                (double AltArcmin, double AzArcmin) readout, SiteSettingsDto site) {
            ArgumentNullException.ThrowIfNull(site);
            var axis = PolarAlignGeometry.AxisAltAz(seedAltErr, seedAzErr, site.LatitudeDeg);
            var carried = PolarAlignGeometry.AxisCarriedByCamera(axis.AltDeg, axis.AzDeg, seed, now, site.LatitudeDeg, site.LongitudeDeg);
            var (alt, az) = PolarAlignGeometry.AxisErrorAt(carried.AltDeg, carried.AzDeg, site.LatitudeDeg);
            return (alt - readout.AltArcmin, az - readout.AzArcmin);
        }

        /// <summary>One solved live photo: true while the readout can no longer be trusted, from the photo that shows it on.</summary>
        private bool ReadoutShifted(int gen, (PolarAlignCameraPose Pose, PolarAlignShiftWatch Watch)? seed, double seedAltErr, double seedAzErr,
                string frameId, PolarAlignSolveOutcome s, DateTimeOffset at, (double AltArcmin, double AzArcmin) readout, SiteSettingsDto site) {
            if (seed is not var (pose, watch)) {
                return false;
            }
            if (!watch.Shifted && s.PositionAngleJnowDeg is double roll) {
                var (alt, az) = ShiftOfReadout(seedAltErr, seedAzErr, pose, new PolarAlignCameraPose(s.RaDegJnow, s.DecDegJnow, roll, at), readout, site);
                var shown = watch.Add(alt, az);
                LogShiftOfReadout(frameId, alt, az, watch.Last.AltArcmin, watch.Last.AzArcmin, watch.Last.LimitArcmin);
                if (shown) {
                    LogMountShifted(frameId, watch.Last.AltArcmin, watch.Last.AzArcmin, watch.Last.LimitArcmin);
                    lock (_gate) {
                        if (_generation == gen) {
                            _mountShifted = true;
                            _readoutCaution = PolarAlignReadoutCautions.MountShifted;
                            // The mount no longer stands as an earlier run left it: that result is not tonight's any more.
                            _lastResult = null;
                        }
                    }
                }
            }
            return watch.Shifted;
        }

        /// <summary>After each measurement of a readout that can no longer be trusted: a Polar Aligner's motors stop following it,
        /// until the next measurement of the axis (<see cref="PolarAlignCorrectionCauses.MountShifted"/>). One worked by hand,
        /// or stopped already, is left as it is, but a Stop that is still owed goes out again, as on a good readout.</summary>
        private async Task HoldAlignerAfterShiftAsync(int gen) {
            AlignerRun? run;
            bool correcting;
            lock (_gate) {
                run = _generation == gen ? _alignerRun : null;
                correcting = run is { Stopped: false } && _aligner is not (null or { State: PolarAlignCorrectionStates.Manual });
            }
            if (run is null) {
                return;
            }
            if (!correcting) {
                await ResendOwedStopAsync(gen, run).ConfigureAwait(false);
                return;
            }
            await StopCorrectingAsync(gen, run, PolarAlignCorrectionCauses.MountShifted, deviceText: null).ConfigureAwait(false);
            lock (_gate) {
                if (run is { StopOwed: true, LastStop.Cause: PolarAlignCorrectionCauses.MountShifted }) {
                    // Motors that would not stop do not start again by themselves (NoteOwedStopConfirmedLocked): once their
                    // Stop is confirmed they wait for the user's Resume, not only for the new measurement.
                    run.LastStop = (PolarAlignCorrectionCauses.StopNotConfirmed, null, null);
                }
            }
        }

        [LoggerMessage(EventId = 4597, Level = LogLevel.Information, Message = "§45 polar-align: watching for a shift: camera {AwayDeg:F1}° from the mount axis, one degree of roll is worth {ArcminPerDegree:F1}′ of readout, the measured point's roll scatters {SpreadDeg}° over {Solves} solves")]
        private partial void LogShiftWatch(double awayDeg, double arcminPerDegree, double? spreadDeg, int solves);

        [LoggerMessage(EventId = 4598, Level = LogLevel.Information, Message = "§45 polar-align: a shift of the mount during the knob turns cannot be seen: {Why}")]
        private partial void LogNoShiftWatch(string why);

        [LoggerMessage(EventId = 4599, Level = LogLevel.Information, Message = "§45 polar-align {FrameId}: the photo's roll puts the axis alt {AltArcmin:F2}′ az {AzArcmin:F2}′ from the readout (median alt {MedianAltArcmin:F2}′ az {MedianAzArcmin:F2}′, limit {LimitArcmin:F2}′)")]
        private partial void LogShiftOfReadout(string frameId, double altArcmin, double azArcmin, double medianAltArcmin, double medianAzArcmin, double limitArcmin);

        [LoggerMessage(EventId = 4600, Level = LogLevel.Warning, Message = "§45 polar-align {FrameId}: something besides the knobs moved (the mount slipped, the tripod leans or the camera turned): the readout is off by alt {AltArcmin:F2}′ az {AzArcmin:F2}′, over the limit of {LimitArcmin:F2}′ — it no longer counts, measure again")]
        private partial void LogMountShifted(string frameId, double altArcmin, double azArcmin, double limitArcmin);
    }
}
