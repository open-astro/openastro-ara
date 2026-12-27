#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;

namespace OpenAstroAra.PlateSolving {

    public class CenterSolveParameter : CaptureSolverParameter {
        public double Threshold { get; set; }
        public bool NoSync { get; set; }
        /// <summary>#2139 — who asks for the re-slews (record 0026): Move Admission checks them for that asker's rules.
        /// Required, so a new caller must say who it is.</summary>
        public required OpenAstroAra.Equipment.Interfaces.Mediator.MoveAsker Asker { get; init; }

        /// <summary>Ara #1589 — a solve farther than this (degrees) from the target is not trusted: the
        /// centering stops at once without syncing or slewing to it. Null = no bound (NINA's behaviour).</summary>
        public double? MaxSolveOffsetDeg { get; set; }

        /// <summary>Ara #2067 — called right before each re-slew; it throws when the mount must not move any more (it was stopped
        /// while a picture was taken or solved). Null = nothing to ask.</summary>
        public Action? BeforeSlew { get; set; }
    }
}