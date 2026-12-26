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
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Routing;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System.Threading;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>
/// #1299 — the Bahtinov mask focus readout (Setup → Smart Focus → Main telescope). The client starts it,
/// polls the state and the star crop, and stops it; nothing in a run depends on it.
/// start: 202; 400 bad exposure or binning; 409 already running, or an autofocus run or a sequence has the
/// camera. stop: 204 once the in-flight frame has drained.
/// </summary>
public static class BahtinovFocusEndpoints {

    /// <summary>The run guards' refusal (autofocus, sequence start), <c>bahtinov-focus-active</c>: while the readout runs
    /// the mask is on, so a sweep would fit diffraction spikes and a sequence would image through it.
    /// <paramref name="before"/> finishes "…remove the mask before …".</summary>
    internal static void ThrowIfMaskOn(IBahtinovFocusService bahtinov, string before) {
        if (bahtinov.IsActive) {
            throw new RefusalException(RefusalCatalog.BahtinovFocusActive,
                $"The Bahtinov focus readout is running. Finish it and remove the mask before {before}.");
        }
    }

    /// <summary>The body of <c>POST /bahtinov-focus/start</c>.</summary>
    internal static async System.Threading.Tasks.Task<IResult> StartAsync(BahtinovFocusStartRequestDto request, IBahtinovFocusService svc,
            FilterOffsetCalibrationService? offsets, CancellationToken ct) {
        // #1675 — one focus routine at a time.
        EquipmentEndpoints.ThrowIfCalibratingOffsets(offsets, "starting the Bahtinov readout");
        try {
            await svc.StartAsync(request, ct);
            return Results.Accepted();
        } catch (System.ArgumentException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (System.InvalidOperationException ex) when (ex is not System.ObjectDisposedException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    public static IEndpointRouteBuilder MapBahtinovFocusEndpoints(this IEndpointRouteBuilder app) {
        var bahtinov = app.MapGroup("/api/v1/bahtinov-focus").WithTags("Bahtinov focus");

        bahtinov.MapPost("/start", ([FromBody] BahtinovFocusStartRequestDto request, IBahtinovFocusService svc, FilterOffsetCalibrationService offsets, CancellationToken ct) =>
            StartAsync(request, svc, offsets, ct))
            .Accepts<BahtinovFocusStartRequestDto>("application/json")
            .Produces(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("While a focus offset calibration runs, the 409 problem carries the `reason` `offset-calibration-active` (ADR 0022).")
            .WithName("StartBahtinovFocus")
            .WithSummary("Start the Bahtinov mask focus readout on the main camera.");

        bahtinov.MapPost("/stop", async (IBahtinovFocusService svc) => {
            await svc.StopAsync();
            return Results.NoContent();
        })
            .Produces(StatusCodes.Status204NoContent)
            .WithName("StopBahtinovFocus")
            .WithSummary("Stop the Bahtinov mask focus readout.");

        // The user's star: a tap on the whole-frame picture. 400 outside the frame; allowed while idle too
        // (the pick is only consulted by a running loop, and Start clears it).
        bahtinov.MapPost("/pick", ([FromBody] BahtinovPickRequestDto request, IBahtinovFocusService svc) => {
            try {
                svc.Pick(request.X, request.Y);
                return Results.NoContent();
            } catch (System.ArgumentOutOfRangeException ex) {
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
            }
        })
            .Accepts<BahtinovPickRequestDto>("application/json")
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithName("PickBahtinovStar")
            .WithSummary("Lock the Bahtinov readout on the star at (x, y) frame pixels and show its crop.");

        bahtinov.MapDelete("/pick", (IBahtinovFocusService svc) => {
            svc.ClearPick();
            return Results.NoContent();
        })
            .Produces(StatusCodes.Status204NoContent)
            .WithName("ClearBahtinovStar")
            .WithSummary("Forget the picked star; the brightest star in the whole frame is searched again.");

        bahtinov.MapGet("/state", (IBahtinovFocusService svc) => Results.Ok(svc.GetStatus()))
            .Produces<BahtinovFocusStatusDto>(StatusCodes.Status200OK)
            .WithName("GetBahtinovFocus")
            .WithSummary("The Bahtinov readout: latest spike offset, focus zone, trend.");

        bahtinov.MapGet("/frame", (IBahtinovFocusService svc, HttpContext http) => {
            var frame = svc.GetFrame();
            if (frame is null) {
                return Results.NoContent();
            }
            http.Response.Headers.CacheControl = "no-store";
            http.Response.Headers["X-Frame-Seq"] = frame.Value.Seq.ToString(System.Globalization.CultureInfo.InvariantCulture);
            return Results.Bytes(frame.Value.Jpeg, "image/jpeg");
        })
            .Produces(StatusCodes.Status200OK, contentType: "image/jpeg")
            .Produces(StatusCodes.Status204NoContent)
            .WithName("GetBahtinovFocusFrame")
            .WithSummary("The latest Bahtinov frame: the star crop the overlay draws on, or the whole frame (204 until one).");

        return app;
    }
}
