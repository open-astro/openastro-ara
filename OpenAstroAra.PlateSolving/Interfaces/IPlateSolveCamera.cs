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
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.PlateSolving.Interfaces;

/// <summary>The plate solvers' one view of the main camera (#1545, ADR 0023 rule 9); the Server's <c>CameraService</c> implements it.</summary>
public interface IPlateSolveCamera {
    /// <summary>Takes one frame that is not saved.</summary>
    Task<IRenderedImage> CaptureAndPrepareImage(CaptureSequence sequence, PrepareImageParameters parameters, CancellationToken token,
        IProgress<ApplicationStatus>? progress);
}