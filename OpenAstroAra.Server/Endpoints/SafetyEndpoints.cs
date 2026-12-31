#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System.Threading;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>#2467 — the safety verdict, for an app that was away. A read and nothing more: it starts no reaction.</summary>
public static class SafetyEndpoints {

    public static IEndpointRouteBuilder MapSafetyEndpoints(this IEndpointRouteBuilder app) {
        app.MapGet("/api/v1/safety/verdict", async (SafetyReactionService svc, CancellationToken ct) =>
                Results.Ok(await svc.GetVerdictAsync(ct)))
            .WithTags("Safety")
            .Produces<SafetyVerdictDto>(StatusCodes.Status200OK)
            .WithName("GetSafetyVerdict")
            .WithSummary("What the safety monitor and the weather limits said at the last poll (every 10 s): safe, unsafe with the reasons and the time since when, notwatched when neither watches, or unknown. It only reports and starts no reaction.");
        return app;
    }
}
