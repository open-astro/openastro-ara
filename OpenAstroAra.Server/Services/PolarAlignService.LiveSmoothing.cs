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
    /// The live readout (<see cref="PolarAlignLiveSmoother"/>): the status and each progress event show the newest reading
    /// while a knob turns and the mean of the last ones while they agree, and their 1σ is the seed fit's and the readings' own
    /// noise together, √(fit² + live²). In Single mode each frame shows its own reading. The raw reading is logged beside the
    /// one shown; the Polar Aligner acts on each raw reading (its own loop measures after every move). Done records what the
    /// screen shows, which the verify measurement is compared with.
    /// </summary>
    public sealed partial class PolarAlignService {

        // Written by the run task only (the live loop of one seed at a time).
        private readonly PolarAlignLiveSmoother _smoother = new();

        // The readout's noise and steadiness, for the status. Guarded by _gate; cleared by each measurement.
        private int _liveSamples;
        private double? _liveAltSigma;
        private double? _liveAzSigma;
        private bool _steady;
        // False only while the number shown is one out-of-line reading (progress event: reading_confirmed).
        private bool _readingConfirmed = true;

        /// <summary>A new seed: no earlier reading counts in the live readout.</summary>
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
            _readingConfirmed = true;
        }

        /// <summary>A live frame did not solve: the number shown is old, most likely because a knob is turning, so it is no
        /// longer steady. The window stays; the next good frame says whether the scope moved.</summary>
        private void ClearSteady(int gen) {
            lock (_gate) {
                if (_generation == gen) {
                    _steady = false;
                }
            }
        }

        /// <summary>The motors moved the axis: no reading from before the move counts, and the number shown is old.</summary>
        private void ForgetReadingsBeforeMove(int gen) {
            _smoother.ClearWindow();
            ClearSteady(gen);
        }

        /// <summary>One live reading into the readout, which goes on the status (errors, noise, steadiness).</summary>
        /// <param name="alone">Single mode: the frame shows its own reading, not a mean with the frames asked for before
        /// it (the user turned a knob in between).</param>
        private PolarAlignLiveSmoother.Readout SmoothLiveReading(int gen, string frameId, double altErr, double azErr, bool alone) {
            if (alone) {
                _smoother.ClearWindow();
            }
            var readout = _smoother.Add(altErr, azErr);
            lock (_gate) {
                if (_generation == gen) {
                    _liveSamples = readout.Samples;
                    _liveAltSigma = readout.AltSigmaArcmin;
                    _liveAzSigma = readout.AzSigmaArcmin;
                    _steady = readout.Steady;
                    _readingConfirmed = readout.Confirmed;
                }
            }
            if (readout.Restarted) {
                LogLiveKnobTurn(frameId);
            }
            LogLiveSmoothed(frameId, readout.AltArcmin, readout.AzArcmin, readout.SigmaArcmin, readout.Samples, readout.Steady);
            return readout;
        }

        /// <summary>Caller holds <c>_gate</c>. The readout's 1σ on alt, az and total (arcmin): the fit's, and in the live loop
        /// the readings' noise with it from the first one on, √(fit² + live²) per axis. Null before a fit.</summary>
        private FitUncertainty? ReadoutSigmaLocked() {
            if (_fitSigma is not { } fit) {
                return null;
            }
            if (_liveAltSigma is not double la || _liveAzSigma is not double lz) {
                return fit;
            }
            var alt = Math.Sqrt((fit.AltSigmaArcmin * fit.AltSigmaArcmin) + (la * la));
            var az = Math.Sqrt((fit.AzSigmaArcmin * fit.AzSigmaArcmin) + (lz * lz));
            return fit with { AltSigmaArcmin = alt, AzSigmaArcmin = az, TotalSigmaArcmin = Math.Sqrt((alt * alt) + (az * az)) };
        }

        /// <summary>Caller holds <c>_gate</c>. The readout's noise as one length (arcmin); null before the first reading.</summary>
        private double? LiveSigmaLocked() =>
            _liveAltSigma is double a && _liveAzSigma is double z ? Math.Sqrt((a * a) + (z * z)) : null;

        [LoggerMessage(EventId = 4579, Level = LogLevel.Information, Message = "§45 polar-align live frame {FrameId}: shown alt {AltArcmin:F2}′ az {AzArcmin:F2}′ ± {SigmaArcmin:F2}′ (noise of {Samples} readings), steady {Steady}")]
        private partial void LogLiveSmoothed(string frameId, double altArcmin, double azArcmin, double sigmaArcmin, int samples, bool steady);

        [LoggerMessage(EventId = 4580, Level = LogLevel.Information, Message = "§45 polar-align live frame {FrameId}: a second reading in a row out of line (a knob turn) — the average starts again from it")]
        private partial void LogLiveKnobTurn(string frameId);
    }
}
