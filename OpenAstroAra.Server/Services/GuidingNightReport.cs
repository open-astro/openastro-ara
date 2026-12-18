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
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>Tonight's guiding for the Stats page: Ara's guiding changes and the frames far above their night.</summary>
public static class GuidingNightReport {

    /// <summary>"Tonight" is the last 16 hours.</summary>
    public static readonly TimeSpan Night = TimeSpan.FromHours(16);

    public static async Task<StatsGuidingNightDto> BuildAsync(IFrameRepository frames, IReadOnlyList<GuidingTuningChange> changes,
            bool tuningEnabled, DateTimeOffset now, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(frames);
        ArgumentNullException.ThrowIfNull(changes);
        var rows = await frames.ListLightGuidingAsync(now - Night, now, sessionId: null, ct).ConfigureAwait(false);
        var flagged = new List<GuidingNightFrameDto>();
        var measured = 0;
        foreach (var row in rows) {
            // Each frame against its own session's night, as on its info.
            var night = rows.Where(r => r.SessionId == row.SessionId).ToList();
            if (FrameGuidingGrade.Build(row, night) is not { } grade) {
                continue;
            }
            measured++;
            if (grade.RmsHigh || grade.ElongationHigh) {
                flagged.Add(new GuidingNightFrameDto(row.Id, row.CapturedUtc, row.TargetName, grade));
            }
        }
        return new StatsGuidingNightDto(tuningEnabled,
            changes.Select(c => new GuidingTuningChangeDto(c.AtUtc, c.Setting, c.From, c.To, c.Reason, c.Outcome, c.Result)).ToList(),
            measured, flagged);
    }
}
