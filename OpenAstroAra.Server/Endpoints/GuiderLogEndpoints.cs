#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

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
using System.Diagnostics.CodeAnalysis;
using System.IO.Compression;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>#1874 — the guider's guide logs, which the app's Guide Stats page is worked out from.</summary>
public static class GuiderLogEndpoints {
    private const string LogText = "text/plain; charset=utf-8";
    private const string Gzip = "gzip";

    public static IEndpointRouteBuilder MapGuiderLogEndpoints(this IEndpointRouteBuilder app) {
        var logs = app.MapGroup("/api/v1/equipment/guider/logs").WithTags("Equipment");
        logs.MapGet("", (GuiderLogService svc) => ListLogs(svc))
            .Produces<IReadOnlyList<GuiderLogDto>>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status500InternalServerError)
            .WithName("ListGuiderLogs")
            .WithSummary("The guide logs that the guider keeps on the rig, newest first. Empty when it keeps none here; a folder that cannot be read is a 500, never an empty list.");
        logs.MapGet("/{name}", (string name, GuiderLogService svc, HttpContext http) => ReadLog(name, svc, http))
            .Produces<string>(StatusCodes.Status200OK, "text/plain")
            .ProducesProblem(StatusCodes.Status404NotFound)
            .ProducesProblem(StatusCodes.Status500InternalServerError)
            .WithName("GetGuiderLog")
            .WithSummary("One guide log as text, up to what the guider wrote when it was asked for; gzip where the client accepts it. The name must be one of the list's.");
        return app;
    }

    private static IResult ListLogs(GuiderLogService svc) {
        try {
            return Results.Ok(svc.List());
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            return Unreadable(ex);
        }
    }

    [SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope",
        Justification = "The response owns the log: RegisterForDispose closes it after the last byte, or when the client goes away.")]
    private static IResult ReadLog(string name, GuiderLogService svc, HttpContext http) {
        Stream? log;
        try {
            log = svc.Open(name);
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) {
            return Unreadable(ex);
        }
        if (log is null) {
            return Results.Problem("That guide log is no longer on the rig.", statusCode: StatusCodes.Status404NotFound);
        }
        http.Response.RegisterForDispose(log);
        http.Response.Headers.Vary = "Accept-Encoding";
        if (!AcceptsGzip(http.Request)) {
            return Results.Stream(log, LogText);
        }
        // A night's log is a few MB of digits and shrinks to a quarter: worth it on the rig's own Wi-Fi.
        http.Response.Headers.ContentEncoding = Gzip;
        return Results.Stream(async body => {
            await using var zip = new GZipStream(body, CompressionLevel.Fastest, leaveOpen: true);
            await log.CopyToAsync(zip, http.RequestAborted);
        }, LogText);
    }

    /// <summary>A client says no to gzip by leaving it out or with <c>gzip;q=0</c>.</summary>
    private static bool AcceptsGzip(HttpRequest request) =>
        request.GetTypedHeaders().AcceptEncoding.Any(e =>
            string.Equals(e.Value.Value, Gzip, StringComparison.OrdinalIgnoreCase) && e.Quality is not 0);

    private static IResult Unreadable(Exception ex) => Results.Problem(
        type: "https://openastro.net/errors/guide-logs-unreadable",
        title: "The guide logs could not be read",
        detail: ex.Message,
        statusCode: StatusCodes.Status500InternalServerError);
}
