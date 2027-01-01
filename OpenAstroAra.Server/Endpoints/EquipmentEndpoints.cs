#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.AspNetCore.Mvc;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System.Globalization;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>
/// Phase 6 equipment-endpoint registration per PORT_PLAYBOOK.md §10.6.
/// Phase 13.12 wires every device group through its corresponding
/// placeholder service. Each Get returns 404 (no hardware connected);
/// Connects/Disconnects/Actions return 202 <see cref="OperationAcceptedDto"/>.
/// Real ASCOM Alpaca drivers land per-device in the real-infra phase + Phase 14.
///
/// Idempotency-Key header is read where §60.5 requires it. Long-running
/// ops return 202 with operation accepted; progress arrives via WS.
/// </summary>
public static partial class EquipmentEndpoints {
    internal static Ok<CalibrationBuildDto> CalibrationBuildAsked(IGuiderService svc) =>
        TypedResults.Ok(new CalibrationBuildDto(svc.CalibrationBuildNow));

    /// <summary><c>POST /equipment/telescope/slew</c>: a person's GoTo or sync. #2139 — the Telescope service admits it (Move
    /// Admission, record 0026): the <c>polar-align-moving-mount</c>, <c>below-horizon-limit</c>, <c>above-clearance-limit</c>
    /// (#1589, when the profile's clearance limit is on) and <c>counterweight-limit</c> Refusals, and the 409 <c>run_in_progress</c> (a sequence) or <c>mount_held</c> (any other holder) Problem while
    /// something holds the mount (#2140: Rig Occupancy; its text names the holder) unless the request is a sync, or forced past a sequence (rig night 2026-10-18: a Planning GoTo
    /// mid-dither was accepted without a word, the guider stopped and the run parked); otherwise the 202 the service answers.
    /// <c>force</c> bypasses only a sequence's <c>run_in_progress</c>. #2367 — an <c>epoch</c> that is neither <c>J2000</c> nor
    /// <c>JNOW</c> is a 400.</summary>
    internal static async Task<IResult> SlewAsync(SlewRequestDto request, string? idempotencyKey, ITelescopeService telescope, CancellationToken ct, IPolarAlignService? polarAlign = null) {
        ArgumentNullException.ThrowIfNull(telescope);
        ArgumentNullException.ThrowIfNull(request);
        if (!TelescopeService.TryReadEpoch(request.Epoch, out _)) {
            return Results.Problem(TelescopeService.UnknownEpochMessage, statusCode: StatusCodes.Status400BadRequest, title: "Unknown epoch");
        }
        if (request.Sync == true) {
            // #2066 — a sync is not a move (Move Admission leaves it out), but it shifts the RA reading Polar Align steers
            // its turns by: refused while Polar Align runs, as before.
            MoveAdmission.ThrowIfPolarAlignMovesTheMount(polarAlign, "sync", telescope);
        }
        try {
            return Results.Accepted(value: await telescope.SlewAsync(request, idempotencyKey, ct));
        } catch (MountHeldException busy) {
            return Results.Problem(busy.Message, statusCode: StatusCodes.Status409Conflict, title: busy.Title);
        }
    }

    /// <summary><c>POST /equipment/telescope/park</c>: a person's park, admitted by the Telescope service (#2139: the
    /// <c>polar-align-moving-mount</c> Refusal while Polar Align runs, #2066; #2140: the 409 <c>run_in_progress</c> or
    /// <c>mount_held</c> Problem while something holds the mount), else its 202. The safety and fault parks call its ParkAsync, not this.</summary>
    internal static async Task<IResult> TelescopeParkAsync(ParkRequestDto? request, string? idempotencyKey, ITelescopeService telescope, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(telescope);
        try {
            return Results.Accepted(value: await telescope.ParkUnlessMotionOwnedAsync(request ?? new ParkRequestDto(), idempotencyKey, ct));
        } catch (MountHeldException busy) {
            return Results.Problem(busy.Message, statusCode: StatusCodes.Status409Conflict, title: busy.Title);
        }
    }

    /// <summary><c>POST /equipment/telescope/home</c>: a person's Find Home, admitted by the Telescope service (#2139; #2140:
    /// <c>run_in_progress</c> or <c>mount_held</c> while something holds the mount, <c>mount_parked</c> from a parked mount).</summary>
    internal static async Task<IResult> TelescopeFindHomeAsync(string? idempotencyKey, ITelescopeService telescope, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(telescope);
        try {
            return Results.Accepted(value: await telescope.FindHomeAsync(idempotencyKey, ct));
        } catch (MountHeldException busy) {
            return Results.Problem(busy.Message, statusCode: StatusCodes.Status409Conflict, title: busy.Title);
        } catch (MountParkedException parked) {
            return Results.Problem(parked.Message, statusCode: StatusCodes.Status409Conflict, title: "mount_parked");
        }
    }

    /// <summary>#2070 — <c>POST /equipment/telescope/confirm-home</c>: 204 when the mount reports AtHome and its
    /// position is trusted again; 409 when it is not connected or does not report AtHome now.</summary>
    internal static async Task<IResult> ConfirmHomeAsync(ITelescopeService telescope, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(telescope);
        try {
            await telescope.ConfirmHomeAsync(ct);
            return Results.NoContent();
        } catch (InvalidOperationException ex) when (ex is not ObjectDisposedException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    /// <summary>#2173 — <c>POST /equipment/telescope/verify-position-by-solve</c>: one plate solve compared with the
    /// mount (no motion). 200 with the result; a declared Refusal (ADR 0022) when it cannot run.</summary>
    internal static async Task<IResult> VerifyPositionBySolveAsync(IPoseSolveCheckService check, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(check);
        return Results.Ok(await check.VerifyPoseBySolveAsync(null, ct));
    }

    /// <summary>#2173 — <c>POST /equipment/telescope/verify-position-by-solve/sync</c>: the one-tap Sync after a mismatch,
    /// then the re-read and a second solve. Refused while Polar Align holds the mount (#2123: no sync during a run), and
    /// <c>pose-sync-not-offered</c> without the current offer's <c>check_id</c>.</summary>
    internal static async Task<IResult> SyncPositionBySolveAsync(PoseSolveSyncRequestDto? request, IPoseSolveCheckService check,
            ITelescopeService telescope, IPolarAlignService? polarAlign, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(check);
        MoveAdmission.ThrowIfPolarAlignMovesTheMount(polarAlign, "sync", telescope);
        if (request?.CheckId is not { Length: > 0 } id) {
            throw new RefusalException(RefusalCatalog.PoseSyncNotOffered,
                "The Sync needs the check_id of the plate-solve check that offered it: check the position again, then tap Sync.");
        }
        return Results.Ok(await check.VerifyPoseBySolveAsync(id, ct));
    }

    /// <summary>#1364 — one live-view action: 204 on success; 409 when no guider is connected
    /// (InvalidOperationException), 400 for a bad position (ArgumentOutOfRangeException), 422 when the
    /// guider refused (GuiderRpcException — no image yet, no star near the tap, not looping).</summary>
    internal static Task<IResult> GuiderLiveActionAsync(Func<Task> action) =>
        GuiderLiveResultAsync<IResult>(async () => { await action(); return Results.NoContent(); });

    /// <summary>The one refusal mapping for every live-view action: 400 ArgumentOutOfRange, 409
    /// InvalidOperation (no guider), 422 GuiderRpcException (the guider refused). An action that
    /// answers a body gets it wrapped in 200; <see cref="GuiderLiveActionAsync"/> answers 204
    /// through the same catch list, so the two cannot drift apart.</summary>
    internal static async Task<IResult> GuiderLiveResultAsync<T>(Func<Task<T>> action) {
        try {
            var result = await action();
            return result is IResult r ? r : Results.Ok(result);
        } catch (ArgumentOutOfRangeException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (InvalidOperationException ex) when (ex is not (ObjectDisposedException or RefusalException)) {
            // A declared Refusal (ADR 0022) goes on to the refusal handler, with its reason. A held mount keeps the title of
            // a person's GoTo (#2503).
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, title: (ex as MountHeldException)?.Title);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        }
    }

    /// <summary><c>POST /equipment/guider/live/calibration/clear</c>, a person's: refused while the Checklist's Guiding step
    /// runs, which makes a calibration and guides on it. Ara's own clear for a changed mount or guide camera goes to the
    /// service: that calibration is of the old device whatever runs.</summary>
    internal static Task<IResult> ClearGuiderCalibrationAsync(IGuiderLiveService live, RigOccupancy occupancy, CancellationToken ct) =>
        GuiderLiveActionAsync(() => occupancy.Holders(RigHolding.Mount).Contains(RigOccupancy.GuidingStep)
            ? throw new RefusalException(RefusalCatalog.AnotherRoutineRunning, $"The guider's calibration can't be cleared while {RigOccupancy.GuidingStep} is running.",
                new Dictionary<string, object?> { ["routine"] = RigOccupancy.GuidingStepToken })
            : live.ClearCalibrationAsync(ct));

    /// <summary>#1364 item 5 — <c>GET /equipment/guider/history</c>: the guider's recent guide steps,
    /// default 400 points. The query name is the contract's snake-case <c>max_points</c>: without the
    /// explicit name minimal APIs bind only <c>?maxPoints=</c> and the documented one was ignored.</summary>
    internal static async Task<IResult> GetGuiderHistoryAsync([FromQuery(Name = "max_points")] int? maxPoints, IGuiderLiveService live, CancellationToken ct) =>
        Results.Ok(await live.GetHistoryAsync(maxPoints ?? 400, ct));

    /// <summary>A device command that the device can refuse for the state it is in: a 409 with the cause in `detail`, not a
    /// 500. A declared refusal passes, so it keeps its `reason` (ADR 0022). A disposed service is the daemon shutting down
    /// and stays a 5xx.</summary>
    internal static async Task<IResult> StateConflictAs409Async(Func<Task<IResult>> command) {
        try {
            return await command();
        } catch (InvalidOperationException ex) when (ex is not (ObjectDisposedException or RefusalException)) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    /// <summary>A device command that takes a value: out of range is the caller's mistake (400). A device that is not
    /// connected is refused by its service (ADR 0022).</summary>
    internal static async Task<IResult> CommandWithValueAsync(Func<Task<OperationAcceptedDto>> command) {
        try {
            return Results.Accepted(value: await command());
        } catch (ArgumentOutOfRangeException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        }
    }

    /// <summary>Documents that the only 409 of a device command is the declared refusal of a device that is not connected
    /// (ADR 0022).</summary>
    private static RouteHandlerBuilder RefusedWhenNotConnected(this RouteHandlerBuilder route, RefusalCause cause) => route
        .ProducesProblem(StatusCodes.Status409Conflict)
        .WithDescription($"The 409 problem carries the `reason` `{cause.Token}` (ADR 0022).");

    /// <summary>#1663 — GET /equipment/camera: the camera status with the heater paired by serial
    /// (<see cref="DewHeaterPairing"/>). A switch-list failure leaves the field null; it never fails the status.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The heater is an optional extra on the camera status; a switch-list read failure must never turn the status into a 500. Log-and-recover boundary.")]
    internal static async Task<CameraDto?> GetCameraWithHeaterAsync(ICameraService camera, ISwitchService switches, CancellationToken ct) {
        var dto = await camera.GetAsync(ct).ConfigureAwait(false);
        if (dto is not { State: EquipmentConnectionState.Connected }) {
            return dto;
        }
        try {
            var heater = DewHeaterPairing.Find(dto.DeviceId, await switches.GetAllAsync(ct).ConfigureAwait(false));
            return heater is { } h ? dto with { DewHeater = new DewHeaterDto(h.Device.DeviceId, h.Port.Id) } : dto;
        } catch (Exception) when (!ct.IsCancellationRequested) {
            return dto;
        }
    }

    /// <summary>#1450 — POST /equipment/camera/exposure: refused when there is nowhere to save the frame (the
    /// store drive is not mounted, or the disk is full under an abort/pause policy), the same refusal as
    /// sequence start; <c>no-camera</c>, <c>camera-busy</c> or <c>frame-catalog-unavailable</c> (#1847) from the camera service. Before this Take One got a 202, the capture was dropped in the background and the
    /// client waited out exposure + 20 s for a frame that was never taken.</summary>
    internal static async Task<IResult> StartExposureAsync(ExposureRequestDto request, string? key, ICameraService svc, CancellationToken ct) {
        if (svc.StoreRefusal() is { } noStore) {
            throw noStore;
        }
        try {
            return Results.Accepted(value: await svc.StartExposureAsync(request, key, ct));
        } catch (ArgumentOutOfRangeException ex) {
            // A gain, offset, binning or exposure the camera cannot take is a bad request, not a 500.
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        }
    }

    /// <summary>#1298 — POST /equipment/filterwheel/installed: the user reports the filter now in
    /// the manual wheel. Refused as <c>not-manual-filter-wheel</c> when the selected wheel is not the manual one, and
    /// as a change is when it is not connected or has no filters; 400 for a slot it does not have.</summary>
    internal static async Task<IResult> ReportFilterInstalledAsync(FilterInstalledRequestDto request, FilterWheelRouter router, CancellationToken ct) {
        if (!router.ManualSelected) {
            throw new RefusalException(RefusalCatalog.NotManualFilterWheel,
                "The selected filter wheel moves its own filters; /installed is for the manual filter wheel.");
        }
        try {
            await router.Manual.ReportInstalledAsync(request.Position, ct);
            return Results.NoContent();
        } catch (ArgumentOutOfRangeException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        }
    }

    /// <summary>#1298 — POST /equipment/filterwheel/swap/cancel: drop a standing hand-swap prompt.
    /// Refused as <c>not-manual-filter-wheel</c> when the selected wheel is not the manual one.</summary>
    internal static async Task<IResult> CancelManualSwapAsync(FilterWheelRouter router, CancellationToken ct) {
        if (!router.ManualSelected) {
            throw new RefusalException(RefusalCatalog.NotManualFilterWheel,
                "The selected filter wheel moves its own filters; there is no hand swap to cancel.");
        }
        await router.Manual.CancelPendingAsync(ct);
        return Results.NoContent();
    }

    public static IEndpointRouteBuilder MapEquipmentEndpoints(this IEndpointRouteBuilder app) {
        var equipment = app.MapGroup("/api/v1/equipment").WithTags("Equipment");
        // §58.12 — any explicit equipment COMMAND (connect, slew, park, cooler,
        // Stop Mount, ...) is the user back at the rig: a pending
        // unattended-shutdown countdown starts again. GETs are excluded on purpose — WILMA's
        // background status polling must never masquerade as attention.
        equipment.AddEndpointFilter(async (ctx, next) => {
            if (!HttpMethods.IsGet(ctx.HttpContext.Request.Method)) {
                ctx.HttpContext.RequestServices.GetService<UnattendedShutdownService>()
                    ?.NotifyUserActivity("equipment." + ctx.HttpContext.Request.Method);
            }
            return await next(ctx);
        });

        // Discovery (shared across device types) — already functional via
        // AlpacaEquipmentDiscoveryService since Phase 6.
        // ?bridge=host[:port] also asks the AlpacaBridge at that address (the wizard's typed one, before a profile
        // holds it); without it the active profile's address is asked, if it has one.
        equipment.MapGet("/discover/{type}", async (string type, bool? forceRefresh, string? bridge, IEquipmentDiscoveryService svc, CancellationToken ct) => {
            if (!Enum.TryParse<DeviceType>(type, ignoreCase: true, out var deviceType)) {
                return Results.Problem(
                    type: "https://openastro.net/errors/unknown-device-type",
                    title: "Unknown device type",
                    statusCode: StatusCodes.Status400BadRequest,
                    detail: $"'{type}' is not a recognized device type. See §10.6 for the list.");
            }
            if (deviceType == DeviceType.Guider) {
                // Not an Alpaca device — the discovery service throws for it, which
                // surfaced as a bare 500 to the wizard. Answer with the actual guidance.
                return Results.Problem(
                    type: "https://openastro.net/errors/not-discoverable",
                    title: "Guider is not Alpaca-discoverable",
                    statusCode: StatusCodes.Status400BadRequest,
                    detail: "The guider connects over JSON-RPC at a host:port (profile phd2 " +
                            "settings), not through Alpaca discovery. Configure the connection AND " +
                            "the guider's own equipment (guide camera, mount, rotator, dark library) " +
                            "in the wizard's Guider step or Settings → Guider — the daemon's web " +
                            "portal is not needed. Its Alpaca devices can be found via " +
                            "POST /equipment/guider/discover.");
            }
            bridge = string.IsNullOrWhiteSpace(bridge) ? null : bridge.Trim();
            if (AlpacaBridgeAddress.Error(bridge) is { } badBridge) {
                return Results.Problem(detail: badBridge, statusCode: StatusCodes.Status400BadRequest);
            }
            var devices = await svc.DiscoverAsync(deviceType, forceRefresh ?? false, bridge, ct);
            return Results.Ok(devices);
        });

        equipment.MapGet("/remembered", GetRememberedAsync)
            .Produces<RememberedEquipmentDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status500InternalServerError)
            .WithName("GetRememberedEquipment")
            .WithSummary("The devices the active profile remembers, also the ones that are switched off. A list that cannot be read is a 500, never an empty list.");

        // A device's driver and SDK versions (Simple Mode's device windows).
        // The guider's camera: its Alpaca pick lives in the guider settings, not the equipment selections.
        equipment.MapGet("/driver/guidecamera", GetGuideCameraDriverAsync)
            .Produces<DeviceDriverDto>(StatusCodes.Status200OK)
            .WithName("GetGuideCameraDriver")
            .WithSummary("The guide camera's name, driver, SDK and firmware versions.");
        // Switches are many at once (one per power box): each is asked by its id.
        equipment.MapGet("/driver/switch/{id}", GetSwitchDriverAsync)
            .Produces<DeviceDriverDto>(StatusCodes.Status200OK)
            .WithName("GetSwitchDriver")
            .WithSummary("A switch device's driver, SDK and firmware versions, by its id.");
        equipment.MapGet("/driver/{type}", GetDeviceDriverAsync)
            .Produces<DeviceDriverDto>(StatusCodes.Status200OK)
            .WithName("GetDeviceDriver")
            .WithSummary("The selected device's driver, SDK and firmware versions.");

        // #1580 — first-time setup of a fresh AlpacaBridge: catalog, attached cameras, add device.
        equipment.MapAlpacaBridgeSetup();

        // ─── Camera ───
        var camera = equipment.MapGroup("/camera");
        camera.MapGet("", async (ICameraService svc, ISwitchService switches, CancellationToken ct) => {
            var dto = await GetCameraWithHeaterAsync(svc, switches, ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        // The guider's camera is refused as the main camera while the guider is connected (409
        // `guide-camera-in-use`): two clients on one sensor break guiding. `?force=true` overrides for the
        // user who knows (the guider is about to be disconnected, or the match is a false positive).
        camera.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key,
                bool? force, ICameraService svc, IEquipmentSelectionStore selectionStore, IGuiderService guider, IProfileStore profiles, CancellationToken ct) =>
            await ConnectCameraAsync(request, key, force, svc, selectionStore, guider, profiles, ct))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("The 409 problem carries the `reason` `guide-camera-in-use` (ADR 0022): the device is the connected guider's own camera. `force=true` connects it all the same.");
        camera.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, ICameraService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        camera.MapPost("/exposure", async ([FromBody] ExposureRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ICameraService svc, CancellationToken ct) =>
            await StartExposureAsync(request, key, svc, ct))
            .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `storage-unavailable`, `storage-full` (with `free_gb`), `no-camera`, `camera-busy` or `frame-catalog-unavailable`.")
            .Produces<ExposureResponseDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict);
        camera.MapPost("/exposure/abort", async (ICameraService svc, CancellationToken ct) => {
            await svc.AbortExposureAsync(ct); return Results.Accepted();
        })
            .Produces(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.NoCamera);
        camera.MapPost("/cooler", async ([FromBody] CameraCoolerRequestDto request, ICameraService svc, CancellationToken ct) =>
            // Capability gates (no cooler / no TEC set-point) + device write
            // failures map to a clean 409 with the reason — never a 500, which
            // would bypass CORS and read in browsers as a network error.
            await StateConflictAs409Async(async () => {
                await svc.SetCoolerAsync(request.Enabled, request.TargetTemperatureC, ct);
                return Results.Accepted();
            }))
            .Produces(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no camera connected the 409 problem carries the `reason` `no-camera` (ADR 0022). A camera that cannot do it is a 409 without one.");
        // §25.5.5 — readout-mode selection (index into caps.readout_modes, driver order).
        camera.MapPost("/readoutmode", async ([FromBody] CameraReadoutModeRequestDto request, ICameraService svc, CancellationToken ct) => {
            try {
                await svc.SetReadoutModeAsync(request.ModeIndex, ct);
                return Results.Accepted();
            } catch (System.ArgumentOutOfRangeException ex) {
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
            } catch (System.InvalidOperationException ex) when (ex is not RefusalException) {
                // The camera reports no readout modes. Not StateConflictAs409Async: a disconnect in the middle of
                // the call disposes the client the service reads from, and that is a 409 too, not a fault of the daemon.
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
            }
        })
            .Produces(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no camera connected the 409 problem carries the `reason` `no-camera` (ADR 0022). A camera without readout modes is a 409 without one.");
        // §64 Live View — short-exposure framing/focus loop (no catalog write).
        camera.MapPost("/liveview/start", async ([FromBody] LiveViewStartRequestDto request, ICameraService svc, CancellationToken ct) => {
            try {
                await svc.StartLiveViewAsync(request, ct);
                return Results.Accepted();
            } catch (ArgumentException ex) {
                // Invalid exposure/binning request.
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
            } catch (InvalidOperationException ex) when (ex is not RefusalException) {
                // Already running, or an incompatible (tri-colour) sensor. Or, as for the readout mode, a disconnect
                // that disposes the client while the service reads the sensor type.
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
            }
        })
            .Produces(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no camera connected the 409 problem carries the `reason` `no-camera` (ADR 0022). A Live View that runs already, or a camera that cannot do it, is a 409 without one.");
        camera.MapPost("/liveview/stop", async (ICameraService svc) => {
            // 204, not 202: StopLiveViewAsync awaits the loop fully draining before returning, so the
            // stop is confirmed complete by the time this responds (unlike /start, which is async).
            // No ct: a stop is unconditional and never honors cancellation. It can take up to the
            // exposure cap (LiveViewMaxExposureSec, 15 s) + readout while an in-flight, non-cancellable
            // ImageArray download finishes — clients should allow a ~30 s timeout on this call.
            await svc.StopLiveViewAsync();
            return Results.NoContent();
        });
        camera.MapGet("/liveview", (ICameraService svc) => Results.Ok(svc.GetLiveViewStatus()));
        camera.MapGet("/liveview/frame", (ICameraService svc, HttpContext http) => {
            var frame = svc.GetLiveViewFrame();
            if (frame is null) {
                return Results.NoContent();
            }
            // Live frames are ephemeral — never let a proxy/client cache one and serve it stale.
            http.Response.Headers.CacheControl = "no-store";
            // Expose the frame's sequence + session so a poller can change-detect in a single request
            // (no separate GET /liveview round-trip). A changed X-Live-Session means a new session
            // (FrameSeq restarts at 1), so the poller treats it as new rather than a seq regression.
            http.Response.Headers["X-Frame-Seq"] =
                frame.Value.Seq.ToString(System.Globalization.CultureInfo.InvariantCulture);
            http.Response.Headers["X-Live-Session"] =
                frame.Value.SessionId.ToString(System.Globalization.CultureInfo.InvariantCulture);
            return Results.Bytes(frame.Value.Jpeg, "image/jpeg");
        });
        camera.MapLiveStackEndpoints();
        camera.MapSessionLiveStackEndpoints();

        // ─── Telescope ───
        var telescope = equipment.MapGroup("/telescope");
        telescope.MapGet("", async (ITelescopeService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        telescope.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ITelescopeService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        telescope.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, ITelescopeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        telescope.MapPost("/slew", ([FromBody] SlewRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ITelescopeService svc, IPolarAlignService polarAlign, CancellationToken ct) =>
                SlewAsync(request, key, svc, ct, polarAlign))
            .WithDescription("Without `epoch`, the coordinates of a GoTo are in JNOW, and those of a sync (`sync: true`) are in the frame the mount reports " +
                "(`runtime.mount_epoch`) and go to it unchanged. `epoch` says otherwise: `J2000` or `JNOW`; any other value is a 400. The rig puts a GoTo, " +
                "and a sync that names its epoch, in the frame the mount reports. While that frame cannot be read, the 409 problem carries the `reason` " +
                "`mount-frame-unknown` (ADR 0022), and nothing is sent.")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict); // run_in_progress (a slew during a run that was neither a sync nor forced), mount_held (#2140), or the below-horizon-limit, above-clearance-limit, counterweight-limit, polar-align-moving-mount or mount-frame-unknown Refusal
        // Park's body (an optional Reason) is nullable so a bodyless POST works — the panel's
        // Park button sends no body, and a required [FromBody] would 400/415 it (the bug where
        // "Park does nothing"). Reason defaults to null when absent.
        // #2066 — Park and Home are the polar-align-moving-mount Refusal while Polar Align runs (it holds the mount).
        telescope.MapPost("/park", ([FromBody] ParkRequestDto? request, [FromHeader(Name = "Idempotency-Key")] string? key, ITelescopeService svc, CancellationToken ct) =>
            TelescopeParkAsync(request, key, svc, ct))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict); // run_in_progress, mount_held (#2140), or the mount-position-unverified or polar-align-moving-mount Refusal
        telescope.MapPost("/unpark", async ([FromHeader(Name = "Idempotency-Key")] string? key, ITelescopeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.UnparkAsync(key, ct)));
        telescope.MapPost("/home", ([FromHeader(Name = "Idempotency-Key")] string? key, ITelescopeService svc, CancellationToken ct) =>
            TelescopeFindHomeAsync(key, svc, ct))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict); // run_in_progress, mount_held, mount_parked (#2140), or the mount-position-unverified or polar-align-moving-mount Refusal
        // #2070 — the user says the mount is physically at Home: a position left unverified by a power loss is trusted again.
        telescope.MapPost("/confirm-home", (ITelescopeService svc, CancellationToken ct) => ConfirmHomeAsync(svc, ct))
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithName("ConfirmTelescopeHome")
            .WithSummary("Confirm the mount is physically at Home, so an unverified position (after a power loss) is trusted again. 409 when the mount is not connected or does not report AtHome.");
        // #2173 — clear an unverified position with a plate solve (no motion), and the one-tap Sync after a mismatch.
        telescope.MapGet("/verify-position-by-solve", async (IPoseSolveCheckService svc, CancellationToken ct) =>
                Results.Ok(await svc.AvailabilityAsync(ct)))
            .Produces<PoseSolveAvailabilityDto>(StatusCodes.Status200OK)
            .WithName("GetVerifyPositionBySolve")
            .WithSummary("Whether the plate-solve check of an unverified mount position can run now, and with which camera.");
        telescope.MapPost("/verify-position-by-solve", (IPoseSolveCheckService svc, CancellationToken ct) => VerifyPositionBySolveAsync(svc, ct))
            .Produces<PoseSolveCheckResultDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("VerifyPositionBySolve")
            .WithDescription("Sends the mount no motion. A 409 or 422 problem carries a stable `reason` (ADR 0022): `mount-not-connected`, `pose-check-not-needed`, `no-camera`, `camera-busy`, `gate-stuck`, `storage-unavailable`, `optics-not-set` (with `missing`), `solver-not-set` and `capture-settings-unsupported`.")
            .WithSummary("Check an unverified mount position with one plate solve; trusts it again when the sky and the pier side agree, or offers one Sync.");
        telescope.MapPost("/verify-position-by-solve/sync", ([FromBody] PoseSolveSyncRequestDto? request, IPoseSolveCheckService svc, ITelescopeService mount, IPolarAlignService polarAlign, CancellationToken ct) =>
                SyncPositionBySolveAsync(request, svc, mount, polarAlign, ct))
            .Accepts<PoseSolveSyncRequestDto>("application/json")
            .Produces<PoseSolveCheckResultDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("SyncPositionBySolve")
            .WithDescription("The user's one tap after a `mismatch`: solve, Sync (the existing Sync and its guards), re-read and solve again; trusts the position only when both agree. Besides the check's reasons: `pose-sync-not-offered` and `polar-align-moving-mount`.")
            .WithSummary("Sync the mount to the sky after a plate-solve mismatch, then verify it with a second solve.");
        telescope.MapPost("/abort", async (ITelescopeService svc, ISequencerService sequencer, CancellationToken ct) => {
            // §57.4 steps 1+2 — device abort, then an UNCONDITIONAL sequence pause (even when the
            // abort throws); the ordering contract lives in MountStopHandler where tests pin it.
            await MountStopHandler.ExecuteAsync(
                () => svc.AbortSlewAsync(ct),
                () => sequencer.HoldRunsAfterMountStopAsync(CancellationToken.None),
                svc.HoldPlanMovesWhileRunsAreTold);
            return Results.Accepted();
        });
        // Manual nudge (direction pad): start (rate != 0) / stop (rate 0) one axis. /abort halts all axes.
        telescope.MapPost("/moveaxis", async ([FromBody] MoveAxisRequestDto request, ITelescopeService svc, IPolarAlignService polarAlign, CancellationToken ct) =>
            await MoveAxisAsync(request, svc, ct, polarAlign))
            .Produces(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict); // not connected, a rate the mount cannot run, or the polar-align-moving-mount Refusal
        telescope.MapPost("/tracking", async ([FromBody] TelescopeTrackingRequestDto request, ITelescopeService svc, CancellationToken ct) => {
            await svc.SetTrackingAsync(request.Enabled, ct); return Results.Accepted();
        });
        telescope.MapPost("/trackingrate", async ([FromBody] TelescopeTrackingRateRequestDto request, ITelescopeService svc, CancellationToken ct) =>
            await SetTrackingRateAsync(request, svc, ct));

        // ─── Focuser ───
        var focuser = equipment.MapGroup("/focuser");
        focuser.MapGet("", async (IFocuserService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        focuser.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        focuser.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        focuser.MapPost("/move", async ([FromBody] FocuserMoveRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, CancellationToken ct) =>
            await CommandWithValueAsync(() => svc.MoveAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .RefusedWhenNotConnected(RefusalCatalog.FocuserNotConnected);
        focuser.MapPost("/halt", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.HaltAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.FocuserNotConnected)
            .WithDescription("The 409 problem carries the `reason` `focuser-not-connected`, or `focuser-cannot-stop` when the driver has no stop (ADR 0022).");
        focuser.MapPost("/setzero", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, CancellationToken ct) =>
            await StateConflictAs409Async(async () => Results.Accepted(value: await svc.SetZeroAsync(key, ct))))
            .WithName("SetFocuserZero").WithSummary("Make where the focuser is now 0 (the driver's SetZero action); it doesn't move.")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no focuser connected the 409 problem carries the `reason` `focuser-not-connected` (ADR 0022). An action the driver does not offer, or a focuser that moves or calibrates, is a 409 without one.");
        focuser.MapPost("/calibrate", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, CancellationToken ct) =>
            await StateConflictAs409Async(async () => Results.Accepted(value: await svc.CalibrateAsync(key, ct))))
            .WithName("CalibrateFocuser").WithSummary("Start the driver's travel calibration (it runs to both stops).")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no focuser connected the 409 problem carries the `reason` `focuser-not-connected` (ADR 0022). An action the driver does not offer, or a focuser that moves or calibrates, is a 409 without one.");
        focuser.MapPost("/calibrate/abort", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFocuserService svc, CancellationToken ct) =>
            await StateConflictAs409Async(async () => Results.Accepted(value: await svc.AbortCalibrationAsync(key, ct))))
            .WithName("AbortFocuserCalibration").WithSummary("Stop a travel calibration.")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no focuser connected the 409 problem carries the `reason` `focuser-not-connected` (ADR 0022). A driver without a calibration is a 409 without one.");
        // §59 — run one autofocus V-curve sweep with the profile's §37.11 settings, as a
        // §65.5 background job (a sweep is minutes of focuser moves + probe exposures — far too
        // long for a request). Returns 202 + the job; poll GET /api/v1/jobs/{id} for state, and
        // a failed sweep (unusable fit, starless probes, focuser fault) surfaces as a Failed job
        // with the reason in error_message. One sweep runs at a time (the service serializes;
        // a queued second job simply waits its turn).
        focuser.MapPost("/autofocus", (
                OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor autofocus,
                IBatchJobService jobs,
                IProfileStore profiles,
                AutofocusRunTracker tracker,
                IBahtinovFocusService bahtinov,
                FilterOffsetCalibrationService offsets,
                GuideDarksService darks) => RunAutofocus(autofocus, jobs, profiles, tracker, bahtinov, offsets, darks))
            .Produces<BatchJobDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `offset-calibration-active` while a focus offset calibration runs, `bahtinov-focus-active` while the Bahtinov readout runs, or `another-routine-running` (with `routine` `guide_darks`) while guide darks are built through an off-axis guider.")
            .WithName("RunAutofocus");

        // ─── FilterWheel ───
        var filterwheel = equipment.MapGroup("/filterwheel");
        filterwheel.MapGet("", async (IFilterWheelService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        filterwheel.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IFilterWheelService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        filterwheel.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFilterWheelService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        // An out-of-range slot is the caller's mistake (400), and a wheel that is not connected
        // (or a manual one with no filters) a refusal (409).
        filterwheel.MapPost("/change", ([FromBody] FilterChangeRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IFilterWheelService svc, CancellationToken ct) =>
            CommandWithValueAsync(() => svc.ChangeFilterAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `filter-wheel-not-connected`, or `manual-wheel-no-filters` when the manual filter wheel has no filters.");
        // #1298 — manual filter wheel: the user reports the filter now in the train (completes a
        // pending hand swap to it), or drops a standing swap prompt. 409 when the selected wheel
        // is not the manual one.
        filterwheel.MapPost("/installed", ([FromBody] FilterInstalledRequestDto request, FilterWheelRouter router, CancellationToken ct) =>
            ReportFilterInstalledAsync(request, router, ct))
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `not-manual-filter-wheel` when the manual filter wheel is not the selected one, `filter-wheel-not-connected` or `manual-wheel-no-filters`.");
        filterwheel.MapPost("/swap/cancel", (FilterWheelRouter router, CancellationToken ct) =>
            CancelManualSwapAsync(router, ct))
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("The 409 problem carries the `reason` `not-manual-filter-wheel` (ADR 0022).");
        // #1675 — calibrate each filter's focus offset as a background job; the results wait on the daemon
        // for Save or Discard.
        MapOffsetCalibration(filterwheel);

        // ─── Rotator ───
        var rotator = equipment.MapGroup("/rotator");
        rotator.MapGet("", async (IRotatorService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        rotator.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IRotatorService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        rotator.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IRotatorService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        rotator.MapPost("/move", async ([FromBody] RotatorMoveRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IRotatorService svc, CancellationToken ct) =>
            await CommandWithValueAsync(() => svc.MoveAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `rotator-not-connected`, or on a profile with rotator limits `rotator-out-of-range` (with `target_deg`, `min_deg` and `max_deg`) or `rotator-angle-unreadable`.");
        rotator.MapPost("/reverse", async ([FromBody] RotatorReverseRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IRotatorService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.SetReverseAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.RotatorNotConnected);
        rotator.MapPost("/sync", async ([FromBody] RotatorSyncRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IRotatorService svc, CancellationToken ct) =>
            await CommandWithValueAsync(() => svc.SyncAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .RefusedWhenNotConnected(RefusalCatalog.RotatorNotConnected);
        rotator.MapPost("/halt", async ([FromHeader(Name = "Idempotency-Key")] string? key, IRotatorService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.HaltAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.RotatorNotConnected);

        // ─── Dome ───
        var dome = equipment.MapGroup("/dome");
        dome.MapGet("", async (IDomeService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        dome.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        dome.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        dome.MapPost("/slew", async ([FromBody] DomeSlewRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            await CommandWithValueAsync(() => svc.SlewAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        // #1689 — turn "the dome follows the mount" on or off. 409 with the reason when it cannot (no dome,
        // no settable azimuth, no geometry); 200 with the resulting state otherwise.
        dome.MapPost("/follow", async ([FromBody] DomeFollowRequestDto request, IDomeService svc, CancellationToken ct) =>
            await StateConflictAs409Async(async () => Results.Ok(new DomeFollowRequestDto(await svc.SetFollowingAsync(request.Enabled, ct)))))
            .Produces<DomeFollowRequestDto>()
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("With no dome connected the 409 problem carries the `reason` `dome-not-connected` (ADR 0022). A dome that cannot follow is a 409 without one.");
        dome.MapPost("/park", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.ParkAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        // §25.5.5 — the remaining dome motions (caps for all four already ride DomeCapabilitiesDto,
        // so the client gates each button on its cap). Same 202 + validation/connection mapping as Slew.
        dome.MapPost("/findhome", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.FindHomeAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        dome.MapPost("/abort", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.AbortSlewAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        dome.MapPost("/setpark", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.SetParkAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        dome.MapPost("/sync", async ([FromBody] DomeSlewRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            await CommandWithValueAsync(() => svc.SyncToAzimuthAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        dome.MapPost("/shutter/open", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.OpenShutterAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);
        dome.MapPost("/shutter/close", async ([FromHeader(Name = "Idempotency-Key")] string? key, IDomeService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.CloseShutterAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.DomeNotConnected);

        // ─── Switch (multi-instance, addressed by Alpaca device number — the {n}) ───
        var sw = equipment.MapGroup("/switch");
        // List every connected/known switch ([] when none).
        sw.MapGet("", async (ISwitchService svc, CancellationToken ct) =>
            Results.Ok(await svc.GetAllAsync(ct)));
        // One switch by its Alpaca UniqueId (404 when not present). Device NUMBERS can repeat across
        // hosts (two hubs, both device 0), so the id — globally unique — is the address. Ids are
        // URL-encoded by the client; ASP.NET decodes the route value.
        sw.MapGet("/{id}", async (string id, ISwitchService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(id, ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        // Connect an ADDITIONAL switch (no longer evicts the others). The device's UniqueId
        // (in the body's DiscoveredDeviceDto) becomes its address.
        sw.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISwitchService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        // Disconnect is idempotent (like every device's disconnect): an unknown/already-disconnected
        // device id is a no-op 202, not a 404.
        sw.MapPost("/{id}/disconnect", async (string id, [FromHeader(Name = "Idempotency-Key")] string? key, ISwitchService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(id, key, ct)));
        // Reconnect a KNOWN (disconnected / errored) switch by id — the card's Connect button. The
        // SwitchDto carries no host/port, so the client can't rebuild a /connect body; the daemon
        // still holds the discovery record. 404 when the id is unknown (removed, or never connected
        // this session): the client then falls back to Add switch. Idempotent when already live.
        sw.MapPost("/{id}/connect", (string id, [FromHeader(Name = "Idempotency-Key")] string? key, ISwitchService svc, CancellationToken ct) =>
            ConnectSwitchAsync(id, key, svc, ct));
        // Remove a stuck/dead switch from the known list AND its remembered auto-connect entry —
        // the stuck-device escape hatch. A live (Connecting/Connected) switch is refused (409):
        // disconnect first, so a removal on live hardware is always an explicit two-step. Unknown
        // id → 404 (idempotent clients treat it as already-gone).
        sw.MapDelete("/{id}", (string id, ISwitchService svc, IEquipmentSelectionStore selectionStore,
                Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) =>
            RemoveSwitchAsync(id, svc, selectionStore, logger, ct));
        // A write needs a live switch, so the errors map (per the file's convention): an out-of-range
        // PortId → 400; no connected switch at {id} (unknown id or not Connected) → 409 Conflict —
        // instead of an opaque 500.
        sw.MapPost("/{id}/value", async (string id, [FromBody] SwitchValueRequestDto request, ISwitchService svc, CancellationToken ct) => {
            try {
                await svc.SetValueAsync(id, request, ct);
                return Results.Accepted();
            } catch (System.ArgumentException ex) {
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
            } catch (System.InvalidOperationException ex) {
                return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
            }
        });

        // ─── ObservingConditions ───
        var oc = equipment.MapGroup("/observingconditions");
        oc.MapGet("", async (IObservingConditionsService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        oc.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IObservingConditionsService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        oc.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IObservingConditionsService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));

        // ─── SafetyMonitor ───
        var safety = equipment.MapGroup("/safetymonitor");
        safety.MapGet("", async (ISafetyMonitorService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        safety.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISafetyMonitorService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        safety.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, ISafetyMonitorService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));

        // ─── FlatDevice ───
        var flat = equipment.MapGroup("/flatdevice");
        flat.MapGet("", async (IFlatDeviceService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        flat.MapPost("/connect", async ([FromBody] ConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IFlatDeviceService svc, IEquipmentSelectionStore selectionStore, CancellationToken ct) =>
            await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct));
        flat.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFlatDeviceService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        flat.MapPost("/apply", async ([FromBody] FlatPanelRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IFlatDeviceService svc, CancellationToken ct) =>
            await CommandWithValueAsync(() => svc.ApplyFlatPanelAsync(request, key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .RefusedWhenNotConnected(RefusalCatalog.FlatPanelNotConnected);
        flat.MapPost("/halt", async ([FromHeader(Name = "Idempotency-Key")] string? key, IFlatDeviceService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.HaltCoverAsync(key, ct)))
            .WithName("HaltFlatPanelCover").WithSummary("Stop the cover where it is.")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .RefusedWhenNotConnected(RefusalCatalog.FlatPanelNotConnected)
            .WithDescription("The 409 problem carries the `reason` `flat-panel-not-connected`, or `flat-cover-cannot-stop` when the driver has no stop (ADR 0022).");

        // ─── Guider (PHD2) ───
        var guider = equipment.MapGroup("/guider");
        guider.MapGet("", async (IGuiderService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(ct); return dto is null ? Results.NotFound() : Results.Ok(dto);
        });
        guider.MapPost("/connect", async ([FromBody] GuiderConnectRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.ConnectAsync(request, key, ct)));
        guider.MapPost("/disconnect", async ([FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DisconnectAsync(key, ct)));
        guider.MapPost("/start", async ([FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.StartGuidingAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("While the Checklist's Guiding step runs, the 409 problem carries the `reason` `another-routine-running` with the `routine` `guiding_step` (ADR 0022).")
            .WithName("StartGuiding");
        guider.MapPost("/stop", async ([FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.StopGuidingAsync(key, ct)));
        guider.MapPost("/dither", async (double pixels, [FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.DitherAsync(pixels, key, ct)));
        // #1311 — polar alignment residuals measured from guiding, newest first; ?sessionId= narrows
        // to one imaging session (the library's session header), ?limit= caps the rows (default 20).
        guider.MapGet("/pa-residuals", ListPaResidualsAsync)
            .Produces<IReadOnlyList<PaResidualDto>>(StatusCodes.Status200OK)
            .WithName("ListPaResiduals");

        // Guide-camera focus loop (Setup → Smart Focus): frames borrowed through the guider, measured here.
        // start: 202; 400 bad exposure/binning; 409 not connected / guiding / polar aligning / already running.
        // stop: 204 once the in-flight frame has drained. status + the latest rendered frame (204 until one).
        guider.MapPost("/focus/start", ([FromBody] GuideFocusStartRequestDto request, IGuideFocusService focus, FilterOffsetCalibrationService offsets, CancellationToken ct) =>
            StartGuideFocusAsync(request, focus, offsets, ct))
            .Produces(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("While a focus offset calibration runs, the 409 problem carries the `reason` `offset-calibration-active`, while guide darks are built `another-routine-running` (ADR 0022).")
            .WithName("StartGuideFocus");
        guider.MapPost("/focus/stop", async (IGuideFocusService focus) => {
            await focus.StopAsync();
            return Results.NoContent();
        })
            .Produces(StatusCodes.Status204NoContent)
            .WithName("StopGuideFocus");
        guider.MapGet("/focus", (IGuideFocusService focus) => Results.Ok(focus.GetStatus()))
            .Produces<GuideFocusStatusDto>(StatusCodes.Status200OK)
            .WithName("GetGuideFocus");
        guider.MapGet("/focus/frame", (IGuideFocusService focus, HttpContext http) => {
            var frame = focus.GetFrame();
            if (frame is null) {
                return Results.NoContent();
            }
            http.Response.Headers.CacheControl = "no-store";
            http.Response.Headers["X-Frame-Seq"] = frame.Value.Seq.ToString(System.Globalization.CultureInfo.InvariantCulture);
            return Results.Bytes(frame.Value.Jpeg, "image/jpeg");
        })
            .Produces(StatusCodes.Status200OK, contentType: "image/jpeg")
            .Produces(StatusCodes.Status204NoContent)
            .WithName("GetGuideFocusFrame");

        // #1364 — the live guide-camera view: what the guider sees and holds, its picture, and the
        // star pick. The status is always 200 (Connected false when no guider); the frame is 204 until
        // the guider has one (and when its fetch fails or takes over 5 s). Loop/stop/select/deselect:
        // 409 when no guider is connected (InvalidOperationException), 400 for a negative or non-finite
        // position or one outside the frame the guider reports, 422 when the guider refuses
        // (GuiderRpcException: no image yet, no star near the tap, could not connect its equipment).
        guider.MapGet("/live", async (IGuiderLiveService live, CancellationToken ct) => Results.Ok(await live.GetAsync(ct)))
            .Produces<GuiderLiveDto>(StatusCodes.Status200OK)
            .WithName("GetGuiderLive")
            .WithSummary("The live guide-camera view: guider state, frame size, locked star, search box, SNR, multi-star, stars.");
        guider.MapGet("/live/frame", async (IGuiderLiveService live, HttpContext http, CancellationToken ct) => {
            var jpeg = await live.GetFrameJpegAsync(ct);
            if (jpeg is null) {
                return Results.NoContent();
            }
            http.Response.Headers.CacheControl = "no-store";
            return Results.Bytes(jpeg, "image/jpeg");
        })
            .Produces(StatusCodes.Status200OK, contentType: "image/jpeg")
            .Produces(StatusCodes.Status204NoContent)
            .WithName("GetGuiderLiveFrame")
            .WithSummary("The guider's latest frame as JPEG (204 until it has one).");
        guider.MapPost("/live/loop", (IGuiderLiveService live, CancellationToken ct) => GuiderLiveActionAsync(() => live.LoopAsync(ct)))
            .Produces(StatusCodes.Status204NoContent).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("GuiderLiveLoop").WithSummary("Start looping guide exposures so the live view has a picture.");
        guider.MapPost("/live/stop", (IGuiderLiveService live, CancellationToken ct) => GuiderLiveActionAsync(() => live.StopAsync(ct)))
            .Produces(StatusCodes.Status204NoContent).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("GuiderLiveStop").WithSummary("Stop looping or guiding.");
        guider.MapPost("/live/select", ([FromBody] GuiderLiveSelectRequestDto request, IGuiderLiveService live, CancellationToken ct) =>
                GuiderLiveActionAsync(() => live.SelectStarAsync(request.X, request.Y, ct)))
            .Accepts<GuiderLiveSelectRequestDto>("application/json")
            .Produces(StatusCodes.Status204NoContent).ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("GuiderLiveSelectStar").WithSummary("Lock the guider on the star nearest (x, y) guide pixels.");
        guider.MapPost("/live/find_star", (IGuiderLiveService live, CancellationToken ct) => GuiderLiveResultAsync(() => live.FindStarAsync(ct)))
            .Produces<GuiderLiveLockDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("GuiderLiveFindStar").WithSummary("Let the guider pick its best star in the current frame (422 with its reason when there is no image or no usable star); answers the lock position.");
        guider.MapGet("/live/calibration", async (IGuiderLiveService live, CancellationToken ct) => Results.Ok(await live.GetCalibrationAsync(ct)))
            .Produces<GuiderCalibrationViewDto>(StatusCodes.Status200OK)
            .WithName("GetGuiderCalibrationView")
            .WithSummary("This session's calibration run (steps, outcome), the stored calibration and Ara's verdict.");
        guider.MapPost("/live/calibration/clear", ClearGuiderCalibrationAsync)
            .Produces(StatusCodes.Status204NoContent).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithDescription("While the Checklist's Guiding step runs, the 409 problem carries the `reason` `another-routine-running` with the `routine` `guiding_step` (ADR 0022).")
            .WithName("ClearGuiderCalibration").WithSummary("Drop the stored calibration; the next guide start calibrates again.");
        // #1364 item 5 — the guider's recent guide steps for a client that connects mid-session.
        guider.MapGet("/history", GetGuiderHistoryAsync)
            .Produces<GuiderHistoryDto>(StatusCodes.Status200OK)
            .WithName("GetGuiderHistory")
            .WithSummary("The guider's recent guide steps (oldest first, with ages) — max_points 1..400, default 400.");
        // #1364 item 3 — the guider's current settings beside the profile's guider-advanced block.
        guider.MapGet("/advanced", async (IGuiderLiveService live, CancellationToken ct) => Results.Ok(await live.GetAdvancedAsync(ct)))
            .Produces<GuiderAdvancedViewDto>(StatusCodes.Status200OK)
            .WithName("GetGuiderAdvanced")
            .WithSummary("The guider's current advanced settings and its guide algorithms per axis.");
        // #1364 item 4 — the Guiding Assistant (openastro-guider #83). Status is always 200 (Connected
        // false when no guider, or one that does not know the method). Start/stop answer the status
        // they leave the guider in; apply answers the names written. 409 no guider, 400 a duration or
        // selection out of range, 422 the guider refused (no star, not calibrated, already running…).
        guider.MapGet("/live/assistant", async (IGuiderLiveService live, CancellationToken ct) => Results.Ok(await live.GetGuidingAssistantAsync(ct)))
            .Produces<GuidingAssistantStatusDto>(StatusCodes.Status200OK)
            .WithName("GetGuidingAssistant")
            .WithSummary("The Guiding Assistant's state, drift / seeing / backlash figures and recommendations.");
        guider.MapPost("/live/assistant/start", ([FromBody] GuidingAssistantStartRequestDto request, IGuiderLiveService live, CancellationToken ct) =>
                GuiderLiveResultAsync(() => live.StartGuidingAssistantAsync(request.DurationSec, request.MeasureBacklash, ct)))
            .Produces<GuidingAssistantStatusDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("StartGuidingAssistant").WithSummary("Measure unguided drift, seeing and (optionally) Dec backlash for duration_sec (10–3600, default 120).");
        guider.MapPost("/live/assistant/stop", (IGuiderLiveService live, CancellationToken ct) => GuiderLiveResultAsync(() => live.StopGuidingAssistantAsync(ct)))
            .Produces<GuidingAssistantStatusDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("StopGuidingAssistant").WithSummary("End the measurement early; the figures so far stay readable.");
        guider.MapPost("/live/assistant/apply", ([FromBody] GuidingAssistantApplyRequestDto request, IGuiderLiveService live, CancellationToken ct) =>
                GuiderLiveResultAsync(async () => new GuidingAssistantApplyResultDto(await live.ApplyGuidingAssistantAsync(request.Which ?? Array.Empty<string>(), ct))))
            .Produces<GuidingAssistantApplyResultDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("ApplyGuidingAssistant").WithSummary("Write the chosen recommendations (exposure, min_move_ra, min_move_dec, dec_backlash, dec_guide_mode, dec_algorithm) to the guider's profile; dither_ra_only, Ara's own, turns on RA-only dither.");
        // The Checklist's Guiding step (2026-12-18): move to the tuning spot, calibrate, then the Guiding Assistant, run
        // by the daemon, which applies its results itself (Undo puts the earlier values back). Start needs the person's "Move the mount" (400 without it), 409 while it runs, while something else holds the mount or with no spot.
        guider.MapGet("/tuning", async (GuidingTuneService tune, CancellationToken ct) => Results.Ok(await tune.GetAsync(ct)))
            .Produces<GuidingTuneDto>(StatusCodes.Status200OK)
            .WithName("GetGuidingTune")
            .WithSummary("The Guiding step: its part, the tuning spot, tonight's calibration and the Guiding Assistant's last run.");
        guider.MapPost("/tuning/start", ([FromBody] GuidingTuneStartRequestDto request, GuidingTuneService tune, CancellationToken ct) =>
                GuiderLiveResultAsync(() => tune.StartAsync(request, ct)))
            .Accepts<GuidingTuneStartRequestDto>("application/json")
            .Produces<GuidingTuneDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithName("StartGuidingTune").WithSummary("Move the mount to the tuning spot (move_confirmed must be true), check the guide rate and binning, calibrate, then the Guiding Assistant (auto, always or skip), whose results are applied.");
        guider.MapPost("/tuning/stop", (GuidingTuneService tune) => GuiderLiveActionAsync(tune.StopAsync))
            .Produces(StatusCodes.Status204NoContent)
            .WithName("StopGuidingTune").WithSummary("Stop the Guiding step's part that runs; the mount stays where it is.");
        guider.MapPost("/tuning/undo", (GuidingTuneService tune, CancellationToken ct) => GuiderLiveResultAsync(() => tune.UndoAsync(ct)))
            .Produces<GuidingTuneDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status409Conflict)
            .WithName("UndoGuidingTune").WithSummary("Put back the guider settings the Guiding step's last auto-apply replaced, and send them to the guider.");
        // Guide darks: what exists and whether a build is needed, a build (with the cover closed by Ara or the cap
        // the person puts on: continue), stop, and the match question every guide binning/exposure switch asks.
        // #2321 — every dark library build is this one; darklibrary/build below starts it for an older app.
        guider.MapGet("/guide-darks", async (GuideDarksService darks, CancellationToken ct) => Results.Ok(await darks.GetAsync(ct)))
            .Produces<GuideDarksDto>(StatusCodes.Status200OK)
            .WithName("GetGuideDarks")
            .WithSummary("The guide darks Ara built per binning, whether any are missing, and the build's progress.");
        guider.MapGet("/guide-darks/match", async ([FromQuery] int binning, [FromQuery(Name = "exposure_ms")] int exposureMs,
                GuideDarksService darks, CancellationToken ct) => Results.Ok(await darks.MatchAsync(binning, exposureMs, ct)))
            .Produces<GuideDarksMatchDto>(StatusCodes.Status200OK)
            .WithName("MatchGuideDarks")
            .WithSummary("Are there guide darks for this binning and exposure on the guide camera, gain and cooler setpoint now?");
        guider.MapPost("/guide-darks/build", ([FromBody] GuideDarksBuildRequestDto? request,
                GuideDarksService darks, CancellationToken ct) => GuiderLiveResultAsync(() => darks.StartAsync(request, ct)))
            .Accepts<GuideDarksBuildRequestDto>(isOptional: true, "application/json")
            .Produces<GuideDarksDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status400BadRequest).ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("Without a body, or for each part left out, the build covers what Ara guides with. A 409 problem carries the `reason` `another-routine-running` (ADR 0022) while a routine uses the guide camera, the guider guides (`routine` `guiding`), a build runs (`routine` `guide_darks`) or Ara puts back what an earlier one changed (`routine` `guide_darks_put_back`), and `guide-binning-unknown` while the guider does not say the guide camera's binning.")
            .WithName("BuildGuideDarks").WithSummary("Build guide darks: Ara closes a cover it can close, else waits for the cap (continue).");
        guider.MapPost("/guide-darks/continue", (GuideDarksService darks) => GuiderLiveResultAsync(() => Task.FromResult(darks.Continue())))
            .Produces<GuideDarksDto>(StatusCodes.Status200OK).ProducesProblem(StatusCodes.Status409Conflict)
            .WithName("ContinueGuideDarks").WithSummary("The cap is on the guide scope: the guide dark build goes on.");
        guider.MapPost("/guide-darks/stop", (GuideDarksService darks) => GuiderLiveActionAsync(darks.StopAsync))
            .Produces(StatusCodes.Status204NoContent)
            .WithName("StopGuideDarks").WithSummary("Stop the guide dark build: the guider has the darks it had before, and a cover Ara closed is opened again.");
        guider.MapPost("/guide-darks/cap-off", (GuideScopeCap cap) => {
            cap.SaidOff();
            return Results.NoContent();
        })
            .Produces(StatusCodes.Status204NoContent)
            .WithName("GuideScopeCapIsOff").WithSummary("The person took the cap off the guide scope after the guide darks: Ara stops asking for it.");
        guider.MapPost("/live/deselect", (IGuiderLiveService live, CancellationToken ct) => GuiderLiveActionAsync(() => live.DeselectStarAsync(ct)))
            .Produces(StatusCodes.Status204NoContent).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("GuiderLiveDeselectStar").WithSummary("Drop the guider's selected star.");

        // §63.6 dark library: build (202, long-running ~minutes; WS reports guider.dark_library.started, then
        // §63.8 guider.dark_library.progress ticks during the build, then complete/failed) and a status read for
        // the wizard's "Build dark library" affordance.
        // #2321 — it is the guide darks' build, so its darks are on their record too.
        guider.MapPost("/darklibrary/build", async ([FromBody] BuildDarkLibraryRequestDto request,
                [FromHeader(Name = "Idempotency-Key")] string? key, IGuideDarkLibraryBuilder svc, CancellationToken ct) =>
            await BuildDarkLibraryAsync(request, key, svc, ct));
        // Always 200 with a {connected, status} envelope so a client polling to drive the build affordance can
        // tell "guider not connected" (connected:false) apart from a missing route (404).
        guider.MapGet("/darklibrary/status", async (IGuiderService svc, CancellationToken ct) => {
            var dto = await svc.GetCalibrationFilesStatusAsync(ct);
            return Results.Ok(new CalibrationFilesStatusResponseDto(Connected: dto is not null, Status: dto));
        });
        // #2502: Ara's own state. It does not ask the guider, which can be slow to answer.
        guider.MapGet("/calibrationbuild", CalibrationBuildAsked);
        // §63.6 defect map: build (202, long-running; WS guider.defect_map.started, §63.8
        // guider.defect_map.progress ticks, then complete/failed). Shares the
        // single calibration-build gate with the dark-library build; the status read above already covers the
        // defect-map fields, so there's no separate defect-map status endpoint.
        guider.MapPost("/defectmap/build", async ([FromBody] BuildDefectMapDarksRequestDto request,
                [FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            await BuildDefectMapDarksAsync(request, key, svc, ct));
        // §63.6 enable/disable the loaded calibration artifacts — synchronous (returns the updated status), not a
        // 202 build. Disconnected → 409; the daemon rejecting the toggle (e.g. enable with no camera) → 422.
        // §63.17 equipment choices: always 200 with a {connected, choices} envelope (same polling contract as
        // /darklibrary/status) so the client's equipment pickers can tell "guider not connected" from a
        // missing route.
        guider.MapGet("/choices", async (IGuiderService svc, CancellationToken ct) => {
            var dto = await svc.GetEquipmentChoicesAsync(ct);
            return Results.Ok(new GuiderEquipmentChoicesResponseDto(Connected: dto is not null, Choices: dto));
        });
        // §63.20 pixel-size autofill for the setup wizard: read the guide camera's sensor pixel size
        // straight from its Alpaca driver via the daemon. Always 200 with a {connected, pixel_size}
        // envelope (same polling contract as /choices); pixel_size null = couldn't read it — the client
        // falls back to manual entry, never an error state.
        guider.MapGet("/camerapixelsize", async (string? host, int? port, int? device, IGuiderService svc, CancellationToken ct) =>
            Results.Ok(await svc.GetAlpacaCameraPixelSizeAsync(host, port, device, ct)));
        // §63.20 / #1067 — real Alpaca device names for the wizard's labels, read by the DAEMON off the
        // Alpaca server's management API (the client used to call the host directly — its one bypass of
        // the daemon). Always 200 with {names}; unreachable host → empty map (labels stay generic);
        // empty host / bad port → 400.
        guider.MapGet("/alpacadevicenames", async (string? host, int? port, IAlpacaManagementClient alpaca, CancellationToken ct) =>
            await GetAlpacaDeviceNamesAsync(host, port, alpaca, ct));
        // §63.17 daemon-side Alpaca discovery — deliberately synchronous (a picker-button action, not a §60.5
        // 202 background job): the combined sweep is capped server-side at 60 s (PHD2Guider.
        // DiscoverMaxSweepSeconds), so the request always answers well inside common client HTTP timeouts.
        // 200 with the discovered servers; bad/over-long range → 400; disconnected → 409; daemon rejected
        // (e.g. no Alpaca support in the build) → 422. Concurrent sweeps are safe (each RPC dials its own
        // short-lived daemon connection) — merely wasteful, so no single-flight gate.
        guider.MapPost("/discover", async ([FromBody] DiscoverAlpacaServersRequestDto request, IGuiderService svc, CancellationToken ct) =>
            await DiscoverAlpacaServersAsync(request, svc, ct));
        // §63.17 on-demand profile push — re-runs the §63.5 engine-config + equipment-selection push (with
        // its disconnect → reconnect window when a selection/setup message is queued) so a settings edit
        // takes effect without a full guider reconnect. Quick (a handful of RPCs): the push completes before
        // the 202 returns; guider.profile_pushed then carries the attempted method names.
        // ?scope=tuning sends only the runtime-safe subset (aggressiveness, minimum move, dec guide mode,
        // guide exposure) with the equipment left connected — what Tune Guiding uses, so guiding continues.
        guider.MapPost("/profile/push", async (
                [FromQuery, System.ComponentModel.Description(
                    "Omitted or \"full\": the §63.5 engine config AND the §63.17 equipment selections, which "
                    + "disconnects and reconnects the guider's equipment (guiding stops). \"tuning\": only the "
                    + "runtime-safe messages (aggressiveness, minimum move, dec guide mode, guide exposure) — guiding "
                    + "continues. Any other value is a 400.")] string? scope, [FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            await PushGuiderAsync(scope, key, svc, ct))
            .ProducesProblem(StatusCodes.Status400BadRequest); // unknown ?scope
        // #1592 — write the profile's multi-star setting to the connected guider. 204; 409 not connected
        // (typed) or guiding (stop guiding first); 422 the guider refused.
        guider.MapPost("/multi-star/apply", async (IGuiderService svc, CancellationToken ct) => await ApplyGuiderMultiStarAsync(svc, ct))
            .Produces(StatusCodes.Status204NoContent).ProducesProblem(StatusCodes.Status409Conflict).ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithName("ApplyGuiderMultiStar").WithSummary("Apply the profile's multi-star setting to the connected guider; refused while guiding.");
        // §63.17 manual restart — fire-and-forget systemctl restart of the guider unit (202 immediately;
        // §63.3 recovery + the guider connection status report the outcome). Deliberately not gated on a
        // connected guider: it's most useful when the daemon is hung.
        guider.MapPost("/restart", async ([FromHeader(Name = "Idempotency-Key")] string? key, IGuiderService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.RestartGuiderAsync(key, ct)));
        // §63.17 delete the stored calibration files — synchronous 200 with the updated status (same shape as
        // the enable toggles). Query flags default to the daemon's "delete everything"; ?darks=false keeps the
        // dark library, ?defectmap=false keeps the defect map. Both false → 400; disconnected → 409; daemon
        // rejected → 422.
        guider.MapDelete("/darklibrary", async (bool? darks, bool? defectmap, IGuiderService svc, GuideDarksService guideDarks, CancellationToken ct) =>
            await DeleteCalibrationFilesAsync(darks ?? true, defectmap ?? true, svc, ct, guideDarks));
        guider.MapPost("/darklibrary/enabled", async ([FromBody] SetCalibrationEnabledRequestDto request, IGuiderService svc, CancellationToken ct) =>
            await SetDarkLibraryEnabledAsync(request, svc, ct));
        guider.MapPost("/defectmap/enabled", async ([FromBody] SetCalibrationEnabledRequestDto request, IGuiderService svc, CancellationToken ct) =>
            await SetDefectMapEnabledAsync(request, svc, ct));

        // ─── Polar Alignment ───
        // #2068 — mapped on its own so a test can host the polar-align routes alone (EquipmentEndpointsPolarAlignHttpTest).
        MapPolarAlign(equipment.MapGroup("/polaralign"));

        // ─── Polar Aligner (#1972, #1973) ───
        var aligner = equipment.MapGroup("/polaraligner");
        aligner.MapGet("", async (IPolarAlignerService svc, CancellationToken ct) => Results.Ok(await svc.GetAsync(ct)))
            .WithName("GetPolarAligner").WithSummary("The rig's Polar Aligner, its capabilities and its position on each axis.")
            .Produces<PolarAlignerDto>();
        aligner.MapPost("/stop", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignerService svc, CancellationToken ct) =>
            await PolarAlignCorrectionAsync(() => svc.StopAsync(key, ct)))
            .WithName("StopPolarAligner").WithSummary("Stop both axes of the Polar Aligner.")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted).ProducesProblem(StatusCodes.Status409Conflict);
        aligner.MapPost("/home", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignerService svc, CancellationToken ct) =>
            await PolarAlignCorrectionAsync(() => svc.HomeAsync(key, ct)))
            .WithName("HomePolarAligner").WithSummary("Send the Polar Aligner to its home position.")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted).ProducesProblem(StatusCodes.Status409Conflict);

        // ─── Manual reconnect (§52.1) ───
        // Reconnect the known device(s) for the type without re-running discovery (the same path
        // auto-connect-on-boot uses): the remembered entry, or — for a single-instance type with
        // nothing remembered — the device its service still retains, which is the one the card
        // names (#1127). 202 when at least one connect was dispatched; 404 when neither is known
        // (nothing has ever been connected for the type, or it was removed). Switch reconnects
        // every remembered switch. Guider has no entry — it connects via PHD2, not this flow.
        camera.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.Camera, ct));
        telescope.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.Telescope, ct));
        focuser.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.Focuser, ct));
        filterwheel.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.FilterWheel, ct));
        rotator.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.Rotator, ct));
        dome.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.Dome, ct));
        sw.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.Switch, ct));
        oc.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.ObservingConditions, ct));
        safety.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.SafetyMonitor, ct));
        flat.MapPost("/reconnect", (IEquipmentReconnector r, CancellationToken ct) => ReconnectAsync(r, DeviceType.CoverCalibrator, ct));

        // ─── Forget remembered selection (§52.1) ───
        // Clear the remembered device(s) for the type so auto-connect-on-boot stops attempting
        // hardware the user no longer has (e.g. the wizard's slot was set to "None"). Idempotent
        // 204 either way — "nothing was remembered" and "now forgotten" both leave the same state.
        camera.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.Camera, ct));
        telescope.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.Telescope, ct));
        focuser.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.Focuser, ct));
        filterwheel.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.FilterWheel, ct));
        rotator.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.Rotator, ct));
        dome.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.Dome, ct));
        sw.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.Switch, ct));
        oc.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.ObservingConditions, ct));
        safety.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.SafetyMonitor, ct));
        flat.MapDelete("/remembered", (IEquipmentSelectionStore s, CancellationToken ct) => ForgetRememberedAsync(s, DeviceType.CoverCalibrator, ct));

        // ─── Remove the device (the card's Remove; single-instance form of the §45 escape hatch) ───
        // DELETE /equipment/{type}: drop the service's retained (disconnected / errored) device so the
        // status GET reads 404 again, AND forget its remembered auto-connect entry. Unlike
        // /remembered (store-only, used by the wizard's "None" slot), this refuses a live device with
        // 409 — disconnect first. Idempotent otherwise (nothing retained is still a 204).
        camera.MapDelete("", (ICameraService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.Camera, logger, ct));
        telescope.MapDelete("", (ITelescopeService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.Telescope, logger, ct));
        focuser.MapDelete("", (IFocuserService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.Focuser, logger, ct));
        filterwheel.MapDelete("", (IFilterWheelService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.FilterWheel, logger, ct));
        rotator.MapDelete("", (IRotatorService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.Rotator, logger, ct));
        dome.MapDelete("", (IDomeService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.Dome, logger, ct));
        oc.MapDelete("", (IObservingConditionsService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.ObservingConditions, logger, ct));
        safety.MapDelete("", (ISafetyMonitorService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.SafetyMonitor, logger, ct));
        flat.MapDelete("", (IFlatDeviceService svc, IEquipmentSelectionStore s, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) => RemoveDeviceAsync(() => svc.ForgetAsync(ct), s, DeviceType.CoverCalibrator, logger, ct));

        return app;
    }

    /// <summary>GET /equipment/remembered. "Could not be read" must not look like "no devices": a client that edits a
    /// profile would take the second for an empty rig.</summary>
    internal static async Task<IResult> GetRememberedAsync(IEquipmentSelectionStore store, CancellationToken ct) {
        try {
            return Results.Ok(await store.ReadRememberedAsync(ct));
        } catch (RememberedEquipmentUnreadableException ex) {
            return Results.Problem(
                type: "https://openastro.net/errors/remembered-equipment-unreadable",
                title: "The remembered devices could not be read",
                detail: ex.Message,
                statusCode: StatusCodes.Status500InternalServerError);
        }
    }

    /// <summary>#1675 — the other focus routines' refusal while an offset calibration runs, <c>offset-calibration-active</c>,
    /// also between its autofocus runs (it moves the wheel and focuser there). <paramref name="before"/> finishes
    /// "Stop it before …".</summary>
    internal static void ThrowIfCalibratingOffsets(FilterOffsetCalibrationService? offsets, string before) {
        if (offsets is { IsRunning: true }) {
            throw new RefusalException(RefusalCatalog.OffsetCalibrationActive,
                $"A focus offset calibration is running. Stop it before {before}.");
        }
    }

    /// <summary>The body of <c>POST /equipment/guider/focus/start</c>.</summary>
    internal static async Task<IResult> StartGuideFocusAsync(GuideFocusStartRequestDto request, IGuideFocusService focus,
            FilterOffsetCalibrationService? offsets, CancellationToken ct) {
        ThrowIfCalibratingOffsets(offsets, "focusing the guide camera");
        try {
            await focus.StartAsync(request, ct);
            return Results.Accepted();
        } catch (System.ArgumentException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (System.InvalidOperationException ex) when (ex is not (System.ObjectDisposedException or RefusalException)) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            // The daemon refused the lease (it is guiding/calibrating, or its camera is not connected).
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    /// <summary>#1675 — the focus offset calibration routes under <c>/equipment/filterwheel</c>.</summary>
    /// <summary>The polar-align routes (<c>/api/v1/equipment/polaralign</c>).</summary>
    internal static void MapPolarAlign(IEndpointRouteBuilder polar) {
        polar.MapGet("/status", async (IPolarAlignService svc, CancellationToken ct) =>
            Results.Ok(await svc.GetStatusAsync(ct)));
        // No body: the handler binds none, so whatever a caller sends is ignored. The query's `mode` names where the run
        // starts ("home" or "here"; none = the profile's last choice; 400 for any other). From Home a mount that can find
        // Home and is not there is the polar-align-not-home Refusal; from here a turn that is not safe from where the mount
        // points is polar-align-not-safe-here. A parked mount is polar-align-mount-parked, a guider that guides or another
        // routine moving the mount polar-align-mount-busy.
        polar.MapPost("/start", async ([FromHeader(Name = "Idempotency-Key")] string? key, [FromQuery] string? mode,
                IPolarAlignService svc, CancellationToken ct) =>
            await PolarAlignStartAsync(svc, key, ct, mode))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithSummary("Start polar alignment from the mount's Home position, or from where it points (mode=here): measure, adjust, then Done.");
        // The repeat test: the verify measurement `count` times from Home, or from here with the query's mode=here (2–5,
        // default 3), nothing adjusted between them; the same refusals as /start, 400 for a count or mode out of range.
        polar.MapPost("/precision", async ([FromHeader(Name = "Idempotency-Key")] string? key, [FromBody] PolarAlignPrecisionRequestDto? request,
                [FromQuery] string? mode, IPolarAlignService svc, CancellationToken ct) =>
            await PolarAlignPrecisionAsync(svc, request?.Count, key, ct, mode))
            .Accepts<PolarAlignPrecisionRequestDto>(isOptional: true, "application/json")
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithSummary("Measure Polar Align's precision: the verify measurement repeated from Home (or from here), nothing adjusted.");
        polar.MapPost("/stop", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.StopAsync(key, ct)))
            .WithSummary("Stop polar alignment and the mount where it is, a Find Home in flight included.");
        // "Done": answers at once; the run itself then stops the mount, sends it Home, verifies the alignment with a
        // second measurement and sends the mount Home again (state checked).
        polar.MapPost("/complete", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignService svc, CancellationToken ct) =>
            Results.Accepted(value: await svc.CompleteAsync(key, ct)))
            .WithSummary("Done adjusting: the mount goes Home, the alignment is verified, and the mount goes Home again.");
        // "Measure again" in the adjust phase, for a readout that something besides the knobs has spoiled (readout_caution
        // mount_shifted): the mount goes back to where the run began and is measured as at a start. 409 outside the adjust
        // phase, and polar-align-not-safe-here when a run from here has no safe turn left (it goes on adjusting).
        polar.MapPost("/remeasure", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignService svc, CancellationToken ct) =>
            await PolarAlignMeasureAgainAsync(svc, key, ct))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithSummary("Measure again while adjusting: the mount goes back to where the run began and the axis is measured afresh.");
        // Live view: the guide camera's latest frame as a JPEG (proxied from the guider daemon).
        polar.MapGet("/frame.jpg", async (IPolarAlignService svc, CancellationToken ct) =>
            await svc.GetLiveFrameJpegAsync(ct) is byte[] jpeg
                ? Results.File(jpeg, "image/jpeg")
                : Results.NotFound());
        // Single-frame mode: take the next adjust frame. 409 outside the adjust phase.
        polar.MapPost("/capture", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignService svc, CancellationToken ct) =>
            await PolarAlignCaptureAsync(svc, key, ct));
        // #1971 — the Polar Aligner in a running routine: stop its motors (the routine carries on by
        // hand), or correct with them again after a stop. 409 when there is nothing to stop or resume, and (#2069) on a
        // resume while the device's Stop is not confirmed.
        polar.MapPost("/correction/stop", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignService svc, CancellationToken ct) =>
            await PolarAlignCorrectionAsync(() => svc.StopAlignerAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted).ProducesProblem(StatusCodes.Status409Conflict);
        polar.MapPost("/correction/resume", async ([FromHeader(Name = "Idempotency-Key")] string? key, IPolarAlignService svc, CancellationToken ct) =>
            await PolarAlignCorrectionAsync(() => svc.ResumeAlignerAsync(key, ct)))
            .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted).ProducesProblem(StatusCodes.Status409Conflict);
    }

    internal static void MapOffsetCalibration(IEndpointRouteBuilder filterwheel) {
        // 202 + the batch job; 400 for a slot the wheel does not have; 409 with the reason when a
        // precondition fails (devices, manual wheel, relative focuser, a plan or another focus routine, nothing picked).
        filterwheel.MapPost("/offsets/calibrate", ([FromBody] FilterOffsetCalibrationRequestDto request, FilterOffsetCalibrationService svc, CancellationToken ct) =>
            StartOffsetCalibrationAsync(request, svc, ct))
            .Produces<BatchJobDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `offset-calibration-active`, `another-routine-running` (with `routine`), `no-camera`, `focuser-not-connected` or `filter-wheel-not-connected` (with `missing`), `offset-calibration-manual-wheel`, `offset-calibration-relative-focuser` or `offset-calibration-no-filter`.")
            .WithName("CalibrateFilterOffsets");
        // The running calibration or its results waiting for Save or Discard; 404 when there are none.
        filterwheel.MapGet("/offsets/calibration", (FilterOffsetCalibrationService svc) =>
            svc.Snapshot() is { } calibration ? Results.Ok(calibration) : Results.NotFound())
            .Produces<FilterOffsetCalibrationDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status404NotFound)
            .WithName("GetFilterOffsetCalibration");
        filterwheel.MapPost("/offsets/calibration/cancel", (FilterOffsetCalibrationService svc) =>
            svc.TryCancel() ? Results.NoContent()
                : throw new RefusalException(RefusalCatalog.OffsetCalibrationNotRunning, "No offset calibration is running."))
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("The 409 problem carries the `reason` `offset-calibration-not-running` (ADR 0022).")
            .WithName("CancelFilterOffsetCalibration");
        filterwheel.MapPost("/offsets/calibration/save", (FilterOffsetCalibrationService svc) =>
            svc.TrySave() ? Results.NoContent()
                : throw new RefusalException(RefusalCatalog.OffsetCalibrationNoResults, "No finished offset calibration to save."))
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("The 409 problem carries the `reason` `offset-calibration-no-results` (ADR 0022).")
            .WithName("SaveFilterOffsetCalibration");
        filterwheel.MapPost("/offsets/calibration/discard", (FilterOffsetCalibrationService svc) =>
            svc.TryDiscard() ? Results.NoContent()
                : throw new RefusalException(RefusalCatalog.OffsetCalibrationNoResults, "No finished offset calibration to discard."))
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithDescription("The 409 problem carries the `reason` `offset-calibration-no-results` (ADR 0022).")
            .WithName("DiscardFilterOffsetCalibration");
    }

    internal static async Task<IResult> StartOffsetCalibrationAsync(FilterOffsetCalibrationRequestDto request, FilterOffsetCalibrationService svc, CancellationToken ct) {
        try {
            var job = await svc.StartAsync(request.Positions, ct);
            return Results.Accepted($"/api/v1/jobs/{job.JobId}", job);
        } catch (ArgumentOutOfRangeException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        }
    }

    /// <summary>The body of <c>POST /equipment/focuser/autofocus</c>: refused (ADR 0022) as <c>offset-calibration-active</c> while a focus offset
    /// calibration runs, as <c>bahtinov-focus-active</c> while the Bahtinov readout runs and as <c>another-routine-running</c>
    /// while a guide dark build covers the main optics, else the sweep enqueued as a background job (202).</summary>
    internal static IResult RunAutofocus(
            OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor autofocus,
            IBatchJobService jobs,
            IProfileStore profiles,
            AutofocusRunTracker tracker,
            IBahtinovFocusService bahtinov,
            FilterOffsetCalibrationService? offsets = null,
            GuideDarksService? darks = null) {
        // #1675 — one focus routine at a time.
        ThrowIfCalibratingOffsets(offsets, "running autofocus");
        // #1299 — the Bahtinov readout has the camera, and the mask is probably still on: a sweep through
        // it would fit diffraction spikes. The user finishes (and takes the mask off) first.
        BahtinovFocusEndpoints.ThrowIfMaskOn(bahtinov, "running autofocus");
        if (darks?.CoversMainOptics == true) {
            throw GuideDarksService.Refused("Autofocus can't run");
        }
        // Real progress: the job's total is the sweep's probe count (from the
        // profile's §37.11 settings), and the sweep reports structured
        // Progress/MaxProgress per probe — a polling client sees 3/9, not 0→1.
        // Read once at enqueue time via the sweep's OWN probe-count helper, so
        // the job's denominator and the sweep's stepping scheme can't drift
        // apart. If Steps changes while this job waits its turn, the tick
        // invariant in InMemoryBatchJobService (monotone + clamped to Total)
        // keeps done sane either way: a bigger live sweep clamps at this
        // total, a smaller one settles to it below.
        var totalProbes = AutofocusSweepService.ProbeCount(profiles.GetAutofocusSettings());
        // §59.12 — this run is the user's (the Smart Focus pane / focuser panel), not a sequence's.
        tracker.StampNextTrigger("manual");
        var job = jobs.Enqueue("autofocus", totalSteps: totalProbes, AutofocusJobWork(autofocus, tracker, totalProbes));
        return Results.Accepted($"/api/v1/jobs/{job.JobId}", job);
    }

    /// <summary>§59 — the work body of the <c>POST /equipment/focuser/autofocus</c> job, extracted so the
    /// tests run the real code. A sweep cancelled from the Smart Focus pane ends the job <c>cancelled</c>;
    /// a failed one fails it with the run record's reason.</summary>
    internal static Func<Action<int>, CancellationToken, Task> AutofocusJobWork(
            OpenAstroAra.Sequencer.SequenceItem.Autofocus.IAutofocusExecutor autofocus,
            AutofocusRunTracker tracker,
            int totalProbes) =>
        async (tick, ct) => {
            var progress = new Progress<OpenAstroAra.Core.Model.ApplicationStatus>(s => {
                if (s.MaxProgress > 0 && s.Progress > 0) {
                    // §59.2 mode-aware progress: a Smart run reports up to SmartMaxShots (5) shots,
                    // Classic reports totalProbes probes — scale whatever denominator the run declares
                    // onto the job's fixed total so a Smart shot reads as a fraction of 5, not of 9. The job
                    // service's monotone tick guard keeps a Smart→Classic fallback sane (the
                    // fraction never goes backwards).
                    tick(ScaleAutofocusProgress(s.Progress, s.MaxProgress, totalProbes));
                }
            });
            var ok = await autofocus.RunAutofocusAsync(progress, ct);
            if (!ok) {
                // A Cancel from the Smart Focus pane (POST /api/v1/autofocus/cancel) ends the sweep without
                // cancelling THIS job's token — read the run record so the job lands as `cancelled`, not
                // as a failure the user did not cause.
                if (tracker.State == "cancelled") {
                    throw new OperationCanceledException("Autofocus was cancelled.");
                }
                throw new InvalidOperationException(
                    tracker.Snapshot().Reason is { Length: > 0 } reason
                        ? $"Autofocus failed: {reason}"
                        : "Autofocus sweep failed — see the daemon log (probe quality, curve fit, or focuser fault).");
            }
            tick(totalProbes); // settle at total; the service's tick guard makes this final
        };

    // Manual reconnect helper: dispatch a connect to the remembered device(s) for the type.
    //   404 Not Found  — nothing remembered for the type yet (connect it once via /connect first).
    //   202 Accepted   — at least one connect was dispatched; each connects in the background.
    //   502 Bad Gateway — devices were remembered but every dispatch threw synchronously (e.g. all
    //                     their Alpaca servers are down on a rig restart), so don't claim "reconnecting".
    // §59.2 — map a run's own (progress, maxProgress) onto the job's fixed step total: identity for a
    // Classic run whose denominator matches, a 1/3-per-shot scale for a Smart run. Clamped to [1, total]
    // so a mid-run denominator oddity can never tick 0 or overshoot the job service's total.
    internal static int ScaleAutofocusProgress(double progress, int maxProgress, int totalSteps) {
        var scaled = (int)System.Math.Round(progress / maxProgress * totalSteps);
        return System.Math.Clamp(scaled, 1, totalSteps);
    }

    // The card's Connect for a KNOWN switch (see the route comment). Extracted for unit testing.
    public static async Task<IResult> ConnectSwitchAsync(string id, string? idempotencyKey, ISwitchService svc, CancellationToken ct) {
        var accepted = await svc.ReconnectAsync(id, idempotencyKey, ct);
        return accepted is null ? Results.NotFound() : Results.Accepted(value: accepted);
    }

    // The card's Remove for a switch (see the route comment). Extracted for unit testing (#1127).
    // The catch filter keeps ObjectDisposedException (an InvalidOperationException subclass) out of
    // the 409: a request racing the daemon's shutdown is a server fault, not a "disconnect first".
    public static async Task<IResult> RemoveSwitchAsync(string id, ISwitchService svc, IEquipmentSelectionStore selectionStore,
            Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) {
        try {
            if (!await svc.RemoveAsync(id, ct)) {
                return Results.NotFound();
            }
        } catch (System.InvalidOperationException ex) when (ex is not System.ObjectDisposedException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
        // Best-effort: the switch is ALREADY removed from the live registry — a selection-store
        // I/O failure must not turn the removal into a 500 (the caller would retry into a 404
        // and the stale remembered entry could resurrect the device on boot unnoticed). Log it
        // so the operator knows to expect one auto-connect ghost until the next forget.
        try {
            await selectionStore.ForgetSwitchAsync(id, ct);
        } catch (System.IO.IOException ex) {
            LogSwitchForgetFailed(logger, ex, id);
        } catch (System.UnauthorizedAccessException ex) {
            // Not an IOException subclass — a read-only profile dir would otherwise 500 the
            // removal despite the guarantee above (review r5).
            LogSwitchForgetFailed(logger, ex, id);
        }
        return Results.NoContent();
    }

    // The card's Remove for a single-instance type: drop the service's retained device (409 while it
    // is live), then forget the remembered auto-connect entry. The store forget is best-effort like
    // the switch's — the device is already gone from the live service, so a profile-dir I/O failure
    // must not turn the removal into a 500; log it so the operator expects one auto-connect ghost.
    // Public for unit testing (#1127); the catch filter is the same shutdown-race rule as the switch's.
    public static async Task<IResult> RemoveDeviceAsync(System.Func<Task<bool>> forget, IEquipmentSelectionStore store,
            DeviceType type, Microsoft.Extensions.Logging.ILogger<Program> logger, CancellationToken ct) {
        try {
            await forget();
        } catch (System.InvalidOperationException ex) when (ex is not System.ObjectDisposedException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
        try {
            await store.ForgetAsync(type, ct);
        } catch (System.IO.IOException ex) {
            LogRememberedForgetFailed(logger, ex, type);
        } catch (System.UnauthorizedAccessException ex) {
            LogRememberedForgetFailed(logger, ex, type);
        }
        return Results.NoContent();
    }

    private static async Task<IResult> ForgetRememberedAsync(IEquipmentSelectionStore store, DeviceType type, CancellationToken ct) {
        await store.ForgetAsync(type, ct);
        return Results.NoContent();
    }

    private static async Task<IResult> ReconnectAsync(IEquipmentReconnector reconnector, DeviceType type, CancellationToken ct) {
        var outcome = await reconnector.ReconnectAsync(type, ct);
        if (outcome.Attempted == 0) {
            return Results.NotFound();
        }
        return outcome.Dispatched > 0
            ? Results.Accepted()
            : Results.Problem(
                "Every remembered device failed to reconnect — check the devices are powered on and reachable.",
                statusCode: StatusCodes.Status502BadGateway);
    }

    // Both build 409s carry a problem-detail `type` so the client can tell them apart (e-4b-2 #384 r5
    // follow-up): "another build is running — wait" is user-actionable in a different way than "connect
    // the guider first". Status code stays 409 for both (no wire-shape break for older clients).
    internal const string BuildInProgressProblemType = "https://openastro.net/errors/calibration-build-in-progress";
    internal const string GuiderNotConnectedProblemType = "https://openastro.net/errors/guider-not-connected";
    internal const string GuiderOutOfStepProblemType = "https://openastro.net/errors/guider-out-of-step";

    // Extracted (not an inline lambda) so the validation/connection error mapping is unit-testable with a mocked
    // service. §63.6: a bad request (out-of-range frame count / exposure bound, or min > max) throws
    // ArgumentException → 400; a busy build gate throws CalibrationBuildInProgressException → 409 (typed);
    // a disconnected guider throws plain InvalidOperationException → 409 (typed). The typed catch must come
    // first — the busy exception DERIVES from InvalidOperationException.
    public static async Task<IResult> BuildDarkLibraryAsync(
            BuildDarkLibraryRequestDto request, string? idempotencyKey, IGuideDarkLibraryBuilder svc, CancellationToken ct) {
        try {
            return Results.Accepted(value: await svc.BuildLibraryAsync(request, idempotencyKey, ct));
        } catch (System.ArgumentException ex) {
            // Covers ArgumentOutOfRangeException (frame count / exposure bounds) and the min > max ArgumentException.
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (CalibrationBuildInProgressException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: BuildInProgressProblemType);
        } catch (GuiderOutOfStepException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderOutOfStepProblemType);
        } catch (System.InvalidOperationException ex) when (ex is not RefusalException) {
            // Guider not connected — can't accept a build it can't run.
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        }
    }

    // §63.6 defect-map twin of BuildDarkLibraryAsync — same validation/connection error mapping (400 / 409).
    public static async Task<IResult> BuildDefectMapDarksAsync(
            BuildDefectMapDarksRequestDto request, string? idempotencyKey, IGuiderService svc, CancellationToken ct) {
        try {
            return Results.Accepted(value: await svc.BuildDefectMapDarksAsync(request, idempotencyKey, ct));
        } catch (System.ArgumentException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (CalibrationBuildInProgressException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: BuildInProgressProblemType);
        } catch (GuiderOutOfStepException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderOutOfStepProblemType);
        } catch (System.InvalidOperationException ex) when (ex is not RefusalException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        }
    }

    /// <summary>#1311 — the logged polar-alignment residuals, newest first: one session's with
    /// <paramref name="sessionId"/>, at most <paramref name="limit"/> rows (default 20, 1–500).</summary>
    public static async Task<Microsoft.AspNetCore.Http.HttpResults.Ok<IReadOnlyList<PaResidualDto>>> ListPaResidualsAsync(
            Guid? sessionId, int? limit, IPaResidualLog log, CancellationToken ct) =>
        TypedResults.Ok(await log.ListAsync(sessionId, Math.Clamp(limit ?? 20, 1, 500), ct));

    // §45 polar-align start (extracted for the error-mapping tests). The DI swap to the real
    // PolarAlignService made a not-connected Start a live path: RequireConnectedGuider throws plain
    // InvalidOperationException → 409 (typed, same as the guide ops), and a daemon-rejected lease (e.g.
    // "starting rejected while guiding") throws GuiderRpcException → 422 — rather than a raw 500. Stop is
    // best-effort about the lease (it never throws not-connected), so it needs no such mapping.
    public static async Task<IResult> PolarAlignStartAsync(IPolarAlignService svc, string? idempotencyKey, CancellationToken ct, string? mode = null) {
        ArgumentNullException.ThrowIfNull(svc);
        if (mode is not null && !PolarAlignStartModes.IsValid(mode)) {
            return Results.Problem("mode must be \"home\" or \"here\"", statusCode: StatusCodes.Status400BadRequest);
        }
        try {
            return Results.Accepted(value: mode is null ? await svc.StartAsync(idempotencyKey, ct) : await svc.StartFromAsync(mode, idempotencyKey, ct));
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        } catch (System.InvalidOperationException ex) when (ex is not RefusalException) {
            // A declared Refusal (parked, not at Home, #2070's unverified mount position, #2071's mount-clock-not-verified) keeps its own answer (RefusalHandler, ADR 0022).
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        }
    }

    /// <summary>POST /polaralign/precision: the start's answers, and 400 for a count out of range.</summary>
    public static async Task<IResult> PolarAlignPrecisionAsync(IPolarAlignService svc, int? count, string? idempotencyKey, CancellationToken ct, string? mode = null) {
        ArgumentNullException.ThrowIfNull(svc);
        if (mode is not null && !PolarAlignStartModes.IsValid(mode)) {
            return Results.Problem("mode must be \"home\" or \"here\"", statusCode: StatusCodes.Status400BadRequest);
        }
        try {
            return Results.Accepted(value: mode is null
                ? await svc.StartPrecisionAsync(count, idempotencyKey, ct)
                : await svc.StartPrecisionFromAsync(count, mode, idempotencyKey, ct));
        } catch (ArgumentOutOfRangeException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        } catch (System.InvalidOperationException ex) when (ex is not RefusalException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        }
    }

    public static async Task<IResult> PolarAlignCorrectionAsync(Func<Task<OperationAcceptedDto>> command) {
        ArgumentNullException.ThrowIfNull(command);
        try {
            return Results.Accepted(value: await command());
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    /// <summary>POST /polaralign/remeasure: a declared Refusal (no safe turn from here) keeps its own answer.</summary>
    public static async Task<IResult> PolarAlignMeasureAgainAsync(IPolarAlignService svc, string? idempotencyKey, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(svc);
        try {
            return Results.Accepted(value: await svc.MeasureAgainAsync(idempotencyKey, ct));
        } catch (System.InvalidOperationException ex) when (ex is not RefusalException) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    public static async Task<IResult> PolarAlignCaptureAsync(IPolarAlignService svc, string? idempotencyKey, CancellationToken ct) {
        try {
            return Results.Accepted(value: await svc.RequestCaptureAsync(idempotencyKey, ct));
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    // §63.6 calibration enable/disable handlers (extracted for the error-mapping tests). 200 with the updated
    // status; disconnected guider → 409; daemon rejected the toggle (e.g. enable with no camera) → 422.
    public static Task<IResult> SetDarkLibraryEnabledAsync(SetCalibrationEnabledRequestDto request, IGuiderService svc, CancellationToken ct) =>
        ToggleCalibrationAsync(() => svc.SetDarkLibraryEnabledAsync(request.Enabled, ct));

    public static Task<IResult> SetDefectMapEnabledAsync(SetCalibrationEnabledRequestDto request, IGuiderService svc, CancellationToken ct) =>
        ToggleCalibrationAsync(() => svc.SetDefectMapEnabledAsync(request.Enabled, ct));

    private static async Task<IResult> ToggleCalibrationAsync(System.Func<Task<CalibrationFilesStatusDto>> toggle) {
        try {
            return Results.Ok(await toggle());
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        }
    }

    // The selected device of [type]'s versions: the driver's own, and the SDK / firmware its Alpaca server
    // lists in configureddevices. Unknown type → 400; nothing selected → 404; a silent server → nulls.
    public static async Task<IResult> GetDeviceDriverAsync(
            string type, IEquipmentSelectionStore selections, IAlpacaManagementClient alpaca, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(selections);
        ArgumentNullException.ThrowIfNull(alpaca);
        // A type's name only: Enum.TryParse alone also takes "3", "99" or "camera,focuser".
        if (!Enum.GetNames<DeviceType>().Contains(type, StringComparer.OrdinalIgnoreCase)
            || !Enum.TryParse<DeviceType>(type, ignoreCase: true, out var deviceType) || deviceType == DeviceType.Guider) {
            return Results.Problem($"'{type}' is not an Alpaca device type.", statusCode: StatusCodes.Status400BadRequest);
        }
        var devices = await selections.GetAllAsync(ct).ConfigureAwait(false);
        var device = devices.FirstOrDefault(d => d.Type.Canonical() == deviceType.Canonical());
        if (device is null) {
            return Results.Problem($"No {type} is set up.", statusCode: StatusCodes.Status404NotFound);
        }
        return await DriverOfAsync(device, alpaca, ct).ConfigureAwait(false);
    }

    /// <summary>GET /driver/switch/{id}: the versions of one known switch, from the Alpaca server it
    /// was connected from; 404 for an unknown id.</summary>
    public static async Task<IResult> GetSwitchDriverAsync(
            string id, ISwitchService switches, IAlpacaManagementClient alpaca, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(switches);
        ArgumentNullException.ThrowIfNull(alpaca);
        var device = switches.GetDevice(id);
        return device is null
            ? Results.Problem($"No switch '{id}' is known.", statusCode: StatusCodes.Status404NotFound)
            : await DriverOfAsync(device, alpaca, ct).ConfigureAwait(false);
    }

    private static async Task<IResult> DriverOfAsync(DiscoveredDeviceDto device, IAlpacaManagementClient alpaca, CancellationToken ct) {
        var host = string.IsNullOrWhiteSpace(device.IpAddress) ? device.HostName : device.IpAddress;
        var wire = device.Type.Canonical().ToString().ToLowerInvariant();
        try {
            var listed = alpaca.GetConfiguredDevicesAsync(host, device.IpPort, ct);
            var driver = alpaca.GetDriverVersionAsync(host, device.IpPort, wire, device.AlpacaDeviceNumber, ct);
            // Await both: a list that throws must not leave the driver lookup's fault unobserved (#1485).
            await Task.WhenAll(listed, driver).ConfigureAwait(false);
            var entry = (await listed.ConfigureAwait(false)).GetValueOrDefault(
                $"{wire}/{device.AlpacaDeviceNumber.ToString(System.Globalization.CultureInfo.InvariantCulture)}");
            return Results.Ok(new DeviceDriverDto(await driver.ConfigureAwait(false), entry?.SdkVersion, entry?.Firmware,
                entry?.SerialNumber));
        } catch (System.ArgumentException) {
            return Results.Ok(new DeviceDriverDto(null, null, null)); // a remembered host that isn't valid
        }
    }

    /// <summary>The guide camera's versions and model name, from the Alpaca server the guider's
    /// "Alpaca Camera [host:port/N]" pick names; 404 when the pick is unset or not an Alpaca camera.</summary>
    public static async Task<IResult> GetGuideCameraDriverAsync(
            IProfileStore profiles, IAlpacaManagementClient alpaca, IGuiderService guider, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(profiles);
        ArgumentNullException.ThrowIfNull(alpaca);
        ArgumentNullException.ThrowIfNull(guider);
        var ep = PHD2Guider.ParseAlpacaSelectionEndpoint(profiles.GetPhd2Settings().GuiderCamera);
        string? model = null;
        if (ep is null) {
            // Not an Alpaca pick (or none in the profile): the guider still knows the camera it opened, and
            // an Alpaca one carries its server ("Alpaca Camera [127.0.0.1:6800/0] - ZWO ASI120MM Mini (…)").
            if (await guider.TryGetGuideCameraNameAsync(ct).ConfigureAwait(false) is not { } name) {
                return Results.Problem("No guide camera is known.", statusCode: StatusCodes.Status404NotFound);
            }
            ep = PHD2Guider.ParseAlpacaSelectionEndpoint(System.Text.RegularExpressions.Regex.Match(name, @"\[[^\[\]]*\]").Value);
            // The title wants the model only: drop the "Alpaca Camera [host:port/N] - " lead and "(driver)" tail.
            model = System.Text.RegularExpressions.Regex.Replace(name, @"^.*\]\s*-\s*|\s*\([^()]*\)$", "");
            if (ep is null) {
                return Results.Ok(new DeviceDriverDto(null, null, null, Name: model));
            }
        }
        try {
            var (host, port, device) = ep.Value;
            var listed = alpaca.GetConfiguredDevicesAsync(host, port, ct);
            var driver = alpaca.GetDriverVersionAsync(host, port, "camera", device, ct);
            // Await both: a list that throws must not leave the driver lookup's fault unobserved (#1485).
            await Task.WhenAll(listed, driver).ConfigureAwait(false);
            var entry = (await listed.ConfigureAwait(false)).GetValueOrDefault(
                $"camera/{device.ToString(System.Globalization.CultureInfo.InvariantCulture)}");
            return Results.Ok(new DeviceDriverDto(await driver.ConfigureAwait(false), entry?.SdkVersion, entry?.Firmware,
                entry?.SerialNumber, entry?.Name ?? model));
        } catch (System.ArgumentException) {
            return Results.Ok(new DeviceDriverDto(null, null, null, Name: model));
        }
    }

    // §63.20 / #1067 Alpaca device-name lookup (extracted for the error-mapping tests). 200 with the
    // {names} map (empty on an unreachable host); empty host or out-of-range port → 400.
    public static async Task<IResult> GetAlpacaDeviceNamesAsync(
            string? host, int? port, IAlpacaManagementClient alpaca, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(alpaca);
        try {
            AlpacaManagementClient.ManagementUri(host ?? string.Empty, port ?? 0);
        } catch (System.ArgumentException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        }
        var devices = await alpaca.GetConfiguredDevicesAsync(host!, port!.Value, ct).ConfigureAwait(false);
        return Results.Ok(new AlpacaDeviceNamesResponseDto(
            AlpacaManagementClient.NamesOf(devices), AlpacaManagementClient.UniqueIdsOf(devices),
            AlpacaManagementClient.SerialsOf(devices)));
    }

    // Manual nudge (extracted for the error-mapping tests). ASCOM axes: 0 = Primary, 1 = Secondary —
    // the only two the direction pad drives; Tertiary (2) and anything else is a 400 up front so an
    // invalid enum cast can't surface as a driver 500 and a non-pad axis is never refused as a 409
    // mystery. A non-finite rate is a 400 too. The rate is snapped by the service into the mount's
    // reported AxisRates bands (#1064/#1072: capped above the top band, raised below the lowest
    // while within 4x of it, moved to the nearest discrete step in a gap) — the UI speed picker is
    // UX only, never the guard; not connected, an axis with no usable rate, or a rate more than 4x
    // slower than the lowest band (#1085) refuses the nudge (409).
    public static async Task<IResult> MoveAxisAsync(MoveAxisRequestDto request, ITelescopeService svc, CancellationToken ct, IPolarAlignService? polarAlign = null) {
        ArgumentNullException.ThrowIfNull(request);
        ArgumentNullException.ThrowIfNull(svc);
        if (request.Axis is < 0 or > 1) {
            return Results.Problem($"axis must be 0 (primary) or 1 (secondary) (got {request.Axis}).",
                statusCode: StatusCodes.Status400BadRequest);
        }
        if (!double.IsFinite(request.Rate)) {
            return Results.Problem("rate must be a finite number of degrees per second.",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // #2066 — outside the try below, whose 409 would drop the Refusal's reason. A stop (rate 0) always goes through.
        if (request.Rate != 0) {
            MoveAdmission.ThrowIfPolarAlignMovesTheMount(polarAlign, "move");
        } else if (polarAlign is { IsMovingMount: true }) {
            // A pad stop while Polar Align turns the mount is a stop from outside, like Stop Mount: counted BEFORE the axis
            // stops, so the routine's next lease renewal is refused rather than starting the motor again, and its run ends
            // (slew_aborted_externally). Polar Align's own MoveAxis 0 never comes through this endpoint.
            svc.FenceMotion(MountStopReasons.PadStop);
        }
        try {
            await svc.MoveAxisAsync(request.Axis, request.Rate, request.LeaseMs, ct).ConfigureAwait(false);
            return Results.Accepted();
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    // #1649 — the drive rate by its ASCOM name in any case (400 for anything else, before the driver);
    // not connected, or a rate the mount doesn't list, is a 409 with the service's sentence.
    public static async Task<IResult> SetTrackingRateAsync(TelescopeTrackingRateRequestDto request, ITelescopeService svc, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        ArgumentNullException.ThrowIfNull(svc);
        if (!Enum.TryParse<ASCOM.Common.DeviceInterfaces.DriveRate>(request.Rate, ignoreCase: true, out var rate)
                || !Enum.IsDefined(rate) || int.TryParse(request.Rate, out _) || request.Rate.Contains(',', StringComparison.Ordinal)) {
            return Results.Problem($"rate must be Sidereal, Lunar, Solar or King (got '{request.Rate}').",
                statusCode: StatusCodes.Status400BadRequest);
        }
        try {
            await svc.SetTrackingRateAsync(rate.ToString(), ct).ConfigureAwait(false);
            return Results.Accepted();
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        }
    }

    // §63.17 daemon-side Alpaca discovery (extracted for the error-mapping tests). 200 with the discovered
    // servers; out-of-range sweep parameters → 400; disconnected guider → 409 (typed); daemon rejected the
    // sweep (e.g. Alpaca support not compiled in) → 422.
    public static async Task<IResult> DiscoverAlpacaServersAsync(
            DiscoverAlpacaServersRequestDto request, IGuiderService svc, CancellationToken ct) {
        try {
            return Results.Ok(await svc.DiscoverAlpacaServersAsync(request, ct));
        } catch (System.ArgumentException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        }
    }

    // §63.17 profile push (extracted for the error-mapping tests). 202 with the accepted op; disconnected
    // guider → 409 (typed). The push itself is per-message best-effort inside PHD2Guider, so a daemon
    // rejection of an individual setter is logged + skipped there, not surfaced as an HTTP error.
    public static async Task<IResult> PushGuiderProfileAsync(string? idempotencyKey, IGuiderService svc, CancellationToken ct) {
        try {
            return Results.Accepted(value: await svc.PushGuiderProfileAsync(idempotencyKey, ct));
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        } catch (GuiderSelectionInvalidException ex) {
            // #1306 — nothing was sent: the stored selection cannot work (bare Alpaca choice, no server).
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            // Push landed per-message best-effort, but the post-push equipment reconnect failed — actionable.
            return Results.Problem(GuiderService.PushFailedText(ex), statusCode: StatusCodes.Status422UnprocessableEntity);
        }
    }

    /// <summary>The <c>?scope=</c> dispatch (extracted so tests pin it): absent or <c>full</c> runs the
    /// full push, <c>tuning</c> the tuning-only one; anything else is a 400 — a typo such as
    /// <c>tunning</c> must not silently run the push that disconnects the guider's equipment.</summary>
    public static Task<IResult> PushGuiderAsync(string? scope, string? idempotencyKey, IGuiderService svc, CancellationToken ct) {
        if (string.IsNullOrEmpty(scope) || string.Equals(scope, "full", System.StringComparison.OrdinalIgnoreCase)) {
            return PushGuiderProfileAsync(idempotencyKey, svc, ct);
        }
        if (string.Equals(scope, "tuning", System.StringComparison.OrdinalIgnoreCase)) {
            return PushGuiderTuningAsync(idempotencyKey, svc, ct);
        }
        return Task.FromResult(Results.Problem($"unknown scope '{scope}': expected 'full' or 'tuning'",
            statusCode: StatusCodes.Status400BadRequest));
    }

    public static async Task<IResult> ApplyGuiderMultiStarAsync(IGuiderService svc, CancellationToken ct) {
        try {
            await svc.ApplyGuiderMultiStarAsync(ct);
            return Results.NoContent();
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderBusyException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict);
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        }
    }

    /// <summary>Tuning-only push (same 202 / typed-409 mapping; there is no reconnect step, so no 422).</summary>
    public static async Task<IResult> PushGuiderTuningAsync(string? idempotencyKey, IGuiderService svc, CancellationToken ct) {
        try {
            return Results.Accepted(value: await svc.PushGuiderTuningAsync(idempotencyKey, ct));
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        }
    }

    // §63.17 calibration-files delete (extracted for the error-mapping tests). 200 with the updated status;
    // both flags false → 400; disconnected → 409 (typed); daemon rejected → 422.
    public static async Task<IResult> DeleteCalibrationFilesAsync(
            bool darks, bool defectmap, IGuiderService svc, CancellationToken ct, GuideDarksService? guideDarks = null) {
        guideDarks?.ThrowIfBuilding("The calibration files can't be deleted");
        try {
            var status = await svc.DeleteCalibrationFilesAsync(darks, defectmap, ct);
            if (darks && guideDarks is not null) {
                await guideDarks.ForgetAsync();
            }
            return Results.Ok(status);
        } catch (System.ArgumentException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status400BadRequest);
        } catch (System.InvalidOperationException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status409Conflict, type: GuiderNotConnectedProblemType);
        } catch (OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.GuiderRpcException ex) {
            return Results.Problem(ex.Message, statusCode: StatusCodes.Status422UnprocessableEntity);
        }
    }

    /// <summary>The body of <c>POST /equipment/camera/connect</c>: refused as <c>guide-camera-in-use</c> (ADR 0022) when the
    /// device is the connected guider's own camera, unless <paramref name="force"/>; else its 202.</summary>
    internal static async Task<IResult> ConnectCameraAsync(ConnectRequestDto request, string? key, bool? force, ICameraService svc,
            IEquipmentSelectionStore selectionStore, IGuiderService guider, IProfileStore profiles, CancellationToken ct) {
        if (force != true && await GuideCameraInUseAsync(request.Device, guider, profiles, ct)) {
            throw new RefusalException(RefusalCatalog.GuideCameraInUse, CameraConnectGuard.Detail(request.Device, profiles.GetPhd2Settings()));
        }
        return await ConnectAndRememberAsync(request, selectionStore, local => svc.ConnectAsync(local, key, ct), ct);
    }

    // True when the requested main camera is the connected guider's own camera (CameraConnectGuard). A
    // guider that is not connected holds no camera, so the same device is then free to be the main camera.
    // Extracted for unit testing.
    public static async Task<bool> GuideCameraInUseAsync(DiscoveredDeviceDto device, IGuiderService guider, IProfileStore profiles, CancellationToken ct) {
        if (device is null) {
            return false;
        }
        var state = await guider.GetAsync(ct);
        if (state is null || state.State != EquipmentConnectionState.Connected) {
            return false;
        }
        return CameraConnectGuard.IsGuiderCamera(device, profiles.GetPhd2Settings());
    }

    // Connect an Alpaca device, then remember it for auto-connect-on-boot. Alpaca is open by design
    // (§52/§67 trusted LAN) — ARA connects any standard Alpaca device without a version/protection
    // handshake. Extracted so the connect+remember flow is shared across every device type and unit-
    // testable. NOT applied to the guider — it's the PHD2 daemon, not an Alpaca device.
    /// <summary>A device on this machine's own Alpaca server is dialled and remembered as localhost,
    /// whatever address the client discovered it under (the CM4's hotspot, field and home addresses
    /// all named the same bridge on 2026-10-16, and each move left half the rig "offline" at boot).</summary>
    internal static ConnectRequestDto Localized(ConnectRequestDto request) =>
        request with { Device = HostLocality.LocalizeDevice(request.Device) };

    public static async Task<IResult> ConnectAndRememberAsync(
            ConnectRequestDto request, IEquipmentSelectionStore selectionStore,
            System.Func<ConnectRequestDto, Task<OperationAcceptedDto>> connect, CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        if (request?.Device is null) {
            return Results.Problem(
                type: "https://openastro.net/errors/no-device",
                title: "No device in the connect request",
                statusCode: StatusCodes.Status400BadRequest,
                detail: "The body must name the device to connect: { \"device\": { ... } }, as GET /equipment/discover/{type} returns it. " +
                        "To connect the remembered device again, use POST /equipment/{type}/reconnect.");
        }
        // The route connects the request it is handed, never its own: one localized record is both
        // dialled and remembered.
        var local = Localized(request);
        var accepted = await connect(local);
        // §52.1 — remember the device so EquipmentAutoConnectService can re-establish it after a
        // daemon restart. Persist with None, not the request token: the connect is already accepted,
        // so a request cancellation racing in here must not surface as a 5xx for a succeeded op.
        await selectionStore.RememberAsync(local.Device, CancellationToken.None);
        return Results.Accepted(value: accepted);
    }

    [global::Microsoft.Extensions.Logging.LoggerMessage(EventId = 3720,
        Level = global::Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "Switch {DeviceId} was removed from the live registry, but forgetting its remembered auto-connect entry failed — it may reappear on the next boot; remove it again to retry the forget.")]
    private static partial void LogSwitchForgetFailed(
        global::Microsoft.Extensions.Logging.ILogger logger, global::System.Exception ex, string deviceId);

    [global::Microsoft.Extensions.Logging.LoggerMessage(EventId = 3721,
        Level = global::Microsoft.Extensions.Logging.LogLevel.Warning,
        Message = "The {DeviceType} was removed from the live service, but forgetting its remembered auto-connect entry failed — it may reconnect on the next boot; remove it again to retry the forget.")]
    private static partial void LogRememberedForgetFailed(
        global::Microsoft.Extensions.Logging.ILogger logger, global::System.Exception ex, DeviceType deviceType);
}
