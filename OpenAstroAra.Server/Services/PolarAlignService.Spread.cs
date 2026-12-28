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
using System;
using System.Globalization;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// How far a measurement turns RA (<c>polar_align.turn_spread_deg</c>, the total spread of its points). On the rig
    /// (2026-12-16, HAE29C, guide camera at 6.45″/px) a 20° spread left the verify's azimuth at ± 0.79′ (1σ) against
    /// ± 0.23′ in altitude: three points close together fix the circle's centre poorly. The fit's σ falls about as the
    /// square of the spread, so 60° (the default) is about nine times surer than NINA's 20°.
    /// <para>Every measurement starts from Home (counterweight down) and turns one way only, so its counterweight angle is
    /// the spread plus what tracking adds while it measures. The spread is cut, never refused, so that this stays at or
    /// under level (90°): the widest safe spread is used and the status says so plainly
    /// (<see cref="PolarAlignStateDto.TurnSpreadNote"/>). On a mount that cannot find Home every measurement of a run
    /// starts where the last one ended, so the tracking of all of them counts. That holds for turns of the size told; what they
    /// really were is checked before each next one (<see cref="NextTurnFromHome"/>).</para>
    /// </summary>
    public sealed partial class PolarAlignService {

        /// <summary>The counterweight angle of a level bar: 90° of RA turn from Home (counterweight down).</summary>
        internal const double CounterweightLevelDeg = 90.0;

        /// <summary>The least tracking a measurement is allowed for (degrees of RA): about 8 minutes of sidereal motion.</summary>
        internal const double MinTrackingAllowanceDeg = 2.0;

        /// <summary>A frame's time beyond its exposure: download and plate solve, on a slow single-board computer.</summary>
        private const double FrameOverheadSeconds = 5.0;

        /// <summary>The slowest turn rate the estimate allows for (°/s): a mount whose fastest rate under 3°/s is slow.</summary>
        private const double SlowTurnRateDegPerSec = 0.5;

        // This run's spread (after the cut) and the note that says it was cut; null before a run. Guarded by _gate.
        private double? _turnSpreadDeg;
        private string? _turnSpreadNote;

        /// <summary>The longest one measurement may take (seconds): its points of up to <see cref="MaxPointTries"/>
        /// frames each, its turns at a slow rate and their settles.</summary>
        internal static double MeasurementSecondsEstimate(PolarAlignSettingsDto settings, double spreadDeg, int points = 3) {
            ArgumentNullException.ThrowIfNull(settings);
            var exposure = settings.Camera == PolarAlignCameras.Main ? settings.CoarseExposureSeconds : settings.ExposureSeconds;
            var perFrame = Math.Max(0.0, exposure) + FrameOverheadSeconds;
            return (points * MaxPointTries(FramesPerPoint(settings)) * perFrame) + (spreadDeg / SlowTurnRateDegPerSec) + 10.0;
        }

        /// <summary>What tracking may add to the counterweight angle (degrees): the time of
        /// <paramref name="measurementsFromOneStart"/> measurements, the last one of <paramref name="points"/> points.</summary>
        internal static double TrackingAllowanceDeg(PolarAlignSettingsDto settings, double spreadDeg, int measurementsFromOneStart, int points = 3) {
            var before = (Math.Max(1, measurementsFromOneStart) - 1) * MeasurementSecondsEstimate(settings, spreadDeg);
            return Math.Max(MinTrackingAllowanceDeg, (before + MeasurementSecondsEstimate(settings, spreadDeg, points)) * SiderealDegPerSecond);
        }

        /// <summary>How many measurements of the run turn from one start, the check to come included: 1 on a mount that goes Home
        /// before each.</summary>
        private int MeasurementsFromOneStart(PolarAlignSettingsDto settings) {
            if (HomeFlow(settings)) {
                return 1;
            }
            lock (_gate) {
                return _precision?.Count ?? ((_liveRun?.End.Plan?.Aligns ?? 1) + 1);
            }
        }

        /// <summary>The spread a run turns (degrees, total) and, when it is less than the profile's, the plain sentence that
        /// says so. <paramref name="measurementsFromOneStart"/> is how many measurements run without a Home between them
        /// (1 on a mount that finds Home; on one that cannot, all of the run's): their tracking adds up.</summary>
        internal static (double SpreadDeg, string? Note) SafeTurnSpread(PolarAlignSettingsDto settings, int measurementsFromOneStart) {
            ArgumentNullException.ThrowIfNull(settings);
            var requested = PolarAlignSettingsClamp.Apply(settings).TurnSpreadDeg;
            var widest = CounterweightLevelDeg - TrackingAllowanceDeg(settings, requested, measurementsFromOneStart);
            if (requested <= widest) {
                return (requested, null);
            }
            var safe = Math.Max(PolarAlignSettingsClamp.MinTurnSpreadDeg, Math.Floor(widest));
            return (safe, string.Create(CultureInfo.InvariantCulture,
                $"Ara turns {safe:0}° in all, not the {requested:0}° set: a wider turn could lift the counterweight above level while the mount tracks."));
        }

        /// <summary>Caller holds <c>_gate</c>. The run's spread, on the status from its start.</summary>
        private void NoteTurnSpreadLocked(double spreadDeg, string? note) {
            _turnSpreadDeg = spreadDeg;
            _turnSpreadNote = note;
        }
    }
}
