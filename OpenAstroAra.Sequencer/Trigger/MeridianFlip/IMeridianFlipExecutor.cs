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
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Trigger.MeridianFlip {

    /// <summary>
    /// §58 — runs the actual meridian-flip workflow once <see cref="MeridianFlipTrigger"/> has decided a flip
    /// is due. This is the headless replacement for NINA's WPF <c>IMeridianFlipVMFactory</c> +
    /// <c>MeridianFlipVM</c> (deleted in the §0.5 demolition): the trigger owns the *decision* (when to flip),
    /// this seam owns the *orchestration* (the §58.4 recovery sequence — pause imaging → wait out
    /// <c>pause_after</c> → flip slew → plate-solve re-center → optional re-focus → restart guiding →
    /// §58.5 side-of-pier verification).
    ///
    /// Splitting it behind an interface keeps the trigger's timing logic unit-testable without any of the
    /// equipment mediators, and lets the orchestration land as its own sub-PR.
    /// </summary>
    /// <summary>#1716, #1589: the flip finished, but guiding did not come back: not on a new or an earlier
    /// calibration (a plan that recalibrates), or the guider would not start again (any other plan).
    /// The mount has flipped, so the trigger must not flip it again when the run resumes.</summary>
    public sealed class GuidingNotRestoredException : Exception {
        public GuidingNotRestoredException() : base("Guiding did not come back after the meridian flip.") { }
        public GuidingNotRestoredException(string message) : base(message) { }
        public GuidingNotRestoredException(string message, Exception inner) : base(message, inner) { }
    }

    public interface IMeridianFlipExecutor {

        /// <summary>
        /// Perform the flip for <paramref name="targetCoordinates"/>. <paramref name="timeToFlip"/> is how long
        /// to wait before the flip slew (0 when the meridian has already been passed by <c>pause_after</c>).
        /// Returns true when the flip + recovery completed successfully. Returning false (or throwing) is a
        /// FAILURE: the trigger then halts the sequence rather than continue un-flipped — by the next
        /// evaluation the mount may be past its flip window, an OTA-collision risk. Implementations may either
        /// return false or throw on unrecoverable failure; both stop the sequence.
        /// </summary>
        Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip, IProgress<ApplicationStatus> progress, CancellationToken token);

        /// <summary>#1716: the same flip; with <paramref name="recalibrateGuider"/> guiding comes back on a
        /// new calibration whatever the profile's mode says, unless that mode is skip.</summary>
        Task<bool> MeridianFlip(Coordinates targetCoordinates, TimeSpan timeToFlip, bool recalibrateGuider, IProgress<ApplicationStatus> progress, CancellationToken token) =>
            MeridianFlip(targetCoordinates, timeToFlip, progress, token);

        /// <summary>#1589 — after a flip that returned false: the run was guided when that flip started, and
        /// the flip (or its safe rest) stopped the guider. Read by the trigger right after the call, on the
        /// same flow; the trigger then owes the run its guiding.</summary>
        bool GuidingLeftStopped => false;

        /// <summary>#2067 — after a flip or a <see cref="RestoreGuiding"/> that returned false or threw: a person stopped the mount
        /// during it. Read by the trigger right after the call, on the same flow: the run then waits with no unattended-shutdown
        /// clock, whose end would park the mount they stopped.</summary>
        bool MountStoppedByPerson => false;

        /// <summary>#2067 — after a flip that returned true: the mount had flipped and was on the target when Ara itself parked or
        /// stopped it (the weather, a fault), so the rest of the flip was left out. Read by the trigger right after the call, on the
        /// same flow: a reaction that paused the run ends its pause by itself; without one the run waits for the user.</summary>
        bool StoppedByAraAfterFlip => false;

        /// <summary>#2067 — tells the user that the run waits for them after <see cref="StoppedByAraAfterFlip"/>.</summary>
        Task TellThatTheRunWaitsAfterFlip() => Task.CompletedTask;

        /// <summary>#1589 — the guider step of a flip alone, for a run that paused with guiding owed and was
        /// resumed: guiding comes back the way it does after a flip (the profile's mode; with
        /// <paramref name="recalibrateGuider"/> a new calibration). True = guiding again, or the profile says
        /// not to resume guiding. False = guiding did not start and the user has been told why, except when
        /// <paramref name="pauseCame"/> says that the run was paused meanwhile: guiding is then asked for again after that pause.</summary>
        Task<bool> RestoreGuiding(bool recalibrateGuider, IProgress<ApplicationStatus> progress, CancellationToken token, Func<bool>? pauseCame = null) =>
            Task.FromResult(true);

        /// <summary>#1589 — Resume is about to move the mount back to the target after a failed flip. A
        /// guider that is in a guiding session (the user started it while the run waited, or a flip that
        /// failed with flip safety off put it back) is stopped first, as before every go-to. True = the
        /// guider was in a session: the trigger then owes the run its guiding after the move. The wait is
        /// bounded and ends when <paramref name="token"/> is cancelled, without throwing: the caller checks
        /// its own token before it moves the mount.</summary>
        Task<bool> StopGuidingBeforeMountMove(CancellationToken token) => Task.FromResult(false);
    }
}
