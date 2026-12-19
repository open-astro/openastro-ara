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
using System;

namespace OpenAstroAra.Server.Services {

    /// <summary>
    /// The live readout, smoothed (<see cref="PolarAlignLiveSmoother"/>): the status and each progress event show the mean of
    /// the last readings, and their 1σ is the seed fit's and the readings' own noise together, √(fit² + live²). The raw
    /// reading is logged beside the smoothed one; the Polar Aligner still acts on each reading (its own loop measures after
    /// every move). Done records the smoothed readout, which the verify measurement is compared with.
    /// </summary>
    public sealed partial class PolarAlignService {

        // Written by the run task only (the live loop of one seed at a time).
        private readonly PolarAlignLiveSmoother _smoother = new();

        // The smoothed readout's noise and steadiness, for the status. Guarded by _gate; cleared by each measurement.
        private int _liveSamples;
        private double? _liveAltSigma;
        private double? _liveAzSigma;
        private bool _steady;

        /// <summary>A new seed: no earlier reading stands in the smoothed readout.</summary>
        private void ResetLiveSmoothing(int gen) {
            _smoother.Reset();
            lock (_gate) {
                if (_generation == gen) {
                    ClearLiveNoiseLocked();
                }
            }
        }

        /// <summary>Caller holds <c>_gate</c>.</summary>
        private void ClearLiveNoiseLocked() {
            _liveSamples = 0;
            _liveAltSigma = null;
            _liveAzSigma = null;
            _steady = false;
        }

        /// <summary>One live reading into the smoothed readout, which goes on the status (errors, noise, steadiness).</summary>
        private PolarAlignLiveSmoother.Readout SmoothLiveReading(int gen, string frameId, double altErr, double azErr) {
            var readout = _smoother.Add(altErr, azErr);
            lock (_gate) {
                if (_generation == gen) {
                    _liveSamples = readout.Samples;
                    _liveAltSigma = readout.AltSigmaArcmin;
                    _liveAzSigma = readout.AzSigmaArcmin;
                    _steady = readout.Steady;
                }
            }
            if (readout.Restarted) {
                LogLiveKnobTurn(frameId);
            }
            LogLiveSmoothed(frameId, readout.AltArcmin, readout.AzArcmin, readout.SigmaArcmin ?? double.NaN, readout.Samples, readout.Steady);
            return readout;
        }

        /// <summary>Caller holds <c>_gate</c>. The readout's 1σ on alt, az and total (arcmin): the fit's, and in the live loop
        /// the smoothed readings' noise with it, √(fit² + live²) per axis. Null before a fit.</summary>
        private FitUncertainty? ReadoutSigmaLocked() {
            if (_fitSigma is not { } fit) {
                return null;
            }
            if (_liveSamples < 2 || _liveAltSigma is not double la || _liveAzSigma is not double lz) {
                return fit;
            }
            var alt = Math.Sqrt((fit.AltSigmaArcmin * fit.AltSigmaArcmin) + (la * la));
            var az = Math.Sqrt((fit.AzSigmaArcmin * fit.AzSigmaArcmin) + (lz * lz));
            return fit with { AltSigmaArcmin = alt, AzSigmaArcmin = az, TotalSigmaArcmin = Math.Sqrt((alt * alt) + (az * az)) };
        }

        /// <summary>Caller holds <c>_gate</c>. The smoothed readings' noise as one length (arcmin); null under two readings.</summary>
        private double? LiveSigmaLocked() =>
            _liveSamples >= 2 && _liveAltSigma is double a && _liveAzSigma is double z ? Math.Sqrt((a * a) + (z * z)) : null;

        [LoggerMessage(EventId = 4579, Level = LogLevel.Information, Message = "§45 polar-align live frame {FrameId}: smoothed alt {AltArcmin:F2}′ az {AzArcmin:F2}′ ± {SigmaArcmin:F2}′ (noise of {Samples} readings), steady {Steady}")]
        private partial void LogLiveSmoothed(string frameId, double altArcmin, double azArcmin, double sigmaArcmin, int samples, bool steady);

        [LoggerMessage(EventId = 4580, Level = LogLevel.Information, Message = "§45 polar-align live frame {FrameId}: the reading jumped (a knob turn) — the smoothed readout starts again from it")]
        private partial void LogLiveKnobTurn(string frameId);
    }
}
